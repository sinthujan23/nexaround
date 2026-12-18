"""Top-level Places service: cache-first, Google as fallback."""
import asyncio
import json
import math
import re
from datetime import datetime, timezone
from typing import Optional
from app.services import (
    google_places_client,
    photo_cache_service,
    place_cache_service,
    place_visibility,
    spend_guard,
    telemetry,
)
from app.schemas.place import PlaceResponse, PlacesNearbyResponse
from app.core.database import async_session
from app.repositories.attraction_repository import AttractionRepository
from app.models.category import Category
from app.models.attraction import Attraction, AttractionAlias
from app.utils.geo_utils import create_point, get_lat_lng
from app.utils.place_match import SAME_PLACE_M, is_same_place
from sqlalchemy import select, update


def _photo_url(photo_reference: str, index: int = 0) -> str:
    """Public URL the mobile app should hit to retrieve a photo.

    Routes through our backend so the Google API key never leaves the server.

    `index` carries the photo's position so the disk cache can key on place +
    position: the reference itself is reissued under a new token on every
    Google response and is therefore useless as a cache identity.
    """
    return f"/api/v1/places/photo?ref={photo_reference}&i={index}"


def _google_id_of(place: dict) -> Optional[str]:
    """The upstream Place ID in a seeded place dict, if it really is one.

    Dicts on the seeding path come from `to_place_dict*`, whose `id` is a Google
    Place ID — but the same shape is also produced by `attraction_to_place_dict`,
    whose `id` is a local UUID. Storing one of those would create a mapping that
    resolves to nothing at Google, so anything UUID-shaped is rejected here.
    """
    pid = (place.get("id") or "").strip()
    if not pid or _UUID_RE.match(pid):
        return None
    return pid


def _haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    R = 6371000.0
    dlat = math.radians(lat2 - lat1)
    dlng = math.radians(lng2 - lng1)
    a = (math.sin(dlat / 2) ** 2
         + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2))
         * math.sin(dlng / 2) ** 2)
    return 2 * R * math.asin(math.sqrt(a))


def offset_lat_lng(lat: float, lng: float, bearing_deg: float, distance_m: float) -> tuple[float, float]:
    earth_r = 6371000.0
    ang_dist = distance_m / earth_r
    brng = math.radians(bearing_deg)
    lat1 = math.radians(lat)
    lng1 = math.radians(lng)
    
    lat2 = math.asin(
        math.sin(lat1) * math.cos(ang_dist) +
        math.cos(lat1) * math.sin(ang_dist) * math.cos(brng)
    )
    lng2 = lng1 + math.atan2(
        math.sin(brng) * math.sin(ang_dist) * math.cos(lat1),
        math.cos(ang_dist) - math.sin(lat1) * math.sin(lat2)
    )
    
    return math.degrees(lat2), ((math.degrees(lng2) + 540.0) % 360.0) - 180.0


def get_min_radius(radius: int) -> int:
    return 0


def _enforce_distance_distribution(places: list[dict], radius_m: int, category: Optional[str] = None) -> list[dict]:
    """Filter and select a balanced distribution of nearby places across Near, Mid, and Far zones
    to ensure the client receives variety instead of only the closest clusters.
    """
    # Sort places by rating (descending) and distance (ascending) to get high quality ones
    places.sort(key=lambda p: (-(p.get("rating") or 4.0), p.get("distance_m", 0)))
    
    t1 = radius_m * 0.1
    t2 = radius_m * 0.4
    
    near_list = []
    mid_list = []
    far_list = []
    
    for p in places:
        dist = p.get("distance_m", 0)
        if dist < t1:
            near_list.append(p)
        elif dist < t2:
            mid_list.append(p)
        else:
            far_list.append(p)
            
    # Target counts out of 100 total
    near_target = 40
    mid_target = 30
    far_target = 30
    
    near_taken = min(len(near_list), near_target)
    mid_taken = min(len(mid_list), mid_target)
    far_taken = min(len(far_list), far_target)
    
    remaining = 100 - (near_taken + mid_taken + far_taken)
    
    if remaining > 0:
        extra_near = min(len(near_list) - near_taken, remaining)
        near_taken += extra_near
        remaining -= extra_near
        
    if remaining > 0:
        extra_mid = min(len(mid_list) - mid_taken, remaining)
        mid_taken += extra_mid
        remaining -= extra_mid
        
    if remaining > 0:
        extra_far = min(len(far_list) - far_taken, remaining)
        far_taken += extra_far
        remaining -= extra_far
        
    selected = near_list[:near_taken] + mid_list[:mid_taken] + far_list[:far_taken]
    
    if category == "Shopping":
        # Prioritize malls, then sort by distance
        def sort_key(p):
            tags = p.get("tags", []) or []
            is_mall = "shopping_mall" in tags
            return (0 if is_mall else 1, p.get("distance_m", 0))
        selected.sort(key=sort_key)
    elif category == "Attractions":
        # Prioritize beaches, parks, museums, and historical landmarks, then sort by distance
        def sort_key(p):
            tags = set(p.get("tags") or [])
            is_priority = bool(tags & {"beach", "park", "museum", "national_park", "historical_landmark", "tourist_attraction"})
            return (0 if is_priority else 1, p.get("distance_m", 0))
        selected.sort(key=sort_key)
    else:
        selected.sort(key=lambda p: p.get("distance_m", 0))
        
    return selected


async def _query_nearby_three_zones(
    repo: AttractionRepository,
    latitude: float,
    longitude: float,
    radius: int,
    category_id: Optional[int],
    visible_only: bool = True
) -> list:
    """Helper to query nearby places from PostgreSQL in three distinct zones."""
    t1 = radius * 0.1
    t2 = radius * 0.4
    
    # Zone 1 (Near): 0 to t1, limit 50
    near_db = await repo.get_nearby(
        latitude=latitude,
        longitude=longitude,
        radius_m=float(t1),
        category_id=category_id,
        limit=50,
        visible_only=visible_only
    )
    
    # Zone 2 (Mid): t1 to t2, limit 40
    mid_db = await repo.get_nearby(
        latitude=latitude,
        longitude=longitude,
        radius_m=float(t2),
        category_id=category_id,
        limit=40,
        visible_only=visible_only,
        min_radius_m=float(t1)
    )
    
    # Zone 3 (Far): t2 to radius, limit 40
    far_db = await repo.get_nearby(
        latitude=latitude,
        longitude=longitude,
        radius_m=float(radius),
        category_id=category_id,
        limit=40,
        visible_only=visible_only,
        min_radius_m=float(t2)
    )
    
    return near_db + mid_db + far_db


_active_seed_tasks: set[str] = set()

# Strong references to running background tasks. asyncio keeps only a *weak*
# reference, so a bare create_task can be garbage-collected mid-flight. Every
# background task here either spends money on Google or writes to the database,
# so silently losing one is worse than holding the reference.
_background_tasks: set = set()

# How many background tasks may touch the database at once, and how many may be
# waiting to.
#
# These tasks were previously spawned without any limit. Every /places/nearby
# and /nearby/banded call fires off seeding and band-fill work, each of which
# opens its own session and holds that connection through a long serial upsert
# loop — so a burst of ordinary browsing put more of them in flight than the
# pool has connections. 497 requests in one 15-minute window died on
# "QueuePool limit of size 20 overflow 30 reached" after waiting the full 30s
# timeout, and those were the foreground requests a user was staring at: the
# background work starved the very screens it exists to speed up.
#
# Four is deliberately well under pool_size so foreground requests always find
# a connection. The queue cap matters as much as the concurrency cap: without
# it a burst just moves from "all running" to "all pending", and tasks would
# still be seeding a tile long after the user left it.
_BACKGROUND_CONCURRENCY = 4
_BACKGROUND_QUEUE_MAX = 64

_background_semaphore: Optional[asyncio.Semaphore] = None
_background_dropped = 0


def _semaphore() -> asyncio.Semaphore:
    """The concurrency gate, created lazily.

    Built on first use rather than at import: a Semaphore binds to the running
    loop, and this module is imported before uvicorn starts one.
    """
    global _background_semaphore
    if _background_semaphore is None:
        _background_semaphore = asyncio.Semaphore(_BACKGROUND_CONCURRENCY)
    return _background_semaphore


async def _run_background(coro) -> None:
    async with _semaphore():
        await coro


def spawn_background(coro) -> None:
    """Run a coroutine detached from the request, without losing it to the GC.

    Shed rather than queued without bound when the backlog is already deep.
    Everything spawned here is opportunistic — seeding a tile, warming a hero
    photo — so dropping one costs freshness on a later visit and nothing else,
    which is a far better trade than letting the backlog outlive its usefulness
    or crowd out the request path.
    """
    global _background_dropped
    if len(_background_tasks) >= _BACKGROUND_QUEUE_MAX:
        _background_dropped += 1
        # Closed explicitly: an un-awaited coroutine otherwise warns at GC time.
        coro.close()
        if _background_dropped % 50 == 1:
            print(
                f"background task backlog full ({_BACKGROUND_QUEUE_MAX}), "
                f"dropped {_background_dropped} so far"
            )
        return
    task = asyncio.create_task(_run_background(coro))
    _background_tasks.add(task)
    task.add_done_callback(_background_tasks.discard)


def background_stats() -> dict:
    """Queue depth and shed count, for /health."""
    return {
        "in_flight": len(_background_tasks),
        "concurrency_limit": _BACKGROUND_CONCURRENCY,
        "queue_max": _BACKGROUND_QUEUE_MAX,
        "dropped": _background_dropped,
    }


# A note that we already asked Google about an area, per category and radius.
#
# The database step treats a wide search as thin when none of its saved places
# sits in the outer 30% of the radius, and then asks Google again in the
# background. One Google search returns the 20 best-known places, which often
# all sit nearer the centre — so without this note, every new ~500 m cache tile
# in the same town would re-buy those same 20 places for as long as the town
# stayed "thin". The note covers a cell about a tenth of the radius across
# (≈5.5 km for a 50 km search) and lasts as long as the cached lists, 14 days.
def _asked_google_key(
    category: Optional[str], radius: int, latitude: float, longitude: float
) -> str:
    step = max(place_cache_service._GRID_DEG, radius / 1_000_000)
    cell_lat = math.floor(latitude / step) * step
    cell_lng = math.floor(longitude / step) * step
    cat = (category or "all").replace(" ", "_").replace("&", "and").lower()
    return f"places:asked:v1:{cat}:r{radius}:{cell_lat:.3f}:{cell_lng:.3f}"


async def _note_asked_google(
    category: Optional[str], radius: int, latitude: float, longitude: float
) -> None:
    await place_cache_service.set_raw(
        _asked_google_key(category, radius, latitude, longitude),
        "1",
        ttl=place_cache_service._TTL_SECONDS,
    )


async def _asked_google_recently(
    category: Optional[str], radius: int, latitude: float, longitude: float
) -> bool:
    return await place_cache_service.get_raw(
        _asked_google_key(category, radius, latitude, longitude)
    ) is not None


async def seed_places_from_google_bg(
    latitude: float,
    longitude: float,
    category: Optional[str],
    radius: int,
    category_id: Optional[int],
    key: str,
):
    """Seed places from Google API in the background to avoid blocking the user request."""
    if key in _active_seed_tasks:
        return
    # Seeding is the only path here that spends money, and it is already a
    # background task — skipping it degrades freshness, nothing else.
    ok, reason = await spend_guard.allowed(None)
    if not ok:
        print(f"skipping Google seed: {reason}")
        return
    _active_seed_tasks.add(key)
    try:
        # 1. Check database first to see if revalidation is actually needed (close session immediately after)
        async with async_session() as session:
            repo = AttractionRepository(session)
            
            # Fetch the latest set from DB to check if another worker has already seeded.
            # Every status: a hidden or rejected place is still one we hold, and
            # must not be bought again or re-inserted below.
            nearby_db_attractions = await _query_nearby_three_zones(
                repo=repo,
                latitude=latitude,
                longitude=longitude,
                radius=radius,
                category_id=category_id,
                visible_only=False,
            )
            
            has_adequate_coverage = radius <= 2000 or any(dist >= radius * 0.7 for _, dist in nearby_db_attractions)
            if has_adequate_coverage:
                return

            existing_records = [
                (get_lat_lng(attr.location), attr.name)
                for attr, _ in nearby_db_attractions
            ]

        # 2. Call Google API outside the database session context (no connection held!)
        min_radius = get_min_radius(radius)
        if min_radius == 0:
            raw_places = await google_places_client.nearby_search(
                latitude=latitude,
                longitude=longitude,
                category=category,
                radius=radius,
            )
        else:
            mid = (min_radius + radius) / 2.0
            sample_radius = int((radius - min_radius) / 2.0)
            num_centers = 4
            bearings = [(360.0 / num_centers) * i for i in range(num_centers)]
            offset_coords = [offset_lat_lng(latitude, longitude, b, mid) for b in bearings]
            all_queries = [(latitude, longitude, radius)] + [
                (olat, olng, sample_radius) for olat, olng in offset_coords
            ]
            
            async def fetch_one(lat: float, lng: float, rad: int) -> list:
                try:
                    return await google_places_client.nearby_search(
                        latitude=lat,
                        longitude=lng,
                        category=category,
                        radius=rad,
                    )
                except Exception as e:
                    print(f"⚠️ Error fetching offset nearby search in get_nearby background: {e}")
                    return []
            
            import asyncio
            results = await asyncio.gather(*(fetch_one(lat, lng, rad) for lat, lng, rad in all_queries))
            raw_places = []
            seen_ids = set()
            for r_list in results:
                for p in r_list:
                    pid = p.get("id") or p.get("place_id")
                    if pid and pid not in seen_ids:
                        seen_ids.add(pid)
                        raw_places.append(p)

        await _note_asked_google(category, radius, latitude, longitude)

        if not raw_places:
            return

        if category == "Food & Drink":
            raw_places = google_places_client.filter_food(raw_places)
        elif category != "Beach":
            raw_places = raw_places[:100]
        place_dicts = [
            google_places_client.to_place_dict(p, latitude, longitude, category, _photo_url)
            for p in raw_places
        ]

        # 3. Open a new session to write/commit the fetched places
        async with async_session() as session:
            repo = AttractionRepository(session)
            seed_index = await _seed_index(repo, place_dicts)

            for p in place_dicts:
                p_name = p.get("name")
                plat = p.get("latitude")
                plng = p.get("longitude")
                resolved_category = p.get("category_name")

                if not p_name or plat is None or plng is None:
                    continue

                if category == "Attractions":
                    exclude_tags = {
                        "spa", "beauty_salon", "hair_care", "hair_salon", "nail_salon", "massage",
                        "school", "primary_school", "secondary_school", "preschool", "kindergarten", "university",
                        "doctor", "dentist", "hospital", "medical_clinic", "pharmacy", "physiotherapist", "health",
                        "bank", "atm", "accounting", "lawyer", "insurance_agency", "real_estate_agency",
                        "car_repair", "gas_station", "car_dealer", "car_rental", "car_wash",
                        "store", "clothing_store", "electronics_store", "supermarket", "convenience_store", "grocery_store",
                        "gym", "fitness_center", "cemetery", "funeral_home"
                    }
                    if (set(p.get("tags") or []) & exclude_tags) or any(kw in p_name.lower() for kw in ["spa", "salon", "clinic", "surgery", "school", "preschool", "academy", "dental"]):
                        continue

                existing_attraction = None
                for (alat, alng), name in existing_records:
                    dist = _haversine_m(plat, plng, alat, alng)
                    name_similarity = (name.lower() in p_name.lower()) or (p_name.lower() in name.lower())
                    if dist < 25.0 and name_similarity:
                        existing_attraction = True
                        break

                if not existing_attraction:
                    cat_id = None
                    if resolved_category:
                        stmt = select(Category).where(Category.name == resolved_category)
                        res = await session.execute(stmt)
                        cat_obj = res.scalar_one_or_none()
                        if not cat_obj:
                            cat_obj = Category(name=resolved_category, icon="place", color="#607D8B")
                            session.add(cat_obj)
                            await session.flush()
                        cat_id = cat_obj.id

                    # Update the row we already hold rather than laying an inactive
                    # copy beside it — see upsert_seeded_place.
                    await upsert_seeded_place(
                        session, repo, p,
                        name=p_name, latitude=plat, longitude=plng,
                        category_id=cat_id,
                        existing_index=seed_index,
                    )

            await session.commit()

            # Re-query the database to get the complete unified set
            nearby_db_attractions = await _query_nearby_three_zones(
                repo=repo,
                latitude=latitude,
                longitude=longitude,
                radius=radius,
                category_id=category_id
            )

            place_dicts = [
                attraction_to_place_dict(attr, dist)
                for attr, dist in nearby_db_attractions
            ]
            place_dicts = _enforce_distance_distribution(place_dicts, radius, category)

            await place_cache_service.set_cached(key, place_dicts)
            print(f"✅ Background seeding complete: cached {len(place_dicts)} places for radius {radius}m.")
    except Exception as e:
        print(f"⚠️ Error in seed_places_from_google_bg: {e}")
    finally:
        _active_seed_tasks.discard(key)



def _seed_bounds(place_dicts: list[dict], pad: float = 0.000001):
    """Bounding box covering a seed batch, or None when it has no coordinates."""
    lats = [q["latitude"] for q in place_dicts if q.get("latitude") is not None]
    lngs = [q["longitude"] for q in place_dicts if q.get("longitude") is not None]
    if not lats or not lngs:
        return None
    return (min(lats) - pad, min(lngs) - pad, max(lats) + pad, max(lngs) + pad)


async def _seed_index(repo, place_dicts: list[dict]):
    """Prefetch the rows a seed batch might already hold, in two queries.

    Handed to `upsert_seeded_place` so folding a batch in costs no per-place
    round trips. Must be built inside the same session that will do the
    updating: rows loaded by an earlier, closed session are detached, and
    mutating those would silently not persist.
    """
    bounds = _seed_bounds(place_dicts)
    if bounds is None:
        return None
    min_lat, min_lng, max_lat, max_lng = bounds
    return await repo.find_existing_for_seed(
        min_lat=min_lat, min_lng=min_lng, max_lat=max_lat, max_lng=max_lng,
        google_place_ids=[
            g for g in (_google_id_of(q) for q in place_dicts) if g
        ],
    )


async def upsert_seeded_place(
    session,
    repo,
    place: dict,
    *,
    name: str,
    latitude: float,
    longitude: float,
    category_id,
    existing_index: Optional[tuple] = None,
) -> None:
    """Fold a freshly-fetched place into `attractions`, updating what is already
    there rather than shadowing it.

    Seeding used to insert a *second* row whenever one already existed at these
    coordinates, and mark the newcomer inactive so an admin could approve it.
    Nothing ever approved them. Browsing re-seeds, so every visit laid down
    another dead copy: 49,847 duplicate rows, 38,101 of them switched off, and
    385 places — One Galle Face among them — with no active row left at all.
    It also froze the data it was meant to refresh, because each new review
    count arrived in a row nothing reads.

    Matching prefers `google_place_id`: it is the identity Google itself uses
    and survives the few-metre coordinate drift between refreshes that a
    0.000001-degree comparison does not.

    Updates only ever add. A thinner fetch cannot blank a photo set, a name or
    an admin's edits, so re-seeding can improve a row but never degrade one.
    `status` is deliberately untouched on an existing row — whether a place
    should be visible is not a seeder's decision. That is also what makes a
    rejected row a tombstone: the place is found, refreshed, and stays out.
    """
    gid = _google_id_of(place)

    # `existing_index` is the batch's rows, fetched once by the caller
    # (`repo.find_existing_for_seed`). Without it this asks the database twice
    # per place, and a sixty-place fill became ~120 sequential round trips that
    # held a pooled connection throughout — enough that the *next* request spent
    # ~1.6s just acquiring a connection of its own. The per-place path stays for
    # callers that only have one place to fold in.
    existing = None
    if existing_index is not None:
        by_gid, by_coord, tombstones = existing_index
        if gid:
            existing = by_gid.get(gid)
        if existing is None:
            existing = by_coord.get((round(latitude, 6), round(longitude, 6)))
    else:
        tombstones = None
        if gid:
            existing = await repo.find_by_google_place_id(gid)
        if existing is None:
            existing = await repo.find_duplicate_by_coordinates(latitude, longitude)

    if existing is None:
        # Google's coordinates for a place drift by a few metres between
        # fetches, so a hidden or rejected row is matched the way the seeders
        # already match duplicates: under 25 m and a similar name. Without
        # this, a rejected place without a Google id came back as a new live
        # row on the next refresh.
        if tombstones is None:
            tombstones = []
            nearby = await repo.nearby_any_status(
                latitude=latitude, longitude=longitude, radius_m=SAME_PLACE_M,
            )
            for a, _ in nearby:
                if a.status in ("hidden", "rejected"):
                    t_lat, t_lng = get_lat_lng(a.location)
                    tombstones.append((t_lat, t_lng, a.name, a))
        for t_lat, t_lng, t_name, row in tombstones:
            if is_same_place(latitude, longitude, name, t_lat, t_lng, t_name):
                if gid and not row.google_place_id:
                    row.google_place_id = gid
                return

    if existing is not None:
        # Freshness — this is the half the old path silently discarded.
        if (place.get("review_count") or 0) > 0:
            existing.review_count = place["review_count"]
        if (place.get("rating") or 0) > 0:
            existing.rating = place["rating"]
        # Everything below fills a gap, never replaces content.
        if gid and not existing.google_place_id:
            existing.google_place_id = gid
        if place.get("photo_urls") and not (existing.photo_urls or []):
            existing.photo_urls = place["photo_urls"]
        if place.get("tags") and not (existing.tags or []):
            existing.tags = place["tags"]
        if place.get("address") and not (existing.address or ""):
            existing.address = place["address"]
        if place.get("opening_hours") and not (existing.opening_hours or {}):
            existing.opening_hours = place["opening_hours"]
        return

    session.add(
        Attraction(
            name=name,
            google_place_id=gid,
            description=place.get("description") or "",
            location=create_point(latitude, longitude),
            category_id=category_id,
            address=place.get("address") or "",
            opening_hours=place.get("opening_hours") or {},
            entry_fee=place.get("entry_fee") or 0.0,
            currency=place.get("currency") or "USD",
            rating=place.get("rating") or 0.0,
            review_count=place.get("review_count") or 0,
            photo_urls=place.get("photo_urls") or [],
            tags=place.get("tags") or [],
            geofence_radius_m=100,
            status="live",
            source="google",
        )
    )


def attraction_to_place_dict(attraction: Attraction, distance_m: float) -> dict:
    lat, lng = get_lat_lng(attraction.location)
    return {
        "id": str(attraction.id),
        "name": attraction.name,
        "description": attraction.description,
        "history": attraction.history,
        "latitude": lat,
        "longitude": lng,
        "category_id": str(attraction.category_id) if attraction.category_id else None,
        "category_name": attraction.category.name if attraction.category else None,
        "address": attraction.address,
        "opening_hours": attraction.opening_hours or {},
        "entry_fee": attraction.entry_fee or 0.0,
        "currency": attraction.currency or "USD",
        "rating": attraction.rating or 0.0,
        "review_count": attraction.review_count or 0,
        "photo_urls": attraction.photo_urls or [],
        "tags": attraction.tags or [],
        "geofence_radius_m": attraction.geofence_radius_m or 100,
        "distance_m": distance_m,
        "is_active": attraction.is_active,
        "created_at": attraction.created_at.isoformat() if attraction.created_at else None,
    }


def _format_response_places(
    place_dicts: list[dict],
    max_photos: int,
    limit: int,
    offset: int,
) -> list[PlaceResponse]:
    """Slice places list by offset/limit and trim photo_urls to max_photos for response payload efficiency.
    Does not modify original dicts stored in DB/cache.
    """
    paginated = place_dicts[offset : offset + limit]
    formatted = []
    for p in paginated:
        p_copy = dict(p)
        if "photo_urls" in p_copy and p_copy["photo_urls"]:
            p_copy["photo_urls"] = p_copy["photo_urls"][:max_photos]
        formatted.append(PlaceResponse.model_validate(p_copy))
    return formatted


async def _visible_responses(place_dicts: list[dict]) -> list[PlaceResponse]:
    """Place dicts as response models, minus anything not live."""
    visible = await place_visibility.filter_places(place_dicts)
    return [PlaceResponse.model_validate(p) for p in visible]


async def get_nearby(
    *,
    latitude: float,
    longitude: float,
    category: Optional[str],
    radius: int,
    max_photos: int = 1,
    limit: int = 20,
    offset: int = 0,
) -> PlacesNearbyResponse:
    # Canonicalize once at the entry point so the cache key, the Google call,
    # and the filter_food decision below all agree on the same category value.
    category = google_places_client.canonical_category(category)
    key = place_cache_service.build_key(latitude, longitude, category, radius)

    cached = await place_cache_service.get_cached(key)
    if cached is not None:
        # Recorded so the dashboard can show what share of demand never
        # reached Google. Without these rows served_from only ever says
        # 'upstream' and the cache looks like it does nothing.
        async with telemetry.track(
            "internal", "nearby_search", cache_key=key
        ) as t:
            t.hit("redis")
        cached = await place_visibility.filter_places(cached)
        return PlacesNearbyResponse(
            places=_format_response_places(cached, max_photos, limit, offset),
            cached=True,
            source="cache",
        )


    # Redis missed. Query local PostgreSQL database first
    async with async_session() as session:
        # Find category ID mapping if category is specified
        category_id = None
        if category:
            stmt = select(Category).where(Category.name == category)
            res = await session.execute(stmt)
            cat_obj = res.scalar_one_or_none()
            if cat_obj:
                category_id = cat_obj.id

        # Query database attractions
        repo = AttractionRepository(session)
        nearby_db_attractions = await _query_nearby_three_zones(
            repo=repo,
            latitude=latitude,
            longitude=longitude,
            radius=radius,
            category_id=category_id,
        )

        place_dicts = [
            attraction_to_place_dict(attr, dist)
            for attr, dist in nearby_db_attractions
        ]

        if category == "Attractions":
            exclude_tags = {
                "spa", "beauty_salon", "hair_care", "hair_salon", "nail_salon", "massage",
                "school", "primary_school", "secondary_school", "preschool", "kindergarten", "university",
                "doctor", "dentist", "hospital", "medical_clinic", "pharmacy", "physiotherapist", "health",
                "bank", "atm", "accounting", "lawyer", "insurance_agency", "real_estate_agency",
                "car_repair", "gas_station", "car_dealer", "car_rental", "car_wash",
                "store", "clothing_store", "electronics_store", "supermarket", "convenience_store", "grocery_store",
                "gym", "fitness_center", "cemetery", "funeral_home"
            }
            place_dicts = [
                p for p in place_dicts 
                if not (set(p.get("tags") or []) & exclude_tags)
                and not any(kw in p["name"].lower() for kw in ["spa", "salon", "clinic", "surgery", "school", "preschool", "academy", "dental"])
            ]

        # If we have a healthy list of attractions (e.g. >= 10) AND they cover the requested radius
        # adequately (e.g. at least one is in the outer 30% of the radius, or the radius is small <= 2000m)
        has_adequate_coverage = radius <= 2000 or any(p["distance_m"] >= radius * 0.7 for p in place_dicts)
        
        # Optimize: if database already has a reasonable number of places (e.g. >= 10), return them
        # immediately to prevent user delay, and run the revalidation/seeding from Google in the background.
        if len(place_dicts) >= 10:
            place_dicts = _enforce_distance_distribution(place_dicts, radius, category)
            
            # Revalidate in the background if the coverage is not adequate yet —
            # once per area: if Google was already asked about this spot, its
            # answer is what the database holds, and asking again re-buys it.
            if not has_adequate_coverage and not await _asked_google_recently(
                category, radius, latitude, longitude
            ):
                spawn_background(seed_places_from_google_bg(
                    latitude=latitude,
                    longitude=longitude,
                    category=category,
                    radius=radius,
                    category_id=category_id,
                    key=key
                ))
            
            await place_cache_service.set_cached(key, place_dicts)
            async with telemetry.track(
                "internal", "nearby_search", cache_key=key
            ) as t:
                t.hit("database")
            visible = await place_visibility.filter_places(place_dicts)
            return PlacesNearbyResponse(
                places=_format_response_places(visible, max_photos, limit, offset),
                cached=False,
                source="database",
            )

        # Keep a list of existing attraction names and coordinates to prevent duplicates
        existing_records = [
            (get_lat_lng(attr.location), attr.name)
            for attr, _ in nearby_db_attractions
        ]

    # Session closed here! No connection is held during the slow Google query.
    
    # Otherwise, query Google Places API as a fallback.
    #
    # One search per request, whatever the radius. Wide searches (25 km and up)
    # used to add four half-radius circles around the centre to reach more
    # far-away places: five paid calls instead of one, about a third of all
    # Nearby Search spend in Nov 2026. Their only consumer is the app's
    # background list behind Curated For You and the Discover tabs; Around You
    # runs its own distance bands (banded_places_service) and is unaffected.
    # Places API (New) only. The legacy Places API is not used anywhere: it
    # was quota-capped on this project (most calls came back OVER_QUERY_LIMIT
    # or REQUEST_DENIED) and the TL asked for New only (2026-11-18). A failed
    # wide search answers with an empty list, a small one raises, as before.
    raw_places = []
    try:
        raw_places = await google_places_client.nearby_search(
            latitude=latitude,
            longitude=longitude,
            category=category,
            radius=radius,
        )
    except Exception as e:
        if radius < 25000:
            raise
        print(f"⚠️ Places API (New) nearby search failed in get_nearby: {e}")
        raw_places = []

    await _note_asked_google(category, radius, latitude, longitude)

    # Convert raw places to PlaceResponses
    if category == "Food & Drink":
        raw_places = google_places_client.filter_food(raw_places)
    elif category != "Beach":
        raw_places = raw_places[:100] # cap merged result

    place_dicts = [
        google_places_client.to_place_dict(p, latitude, longitude, category, _photo_url)
        for p in raw_places
    ]

    if category == "Attractions":
        exclude_tags = {
            "spa", "beauty_salon", "hair_care", "hair_salon", "nail_salon", "massage",
            "school", "primary_school", "secondary_school", "preschool", "kindergarten", "university",
            "doctor", "dentist", "hospital", "medical_clinic", "pharmacy", "physiotherapist", "health",
            "bank", "atm", "accounting", "lawyer", "insurance_agency", "real_estate_agency",
            "car_repair", "gas_station", "car_dealer", "car_rental", "car_wash",
            "store", "clothing_store", "electronics_store", "supermarket", "convenience_store", "grocery_store",
            "gym", "fitness_center", "cemetery", "funeral_home"
        }
        place_dicts = [
            p for p in place_dicts 
            if not (set(p.get("tags") or []) & exclude_tags)
            and not any(kw in p["name"].lower() for kw in ["spa", "salon", "clinic", "surgery", "school", "preschool", "academy", "dental"])
        ]

    # Save newly fetched places to PostgreSQL database (in a new session!)
    async with async_session() as session:
        repo = AttractionRepository(session)
        seed_index = await _seed_index(repo, place_dicts)
        for p in place_dicts:
            p_name = p.get("name")
            plat = p.get("latitude")
            plng = p.get("longitude")
            resolved_category = p.get("category_name")

            if not p_name or plat is None or plng is None:
                continue

            # Check duplicates using the coordinate snapshot
            existing_attraction = None
            for (alat, alng), name in existing_records:
                dist = _haversine_m(plat, plng, alat, alng)
                name_similarity = (name.lower() in p_name.lower()) or (p_name.lower() in name.lower())
                if dist < 25.0 and name_similarity:
                    existing_attraction = True
                    break

            if not existing_attraction:
                cat_id = None
                if resolved_category:
                    stmt = select(Category).where(Category.name == resolved_category)
                    res = await session.execute(stmt)
                    cat_obj = res.scalar_one_or_none()
                    if not cat_obj:
                        cat_obj = Category(name=resolved_category, icon="place", color="#607D8B")
                        session.add(cat_obj)
                        await session.flush()
                    cat_id = cat_obj.id

                # Update the row we already hold rather than laying an inactive
                # copy beside it — see upsert_seeded_place.
                await upsert_seeded_place(
                    session, repo, p,
                    name=p_name, latitude=plat, longitude=plng,
                    category_id=cat_id,
                    existing_index=seed_index,
                )

        await session.commit()

        # Re-query the database to get the complete unified set
        min_rad = get_min_radius(radius)
        nearby_db_attractions = await repo.get_nearby(
            latitude=latitude,
            longitude=longitude,
            radius_m=float(radius),
            category_id=category_id,
            limit=100,
            min_radius_m=float(min_rad) if min_rad > 0 else None
        )

        place_dicts = [
            attraction_to_place_dict(attr, dist)
            for attr, dist in nearby_db_attractions
        ]

        if category == "Attractions":
            exclude_tags = {
                "spa", "beauty_salon", "hair_care", "hair_salon", "nail_salon", "massage",
                "school", "primary_school", "secondary_school", "preschool", "kindergarten", "university",
                "doctor", "dentist", "hospital", "medical_clinic", "pharmacy", "physiotherapist", "health",
                "bank", "atm", "accounting", "lawyer", "insurance_agency", "real_estate_agency",
                "car_repair", "gas_station", "car_dealer", "car_rental", "car_wash",
                "store", "clothing_store", "electronics_store", "supermarket", "convenience_store", "grocery_store",
                "gym", "fitness_center", "cemetery", "funeral_home"
            }
            place_dicts = [
                p for p in place_dicts 
                if not (set(p.get("tags") or []) & exclude_tags)
                and not any(kw in p["name"].lower() for kw in ["spa", "salon", "clinic", "surgery", "school", "preschool", "academy", "dental"])
            ]

        place_dicts = _enforce_distance_distribution(place_dicts, radius, category)

    await place_cache_service.set_cached(key, place_dicts)

    visible = await place_visibility.filter_places(place_dicts)
    return PlacesNearbyResponse(
        places=_format_response_places(visible, max_photos, limit, offset),
        cached=False,
        source="google",
    )


async def search(
    *,
    query: str,
    latitude: float,
    longitude: float,
    radius_m: Optional[float] = None,
    near_me: bool = False,
) -> PlacesNearbyResponse:
    snap_lat = place_cache_service._snap(latitude)
    snap_lng = place_cache_service._snap(longitude)

    # 0. "near me"-triggered searches only: the client has already stripped the
    # locality phrase (e.g. "atm near me" -> "atm") and flagged this as such.
    # If the remaining subject names a specific Google Places type — not one of
    # the app's ~10 browse-tab sections, but a real noun like "atm" or "bakery"
    # — resolve it directly with a typed Nearby Search instead of falling
    # through to a name match / Text Search that has nothing to match against,
    # or (previously) an unfiltered nearby dump that ignored the subject
    # entirely. Gated on `near_me` so every other caller of this endpoint
    # (findPlaceByName, trending resolution, the general search bar) is
    # unaffected — they search by proper name, where an exact hit against a
    # bare noun like "spa" would be a false resolution, not a fix.
    if near_me:
        resolved_type = google_places_client.resolve_nearby_term(query)
        if resolved_type:
            typed_radius = int(radius_m) if radius_m else 2000
            # Its own key: answers saved before the main-type rule hold clinics.
            kind = (f"{resolved_type}:main" if resolved_type in google_places_client.MAIN_TYPES
                    else resolved_type)
            typed_key = f"places:search:near:{kind}:{snap_lat}:{snap_lng}:{typed_radius}"

            cached = await place_cache_service.get_cached(typed_key)
            if cached is not None:
                async with telemetry.track(
                    "internal", "place_search_typed", cache_key=typed_key
                ) as t:
                    t.hit("redis")
                return PlacesNearbyResponse(
                    places=await _visible_responses(cached),
                    cached=True,
                    source="cache",
                )

            raw_typed = await google_places_client.nearby_search_typed(
                latitude=latitude,
                longitude=longitude,
                place_type=resolved_type,
                radius=typed_radius,
            )
            if raw_typed:
                place_dicts = [
                    google_places_client.to_place_dict(p, latitude, longitude, None, _photo_url)
                    for p in raw_typed
                ]
                for p, raw_place in zip(place_dicts, raw_typed):
                    p["address"] = raw_place.get("formattedAddress") or ""
                place_dicts.sort(key=lambda p: p.get("distance_m") or 0)
                await place_cache_service.set_cached(typed_key, place_dicts)
                return PlacesNearbyResponse(
                    places=await _visible_responses(place_dicts),
                    cached=False,
                    source="google",
                )
            # Unsupported type, or genuinely nothing of that type within the
            # tight radius — fall through to the name match / Text Search path
            # below using the raw query text, same as an unresolved term would.

    clean_query = query.strip().lower().replace(" ", "_")
    key = f"places:search:{snap_lat}:{snap_lng}:{clean_query}"
    if near_me:
        # Its own answer: a search by name may hold one match 40 km away, and
        # a wider "near me" search must not read the narrow one's answer.
        key = f"places:search:near:{snap_lat}:{snap_lng}:{int(radius_m or 0)}:{clean_query}"

    # 1. Check Redis Cache
    cached = await place_cache_service.get_cached(key)
    if cached is not None:
        async with telemetry.track(
            "internal", "place_search", cache_key=key
        ) as t:
            t.hit("redis")
        return PlacesNearbyResponse(
            places=await _visible_responses(cached),
            cached=True,
            source="cache",
        )

    # 2. Check local PostgreSQL database first (saves Google API calls)
    #
    # Not for "near me": there the words are a kind of place, and this matches
    # names. Three places called "… playground" 11 km away stood in for the
    # ones within 1 km of Downtown Dubai, so Neva said there were none.
    if not near_me:
        async with async_session() as session:
            repo = AttractionRepository(session)
            try:
                db_results = await repo.search_by_name(
                    name=query.strip(),
                    latitude=latitude,
                    longitude=longitude,
                    radius_m=50000.0,
                    limit=20,
                )
                # One match is enough. This used to require two, which meant an
                # exact hit on a single known place — the case the local table is
                # best at — fell through to Google Text Search at $32/1000. Named
                # lookups like "Kinniya Base Hospital" exist in attractions and were
                # being re-bought on every request.
                if len(db_results) >= 1:
                    place_dicts = [
                        attraction_to_place_dict(attr, dist)
                        for attr, dist in db_results
                    ]
                    place_dicts.sort(key=lambda p: p.get("distance_m") or 0)
                    await place_cache_service.set_cached(key, place_dicts)
                    async with telemetry.track(
                        "internal", "place_search", cache_key=key
                    ) as t:
                        t.hit("database")
                    return PlacesNearbyResponse(
                        places=await _visible_responses(place_dicts),
                        cached=False,
                        source="database",
                    )
            except Exception as e:
                print(f"⚠️ DB search error in places_service.search: {e}")

    # 3. Fallback to Google Text Search (New) on cache/DB miss
    raw = await google_places_client.text_search(
        query=query,
        latitude=latitude,
        longitude=longitude,
        radius_m=radius_m,
    )

    place_dicts = [
        google_places_client.to_place_dict(p, latitude, longitude, None, _photo_url)
        for p in raw
    ]

    # Inject formatted address into place_dicts
    for i, p in enumerate(raw):
        if "formattedAddress" in p:
            place_dicts[i]["address"] = p["formattedAddress"]

    import asyncio
    spawn_background(_save_search_results_bg(place_dicts, latitude, longitude))

    place_dicts.sort(key=lambda p: p.get("distance_m") or 0)

    await place_cache_service.set_cached(key, place_dicts)

    return PlacesNearbyResponse(
        places=await _visible_responses(place_dicts),
        cached=False,
        source="google",
    )


# Fewer reviews than this and a place is left out of "open now" and "well
# rated" answers. At 5 am in Central London, the "pharmacies" Google said were
# open were listings with 0-4 reviews selling peptides and sleeping pills
# online, and an online-only pharmacy "open 24 hours" with 11; the first
# 24-hour shop had 73 (2026-12-18).
_MIN_REVIEWS = 20
# "Open now" is true only for a while; ratings and hours change slowly.
_OPEN_NOW_TTL_S = 15 * 60
_DETAILED_TTL_S = 3 * 24 * 60 * 60
_LOCATE_TTL_S = 30 * 24 * 60 * 60


async def search_detailed(
    *,
    query: str,
    latitude: float,
    longitude: float,
    radius_m: float,
    open_now: bool = False,
    min_rating: Optional[float] = None,
    cheap: bool = False,
) -> PlacesNearbyResponse:
    """A "near me" search with Google's filters (open now, rated at least
    `min_rating`, low or mid price), nearest first. Each place keeps its
    rating, review count and `opening_hours` ({"weekday_text", "utc_offset_min",
    and "open_now" when that was asked}). Not saved to our places: these
    searches are few, and an hour's "open now" says nothing for later."""
    clean_query = query.strip().lower().replace(" ", "_")
    flags = f"o{int(open_now)}r{min_rating or 0}c{int(cheap)}"
    key = (f"places:search:detail:{place_cache_service._snap(latitude)}:"
           f"{place_cache_service._snap(longitude)}:{int(radius_m)}:{clean_query}:{flags}")
    cached = await place_cache_service.get_cached(key)
    if cached is not None:
        async with telemetry.track("internal", "place_search_detailed", cache_key=key) as t:
            t.hit("redis")
        return PlacesNearbyResponse(places=await _visible_responses(cached), cached=True, source="cache")

    raw = await google_places_client.text_search_detailed(
        query=query, latitude=latitude, longitude=longitude, radius_m=radius_m,
        open_now=open_now, min_rating=min_rating, cheap=cheap,
    )
    place_dicts = []
    for r in raw:
        p = google_places_client.to_place_dict(r, latitude, longitude, None, _photo_url)
        if (open_now or min_rating) and p["review_count"] < _MIN_REVIEWS:
            continue
        p["address"] = r.get("formattedAddress") or ""
        hours = (r.get("regularOpeningHours") or {}).get("weekdayDescriptions") or []
        p["opening_hours"] = {"weekday_text": hours}
        if r.get("utcOffsetMinutes") is not None:
            p["opening_hours"]["utc_offset_min"] = r["utcOffsetMinutes"]
        if open_now:
            p["opening_hours"]["open_now"] = True
        place_dicts.append(p)
    place_dicts.sort(key=lambda p: p.get("distance_m") or 0)
    await place_cache_service.set_cached(key, place_dicts, ttl=_OPEN_NOW_TTL_S if open_now else _DETAILED_TTL_S)
    return PlacesNearbyResponse(places=await _visible_responses(place_dicts), cached=False, source="google")


async def locate(query: str, latitude: float, longitude: float) -> Optional[dict]:
    """Where a named place near the user is ({"name", "latitude", "longitude"}),
    or None. Kept 30 days: an airport does not move."""
    key = (f"places:locate:{place_cache_service._snap(latitude)}:"
           f"{place_cache_service._snap(longitude)}:{' '.join(query.lower().split())}")
    cached = await place_cache_service.get_raw(key)
    if cached is not None:
        return json.loads(cached) or None
    found = await google_places_client.locate(query=query, latitude=latitude, longitude=longitude)
    await place_cache_service.set_raw(key, json.dumps(found or {}), ttl=_LOCATE_TTL_S if found else 24 * 3600)
    return found


async def _save_search_results_bg(place_dicts: list[dict], latitude: float, longitude: float):
    """Save newly fetched search places to PostgreSQL database asynchronously in the background."""
    try:
        async with async_session() as session:
            repo = AttractionRepository(session)
            seed_index = await _seed_index(repo, place_dicts)
            # Every status, so a hidden or rejected place counts as held.
            nearby_db_attractions = await repo.get_nearby(
                latitude=latitude,
                longitude=longitude,
                radius_m=50000.0,
                limit=500,
                visible_only=False,
            )

            for p in place_dicts:
                p_name = p.get("name")
                plat = p.get("latitude")
                plng = p.get("longitude")
                resolved_category = p.get("category_name")

                if not p_name or plat is None or plng is None:
                    continue

                existing_attraction = None
                for attraction, _ in nearby_db_attractions:
                    alat, alng = get_lat_lng(attraction.location)
                    dist = _haversine_m(plat, plng, alat, alng)
                    name_similarity = (attraction.name.lower() in p_name.lower()) or (p_name.lower() in attraction.name.lower())
                    if dist < 25.0 and name_similarity:
                        existing_attraction = attraction
                        break

                if not existing_attraction:
                    cat_id = None
                    if resolved_category:
                        stmt = select(Category).where(Category.name == resolved_category)
                        res = await session.execute(stmt)
                        cat_obj = res.scalar_one_or_none()
                        if not cat_obj:
                            cat_obj = Category(name=resolved_category, icon="place", color="#607D8B")
                            session.add(cat_obj)
                            await session.flush()
                        cat_id = cat_obj.id

                    # Update the row we already hold rather than laying an inactive
                    # copy beside it — see upsert_seeded_place.
                    await upsert_seeded_place(
                        session, repo, p,
                        name=p_name, latitude=plat, longitude=plng,
                        category_id=cat_id,
                        existing_index=seed_index,
                    )

            await session.commit()
    except Exception as e:
        print(f"⚠️ Error saving search results in background: {e}")


async def get_trending(
    *,
    district: str,
    latitude: float,
    longitude: float,
    db,
) -> dict:
    from app.services.settings_service import SettingsService
    from datetime import datetime
    import httpx
    import json
    import re
    import asyncio

    clean_dist = district.strip().lower().replace(" ", "_")
    if not clean_dist or clean_dist == "nearby":
        # Snap lat/lng to 0.1 degree grid (approx 11km) for caching when district is missing
        snap_lat = f"{math.floor(latitude / 0.1) * 0.1:.2f}"
        snap_lng = f"{math.floor(longitude / 0.1) * 0.1:.2f}"
        key = f"trending:v1:grid:{snap_lat}:{snap_lng}"
    else:
        key = f"trending:v1:district:{clean_dist}"

    # 1. Check Redis Cache
    cached_raw = await place_cache_service.get_raw(key)
    if cached_raw is not None:
        try:
            cached_data = json.loads(cached_raw)
            return {
                "markdown": cached_data["markdown"],
                "places": await _visible_responses(cached_data["places"]),
                "cached": True
            }
        except Exception as e:
            print(f"⚠️ Error parsing cached trending data: {e}")

    # 2. Redis Cache Miss: Fetch from Gemini
    settings = SettingsService(db)
    api_key = await settings.get_setting("gemini_api_key")
    if not api_key:
        raise ValueError("Gemini API Key not configured")

    formatted_time = datetime.now().strftime('%A, %B %d, %Y, %I:%M %p')
    user_location = f"{district} ({latitude:.6f}, {longitude:.6f})"

    # The exact discovery prompt
    prompt = f"""You are NexAround AI, an intelligent local discovery companion helping people discover experiences worth leaving home for.

## User Context
- Location: {user_location}
- Date/Time: {formatted_time}

## Your Task
Recommend **5 events/experiences** and **5 hidden gems** near the user's location. Focus on:
- Events happening now or soon (festivals, live music, markets, exhibitions)
- Outdoor experiences (trails, viewpoints, beaches, parks)
- Hidden gems locals love (street food, artisan markets, cultural spots)
- Family-friendly and nightlife options where relevant

## Priorities
1. Hyperlocal discoveries tourists miss
2. Time-sensitive / seasonal opportunities
3. Weather-appropriate suggestions
4. Highly rated, authentic experiences

## Response Format

# What's Happening Nearby

## Recommended For You

### [Experience Name]
Why you'll love it: [1 sentence]
Distance: [X km] · Travel Time: [X min]
When: [Time/date] · Cost: [Free/amount]
Best For: [Solo/Couple/Family/Friends]
Confidence Score: [X/100]

---

### Why It's Worth Leaving Home For
[1-2 sentence personalized recommendation]

---

# Hidden Gems

### [Hidden Gem Name]
Why locals love it: [1 sentence]
Distance: [X km] · Cost: [amount]

If no events exist, recommend self-guided tours, food trails, scenic spots, or nature walks. Never return "No events found."
"""

    system_instruction = (
        "You are NexAround AI, an intelligent local discovery companion. "
        "Help people discover experiences worth leaving home for."
    )

    body = {
        "contents": [{"parts": [{"text": prompt}]}],
        "system_instruction": {"parts": [{"text": system_instruction}]},
        "generationConfig": {
            # Reasoning tokens bill as output; see proxy.py.
            "thinkingConfig": {"thinkingBudget": 0},
            "temperature": 0.8,
            "maxOutputTokens": 2048,
        },
    }

    models = [
        "gemini-2.5-flash",
        "gemini-2.5-flash-lite",
        "gemini-2.5-pro",
    ]
    headers = {"Content-Type": "application/json", "x-goog-api-key": api_key}
    
    response_text = ""
    async with httpx.AsyncClient(timeout=90.0) as client:
        for i, model in enumerate(models):
            url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key={api_key}"
            try:
                async with telemetry.track(
                    "gemini", f"trending:{model}",
                    sku="gemini_flash_generate",
                ) as t:
                    resp = await client.post(url, json=body, headers=headers)
                    t.upstream(resp)
                if resp.status_code != 200 and i < len(models) - 1:
                    continue
                resp.raise_for_status()
                data = resp.json()
                candidates = data.get("candidates") or []
                if candidates:
                    parts = (candidates[0].get("content") or {}).get("parts") or []
                    response_text = "".join(p.get("text", "") for p in parts if isinstance(p, dict))
                    if response_text.strip():
                        break
            except Exception as e:
                print(f"⚠️ Error calling Gemini model {model} in get_trending: {e}")
                if i == len(models) - 1:
                    raise e

    if not response_text.strip():
        raise ValueError("Gemini returned empty response")

    # 3. Extract place names from markdown headers starting with "### "
    extracted_names = []
    matches = re.findall(r'^###\s+(.*)$', response_text, re.MULTILINE)
    for match in matches:
        name = match.strip()
        if not name:
            continue
        
        # Strip square brackets
        if name.startswith('[') and name.endswith(']'):
            name = name[1:-1].strip()
        elif name.startswith('[') and ']' in name:
            closing_bracket = name.find(']')
            name = name[1:closing_bracket].strip()
            
        lower_name = name.lower()
        if (
            "why it's worth leaving home for" in lower_name
            or "why locals love it" in lower_name
            or "why you'll love it" in lower_name
            or "event or experience name" in lower_name
            or "hidden gem name" in lower_name
        ):
            continue
            
        if name not in extracted_names:
            extracted_names.append(name)

    # 4. Resolve the extracted names — DB FIRST, Google as fallback.
    #    This saves ~50% of Google Text Search calls since many trending
    #    places already exist in our PostgreSQL attractions table from
    #    previous nearby/search queries.
    resolved_places = []
    names_to_resolve_via_google = []

    # 4a. Try local database lookup first (fuzzy name match)
    async with async_session() as session:
        repo = AttractionRepository(session)
        for name_str in extracted_names[:8]:
            # Search by name in our local DB within 50km
            try:
                db_results = await repo.search_by_name(
                    name=name_str,
                    latitude=latitude,
                    longitude=longitude,
                    radius_m=50000.0,
                    limit=1,
                )
                if db_results:
                    attr, dist = db_results[0]
                    place_dict = attraction_to_place_dict(attr, dist)
                    resolved_places.append(place_dict)
                    print(f"✅ Trending '{name_str}' resolved from local DB (saved 1 Google API call)")
                else:
                    names_to_resolve_via_google.append(name_str)
            except Exception:
                # If DB search fails (e.g. search_by_name not available),
                # fall back to Google
                names_to_resolve_via_google.append(name_str)

    # 4b. Only call Google for places NOT found in local DB
    if names_to_resolve_via_google:
        async def resolve_one_place(name_str: str) -> Optional[dict]:
            try:
                # We call places_service.search which has built-in Redis caching!
                res = await search(query=name_str, latitude=latitude, longitude=longitude)
                if res.places:
                    return res.places[0].model_dump()
            except Exception as ex:
                print(f"⚠️ Error resolving place '{name_str}' in get_trending: {ex}")
            return None

        print(f"🔍 Resolving {len(names_to_resolve_via_google)} trending places via Google "
              f"(saved {len(extracted_names[:8]) - len(names_to_resolve_via_google)} calls via DB)")
        search_tasks = [resolve_one_place(n) for n in names_to_resolve_via_google]
        resolved_results = await asyncio.gather(*search_tasks)
        for r in resolved_results:
            if r is not None:
                resolved_places.append(r)

    # 5. Save in Redis (TTL = 48 hours / 172800 seconds — trending places don't
    #    churn that fast, and the previous 24h TTL was causing unnecessary
    #    re-fetches that doubled Gemini + Google costs)
    response_data = {
        "markdown": response_text,
        "places": resolved_places
    }
    # We will use place_cache_service to set the raw key in Redis
    await place_cache_service.set_raw(key, json.dumps(response_data, default=str), ttl=172800)

    return {
        "markdown": response_text,
        "places": await _visible_responses(resolved_places),
        "cached": False
    }


# A local attraction id, not a Google one. The app has two kinds of identifier
# and one detail screen, and it does not always know which it is holding.
_UUID_RE = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.I)


async def _load_live_attraction(session, attraction_id: str) -> Optional[Attraction]:
    """The live row behind a local id, or None.

    Follows `attraction_aliases`, so the id of a duplicate copy that was merged
    away still opens the place that was kept. A row that is not live answers
    None: a hidden place must not be reachable by id either.
    """
    attr = (await session.execute(
        select(Attraction).where(Attraction.id == attraction_id)
    )).scalar_one_or_none()
    if attr is None:
        target = await session.scalar(
            select(AttractionAlias.attraction_id)
            .where(AttractionAlias.old_id == attraction_id)
        )
        if target is not None:
            attr = (await session.execute(
                select(Attraction).where(Attraction.id == target)
            )).scalar_one_or_none()
    if attr is None or attr.status != "live":
        return None
    return attr


async def _local_attraction_details(attraction_id: str) -> Optional[dict]:
    """Build a details payload from our own table.

    Reached when the client sends a local UUID. Google rejects those with 400
    INVALID_ARGUMENT — 27 times today alone — so the request was always going
    to fail. We hold the row it is asking about, so answer from it instead of
    forwarding a request that cannot succeed.
    """
    try:
        async with async_session() as session:
            attr = await _load_live_attraction(session, attraction_id)
            if attr is None:
                return None
            lat, lng = get_lat_lng(attr.location)
            hours = attr.opening_hours or {}
            # Hours land here in the shape a Place Details refresh wrote them.
            # Surfacing them under the key the client reads means a row that has
            # been refreshed once still shows its hours after the Redis entry
            # expires, without another Google request.
            weekday_hours = hours.get("weekday_text") or [] if isinstance(hours, dict) else []
            return {
                "place_id": str(attr.id),
                "id": str(attr.id),
                "name": attr.name,
                "address": attr.address or "",
                "latitude": lat,
                "longitude": lng,
                "rating": attr.rating or 0.0,
                "user_ratings_total": attr.review_count or 0,
                "photo_urls": list(attr.photo_urls or []),
                "opening_hours": hours,
                "weekday_hours": weekday_hours,
                "description": attr.description,
                "reviews": [],
                "source": "database",
            }
    except Exception as e:
        print(f"⚠️ local attraction details lookup failed for {attraction_id}: {e}")
        return None


# How long a details payload stays good in Redis. Google's terms cap caching of
# Places content at 30 days; 14 keeps a margin and matches the nearby cache.
_DETAILS_TTL = 14 * 24 * 60 * 60

# A place Find Place could not match will not start matching tomorrow. Remember
# the failure so one unmatchable row cannot buy a lookup on every open.
_UNRESOLVED = "__unresolved__"
_UNRESOLVED_TTL = 30 * 24 * 60 * 60


async def _google_place_id_for_local(attraction_id: str) -> Optional[str]:
    """Map a local attraction row onto its Google Place ID, resolving if needed.

    Rows seeded after `attractions.google_place_id` existed already carry one and
    cost nothing here. Older rows — every row seeded before this column — get one
    ID-only Find Place lookup, and the answer is written back, so a place is only
    ever resolved once no matter how many people open it.
    """
    resolve_key = f"places:gpid:{attraction_id}"
    try:
        cached = await place_cache_service.get_raw(resolve_key)
        if cached == _UNRESOLVED:
            return None
        if cached:
            return cached
    except Exception as e:
        print(f"⚠️ Redis GET error for {resolve_key}: {e}")

    async with async_session() as session:
        # Live rows only: resolving costs a paid lookup, and a hidden place
        # has no detail page to show.
        attr = await _load_live_attraction(session, attraction_id)
        if attr is None:
            return None
        if attr.google_place_id:
            return attr.google_place_id
        name = attr.name
        lat, lng = get_lat_lng(attr.location)

    # Resolving costs a request, so it answers to the same budget guard as
    # seeding. Blocked means the page falls back to the local payload for now,
    # not that the mapping is wrong.
    ok, reason = await spend_guard.allowed(None)
    if not ok:
        print(f"skipping place id resolve: {reason}")
        return None

    resolved = await google_places_client.find_place_id(
        name=name, latitude=lat, longitude=lng,
    )

    if resolved:
        try:
            async with async_session() as session:
                await session.execute(
                    update(Attraction)
                    .where(Attraction.id == attraction_id)
                    .values(google_place_id=resolved)
                )
                await session.commit()
        except Exception as e:
            # Persisting is an optimisation, not the answer. The mapping is still
            # correct for this request and still cached in Redis; the only cost of
            # failing here is one more lookup when that entry expires.
            print(f"⚠️ could not persist google_place_id for {attraction_id}: {e}")

    try:
        await place_cache_service.set_raw(
            resolve_key,
            resolved or _UNRESOLVED,
            ttl=_DETAILS_TTL if resolved else _UNRESOLVED_TTL,
        )
    except Exception as e:
        print(f"⚠️ Redis SET error for {resolve_key}: {e}")

    return resolved


async def _free_place_page(place_id: str, free: dict) -> dict:
    """A free-map-data place's page, with Google's photo, hours and reviews
    when they are free (already in our 14-day cache) or the user still has
    one of today's allowance (5 new places a day by default; re-opening one
    does not count). Otherwise the free copy, with OpenStreetMap opening hours
    where they exist."""
    from app.core import request_context
    from app.services import plan_service
    try:
        gid = await _resolve_by_name(
            free.get("name"), free.get("latitude"), free.get("longitude"),
        )
        if gid and (
            await _details_cached(gid)
            or await _take_details_slot(
                request_context.current_user_id(), place_id,
                await plan_service.free_data_details_per_day(),
            )
        ):
            google = await get_place_details(gid)
            if google:
                return _merge_free_and_google(free, google)
    except Exception as e:
        print(f"⚠️ Google details for free place {place_id} failed: {e}")
    return await _with_osm_hours(free)


async def _details_cached(google_place_id: str) -> bool:
    try:
        return bool(await place_cache_service.get_raw(f"places:details:{google_place_id}"))
    except Exception:
        return False


async def _take_details_slot(user_id, place_id: str, per_day: int) -> bool:
    """One of today's Google-details places for this user (UTC day). The
    same place again is free; 0 = no limit."""
    if per_day <= 0:
        return True
    if not user_id:
        return False
    try:
        r = telemetry._get_redis()
        key = f"fd:gd:{user_id}:{datetime.now(timezone.utc).strftime('%Y%m%d')}"
        if await r.sismember(key, place_id):
            return True
        if await r.scard(key) >= per_day:
            return False
        await r.sadd(key, place_id)
        await r.expire(key, 2 * 86400)
        return True
    except Exception:
        return False


async def _with_osm_hours(free: dict) -> dict:
    """Opening hours from OpenStreetMap (Geoapify, free) when we have none."""
    from app.services.open_data import geoapify_places, osm_hours
    from app.services.settings_service import SettingsService
    out = dict(free)
    raw = (out.get("weekday_hours") or [None])[0]
    if not raw:
        try:
            async with async_session() as db:
                svc = SettingsService(db)
                await svc.load_settings()
                key = await svc.get_setting("geoapify_api_key")
            raw = await geoapify_places.opening_hours(
                key or "", out.get("name") or "",
                float(out.get("latitude") or 0), float(out.get("longitude") or 0),
            )
        except Exception:
            raw = None
    if raw:
        out["weekday_hours"] = osm_hours.to_weekday_lines(raw) or [raw]
    return out


def _merge_free_and_google(free: dict, google: dict) -> dict:
    """Google's photo, hours, reviews and rating on our free place: our id stays
    (favourites, the app's free-place checks), our phone / website / address
    fill what Google's answer leaves out."""
    out = dict(google)
    out["google_place_id"] = google.get("id")
    out["id"] = free["id"]
    out["place_id"] = free["id"]
    for k in ("phone", "website", "category_name", "popularity_label"):
        if free.get(k) and not out.get(k):
            out[k] = free[k]
    if not out.get("address"):
        out["address"] = free.get("address") or ""
    out["data_source"] = "open"
    out["credit"] = None  # the content shown is Google's now
    return out


async def _resolve_by_name(
    name: Optional[str],
    latitude: Optional[float],
    longitude: Optional[float],
) -> Optional[str]:
    """Find a Place ID for a place we only know by name, cached by name+tile.

    Keyed on the ~500m tile rather than exact GPS so two users standing metres
    apart asking about the same place share one lookup — the omission that let
    Find Place spend go unnoticed on the proxy path.
    """
    clean = (name or "").strip()
    if not clean:
        return None

    if latitude is not None and longitude is not None:
        tile = f"{place_cache_service._snap(latitude)},{place_cache_service._snap(longitude)}"
    else:
        tile = "-"
    resolve_key = f"places:gpid:byname:{clean.lower()}:{tile}"

    try:
        cached = await place_cache_service.get_raw(resolve_key)
        if cached == _UNRESOLVED:
            return None
        if cached:
            return cached
    except Exception as e:
        print(f"⚠️ Redis GET error for {resolve_key}: {e}")

    ok, reason = await spend_guard.allowed(None)
    if not ok:
        print(f"skipping place id resolve by name: {reason}")
        return None

    resolved = await google_places_client.find_place_id(
        name=clean, latitude=latitude, longitude=longitude,
    )

    try:
        await place_cache_service.set_raw(
            resolve_key,
            resolved or _UNRESOLVED,
            ttl=_DETAILS_TTL if resolved else _UNRESOLVED_TTL,
        )
    except Exception as e:
        print(f"⚠️ Redis SET error for {resolve_key}: {e}")

    return resolved


async def _persist_details(attraction_id: str, details: dict) -> None:
    """Write the durable half of a details payload back onto the row.

    Hours, address and photos change on the order of months, so holding them
    locally means a Redis expiry does not have to become another Google request.
    Reviews and open/closed are deliberately excluded: they are volatile, and
    Google's terms do not allow us to keep them.
    """
    values: dict = {"details_fetched_at": datetime.now(timezone.utc)}
    hours = details.get("weekday_hours")
    if hours:
        values["opening_hours"] = {"weekday_text": hours}
    if details.get("address"):
        values["address"] = details["address"]
    if details.get("photo_urls"):
        values["photo_urls"] = details["photo_urls"]
    if details.get("user_ratings_total"):
        values["review_count"] = details["user_ratings_total"]
    if details.get("rating"):
        values["rating"] = details["rating"]

    try:
        async with async_session() as session:
            await session.execute(
                update(Attraction)
                .where(Attraction.id == attraction_id)
                .values(**values)
            )
            await session.commit()
    except Exception as e:
        print(f"⚠️ could not persist details for {attraction_id}: {e}")


def _is_sendable_place_id(candidate: str) -> bool:
    """Whether an identifier can be put in front of Google at all.

    Google 400s on anything that is not one of its own Place IDs. Local UUIDs and
    the numeric placeholder the client falls back to when a place arrived without
    an id both have to be resolved before they are worth a request.
    """
    if not candidate or len(candidate) < 10:
        return False
    if _UUID_RE.match(candidate):
        return False
    if candidate.isdigit() or (candidate.startswith("-") and candidate[1:].isdigit()):
        return False
    return True


async def _warm_hero_photo(details: dict) -> None:
    """Pull this place's first photo into the disk cache.

    The app loads images through `CachedNetworkImage`, which sends no auth header,
    so every photo request from a device lands in the anonymous branch of
    `/places/photo` — cache-only by design, 404 on a miss. Nothing on the device
    can therefore ever fill that cache: 18,992 photo requests missed in the 30
    days before this, against a single upstream fetch.

    Warming it here is what makes the policy work. A place's photo is bought once,
    on the click that opens its detail page, and every later view — that page again,
    or the same place in a discovery list — is served from disk for free. Only the
    hero is fetched; the rest of the carousel is not worth a request nobody asked
    for.
    """
    photo_urls = details.get("photo_urls") or []
    if not photo_urls:
        return
    # `photo_urls` holds our own endpoint, not Google's — the raw reference is
    # the part after `ref=`.
    first = photo_urls[0]
    if "ref=" not in first:
        return
    ref = first.split("ref=", 1)[1].split("&", 1)[0]
    if not ref:
        return

    ok, reason = await spend_guard.allowed(None)
    if not ok:
        print(f"skipping hero photo warm: {reason}")
        return
    from app.core import request_context
    from app.services import plan_service
    if not await plan_service.google_photos_allowed(request_context.current_user_id()):
        return  # Explorer: photos already on disk only

    try:
        await photo_cache_service.get_or_fetch(ref, maxwidth=800)
    except Exception as e:
        print(f"⚠️ hero photo warm failed: {e}")


async def get_place_details(
    place_id: str,
    *,
    name: Optional[str] = None,
    latitude: Optional[float] = None,
    longitude: Optional[float] = None,
) -> Optional[dict]:
    """Fetch place details with 14-day Redis caching.

    Uses Google Places API (Legacy) — Find Place to map an identifier we cannot
    send upstream onto a real Place ID, then Place Details. Nothing on this path
    touches Places API (New).

    `name`/`latitude`/`longitude` are resolution hints for callers holding an
    identifier that is not a Google Place ID and not one of our rows either.
    """
    from app.services import open_places_service, plan_service
    if open_places_service.is_open_id(place_id):
        # Free map data. Temporary (2026-11-16, TL): while the switch is on,
        # the place page also gets Google's photo, hours and reviews, found by
        # name within 200 m; our phone / website fill Google's gaps. Not found
        # on Google, or switched off: our free copy alone.
        free = await open_places_service.details(place_id)
        if free is None or not await plan_service.free_data_google_details():
            return free
        return await _free_place_page(place_id, free)

    clean_id = place_id.replace("places/", "")

    # A place an admin took out of the app is not reachable by id either. The
    # database checks below are the authority for local rows; this also covers
    # a hidden place's Google id and answers before any paid lookup.
    snap = await place_visibility.current()
    if clean_id in snap.ids or clean_id in snap.gids:
        return None

    # 0. Resolve anything Google would reject into something it accepts.
    local_id: Optional[str] = None
    if _UUID_RE.match(clean_id):
        # A local row. Map it onto the Google place it was seeded from; only if
        # that fails do we answer from our own table, which carries no reviews.
        local_id = clean_id
        resolved = await _google_place_id_for_local(clean_id)
        if not resolved:
            async with telemetry.track(
                "internal", "place_details", cache_key=f"pd:{clean_id}"
            ) as t:
                local = await _local_attraction_details(clean_id)
                t.hit("database" if local else "negative")
            return local
        clean_id = resolved
    elif not _is_sendable_place_id(clean_id):
        # Neither a Google ID nor one of ours — a client-side placeholder. The
        # name is all there is to go on.
        resolved = await _resolve_by_name(name, latitude, longitude)
        if not resolved:
            async with telemetry.track(
                "internal", "place_details", cache_key=f"pd:{clean_id}"
            ) as t:
                t.hit("negative")
            return None
        clean_id = resolved

    key = f"places:details:{clean_id}"

    # 1. Check Redis cache first (14 days TTL)
    try:
        cached_raw = await place_cache_service.get_raw(key)
        if cached_raw is not None:
            data = json.loads(cached_raw)
            if data.get("latitude") and data.get("longitude") and data["latitude"] != 0.0 and data["longitude"] != 0.0:
                async with telemetry.track(
                    "internal", "place_details", cache_key=f"pd:{clean_id}"
                ) as t:
                    t.hit("redis")
                data["cached"] = True
                return data
    except Exception as e:
        print(f"⚠️ Redis GET error for {key}: {e}")

    # 2. Cache miss — fetch from Google Places API (Legacy)
    details = await google_places_client.fetch_place_details(clean_id)
    if not details:
        # Google knows the ID but had nothing to say, or the call failed. Either
        # way the caller still deserves the name and coordinates we hold.
        if local_id:
            return await _local_attraction_details(local_id)
        return None

    # 3. Store in Redis, and keep the durable fields locally so the next expiry
    #    is not automatically another Google request.
    try:
        await place_cache_service.set_raw(
            key, json.dumps(details, default=str), ttl=_DETAILS_TTL
        )
    except Exception as e:
        print(f"⚠️ Redis SET error for {key}: {e}")

    if local_id:
        await _persist_details(local_id, details)

    # Detached, and it has to stay that way. Awaiting it put a Google photo
    # download — 3.5s on average, 10s at worst — inside this request, and the
    # caller's database connection is held for the whole request by the auth
    # dependency. At six categories fetched in parallel that drained the pool
    # and the detail page failed with "QueuePool limit reached" after a 30s wait.
    #
    # It was awaited to win a race against the client asking for the hero photo
    # before the warm finished. That race no longer exists: image requests now
    # carry the auth header (AuthTokenCache), so /places/photo fetches on demand
    # for a signed-in caller instead of 404-ing on a cache miss. This warm is now
    # only an optimisation — it saves the client's first request a round trip —
    # and must never be something the response waits on.
    spawn_background(_warm_hero_photo(details))

    details["cached"] = False
    return details

