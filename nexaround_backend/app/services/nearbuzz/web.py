"""Finding pages (Tavily) and reading them (our own polite fetcher).

Tavily only tells us which public pages to read; we never store or show its
results. Every page is then fetched by us like any crawler would: robots.txt
obeyed, a named User-Agent, one request per domain every few seconds, at most
1 MB, and social sites skipped (config.SKIP_DOMAINS).
"""
import asyncio
import hashlib
import logging
import re
import time
import urllib.parse
import urllib.robotparser
from datetime import datetime, timedelta, timezone

import httpx
from bs4 import BeautifulSoup

from app.services import telemetry
from app.services.nearbuzz import config

logger = logging.getLogger(__name__)

UA = "NexAroundBot/1.0 (+https://nexaround.com)"
MAX_BYTES = 1_000_000
PAGES_PER_QUERY = 6
FOLLOW_MAX = 8
DOMAIN_GAP_S = 5.0
_FOLLOW_WORDS = re.compile(r"(promotion|promo|offer|deal|discount|event|whats-on|what-s-on|happening|festival)", re.I)

_robots: dict[str, tuple[urllib.robotparser.RobotFileParser, float]] = {}
_last_hit: dict[str, float] = {}
_domain_locks: dict[str, asyncio.Lock] = {}


# ── Tavily ──────────────────────────────────────────────────────────────────

async def tavily_search(query: str, api_key: str, monthly_cap: int) -> list[dict]:
    """One basic search (1 credit). Stops at the monthly cap so the free plan
    can never run out mid-month; returns [] on any failure."""
    if not api_key:
        return []
    if await config.used(config.tavily_key()) >= monthly_cap:
        logger.info("nearbuzz: Tavily monthly cap reached (%d)", monthly_cap)
        return []
    await config.count(config.tavily_key(), 1, ttl=40 * 86400)
    try:
        async with telemetry.track("tavily", "nearbuzz_search", sku="tavily_search") as t:
            async with httpx.AsyncClient(timeout=40) as c:
                resp = await c.post(
                    "https://api.tavily.com/search",
                    headers={"Authorization": f"Bearer {api_key}"},
                    json={"query": query, "search_depth": "basic", "max_results": 20},
                )
            t.upstream(resp)
        if resp.status_code != 200:
            logger.warning("nearbuzz: Tavily %s: %s", resp.status_code, resp.text[:160])
            return []
        return resp.json().get("results") or []
    except Exception as e:
        logger.warning("nearbuzz: Tavily search failed: %s", e)
        return []


def queries_for(place: str, country: str, today, towns: list[str] | tuple = (), city: str | None = None
                ) -> list[tuple[str, str]]:
    """Four searches per area (kind, query): festivals and big events and
    concerts and shows in the area's city, what's on this weekend in the
    nearest town and the city, and restaurant offers in the nearest towns
    and the city. Before 2026-12-03 it was two broad searches named after
    the explorer's own village, which found only national blogs."""
    last = today + timedelta(days=config.DAYS - 1)
    span = (f"{today:%d} to {last:%d %B %Y}" if today.month == last.month
            else f"{today:%d %B} to {last:%d %B %Y}")
    sat = today + timedelta(days=(5 - today.weekday()) % 7)
    sun = sat + timedelta(days=1)
    weekend = f"{sat:%d}-{sun:%d %B %Y}" if sat.month == sun.month else f"{sat:%d %B}-{sun:%d %B %Y}"
    towns = [t for t in towns if t]
    big = city or (towns[0] if towns else place)
    near = ", ".join(dict.fromkeys([towns[0] if towns else place, big]))
    food = ", ".join(dict.fromkeys([*(towns or [place]), big]))
    return [
        ("event", f"festivals fairs exhibitions in {big} {country} {span}"),
        ("event", f"concerts live music shows in {big} {country} {span}"),
        ("event", f"events this weekend in {near} {country} {weekend}"),
        ("offer", f"restaurant food offers % off buy 1 get 1 dine-out {food} {country} {today:%B %Y}"),
    ]


def mentions(text: str, names: list[str]) -> bool:
    """The page names one of the area's places (whole word, any case)."""
    for n in names:
        n = (n or "").strip()
        if len(n) >= 3 and re.search(rf"(?<!\w){re.escape(n)}(?!\w)", text, re.I):
            return True
    return False


def pick_urls(results: list[dict], blocked: set[str], limit: int = PAGES_PER_QUERY) -> list[str]:
    out = []
    for res in results:
        u = (res.get("url") or "").strip()
        p = urllib.parse.urlsplit(u)
        if p.scheme not in ("http", "https") or config.skipped_domain(p.netloc, blocked):
            continue
        if u not in out:
            out.append(u)
        if len(out) >= limit:
            break
    return out


# ── Fetching ────────────────────────────────────────────────────────────────

async def _allowed(c: httpx.AsyncClient, url: str) -> bool:
    p = urllib.parse.urlsplit(url)
    base = f"{p.scheme}://{p.netloc}"
    hit = _robots.get(base)
    if not hit or time.time() - hit[1] > 86400:
        rp = urllib.robotparser.RobotFileParser()
        try:
            r = await c.get(base + "/robots.txt", timeout=10)
            # 4xx = no robots file = everything allowed; 5xx = unsure = skip for now.
            if r.status_code >= 500:
                rp.parse(["User-agent: *", "Disallow: /"])
            else:
                rp.parse(r.text.splitlines() if r.status_code == 200 else [])
        except Exception:
            rp.parse(["User-agent: *", "Disallow: /"])
        _robots[base] = (rp, time.time())
        hit = _robots[base]
    return hit[0].can_fetch(UA, url)


async def _polite(domain: str) -> None:
    lock = _domain_locks.setdefault(domain, asyncio.Lock())
    async with lock:
        wait = DOMAIN_GAP_S - (time.time() - _last_hit.get(domain, 0))
        if wait > 0:
            await asyncio.sleep(wait)
        _last_hit[domain] = time.time()


async def fetch(c: httpx.AsyncClient, url: str) -> tuple[str, str | None]:
    """("ok", html) or (reason, None): robots | http_<code> | not_html | timeout | error."""
    domain = urllib.parse.urlsplit(url).netloc.lower()
    try:
        if not await _allowed(c, url):
            return "robots", None
        await _polite(domain)
        async with c.stream("GET", url, timeout=15, follow_redirects=True) as r:
            if r.status_code >= 400:
                return f"http_{r.status_code}", None
            if "html" not in r.headers.get("content-type", ""):
                return "not_html", None
            buf = b""
            async for chunk in r.aiter_bytes():
                buf += chunk
                if len(buf) > MAX_BYTES:
                    break
            return "ok", buf.decode(r.encoding or "utf-8", errors="replace")
    except httpx.TimeoutException:
        return "timeout", None
    except Exception as e:
        return f"error_{type(e).__name__}"[:40], None


def client() -> httpx.AsyncClient:
    return httpx.AsyncClient(headers={"User-Agent": UA, "Accept-Language": "en"}, follow_redirects=True)


def page_text(soup: BeautifulSoup) -> str:
    for t in soup(["script", "style", "noscript", "svg", "header", "footer", "nav", "form"]):
        t.decompose()
    return re.sub(r"\s+", " ", soup.get_text(" ")).strip()


def text_hash(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8", errors="ignore")).hexdigest()


def og_image(soup: BeautifulSoup) -> str | None:
    m = soup.find("meta", property="og:image") or soup.find("meta", attrs={"name": "twitter:image"})
    v = (m.get("content") if m else None) or None
    return v if v and v.startswith(("http://", "https://")) else None


def follow_links(soup: BeautifulSoup, page_url: str, blocked: set[str]) -> list[str]:
    """Detail pages a list page links to (mypromo.lk's offer list → each
    offer's page, which carries its dates). Same site, deeper path, and an
    offer/event word in the link; at most FOLLOW_MAX."""
    base = urllib.parse.urlsplit(page_url)
    out: list[str] = []
    for a in soup.find_all("a", href=True):
        u = urllib.parse.urljoin(page_url, a["href"]).split("#")[0]
        p = urllib.parse.urlsplit(u)
        if p.netloc != base.netloc or p.scheme not in ("http", "https") or u == page_url:
            continue
        if config.skipped_domain(p.netloc, blocked):
            continue
        if len([x for x in p.path.split("/") if x]) <= len([x for x in base.path.split("/") if x]):
            continue
        if not _FOLLOW_WORDS.search(p.path):
            continue
        if u not in out:
            out.append(u)
        if len(out) >= FOLLOW_MAX:
            break
    return out


def local_today(tz_offset_min: int):
    return (datetime.now(timezone.utc) + timedelta(minutes=tz_offset_min)).date()
