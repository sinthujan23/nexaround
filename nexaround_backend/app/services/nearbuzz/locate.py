"""Town-first placing of an item.

Measured on 2026-12-01: Geoapify's free-text search is unreliable for venue
names ("Musaeus College Auditorium" came back in Kandy; an unknown venue fell
back to the searched city's centre and put Galle and Kandy events 1 km from
Trincomalee). Towns, though, it finds well. So:
  1. the item's town must be found in the area's country, else it is dropped;
  2. the venue is then pinned inside that town (our open_places table first,
     then Geoapify, only an amenity/building match within 15 km of the town);
  3. otherwise the town centre stands in, and the item says "in <town>".
Both lookups are cached, so a venue or town costs a credit once a month.
"""
import asyncio
import hashlib
import json
import logging
import math
import time

import httpx
from sqlalchemy import text

from app.services import telemetry
from app.services.nearbuzz import config

logger = logging.getLogger(__name__)

PHOTON = "https://photon.komoot.io/api/"
# OpenStreetMap kinds a venue can be (not roads, areas or towns).
_PHOTON_KINDS = {"amenity", "leisure", "tourism", "building", "shop", "historic", "club", "craft", "office", "sport"}
_photon_lock = asyncio.Lock()
_photon_last = 0.0

TOWN_TTL = 90 * 86400
VENUE_TTL = 30 * 86400
VENUE_WITHIN_M = 15000


def km(a, b, c, d) -> float:
    p1, p2 = math.radians(a), math.radians(c)
    h = (math.sin(math.radians(c - a) / 2) ** 2
         + math.cos(p1) * math.cos(p2) * math.sin(math.radians(d - b) / 2) ** 2)
    return 2 * 6371.0 * math.asin(math.sqrt(h))


async def _geo_budget_ok() -> bool:
    from app.services.open_data import geoapify_places
    if await config.used(config.geo_key()) >= config.GEO_DAILY:
        return False
    return await geoapify_places.credits_used_today() < geoapify_places.GEOAPIFY_DAILY_CAP


async def _geoapify(params: dict, api_key: str) -> dict | None:
    from app.services.open_data import geoapify_places
    if not api_key or not await _geo_budget_ok():
        return None
    try:
        async with telemetry.track("geoapify", "nearbuzz_geocode", sku="geoapify_geocode") as t:
            async with httpx.AsyncClient(timeout=20) as c:
                r = await c.get("https://api.geoapify.com/v1/geocode/search",
                                params={**params, "limit": 1, "apiKey": api_key})
            t.upstream(r)
        await config.count(config.geo_key())
        await geoapify_places._count(1)
        if r.status_code != 200:
            return None
        f = (r.json().get("features") or [None])[0]
        return f["properties"] if f else None
    except Exception as e:
        logger.warning("nearbuzz: geocode failed: %s", e)
        return None


def _same_country(props: dict, country: str) -> bool:
    got = (props.get("country") or "").strip().lower()
    want = (country or "").strip().lower()
    return not want or not got or got == want or want in got or got in want


async def town_point(town: str, country: str, near: tuple[float, float], api_key: str):
    """(lat, lng) of the town, or None. Cached, including "not found"."""
    town = (town or "").strip()
    if not town or town.lower() in ("unknown", "n/a", "none", "online"):
        return None
    key = f"nearbuzz:town:{(country or '').lower()}:{town.lower()}"[:200]
    r = config.redis()
    try:
        hit = await r.get(key)
        if hit is not None:
            return tuple(json.loads(hit)) if hit != "none" else None
    except Exception:
        pass
    lat, lng = near
    p = await _geoapify({"text": f"{town}, {country}", "type": "city", "bias": f"proximity:{lng},{lat}"}, api_key)
    if not p or not _same_country(p, country):
        p = await _geoapify({"text": f"{town}, {country}", "bias": f"proximity:{lng},{lat}"}, api_key)
    point = (p["lat"], p["lon"]) if p and _same_country(p, country) and p.get("result_type") not in ("country",) else None
    if p is None and not await _geo_budget_ok():
        return None  # out of credits today: don't cache a false "none"
    try:
        await r.set(key, json.dumps(point) if point else "none", ex=TOWN_TTL)
    except Exception:
        pass
    return point


async def _photon(venue: str, town: str, town_pt: tuple[float, float]):
    """The venue on OpenStreetMap through Photon (free, no key; one request a
    second). Taken only when it is a real place (not a road or a town),
    within 15 km of the town, and its name carries the venue's words —
    Photon alone found "Waters Edge" in Louisiana for one in Colombo."""
    global _photon_last
    from app.services.nearbuzz.media import score
    tlat, tlng = town_pt
    try:
        async with _photon_lock:
            wait = 1.0 - (time.time() - _photon_last)
            if wait > 0:
                await asyncio.sleep(wait)
            _photon_last = time.time()
            async with telemetry.track("photon", "nearbuzz_venue") as t:
                async with httpx.AsyncClient(timeout=15, headers={"User-Agent": "NexAroundBot/1.0 (+https://nexaround.com)"}) as c:
                    r = await c.get(PHOTON, params={
                        "q": f"{venue}, {town}", "lat": tlat, "lon": tlng, "limit": 5,
                        "bbox": f"{tlng - 0.2},{tlat - 0.2},{tlng + 0.2},{tlat + 0.2}",
                    })
                t.upstream(r)
        if r.status_code != 200:
            return None
        for f in r.json().get("features") or []:
            p = f.get("properties") or {}
            lng, lat = (f.get("geometry") or {}).get("coordinates") or (None, None)
            if lat is None or p.get("osm_key") not in _PHOTON_KINDS:
                continue
            if km(tlat, tlng, lat, lng) > VENUE_WITHIN_M / 1000:
                continue
            name = p.get("name") or ""
            if max(score(venue, name), score(name, venue)) >= 0.6:
                return (lat, lng)
    except Exception as e:
        logger.debug("nearbuzz: photon failed for %s: %s", venue, e)
    return None


async def venue_point(db, venue: str, town: str, country: str, town_pt: tuple[float, float], api_key: str):
    """(lat, lng) of the venue inside its town, or None."""
    venue = (venue or "").strip()
    if len(venue) < 3:
        return None
    tlat, tlng = town_pt
    key = "nearbuzz:venue:v2:" + hashlib.sha1(f"{venue}|{town}|{country}".lower().encode()).hexdigest()
    r = config.redis()
    try:
        hit = await r.get(key)
        if hit is not None:
            return tuple(json.loads(hit)) if hit != "none" else None
    except Exception:
        pass
    point = None
    try:
        row = (await db.execute(text(
            "SELECT latitude, longitude FROM open_places "
            "WHERE lower(name) = lower(:v) AND ST_DWithin(location::geography, "
            "ST_SetSRID(ST_MakePoint(:lng, :lat), 4326)::geography, :m) LIMIT 1"
        ), {"v": venue[:255], "lat": tlat, "lng": tlng, "m": VENUE_WITHIN_M})).first()
        if row:
            point = (row[0], row[1])
    except Exception as e:
        logger.debug("nearbuzz: open_places venue lookup failed: %s", e)
    if point is None:
        point = await _photon(venue, town, town_pt)
    if point is None:
        p = await _geoapify({"text": f"{venue}, {town}, {country}",
                             "filter": f"circle:{tlng},{tlat},{VENUE_WITHIN_M}",
                             "bias": f"proximity:{tlng},{tlat}"}, api_key)
        rank = (p or {}).get("rank") or {}
        if p and p.get("result_type") in ("amenity", "building") and rank.get("confidence", 0) >= 0.7:
            point = (p["lat"], p["lon"])
        elif p is None and not await _geo_budget_ok():
            return None
    try:
        await r.set(key, json.dumps(point) if point else "none", ex=VENUE_TTL)
    except Exception:
        pass
    return point


ADDRESS_WITHIN_M = 60000
_ADDRESS_TYPES = {"amenity": "venue", "building": "venue", "street": "venue",
                  "suburb": "town", "district": "town", "postcode": "town"}


async def address_point(address: str, town: str, country: str, town_pt: tuple[float, float], api_key: str):
    """(lat, lng, precision) of a street address near its town, or None.

    For big cities a listing's "town" is the whole metro ("Sydney"), so its
    centre can be 30 km off; the street address is the better guess
    ("749 Elizabeth Drive, Abbotsbury" is in Western Sydney)."""
    address = (address or "").strip()
    if len(address) < 8 or address.lower() == (town or "").lower():
        return None
    tlat, tlng = town_pt
    key = "nearbuzz:addr:" + hashlib.sha1(f"{address}|{country}".lower().encode()).hexdigest()
    r = config.redis()
    try:
        hit = await r.get(key)
        if hit is not None:
            return tuple(json.loads(hit)) if hit != "none" else None
    except Exception:
        pass
    text_q = address if country.lower() in address.lower() else f"{address}, {country}"
    p = await _geoapify({"text": text_q, "filter": f"circle:{tlng},{tlat},{ADDRESS_WITHIN_M}",
                         "bias": f"proximity:{tlng},{tlat}"}, api_key)
    rank = (p or {}).get("rank") or {}
    out = None
    if p and p.get("result_type") in _ADDRESS_TYPES and rank.get("confidence", 0) >= 0.6:
        out = (p["lat"], p["lon"], _ADDRESS_TYPES[p["result_type"]])
    elif p is None and not await _geo_budget_ok():
        return None
    try:
        await r.set(key, json.dumps(out) if out else "none", ex=VENUE_TTL)
    except Exception:
        pass
    return out


async def place(db, item: dict, country: str, near: tuple[float, float], api_key: str):
    """Fill latitude/longitude/town/place_precision on the item.
    Returns None when it is placed, or why it was dropped."""
    town = (item.get("town") or "").strip()
    tp = await town_point(town, country, near, api_key)
    if not tp:
        return "town_not_found"
    point, precision = None, "town"
    try:
        lat, lng = float(item.get("lat")), float(item.get("lng"))
        if km(tp[0], tp[1], lat, lng) <= VENUE_WITHIN_M / 1000:
            point, precision = (lat, lng), "venue"
    except (TypeError, ValueError):
        pass
    if point is None and item.get("venue"):
        vp = await venue_point(db, item["venue"], town, country, tp, api_key)
        if vp:
            point, precision = vp, "venue"
    if point is None and item.get("address"):
        ap = await address_point(item["address"], town, country, tp, api_key)
        if ap:
            point, precision = (ap[0], ap[1]), ap[2]
    point = point or tp
    item["latitude"], item["longitude"] = point
    item["town"], item["country"], item["place_precision"] = town[:120], (country or "")[:80], precision
    return None
