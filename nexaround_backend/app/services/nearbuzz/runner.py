"""The NearBuzz worker loop (leader only, in app/worker.py).

Every minute:
  1. a new area (or one not searched for 2 days) gets its Tavily page search,
     and its pages are read straight away, so the explorer who asked sees
     results within a few minutes;
  2. pages of active areas not read for ~20 h are read again (only changed
     pages cost a Gemini call, and at most `nearbuzz_daily_pages` a day);
  3. every 30 minutes, explorers whose local time is 09:00–10:59 get at most
     one push a day when something new is on near their last known place.
It runs apart from the Odyssey job slots, so it never delays a trip plan.
"""
import asyncio
import hashlib
import logging
import time
import urllib.parse
from datetime import datetime, timedelta, timezone

from bs4 import BeautifulSoup
from sqlalchemy import or_, select

from app.core.database import async_session
from app.models.nearbuzz import NearbuzzSource
from app.services.nearbuzz import areas, config, extract, locate, media, store, web

logger = logging.getLogger(__name__)

TICK_S = 60
CRAWL_BATCH = 12
PUSH_EVERY_S = 30 * 60
PUSH_TYPE = "nearbuzz"
_last_push = 0.0


async def run_loop() -> None:
    while True:
        try:
            await tick()
        except asyncio.CancelledError:
            raise
        except Exception:
            logger.exception("nearbuzz: tick failed")
        await asyncio.sleep(TICK_S)


async def tick() -> None:
    global _last_push
    cfg = await config.load()
    if cfg["mode"] == "off":
        return
    await _discover_next(cfg)
    await _crawl_due(cfg)
    await _queue_rediscovery()
    if time.time() - _last_push >= PUSH_EVERY_S:
        _last_push = time.time()
        await push_tick(cfg)


# ── 1. Finding pages ───────────────────────────────────────────────────────

async def _discover_next(cfg: dict) -> None:
    r = config.redis()
    popped = await r.zpopmin("nearbuzz:pending", 1)
    if not popped:
        return
    cell, when = popped[0]
    if float(when) > time.time():
        # Asked to wait (no area name yet): put it back for later.
        await r.zadd("nearbuzz:pending", {cell: when})
        return
    await discover(cell, cfg)


async def discover(cell: str, cfg: dict) -> int:
    """Tavily search for one area, save the pages, read them now."""
    a = await areas.area(cell)
    first = not a.get("discovered_at")
    a = await areas.name_area(cell, a, cfg["geoapify_key"])
    place, country = a.get("place"), a.get("country")
    if not place or not country:
        logger.info("nearbuzz: area %s has no name yet; retry later", cell)
        await config.redis().zadd("nearbuzz:pending", {cell: time.time() + 3600})
        return 0
    a = await areas.nearby_names(cell, a, cfg["geoapify_key"])
    towns = [t for t in (a.get("towns") or "").split("|") if t]
    today = web.local_today(int(a.get("tz") or 0))
    new_ids = []
    async with async_session() as db:
        skip = cfg["blocked"] | await _shut_sites(db)
        for kind, q in web.queries_for(place, country, today, towns, a.get("city") or None):
            if not await _first_ask(q):
                continue  # a nearby area asked the same lately; its pages serve everyone
            results = await web.tavily_search(q, cfg["tavily_key"], cfg["tavily_monthly"])
            for url in web.pick_urls(results, skip):
                sid = await _add_source(db, url, kind, cell, country, "tavily")
                if sid:
                    new_ids.append(sid)
        await db.commit()
    key = f"nearbuzz:area:{cell}"
    # A brand-new area stays "preparing" until its first pages are read, or
    # the app would keep the empty answer for hours (2026-12-03).
    reading = first and bool(new_ids)
    if reading:
        await config.redis().hset(key, "first_read_at", str(int(time.time())))
    await config.redis().hset(key, "discovered_at", str(int(time.time())))
    logger.info("nearbuzz: area %s (%s, %s): %d new pages", cell, place, country, len(new_ids))
    if new_ids:
        try:
            await crawl_ids(new_ids, cfg)
        finally:
            if reading:
                await config.redis().hdel(key, "first_read_at")
    return len(new_ids)


async def _shut_sites(db) -> set[str]:
    """Sites that turn our reader away (403 / robots.txt) on every page we
    tried, at least twice, and never gave a listing: picking them wastes a
    search slot (EazyDiner, Swiggy and Zomato for Kochi's food offers,
    2026-12-03)."""
    from sqlalchemy import text as sql
    rows = (await db.execute(sql(
        "SELECT domain FROM nearbuzz_sources GROUP BY domain "
        "HAVING count(*) FILTER (WHERE last_error IN ('http_403', 'http_401', 'robots')) >= 2 "
        "AND max(listings_count) = 0 "
        "AND count(*) FILTER (WHERE last_error IS NULL OR last_error NOT IN ('http_403', 'http_401', 'robots')) = 0"
    ))).all()
    return {r[0].removeprefix("www.") for r in rows}


async def _first_ask(query: str) -> bool:
    """True unless this exact search ran in the last REDISCOVER_DAYS (areas
    next to each other share their city's searches)."""
    key = "nearbuzz:asked:" + hashlib.sha1(query.lower().encode()).hexdigest()[:20]
    try:
        return bool(await config.redis().set(key, "1", nx=True, ex=config.REDISCOVER_DAYS * 86400 - 3600))
    except Exception:
        return True


async def _add_source(db, url: str, kind: str, cell: str, country: str | None, found_by: str) -> int | None:
    url = url[:1000]
    if (await db.execute(select(NearbuzzSource.id).where(NearbuzzSource.url == url))).first():
        return None
    s = NearbuzzSource(url=url, domain=urllib.parse.urlsplit(url).netloc.lower()[:255], kind=kind,
                       cell=cell, country=country, found_by=found_by)
    db.add(s)
    await db.flush()
    return s.id


async def _queue_rediscovery() -> None:
    r = config.redis()
    now = time.time()
    for cell in await areas.active_cells():
        try:
            found = float(await r.hget(f"nearbuzz:area:{cell}", "discovered_at") or 0)
        except Exception:
            continue
        if now - found > config.REDISCOVER_DAYS * 86400:
            await r.zadd("nearbuzz:pending", {cell: now}, nx=True)


# ── 2. Reading pages ───────────────────────────────────────────────────────

async def _crawl_due(cfg: dict) -> None:
    cells = await areas.active_cells()
    due = datetime.now(timezone.utc) - timedelta(hours=config.REREAD_HOURS)
    async with async_session() as db:
        ids = [r[0] for r in (await db.execute(
            select(NearbuzzSource.id).where(
                NearbuzzSource.status == "active",
                or_(NearbuzzSource.cell.in_(cells or ["-"]), NearbuzzSource.cell == "admin"),
                or_(NearbuzzSource.last_fetched_at.is_(None), NearbuzzSource.last_fetched_at < due),
            ).order_by(NearbuzzSource.last_fetched_at.asc().nullsfirst()).limit(CRAWL_BATCH)
        )).all()]
    if ids:
        await crawl_ids(ids, cfg)


async def crawl_ids(ids: list[int], cfg: dict) -> None:
    sem = asyncio.Semaphore(3)
    async with web.client() as c:
        async def one(sid):
            async with sem:
                try:
                    await crawl_one(c, sid, cfg)
                except Exception:
                    logger.exception("nearbuzz: page %s failed", sid)
        await asyncio.gather(*(one(i) for i in ids))


async def crawl_one(c, source_id: int, cfg: dict) -> str:
    """Read one page; returns what happened (for logs and the admin page)."""
    async with async_session() as db:
        src = await db.get(NearbuzzSource, source_id)
        if not src or src.status != "active":
            return "skipped"
        if config.skipped_domain(src.domain, cfg["blocked"]):
            src.status, src.last_error = "blocked", "blocked domain"
            await db.commit()
            return "blocked"
        status, html = await web.fetch(c, src.url)
        src.last_fetched_at = datetime.now(timezone.utc)
        if status != "ok":
            src.fail_count += 1
            src.last_error = status[:80]
            if status == "robots":
                src.status = "blocked"
            elif src.fail_count >= 3:
                src.status = "dead"
            await db.commit()
            return status
        src.fail_count, src.last_error = 0, None
        soup = BeautifulSoup(html, "html.parser")
        image = web.og_image(soup)
        events = extract.markup_events(soup, src.url)
        links = web.follow_links(soup, src.url, cfg["blocked"]) if src.found_by in ("tavily", "admin") else []
        # Before page_text, which strips parts of the page.
        pictures = media.page_images(soup, src.url)
        item_links = media.page_links(soup, src.url)
        text = web.page_text(soup)
        h = web.text_hash(text)
        if h == src.content_hash:
            await store.still_says(db, src)
            await db.commit()
            return "unchanged"

        a = await areas.area(src.cell) if src.cell != "admin" else {}
        place = a.get("place") or src.country or ""
        country = src.country or a.get("country") or ""
        today = web.local_today(int(a.get("tz") or 0))
        if not events:
            if len(text) < 200:
                src.content_hash, src.last_error = h, "too little text"
                await db.commit()
                return "empty"
            names = [n for n in (a.get("names") or "").split("|") if n]
            if names and src.found_by != "admin" and not web.mentions(text, names):
                # Not about this area (a 2022 US news story, a company list):
                # not worth a Gemini read. Read again only if the page changes.
                src.listings_count = await store.save(db, src, [])
                src.content_hash, src.last_error = h, "not about this area"
                await db.commit()
                return "elsewhere"
            if await config.used(config.pages_key()) >= cfg["daily_pages"]:
                # Leave the hash alone: the page is read tomorrow instead.
                src.last_error = "daily page cap"
                await db.commit()
                return "capped"
            await config.count(config.pages_key())
            try:
                items = await extract.read_page(text, place, country, today, cfg["gemini_key"])
            except Exception as e:
                src.last_error = f"gemini {type(e).__name__}"[:80]
                # Try again within the hour, not tomorrow: on 2026-12-03 a new
                # area's pages all failed during a Gemini billing block.
                src.last_fetched_at = (datetime.now(timezone.utc) - timedelta(hours=config.REREAD_HOURS)
                                       + timedelta(minutes=config.GEMINI_RETRY_MIN))
                await db.commit()
                return "gemini_failed"
        else:
            items = events
            await extract.fill_towns(items, country, cfg["gemini_key"])

        page_norm = extract.norm(text)
        near = (float(a["lat"]), float(a["lng"])) if a.get("lat") else (0.0, 0.0)
        keep, drops = [], {}
        for it in items:
            if it.get("verified_by") == "markup":
                it["kind"] = "event"
            why = extract.check(it, page_norm, today)
            if not why and it.get("kind") == "offer" and it.get("all_outlets") and it.get("brand"):
                row = extract.clean(it)
                row.update({"chain_brand": str(it["brand"])[:120], "country": country[:80],
                            "town": None, "latitude": None, "longitude": None, "place_precision": "venue"})
                row["image_url"] = row.get("image_url") or image
                keep.append(row)
                continue
            if not why:
                why = await locate.place(db, it, country, near, cfg["geoapify_key"])
            if why:
                drops[why] = drops.get(why, 0) + 1
                continue
            row = extract.clean(it)
            row.update({k: it.get(k) for k in ("latitude", "longitude", "town", "country", "place_precision")})
            row["image_url"] = row.get("image_url") or image
            keep.append(row)

        keep = page_image_only_if_alone(keep, image)
        media.attach(keep, pictures, item_links, src.url, image)
        await media.own_page_images(c, keep, src.url, image)
        src.listings_count = await store.save(db, src, keep)
        src.content_hash, src.last_changed_at = h, datetime.now(timezone.utc)
        for url in links:
            await _add_source(db, url, src.kind, src.cell, src.country, "follow")
        await db.commit()
        logger.info("nearbuzz: %s → %d kept, dropped %s, %d links", src.url[:90], len(keep), drops, len(links))
        return "read"


def page_image_only_if_alone(rows: list[dict], image: str | None) -> list[dict]:
    """The page's own picture (og:image) belongs to the page, not to each
    thing it lists: a "what's on in Sydney" page gave every event the same
    Christmas-tree photo (client screenshot, 2026-12-02). It is kept only
    when the page yielded one listing; others keep their own picture (from
    the page's event markup) or none, and the app shows its placeholder."""
    if image and len(rows) > 1:
        for r in rows:
            if r.get("image_url") == image:
                r["image_url"] = None
    return rows


# ── 3. The morning push ────────────────────────────────────────────────────

async def push_tick(cfg: dict) -> int:
    from app.services.nearbuzz import serve

    r = config.redis()
    now = time.time()
    try:
        uids = await r.zrangebyscore("nearbuzz:users", now - config.PUSH_USER_DAYS * 86400, "+inf")
    except Exception:
        return 0
    sent = 0
    for uid in uids:
        try:
            u = await r.hgetall(f"nearbuzz:user:{uid}")
            if not u or not await config.enabled_for(uid):
                continue
            tz = int(u.get("tz") or 0)
            local = datetime.now(timezone.utc) + timedelta(minutes=tz)
            if not 9 <= local.hour < 11:
                continue
            today = local.date()
            if not await r.set(f"nearbuzz:pushed:{uid}:{today.isoformat()}", "1", nx=True, ex=2 * 86400):
                continue
            a = await areas.area(u.get("cell") or "")
            async with async_session() as db:
                res = await serve.nearby(db, float(u["lat"]), float(u["lng"]), today, a.get("country"))
            cards = res["events"] + res["offers"]
            seen_key = f"nearbuzz:pushed_ids:{uid}"
            seen = set(await r.smembers(seen_key) or [])
            new = [c for c in cards if str(c["id"]) not in seen]
            if not new:
                continue
            await _notify(uid, new, a.get("place"))
            await r.sadd(seen_key, *[str(c["id"]) for c in cards])
            await r.expire(seen_key, 30 * 86400)
            sent += 1
        except Exception as e:
            logger.warning("nearbuzz: push for %s failed: %s", uid, e)
    if sent:
        logger.info("nearbuzz: %d morning pushes sent", sent)
    return sent


def push_text(new: list[dict], place: str | None) -> tuple[str, str]:
    top = new[0]
    where = f" near {place}" if place else " near you"
    more = len(new) - 1
    title = "NearBuzz: happening" + where
    body = top["title"]
    if top.get("discount_percent"):
        body = f"{top['discount_percent']}% off: {body}"
    if more:
        body += f" + {more} more this week"
    return title[:80], body[:180]


async def _notify(uid: str, new: list[dict], place: str | None) -> bool:
    """Bell line plus push. True when at least one phone took the push."""
    import uuid as _uuid

    from app.models.notification import Notification
    from app.services.enquiry_notifications import _push_data

    title, body = push_text(new, place)
    user_id = _uuid.UUID(uid)
    async with async_session() as db:
        db.add(Notification(user_id=user_id, title=title, body=body, type=PUSH_TYPE))
        await db.commit()
        try:
            return await _push_data(db, user_id, title, body, {"type": PUSH_TYPE})
        except Exception as e:
            logger.warning("nearbuzz: push to %s failed: %s", uid, e)
            return False
