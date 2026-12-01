"""Which areas and explorers NearBuzz is working for (all in Redis).

An area is a 0.25° cell (about 28 km). Measured on 2026-12-01, explorers are so
spread out that nearly every one is in their own cell, so cells are only the
unit for finding pages, never for caching answers: every explorer gets their
own 20 km circle from the shared listings table.

Keys
  nearbuzz:area:<cell>      hash  lat, lng (first explorer seen), tz (minutes),
                                  place, country, discovered_at
  nearbuzz:areas            zset  cell -> last time an explorer was there
  nearbuzz:pending          zset  cell -> when it asked for a page search
  nearbuzz:user:<uid>       hash  lat, lng, tz, cell, seen
  nearbuzz:users            zset  uid -> last seen
"""
import logging
import math
import time

import httpx

from app.services import telemetry
from app.services.nearbuzz import config

logger = logging.getLogger(__name__)

CELL_DEG = 0.25


def cell_of(lat: float, lng: float) -> str:
    a = math.floor(lat / CELL_DEG) * CELL_DEG
    b = math.floor(lng / CELL_DEG) * CELL_DEG
    return f"{a:.2f}_{b:.2f}"


async def touch(user_id, lat: float, lng: float, tz_offset: int) -> dict:
    """Remember where this explorer is and make sure their area has pages.
    Returns the area hash (may be empty for a brand-new area)."""
    r = config.redis()
    now = time.time()
    cell = cell_of(lat, lng)
    try:
        await r.hset(f"nearbuzz:user:{user_id}", mapping={
            "lat": f"{lat:.5f}", "lng": f"{lng:.5f}", "tz": str(tz_offset), "cell": cell, "seen": str(int(now)),
        })
        await r.expire(f"nearbuzz:user:{user_id}", 30 * 86400)
        await r.zadd("nearbuzz:users", {str(user_id): now})
        await r.zadd("nearbuzz:areas", {cell: now})
        key = f"nearbuzz:area:{cell}"
        area = await r.hgetall(key) or {}
        if not area.get("lat"):
            await r.hset(key, mapping={"lat": f"{lat:.5f}", "lng": f"{lng:.5f}", "tz": str(tz_offset)})
            area = await r.hgetall(key) or {}
        found = float(area.get("discovered_at") or 0)
        if now - found > config.REDISCOVER_DAYS * 86400:
            await r.zadd("nearbuzz:pending", {cell: now}, nx=True)
        area["cell"] = cell
        return area
    except Exception as e:
        logger.warning("nearbuzz: could not record area: %s", e)
        return {"cell": cell}


async def area(cell: str) -> dict:
    try:
        a = await config.redis().hgetall(f"nearbuzz:area:{cell}") or {}
    except Exception:
        a = {}
    a["cell"] = cell
    return a


async def active_cells(days: int = config.ACTIVE_AREA_DAYS) -> list[str]:
    try:
        return list(await config.redis().zrangebyscore("nearbuzz:areas", time.time() - days * 86400, "+inf"))
    except Exception:
        return []


async def name_area(cell: str, a: dict, geo_key: str) -> dict:
    """Town and country for the page search, from the first explorer's spot
    (Geoapify reverse geocode, one credit, once per area)."""
    if a.get("place") and a.get("country"):
        return a
    try:
        lat, lng = float(a["lat"]), float(a["lng"])
    except (KeyError, ValueError):
        return a
    try:
        async with telemetry.track("geoapify", "nearbuzz_reverse", sku="geoapify_reverse") as t:
            async with httpx.AsyncClient(timeout=15) as c:
                resp = await c.get("https://api.geoapify.com/v1/geocode/reverse", params={
                    "lat": lat, "lon": lng, "format": "json", "apiKey": geo_key,
                })
            t.upstream(resp)
        res = (resp.json().get("results") or [{}])[0] if resp.status_code == 200 else {}
        from app.services.open_data import geoapify_places
        await geoapify_places._count(1)
        place = res.get("city") or res.get("town") or res.get("village") or res.get("county") or res.get("state")
        if place and res.get("country"):
            await config.redis().hset(f"nearbuzz:area:{cell}", mapping={
                "place": place, "country": res["country"],
                "country_code": (res.get("country_code") or "").upper(),
            })
            a.update({"place": place, "country": res["country"]})
    except Exception as e:
        logger.warning("nearbuzz: reverse geocode for %s failed: %s", cell, e)
    return a
