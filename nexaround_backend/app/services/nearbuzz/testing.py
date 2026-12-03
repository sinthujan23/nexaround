"""NearBuzz testers (Admin › NearBuzz › Testing).

A tester sees the test area's listings wherever they really are: the server
answers as if their phone were there, so the Home pop-up and the NearBuzz page
can be checked from a town with nothing on, without changing the app. Their
listings come with new ids on every fresh answer, so the app's "already shown"
memory doesn't stop the pop-up (its own 2-a-day limit still applies; logging
out clears it). Nothing is made up and normal explorers are untouched.
"""
import logging
import time
from datetime import datetime, timedelta, timezone

from sqlalchemy import text

from app.services.nearbuzz import areas, config, serve

logger = logging.getLogger(__name__)

_cache: tuple[float, list[dict]] | None = None
_CACHE_S = 600
_EXACT_MAX = 40          # areas counted exactly (serve.nearby), busiest first
ID_STEP = 10_000_000     # listing ids stay below this; the minute goes on top


async def _all_areas() -> list[dict]:
    # Every area ever looked at, not just the recently active ones: the
    # first test run's cities are only stored as area records.
    r = config.redis()
    try:
        prefix = "nearbuzz:area:"
        cells = sorted({k[len(prefix):] async for k in r.scan_iter(prefix + "*", count=500)})
        async with r.pipeline(transaction=False) as p:
            for c in cells:
                p.hgetall(f"nearbuzz:area:{c}")
            hashes = await p.execute()
    except Exception as e:
        logger.warning("nearbuzz: could not list areas: %s", e)
        return []
    out = []
    for cell, a in zip(cells, hashes):
        try:
            lat, lng = round(float(a["lat"]), 3), round(float(a["lng"]), 3)
        except (KeyError, TypeError, ValueError):
            continue
        out.append({"cell": cell, "lat": lat, "lng": lng,
                    "place": a.get("place"), "country": a.get("country")})
    return out


async def test_areas(db, force: bool = False) -> list[dict]:
    """Areas explorers have been in that have something on now, most first:
    {cell, place, country, lat, lng, events, offers}. The point is the first
    explorer's spot there, to about 100 m."""
    global _cache
    if not force and _cache and time.time() - _cache[0] < _CACHE_S:
        return _cache[1]
    spots = await _all_areas()
    if not spots:
        return []
    today = datetime.now(timezone.utc).date()
    last = today + timedelta(days=config.DAYS - 1)
    rough = {r.cell: r.n for r in (await db.execute(text(
        "SELECT v.cell, count(*) AS n "
        "FROM unnest(CAST(:cells AS text[]), CAST(:lats AS float8[]), CAST(:lngs AS float8[])) AS v(cell, lat, lng) "
        "JOIN nearbuzz_listings l ON ST_DWithin(l.location::geography, "
        "  ST_SetSRID(ST_MakePoint(v.lng, v.lat), 4326)::geography, :m) "
        "WHERE NOT l.hidden AND l.location IS NOT NULL "
        "AND ((coalesce(l.end_date, l.start_date) >= :today AND (l.start_date IS NULL OR l.start_date <= :last)) "
        "  OR (l.kind = 'offer' AND l.start_date IS NULL AND l.end_date IS NULL "
        "      AND l.checked_at > now() - interval '2 days')) "
        "GROUP BY v.cell"
    ), {
        "cells": [s["cell"] for s in spots], "lats": [s["lat"] for s in spots],
        "lngs": [s["lng"] for s in spots], "m": config.EVENT_RADIUS_KM * 1000, "today": today, "last": last,
    })).all()}
    picked = sorted((s for s in spots if rough.get(s["cell"])), key=lambda s: -rough[s["cell"]])[:_EXACT_MAX]
    out = []
    for s in picked:
        res = await serve.nearby(db, s["lat"], s["lng"], today, s.get("country"))
        if res["events"] or res["offers"]:
            out.append({**s, "events": len(res["events"]), "offers": len(res["offers"])})
    # Areas with both kinds first (so testers see events and offers), then
    # the most listings.
    out.sort(key=lambda a: (not (a["events"] and a["offers"]), -(a["events"] + a["offers"]), -a["offers"]))
    _cache = (time.time(), out)
    return out


async def spot(db, cfg: dict) -> dict | None:
    """Where testers are treated as standing: the chosen area, else the one
    with the most listings now."""
    lst = await test_areas(db)
    want = cfg.get("test_area") or ""
    if want:
        hit = next((a for a in lst if a["cell"] == want), None)
        if hit:
            return hit
        a = await areas.area(want)
        try:
            return {"cell": want, "lat": round(float(a["lat"]), 3), "lng": round(float(a["lng"]), 3),
                    "place": a.get("place"), "country": a.get("country"), "events": 0, "offers": 0}
        except (KeyError, TypeError, ValueError):
            pass
    return lst[0] if lst else None


def fresh_ids(res: dict, now: float | None = None) -> None:
    """New ids (same listings) on every fresh answer, so the app's Home card
    counts them as not shown yet."""
    stamp = int((now or time.time()) // 60) * ID_STEP
    for c in (res.get("events") or []) + (res.get("offers") or []):
        if isinstance(c.get("id"), int) and 0 <= c["id"] < ID_STEP:
            c["id"] += stamp


async def send_test_push(db) -> dict:
    """The morning push, now, to every tester, about the test area."""
    from app.services.nearbuzz import runner

    cfg = await config.load(force=True)
    ids = sorted(cfg.get("tester_ids") or set())
    if not ids:
        return {"sent": 0, "testers": 0, "message": "Add tester emails first."}
    s = await spot(db, cfg)
    if not s:
        return {"sent": 0, "testers": len(ids), "message": "No area has events or offers yet."}
    res = await serve.nearby(db, s["lat"], s["lng"], datetime.now(timezone.utc).date(), s.get("country"))
    cards = res["events"] + res["offers"]
    if not cards:
        return {"sent": 0, "testers": len(ids), "place": s.get("place"),
                "message": f"Nothing on in {s.get('place') or 'the test area'} right now."}
    sent = 0
    for uid in ids:
        if await runner._notify(uid, cards, s.get("place")):
            sent += 1
    return {"sent": sent, "testers": len(ids), "place": s.get("place")}
