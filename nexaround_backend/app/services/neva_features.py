"""Neva and NexAround's own features: step 5 of the ready-made questions.

The client's list asks Neva for tours, events, deals, taxis, luggage storage,
trip plans and "I want to offer…". NexAround has most of that already:
Experiences, NearBuzz, City Guides, Odyssey, the provider application, and
the ride-app and Radical Storage lookups Odyssey uses. These tools hand them
to her; `neva_service.chat` runs them.

Buttons. An app opens any `[action:…]` type it does not know as the Living
Map (1.0.26 and older), so the app now says which buttons it can show
(`features`) and the server keeps every other new tag out of the reply.
`links` (ride apps, Radical Storage) are a new reply field that older apps
simply ignore.
"""
from __future__ import annotations

import html
import logging
import re
import time
from datetime import date, timedelta
from typing import Any, Awaitable, Callable, Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

logger = logging.getLogger(__name__)

# Buttons every app version can open.
OLD_ACTIONS = frozenset({"ar", "plans", "itinerary", "food", "discover", "map", "budget"})
# Buttons only an app that lists them in `features` can open.
NEW_ACTIONS = frozenset({"experiences", "nearbuzz", "city_guides", "list_experience"})
LINKS = "links"
KNOWN_FEATURES = NEW_ACTIONS | {LINKS}

# Experiences further than this are not offered as "near you".
EXPERIENCE_RADIUS_M = 150_000
_MAX_EXPERIENCES = 5
_MAX_LISTINGS = 6
_GUIDES_TTL_S = 600

# With or without "|label": she sometimes leaves the label out.
_ACTION_TAG_RE = re.compile(r"\[action:\s*([a-zA-Z0-9_\-]+)\s*(?:\|([^\]]*))?\]\s*")

# The label an action gets when she forgot one.
DEFAULT_LABELS = {
    "ar": "Open AR Scanner", "plans": "Open Odyssey Planner", "itinerary": "Open Odyssey Planner",
    "food": "Open Food Radar", "discover": "Open Food Radar", "map": "Explore Living Map",
    "budget": "Open Budget Tracker", "experiences": "Open Experiences",
    "nearbuzz": "Open Near Buzz", "city_guides": "Open City Guides",
    "list_experience": "List your experience",
}


def app_features(raw) -> frozenset[str]:
    """The new buttons this app can show, from the request's `features`."""
    if not isinstance(raw, (list, tuple, set, frozenset)):
        return frozenset()
    return frozenset(str(x).strip().lower() for x in raw) & KNOWN_FEATURES


def keep_actions(text: str, features: frozenset[str], backed: Optional[dict] = None) -> str:
    """The reply with only action tags this app can open, each with a label.

    `backed`, when given, names the feature buttons this answer has data
    for: "experiences" and "nearbuzz" go only with something found, and
    "city_guides" only in a guide's city. Apps up to 1.0.26 opened an
    unknown type as the Living Map, and the test answers of 2026-12-18
    added "Open Near Buzz" under "nothing is listed".
    """
    allowed = OLD_ACTIONS | (features & NEW_ACTIONS)
    if backed is not None:
        allowed = allowed - (NEW_ACTIONS - set(backed.get("buttons", ())) - {"list_experience"})

    def _keep(m: re.Match) -> str:
        kind = m.group(1).lower()
        label = (m.group(2) or "").strip() or DEFAULT_LABELS.get(kind, "")
        return f"[action:{kind}|{label}]\n" if kind in allowed and label else ""

    text = _ACTION_TAG_RE.sub(_keep, text).strip()
    if backed and "[action:" not in text:
        # She named something found and forgot its button.
        for kind in ("experiences", "nearbuzz"):
            if kind in features and any(n and n.lower() in text.lower() for n in backed.get(kind, ())):
                text += f"\n\n[action:{kind}|{DEFAULT_LABELS[kind]}]"
                break
    return text


def guide_city_here(area: str, cities: list[str]) -> bool:
    """Whether the user's area names a city that has a City Guide. With no
    area to go by, she is trusted."""
    words = (area or "").lower()
    return not words.strip() or any(c.lower() in words for c in cities)


# ── Tool declarations ────────────────────────────────────────────────────────

_PLACE_QUERY = {
    "type": "STRING",
    "description": (
        "Short Google Maps search phrase for places that offer it, without "
        "location words: 'food tour', 'pottery workshop', 'kayak rental', "
        "'tour guide', 'comedy club', 'live music bar'."
    ),
}

FIND_EXPERIENCES = {
    "name": "find_experiences",
    "description": (
        "Tours, activities, classes and trips that local providers list in "
        "NexAround's Experiences, nearest first, together with Google Maps "
        "places of the same kind near the user. Use for tours, guides, "
        "activities, workshops, classes, boat trips, cruises, safaris, "
        "fishing trips, water sports and other things to do."
    ),
    "parameters": {
        "type": "OBJECT",
        "properties": {"place_query": _PLACE_QUERY},
        "required": ["place_query"],
    },
}

FIND_EVENTS = {
    "name": "find_events",
    "description": (
        "Events (concerts, live music, festivals, shows, exhibitions, sports, "
        "meetups) or deals and offers from local businesses near the user in "
        "the next five days, found by NexAround's Near Buzz on local websites, "
        "together with Google Maps venues of the kind in place_query."
    ),
    "parameters": {
        "type": "OBJECT",
        "properties": {
            "kind": {"type": "STRING", "enum": ["events", "offers"]},
            "when": {
                "type": "STRING", "enum": ["today", "tomorrow", "next_days"],
                "description": "today also covers tonight.",
            },
            "place_query": {
                **_PLACE_QUERY,
                "description": (
                    "Google Maps phrase for venues of this kind, for when no "
                    "listed event or offer fits: 'live music bar', 'comedy "
                    "club', 'theatre', 'art gallery', 'restaurant', 'park'."
                ),
            },
        },
        "required": ["kind", "place_query"],
    },
}

RIDE_APPS = {
    "name": "ride_apps",
    "description": (
        "The taxi and ride-hailing apps people use in the user's country. "
        "NexAround cannot book or call a taxi itself. Use for taxis, cabs, "
        "shared rides and airport rides."
    ),
}

LUGGAGE_STORAGE = {
    "name": "luggage_storage",
    "description": (
        "Places to leave luggage near the user from Google Maps, plus the "
        "Radical Storage booking page for the city when it has one (bags kept "
        "in local shops and hotels, booked online). Use for luggage storage, "
        "left luggage and bag drops."
    ),
}


async def declarations(db: Optional[AsyncSession], user_id) -> list[dict]:
    """The tools this request can use besides find_places."""
    if db is None:
        return []
    tools = [FIND_EXPERIENCES]
    try:
        from app.services.nearbuzz import config as nearbuzz_config
        if await nearbuzz_config.enabled_for(user_id):
            tools.append(FIND_EVENTS)
    except Exception as e:
        logger.warning("Neva could not check Near Buzz: %s", e)
    return tools + [RIDE_APPS, LUGGAGE_STORAGE]


NAMES = frozenset(t["name"] for t in (FIND_EXPERIENCES, FIND_EVENTS, RIDE_APPS, LUGGAGE_STORAGE))


# ── What she is told ─────────────────────────────────────────────────────────

_guides_cache: dict[str, Any] = {"at": 0.0, "cities": []}


async def city_guide_cities(db: AsyncSession) -> list[str]:
    """The cities with a live City Guide, cached for ten minutes."""
    if time.monotonic() - _guides_cache["at"] < _GUIDES_TTL_S:
        return _guides_cache["cities"]
    from app.models.city_tour import CityTour
    rows = await db.execute(
        select(CityTour.live_content["city"].astext)
        .where(CityTour.live_content.isnot(None), CityTour.is_hidden.is_(False))
    )
    cities = sorted({str(c).strip() for (c,) in rows.all() if c and str(c).strip()})
    _guides_cache.update(at=time.monotonic(), cities=cities)
    return cities


def tool_rules(tools: list[dict]) -> str:
    """When to use which of these tools, and what she may say about them."""
    names = {t["name"] for t in tools}
    lines = ["NEXAROUND'S OWN DATA:"]
    if "find_experiences" in names:
        lines.append(
            "- Tours, guides, activities, classes, workshops, boat trips, cruises, safaris, "
            "fishing trips and water sports: call find_experiences, not find_places. Recommend "
            "a NexAround experience first when one fits the question and say where it is: one "
            "without a distance is elsewhere in the user's country, so never call it near unless "
            "its place is the user's own area. Then the Google places that fit: only those "
            "whose name or kind shows they offer that very activity (a cooking school for a "
            "cooking class, a dive centre for diving). A general travel or tour agency fits "
            "only questions about tours or guides in general, and a shop does not run "
            "workshops. If none fits, say so. Never say a Google place can be booked in NexAround."
        )
    if "find_events" in names:
        lines.append(
            "- Events, live music, shows, festivals, exhibitions, meetups, deals and offers: "
            "call find_events. Recommend only listings that fit the question, with their date "
            "and time as listed. If none fits, say no listed one was found, then name the "
            "google_places that fit as venues to check. Never say a venue has something on "
            "today or tonight unless a Near Buzz listing says so."
        )
    if "ride_apps" in names:
        lines.append(
            "- Taxis, cabs and rides: call ride_apps. NexAround cannot book, call or track a "
            "taxi: say so in one short sentence, then name the apps."
        )
    if "luggage_storage" in names:
        lines.append(
            "- Leaving luggage: call luggage_storage. Name the Google places that really are "
            "luggage storage, and Radical Storage when it is returned."
        )
    lines.append(
        "- google_places in these results are pinned on the map like find_places results: "
        "use the [pins:…] tag for them the same way."
    )
    return "\n".join(lines)


def prompt(features: frozenset[str], cities: list[str]) -> str:
    """Her instructions for the new buttons this app can show."""
    lines = ["MORE NEXAROUND FEATURES (buttons this app can show):"]
    if "experiences" in features:
        lines.append(
            "- Experiences: tours and activities that local providers list in NexAround. "
            "When you recommend one that find_experiences returned, end with "
            "[action:experiences|Open Experiences]."
        )
    if "nearbuzz" in features:
        lines.append(
            "- Near Buzz: events and offers near the user from local websites. When you "
            "recommend one that find_events returned, end with [action:nearbuzz|Open Near Buzz]."
        )
    if "city_guides" in features and cities:
        lines.append(
            "- City Guides: ready-made walking guides with stops and directions, only for "
            + ", ".join(cities) + ". The user's area names their city. If the user is in or "
            "near one of these cities and wants "
            "a walking tour, a day plan or the sights, suggest it and end with "
            "[action:city_guides|Open City Guides]. Never suggest it for another city."
        )
    if "list_experience" in features:
        lines.append(
            "- List your experience: people who want to offer tours, activities, food "
            "experiences, cooking classes, workshops or photography to travellers can apply "
            "in the app; end with [action:list_experience|List your experience]. NexAround "
            "does not list car, scooter or equipment rentals, accommodation, drivers, "
            "airport pickups, deliveries, restaurants, shops, laundry, repairs, parking or "
            "workspaces: say so plainly, and offer the application only for an experience "
            "they could host."
        )
    if LINKS in features:
        lines.append(
            "- ride_apps and luggage_storage results come with buttons under your answer: "
            "say \"tap below\" instead of writing web addresses."
        )
    return "\n".join(lines) if len(lines) > 1 else ""


# ── Running the tools ────────────────────────────────────────────────────────

PlaceSearch = Callable[[str], Awaitable[dict]]


def _km(metres: float) -> str:
    return f"{metres:,.0f} m" if metres < 1000 else f"{metres / 1000:.1f} km"


def _duration(minutes: Optional[int]) -> str:
    if not minutes:
        return ""
    hours, rest = divmod(int(minutes), 60)
    if not hours:
        return f"{rest} min"
    return f"{hours} h" + (f" {rest} min" if rest else "")


def _experience_row(pkg, metres: Optional[float], country: str) -> dict:
    from app.services.experience_format import format_price

    vendor = pkg.vendor
    amount = float(pkg.price_amount) if pkg.price_amount is not None else None
    where = pkg.region_label or (vendor.city if vendor else "") or ""
    return {
        "name": pkg.title,
        "provider": vendor.name if vendor else "",
        "kind": str(pkg.category or "").replace("_", " "),
        "where": ", ".join(x for x in (where, country) if x),
        **({"distance": _km(metres)} if metres is not None else {}),
        "price": format_price(amount, pkg.price_currency or "USD", pkg.price_basis or "per_person",
                              pkg.max_participants),
        **({"duration": _duration(pkg.duration_minutes)} if pkg.duration_minutes else {}),
    }


async def nearby_experiences(db: AsyncSession, lat: float, lng: float) -> list[dict]:
    """NexAround's own experiences for the user: those with a pin within
    EXPERIENCE_RADIUS_M, nearest first, then others in their country.

    Most providers gave only a country (2026-12-18: all 11 published
    packages have no pin), so the country list is what usually answers.
    """
    from app.repositories.experience_repository import ExperienceRepository
    from app.services import legal_service, ride_apps_service, user_country

    repo = ExperienceRepository(db, hidden_vendor_ids=await legal_service.hidden_vendor_ids(db))
    code = await user_country.country_at(db, lat, lng)
    country = ride_apps_service.COUNTRY_NAMES.get(code or "", "")
    found, seen = [], set()
    for pkg, metres in await repo.get_nearest_packages(latitude=lat, longitude=lng, limit=_MAX_EXPERIENCES):
        if metres > EXPERIENCE_RADIUS_M:
            break
        seen.add(pkg.id)
        found.append(_experience_row(pkg, metres, country))
    if code and len(found) < _MAX_EXPERIENCES:
        for pkg in await repo.get_packages_by_country(country_code=code, limit=_MAX_EXPERIENCES * 2):
            if pkg.id not in seen and len(found) < _MAX_EXPERIENCES:
                found.append(_experience_row(pkg, None, country))
    return found


def _on(item: dict, day: date) -> bool:
    """Whether a Near Buzz card is on that day."""
    if item.get("days"):
        return day.isoformat() in item["days"]
    start, end = item.get("start_date"), item.get("end_date")
    if not start and not end:
        return True
    if item.get("kind") == "offer" and start and not end:
        return day.isoformat() >= start
    start, end = start or end, end or start
    return start <= day.isoformat() <= end


def local_today(lng: float) -> date:
    """Today where the user is, from their longitude: near enough for a date."""
    from app.services.nearbuzz import web
    return web.local_today(round(lng / 15) * 60)


async def nearbuzz_listings(db: AsyncSession, lat: float, lng: float, kind: str, when: str) -> list[dict]:
    from app.services.nearbuzz import serve

    today = local_today(lng)
    cards = (await serve.nearby(db, lat, lng, today, None))["offers" if kind == "offers" else "events"]
    if when == "today":
        cards = [c for c in cards if _on(c, today)]
    elif when == "tomorrow":
        cards = [c for c in cards if _on(c, today + timedelta(days=1))]
    out = []
    for c in cards[:_MAX_LISTINGS]:
        deal = ""
        if c.get("discount_percent"):
            deal = f"{c['discount_percent']}% off"
        elif c.get("discounted_price"):
            deal = f"{c['discounted_price']}" + (f" (was {c['original_price']})" if c.get("original_price") else "")
        out.append({k: v for k, v in {
            "title": html.unescape(c["title"] or ""),
            "category": c.get("category"),
            "venue": html.unescape(c.get("venue") or c.get("town") or ""),
            "distance": f"{c['distance_km']} km",
            "dates": ", ".join(c.get("days") or []) or (
                f"{c['start_date']} to {c['end_date']}" if c.get("start_date") and c.get("end_date")
                and c["start_date"] != c["end_date"] else c.get("start_date") or ""),
            "times": c.get("times"),
            "price": c.get("price_text"),
            "deal": deal,
            "conditions": html.unescape(c.get("conditions") or "")[:200],
        }.items() if v})
    return out


async def ride_app_rows(db: AsyncSession, lat: float, lng: float, api_key: str) -> tuple[dict, list[dict]]:
    from app.services import ride_apps_service, user_country

    code = await user_country.country_at(db, lat, lng)
    names = await ride_apps_service.ride_apps_for(code, api_key) if code else []
    country = ride_apps_service.COUNTRY_NAMES.get(code or "", "")
    if not names:
        return {"country": country, "apps": [],
                "note": "No ride apps are known for this country. Suggest an official taxi rank or the hotel desk."}, []
    links = []
    for row in await ride_apps_service.ride_app_links(code, names):
        if row.get("ios_url") or row.get("android_url"):
            links.append({
                "kind": "ride_app", "label": row["name"],
                "ios_url": row.get("ios_url") or "", "android_url": row.get("android_url") or "",
                "icon_url": row.get("icon_url") or "",
            })
    return {"country": country, "apps": names,
            "note": "NexAround cannot book a taxi. Name these apps; the user books in the app."}, links


_BOROUGH_RE = re.compile(r"^(?:city of|london borough of|royal borough of|borough of)\s+", re.IGNORECASE)
_AREA_WORD_RE = re.compile(r"\s+(?:county|district|city|municipality)$", re.IGNORECASE)


def _city_slugs(place: dict) -> list[str]:
    """Radical Storage page names to try for a place: its city, then its county.

    Its city list comes from a sitemap that has read empty since November
    (radicalstorage.cities() returns 0), so pages are opened by name: a
    missing city is a 404. "City of Westminster" / county "London" → london.
    """
    from app.services.providers.radicalstorage import slugify

    out: list[str] = []
    for name in (place.get("city"), place.get("county")):
        slug = slugify(_AREA_WORD_RE.sub("", _BOROUGH_RE.sub("", name or "")))
        if slug and slug not in out:
            out.append(slug)
    return out


async def radical_storage_row(db: AsyncSession, lat: float, lng: float) -> Optional[dict]:
    """The Radical Storage booking page for the user's city, or None."""
    from app.services import user_country
    from app.services.providers import config as providers_config, radicalstorage

    if await providers_config.mode("radicalstorage") != providers_config.LIVE:
        return None
    place = await user_country.place_at(db, lat, lng)
    if not place or not place.get("city"):
        return None
    page = None
    for slug in _city_slugs(place):
        found = await radicalstorage.city_page(slug)
        if found and found["country"] == place["country_code"]:
            page = {**found, "url": radicalstorage.page_url(slug)}
            break
    if not page:
        return None
    url = radicalstorage.booking_link(
        page["url"],
        marker=await providers_config.setting(providers_config.TRAVELPAYOUTS_MARKER),
        project_id=await providers_config.setting(providers_config.TRAVELPAYOUTS_PROJECT_ID),
    )
    city = page.get("name") or place["city"]
    price = f"{page['currency']} {page['price']:g}" if page.get("price") and page.get("currency") else ""
    return {"kind": "luggage", "label": f"Book luggage storage in {city}", "url": url,
            "city": city, "price": price}


async def run(
    name: str,
    args: dict,
    *,
    db: AsyncSession,
    latitude: Optional[float],
    longitude: Optional[float],
    api_key: str,
    features: frozenset[str],
    place_search: PlaceSearch,
) -> tuple[dict, list[dict]]:
    """One tool's result for her, and any link buttons for the app."""
    if latitude is None or longitude is None:
        return {"error": "The user's location is unknown."}, []
    links: list[dict] = []
    try:
        if name == "find_experiences":
            phrase = " ".join(str(args.get("place_query") or "").split())[:80]
            own = await nearby_experiences(db, latitude, longitude)
            result: dict[str, Any] = {
                "nexaround_experiences": own,
                **({"note_experiences": "No NexAround experience within 150 km."} if not own else {}),
            }
            if phrase:
                result["google_places"] = await place_search(phrase)
            return result, []

        if name == "find_events":
            kind = "offers" if args.get("kind") == "offers" else "events"
            when = args.get("when") if args.get("when") in ("today", "tomorrow", "next_days") else "next_days"
            listed = await nearbuzz_listings(db, latitude, longitude, kind, when)
            result = {"near_buzz": listed, "when": when}
            phrase = " ".join(str(args.get("place_query") or "").split())[:80]
            if not listed:
                result["note"] = f"Near Buzz has no {kind} near the user for {when.replace('_', ' ')}."
            if phrase:
                result["google_places"] = await place_search(phrase)
            return result, []

        if name == "ride_apps":
            result, rows = await ride_app_rows(db, latitude, longitude, api_key)
            return result, rows if LINKS in features else []

        if name == "luggage_storage":
            row = await radical_storage_row(db, latitude, longitude)
            result = {"google_places": await place_search("luggage storage")}
            if row:
                result["radical_storage"] = {
                    "city": row["city"],
                    **({"from_price": row["price"] + " a bag per day"} if row["price"] else {}),
                    "how": "Book online, then leave bags at a partner shop or hotel in the city.",
                }
                if LINKS in features:
                    links.append({k: row[k] for k in ("kind", "label", "url")})
            return result, links
    except Exception as e:
        logger.warning("Neva tool %s failed: %s", name, e)
        return {"error": "This lookup failed just now."}, []
    return {"error": f"Unknown tool {name}."}, []
