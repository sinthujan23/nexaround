"""A real photo and the item's own link for each listing (2026-12-02).

List pages ("What's on in Sydney in December") show one picture per item,
labelled with the item's name in its alt text, and link each item to its own
page ("View event →", "Book A Table"). The page's own og:image belongs to the
page, not to each item, so it is used only for a one-listing page
(runner.page_image_only_if_alone). For every other listing, in order:
  1. the picture on the page whose label (alt / title / caption) matches the
     listing's title — lazy-loaded pictures keep their real address in
     data-src / data-lazy-src / srcset, not src;
  2. the listing's own linked page (matched the same way, by the link text):
     its og:image, unless it is the list page's own picture.
Matching is by words, in code; no AI call and no cost.
"""
import hashlib
import json
import logging
import re
import urllib.parse

from bs4 import BeautifulSoup

from app.services.nearbuzz import config, web
from app.services.nearbuzz.extract import norm

logger = logging.getLogger(__name__)

MIN_SCORE = 0.6
OWN_PAGE_FETCHES = 8              # per list page, to stay polite
OG_TTL = 30 * 24 * 3600
_JUNK_IMG = re.compile(r"(logo|icon|avatar|sprite|pixel|badge|placeholder|blank|spacer|emoji|flag)", re.I)
_STOP = {"the", "and", "with", "for", "from", "at", "in", "on", "of", "a", "an", "to", "by", "live", "2025", "2026", "2027"}


def _words(s: str) -> set[str]:
    return {w for w in norm(s).split() if len(w) > 1 and w not in _STOP}


def score(title: str, label: str) -> float:
    """How well a picture's label or a link's text names the listing, 0..1."""
    t, l = norm(title), norm(label)
    if not t or not l or len(l) < 4:
        return 0.0
    if t == l:
        return 1.0
    tw, lw = _words(title), _words(label)
    if not tw or not lw:
        return 0.0
    # "Six the musical" inside "Six the musical at Theatre Royal": yes.
    if len(l) >= 6 and t in l and len(tw) >= 2:
        return 1.0
    # A short label inside the title must carry most of it: a picture
    # labelled "Christmas" is not "Christmas by the Harbour".
    if len(l) >= 6 and l in t and len(lw) >= max(2, round(0.6 * len(tw))):
        return 1.0
    common = tw & lw
    if len(common) < min(2, len(tw)):
        return 0.0
    return len(common) / len(tw)


def _best_src(img, base: str) -> str | None:
    cands = []
    for attr in ("data-src", "data-lazy-src", "data-original", "data-url"):
        if img.get(attr):
            cands.append(img[attr])
    for attr in ("data-srcset", "data-lazy-srcset", "srcset"):
        if img.get(attr):
            # The largest one in "a.jpg 300w, b.jpg 1024w".
            parts = [p.strip().split(" ") for p in img[attr].split(",") if p.strip()]
            def width(p):
                try:
                    return int(p[1].rstrip("wx")) if len(p) > 1 else 0
                except ValueError:
                    return 0
            if parts:
                cands.append(max(parts, key=width)[0])
    if img.get("src"):
        cands.append(img["src"])
    for c in cands:
        c = (c or "").strip()
        if not c or c.startswith("data:") or c.lower().endswith(".svg") or _JUNK_IMG.search(c):
            continue
        u = urllib.parse.urljoin(base, c)
        if u.startswith(("http://", "https://")):
            return u
    return None


def page_images(soup: BeautifulSoup, base: str) -> list[tuple[str, str]]:
    """(label, picture address) for each content picture on the page."""
    out, seen = [], set()
    for img in soup.find_all("img"):
        label = img.get("alt") or img.get("title") or ""
        fig = img.find_parent("figure")
        if fig and fig.find("figcaption"):
            label = f"{label} {fig.find('figcaption').get_text(' ', strip=True)}"
        if not label.strip() or _JUNK_IMG.search(label):
            continue
        try:
            if 0 < int(str(img.get("width") or "0").rstrip("px")) < 80:
                continue
        except ValueError:
            pass
        src = _best_src(img, base)
        if src and src not in seen:
            seen.add(src)
            out.append((label.strip()[:200], src))
    return out


def page_links(soup: BeautifulSoup, base: str) -> list[tuple[str, str]]:
    """(link text, address) for each outgoing link; the text includes the
    picture label inside it, so a card that is all link still matches."""
    out = []
    for a in soup.find_all("a", href=True):
        href = a["href"].strip()
        if href.startswith(("#", "tel:", "mailto:", "javascript:", "whatsapp:")):
            continue
        u = urllib.parse.urljoin(base, href).split("#")[0]
        if not u.startswith(("http://", "https://")) or u.rstrip("/") == base.rstrip("/"):
            continue
        text = a.get_text(" ", strip=True)
        img = a.find("img")
        if img is not None:
            text = f"{text} {img.get('alt') or ''}"
        if text.strip():
            out.append((text.strip()[:200], u))
    return out


def _best(title: str, pairs: list[tuple[str, str]], used: set[str]) -> str | None:
    best, best_s = None, 0.0
    for label, url in pairs:
        if url in used:
            continue
        s = score(title, label)
        if s > best_s:
            best, best_s = url, s
    return best if best_s >= MIN_SCORE else None


def attach(rows: list[dict], images: list[tuple[str, str]], links: list[tuple[str, str]],
           source_url: str, page_og: str | None) -> None:
    """Fill each row's own picture and own link from the page, in place."""
    used_imgs = {r["image_url"] for r in rows if r.get("image_url")}
    used_links: set[str] = set()
    for r in rows:
        title = r.get("title") or ""
        if not r.get("image_url"):
            u = _best(title, images, used_imgs)
            if u and u != page_og:
                r["image_url"] = u
                used_imgs.add(u)
        if not r.get("booking_url") or r["booking_url"] == source_url:
            u = _best(title, links, used_links)
            if u:
                r["booking_url"] = u[:1000]
                used_links.add(u)


async def own_page_images(client, rows: list[dict], source_url: str, page_og: str | None) -> int:
    """For rows still without a picture: the og:image of their own linked
    page (cached 30 days per address). Returns how many were found."""
    r_ = config.redis()
    found = fetched = 0
    for r in rows:
        if r.get("image_url"):
            continue
        u = r.get("booking_url")
        if not u or u == source_url:
            continue
        key = "nearbuzz:ogimg:" + hashlib.sha1(u.encode()).hexdigest()
        img = None
        try:
            hit = await r_.get(key)
        except Exception:
            hit = None
        if hit is not None:
            img = json.loads(hit)
        else:
            if fetched >= OWN_PAGE_FETCHES:
                continue
            fetched += 1
            status, html = await web.fetch(client, u)
            if status == "ok":
                img = web.og_image(BeautifulSoup(html, "html.parser"))
            try:
                await r_.set(key, json.dumps(img), ex=OG_TTL)
            except Exception:
                pass
        if img and img != page_og and not _JUNK_IMG.search(img):
            r["image_url"] = img[:1000]
            r["_own_page_img"] = True
            found += 1
    # The same picture on several items' own pages is the site's default
    # (its logo card), not theirs.
    counts: dict[str, int] = {}
    for r in rows:
        if r.get("_own_page_img"):
            counts[r["image_url"]] = counts.get(r["image_url"], 0) + 1
    for r in rows:
        if r.pop("_own_page_img", None) and counts.get(r["image_url"], 0) > 1:
            r["image_url"] = None
            found -= 1
    return found
