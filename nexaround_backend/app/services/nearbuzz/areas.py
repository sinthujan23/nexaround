"""Which areas and explorers NearBuzz is working for (all in Redis).

An area is a 0.25° cell (about 28 km). Measured on 2026-12-01, explorers are so
spread out that nearly every one is in their own cell, so cells are only the
unit for finding pages, never for caching answers: every explorer gets their
own circle (events 30 km, offers 20 km) from the shared listings table.

Keys
  nearbuzz:area:<cell>      hash  lat, lng (first explorer seen), tz (minutes),
                                  place, country, discovered_at,
                                  first_read_at (set while its first pages are
                                  being read; gone when done),
                                  towns, city, names, names_v (see nearby_names)
  nearbuzz:areas            zset  cell -> last time an explorer was there
  nearbuzz:pending          zset  cell -> when it asked for a page search
  nearbuzz:user:<uid>       hash  lat, lng, tz, cell, seen
  nearbuzz:users            zset  uid -> last seen
"""
import logging
import math
import re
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


async def touch(user_id, lat: float, lng: float, tz_offset: int, picked: bool = False) -> dict:
    """Remember where this explorer is and make sure their area has pages.
    [picked]: a place chosen in the app's EXPLORING badge, not where the
    explorer is; its area gets pages, but the morning push keeps using
    their own spot. Returns the area hash (may be empty for a brand-new area)."""
    r = config.redis()
    now = time.time()
    cell = cell_of(lat, lng)
    try:
        if not picked:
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


# ── The towns and city around an area ──────────────────────────────────────

NAMES_V = "2"         # 2: measured from the area's middle, not its first explorer
TOWN_KM = 15          # towns named in the search, nearest first
NAMES_KM = 20         # towns a page may name to count as "about this area"
TOWNS_MAX = 3
CITY_KM = 40          # the biggest city this close is "the city" of the area
CITY_FALLBACK_KM = 60  # else the nearest one this close


async def nearby_names(cell: str, a: dict, geo_key: str) -> dict:
    """The nearest towns and the nearest big city around the area, for the
    page search and for telling whether a page is about this area at all.

    Why (2026-12-03): an area was named after the village where its first
    explorer stood (Puthiyedam), so the search found only "festivals in
    India" blogs and foreign news. The client asked ChatGPT about "Aluva,
    Kochi" and got Kochi's festival and Aluva's restaurant offers. Two
    Geoapify Places requests, once per area.
    """
    if a.get("names_v") == NAMES_V or not geo_key:
        return a
    # The middle of the area, so its towns suit everyone in it: measured
    # from the first explorer (the village Puthiyedam, at the area's edge)
    # they left out Aluva, where the client was (2026-12-03).
    try:
        south, west = (float(x) for x in cell.split("_"))
        lat, lng = south + CELL_DEG / 2, west + CELL_DEG / 2
    except ValueError:
        return a
    try:
        towns = await _places(lat, lng, "populated_place.town,populated_place.city", NAMES_KM, geo_key)
        cities = await _places(lat, lng, "populated_place.city", CITY_FALLBACK_KM, geo_key)
    except Exception as e:
        logger.warning("nearbuzz: town lookup for %s failed: %s", cell, e)
        return a
    near_towns = [t for t in towns if t["km"] <= TOWN_KM][:TOWNS_MAX]
    big = [c for c in cities if c["km"] <= CITY_KM]
    city = (max(big, key=lambda c: (c["pop"], -c["km"])) if big else (cities[0] if cities else None))
    names: list[str] = []
    for n in [a.get("place")] + [x for t in towns + ([city] if city else []) for x in t["names"]]:
        if n and n not in names:
            names.append(n)
    fields = {
        "towns": "|".join(t["name"] for t in near_towns),
        "city": city["name"] if city else "",
        "names": "|".join(names),
        "names_v": NAMES_V,
    }
    try:
        await config.redis().hset(f"nearbuzz:area:{cell}", mapping=fields)
    except Exception:
        pass
    a.update(fields)
    logger.info("nearbuzz: area %s near towns %s, city %s", cell, fields["towns"] or "-", fields["city"] or "-")
    return a


async def _places(lat: float, lng: float, categories: str, within_km: float, geo_key: str) -> list[dict]:
    """Towns or cities within `within_km`, nearest first:
    {name, names (all it is called), km, pop}."""
    from app.services.open_data import geoapify_places

    async with telemetry.track("geoapify", "nearbuzz_towns", sku="geoapify_places") as t:
        async with httpx.AsyncClient(timeout=15) as c:
            resp = await c.get("https://api.geoapify.com/v2/places", params={
                "categories": categories, "filter": f"circle:{lng},{lat},{int(within_km * 1000)}",
                "bias": f"proximity:{lng},{lat}", "limit": 12, "apiKey": geo_key,
            })
        t.upstream(resp)
    await geoapify_places._count(1)
    if resp.status_code != 200:
        return []
    out = []
    for f in resp.json().get("features") or []:
        p = f.get("properties") or {}
        raw = (p.get("datasource") or {}).get("raw") or {}
        intl = p.get("name_international") or {}
        en = raw.get("name:en") or intl.get("en")
        name = en or p.get("name")
        if not name:
            continue
        names = [name]
        for n in [p.get("name"), raw.get("alt_name"), raw.get("old_name")]:
            for part in (n or "").split(";"):
                part = part.strip()
                if part and part not in names:
                    names.append(part)
        try:
            pop = int(re.sub(r"[^0-9]", "", str(raw.get("population") or "")) or 0)
        except ValueError:
            pop = 0
        out.append({"name": name, "names": names, "pop": pop,
                    "km": _km(lat, lng, float(p["lat"]), float(p["lon"]))})
    out.sort(key=lambda x: x["km"])
    return out


def _km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    h = math.sin((p2 - p1) / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(math.radians(lng2 - lng1) / 2) ** 2
    return 6371 * 2 * math.asin(math.sqrt(h))
