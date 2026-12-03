"""What one explorer sees: events within 30 km and food offers within 20 km,
happening or valid today and the next four days, near duplicates merged,
nearest first. (Events went to 30 km on 2026-12-03: big events in the
nearest city, 21-28 km away, were hidden from explorers on its outskirts.)"""
import difflib
import urllib.parse
from datetime import date, timedelta

from sqlalchemy import text

from app.services.nearbuzz import config
from app.services.nearbuzz.extract import norm

LIMIT = 30

_COLS = """id, kind, title, description, category, venue, address, town, latitude, longitude,
  place_precision, chain_brand, start_date, end_date, dates, times, valid_days, price_text,
  original_price, discounted_price, discount_percent, coupon_code, conditions, booking_url,
  source_url, image_url, verified_by, checked_at"""

# On today or within the next days; or an ongoing offer (no dates at all)
# whose page still showed it in the last 2 days.
_IN_WINDOW = ("((coalesce(end_date, start_date) >= :today AND (start_date IS NULL OR start_date <= :last)) "
              "OR (kind = 'offer' AND start_date IS NULL AND end_date IS NULL "
              "AND checked_at > now() - interval '2 days'))")


async def nearby(db, lat: float, lng: float, today: date, country: str | None = None) -> dict:
    last = today + timedelta(days=config.DAYS - 1)
    m = config.RADIUS_KM * 1000
    here = "ST_SetSRID(ST_MakePoint(:lng, :lat), 4326)::geography"
    rows = [dict(r._mapping) for r in (await db.execute(text(
        f"SELECT {_COLS}, ST_Distance(location::geography, {here}) AS dist_m "
        f"FROM nearbuzz_listings WHERE NOT hidden AND location IS NOT NULL "
        f"AND ST_DWithin(location::geography, {here}, :me) AND {_IN_WINDOW}"
    ), {"lat": lat, "lng": lng, "me": config.EVENT_RADIUS_KM * 1000, "today": today, "last": last})).all()]
    rows = [r for r in rows if r["kind"] == "event" or r["dist_m"] <= m]

    # "All outlets" offers: shown with the nearest outlet of that brand.
    if country:
        chains = [dict(r._mapping) for r in (await db.execute(text(
            f"SELECT {_COLS} FROM nearbuzz_listings WHERE NOT hidden AND chain_brand IS NOT NULL "
            f"AND location IS NULL AND lower(country) = lower(:country) AND {_IN_WINDOW}"
        ), {"country": country, "today": today, "last": last})).all()]
        for ch in chains:
            outlet = (await db.execute(text(
                f"SELECT name, address, latitude, longitude, ST_Distance(location::geography, {here}) AS d "
                f"FROM open_places WHERE (lower(brand) = lower(:b) OR lower(name) LIKE lower(:b) || '%') "
                f"AND ST_DWithin(location::geography, {here}, :m) ORDER BY d LIMIT 1"
            ), {"b": ch["chain_brand"], "lat": lat, "lng": lng, "m": m})).first()
            if outlet:
                ch.update({"venue": outlet.name, "address": outlet.address, "latitude": outlet.latitude,
                           "longitude": outlet.longitude, "dist_m": outlet.d, "place_precision": "venue",
                           "_chain": True})
                rows.append(ch)

    out = []
    for r in rows:
        days = [d for d in (r.get("dates") or []) if today.isoformat() <= d <= last.isoformat()]
        if r.get("dates") and not days:
            continue
        r["_days"] = days
        out.append(r)
    out = _merge(out)
    out.sort(key=lambda r: (
        r["verified_by"] != "partner", round(r["dist_m"] / 1000, 0),
        r["start_date"] or today, -(r.get("discount_percent") or 0),
    ))
    return {
        "events": [_card(r, today) for r in out if r["kind"] == "event"][:LIMIT],
        "offers": [_card(r, today) for r in out if r["kind"] == "offer"][:LIMIT],
    }


def _merge(rows: list[dict]) -> list[dict]:
    """The same event listed by two sites under slightly different names."""
    kept: list[dict] = []
    for r in sorted(rows, key=lambda x: (x["place_precision"] != "venue", x["verified_by"] != "markup")):
        t = norm(r["title"])
        dup = False
        for k in kept:
            if k["kind"] != r["kind"]:
                continue
            kt = norm(k["title"])
            # "Manorama Hortus" and "Manorama Hortus | Art & Literature
            # Festival" from two sites (2026-12-03): one name inside the other.
            inside = min(len(t), len(kt)) >= 10 and (t in kt or kt in t)
            if _overlap(r, k) and (inside or difflib.SequenceMatcher(None, t, kt).ratio() >= 0.8):
                dup = True
                break
        if not dup:
            kept.append(r)
    return kept


def _overlap(a: dict, b: dict) -> bool:
    """Their dates overlap (an open end counts as the same single day)."""
    a0 = a["start_date"] or a["end_date"]
    a1 = a["end_date"] or a0
    b0 = b["start_date"] or b["end_date"]
    b1 = b["end_date"] or b0
    if a0 is None or b0 is None:
        return True
    return a0 <= b1 and b0 <= a1


def _card(r: dict, today: date) -> dict:
    start, end = r.get("start_date"), r.get("end_date")
    days = r.get("_days") or []
    nxt = days[0] if days else (max(start, today).isoformat() if start else today.isoformat())
    return {
        "id": r["id"],
        "kind": r["kind"],
        "title": r["title"],
        "description": r.get("description"),
        "category": r.get("category"),
        "venue": r.get("venue"),
        "address": r.get("address"),
        "town": r.get("town"),
        "place_precision": r.get("place_precision"),
        "chain_offer": bool(r.get("_chain")),
        "distance_km": round(r["dist_m"] / 1000, 1),
        "lat": r.get("latitude"),
        "lng": r.get("longitude"),
        "start_date": start.isoformat() if start else None,
        "end_date": end.isoformat() if end else None,
        "days": days or None,
        "next_date": nxt,
        "times": r.get("times"),
        "valid_days": r.get("valid_days"),
        "price_text": r.get("price_text"),
        "original_price": r.get("original_price"),
        "discounted_price": r.get("discounted_price"),
        "discount_percent": r.get("discount_percent"),
        "coupon_code": r.get("coupon_code"),
        "conditions": r.get("conditions"),
        "booking_url": r.get("booking_url") or r["source_url"],
        "source_url": r["source_url"],
        "source_site": urllib.parse.urlsplit(r["source_url"]).netloc.removeprefix("www."),
        "image_url": r.get("image_url"),
        "verified_by": r["verified_by"],
        "checked_at": r["checked_at"].isoformat() if r.get("checked_at") else None,
    }
