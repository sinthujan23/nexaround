"""Where Should I Go Today? from real data: the client's master prompt chooses
from the places discovery_research found, and this module writes the page.

Place names, times, travel, opening status, addresses and links are all filled
in here, never by the model, so it cannot make one up.
"""
from __future__ import annotations

import asyncio
import json
import logging
import re
from pathlib import Path
from typing import Optional

import httpx

from app.services import discovery_research as R, telemetry

logger = logging.getLogger(__name__)

_PROMPT = Path(__file__).resolve().parent.parent / "data" / "discovery_master_prompt.md"
_MODELS = ["gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.5-pro"]


class NothingOpen(ValueError):
    """No real place near here can be visited in the time given."""


NOTHING_OPEN = """# 🌟 Today's Discovery

We couldn't find a place near you that is open in the time you have, and we would rather not guess.

Please check your location, choose more time, or try again later in the day."""


_S = {"type": "STRING"}
_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "title": _S, "intro": _S,
        "stops": {"type": "ARRAY", "items": {
            "type": "OBJECT",
            "properties": {"id": _S, "minutes": {"type": "INTEGER"}, "mood_connection": _S, "why_category": _S,
                           "unique": _S, "experience": _S, "dont_miss": _S, "food_id": _S},
            "required": ["id", "minutes", "mood_connection", "why_category", "unique", "experience", "dont_miss", "food_id"],
            "propertyOrdering": ["id", "minutes", "mood_connection", "why_category", "unique", "experience",
                                 "dont_miss", "food_id"]}},
        "must_try_food": _S, "coffee_id": _S, "photo_id": _S, "sunset_id": _S,
        "backups": {"type": "ARRAY", "items": {
            "type": "OBJECT", "properties": {"situation": _S, "id": _S, "why": _S},
            "required": ["situation", "id", "why"]}},
        "final_note": _S,
    },
    "required": ["title", "intro", "stops", "must_try_food", "coffee_id", "photo_id", "sunset_id",
                 "backups", "final_note"],
    "propertyOrdering": ["title", "intro", "stops", "must_try_food", "coffee_id", "photo_id", "sunset_id",
                         "backups", "final_note"],
}


def _stops(r: R.Research) -> tuple:
    low, high = R.stop_range(r.minutes, r.drive)
    return min(low, len(r.places)), min(high, max(1, len(r.places)))


def _schema(low: int, high: int, spare: int = 0) -> dict:
    s = json.loads(json.dumps(_SCHEMA))
    s["properties"]["stops"].update(minItems=str(low), maxItems=str(high))
    if spare >= 3:
        s["properties"]["backups"].update(minItems="3", maxItems="4")
    return s


def _beside(p: R.Place, r: R.Research) -> str:
    """On a drive, which sight a place to eat is near."""
    sights = [q for q in r.places if not q.is_food]
    if not (r.drive and p.is_food and sights):
        return ""
    q = min(sights, key=lambda q: R.metres(p.lat, p.lng, q.lat, q.lng))
    return f" | {R.metres(p.lat, p.lng, q.lat, q.lng) / 1000:.1f} km from {q.id}"


def _food_quest(mode: str) -> bool:
    return (mode or "").strip().lower().startswith("food")


def needs_food_stop(r: R.Research, mode: str) -> bool:
    """The client's quick food stop: exactly one when there are 5 hours or more,
    except in Food Quest, where food is the point anyway."""
    return r.minutes >= 300 and not _food_quest(mode)


def _food_rule(r: R.Research, mode: str) -> str:
    if _food_quest(mode):
        return ("Food Quest: food is the purpose, so there is no separate quick food stop. At least half of the stops "
                "are places to eat or drink, each a different kind of food or drink.")
    if needs_food_stop(r, mode):
        return ("Include exactly one quick food stop: a place marked \"food or drink\" in the list, open when the user "
                "gets there, on the way with little detour, suited to the mood (comfort food when sad, tea or light "
                "refreshments when stressed, a local specialty when bored or curious, refreshments or dessert when "
                "romantic, something comfortable and convenient when tired). Its `minutes` is 15 to 40: 15-25 for a "
                "snack, tea or coffee, 25-40 for a quick meal. Put it where it fits the route best, for example between "
                "two main experiences. Never claim it serves a particular dish: nobody has checked its menu. No other "
                "stop is a place to eat or drink.")
    return "No stop needs to be a place to eat or drink; at most one may be."


def _food_check(r: R.Research, mode: str) -> str:
    if needs_food_stop(r, mode):
        return "Exactly one stop is the quick food stop, 15 to 40 minutes."
    return "" if _food_quest(mode) else "At most one stop is a place to eat or drink."


def _areas_text(r: R.Research, zones: dict, lat: float, lng: float) -> str:
    """Where each area is, and how far apart the areas are."""
    hop, _ = R.spread_limits(r.minutes)
    groups: dict = {}
    for p in r.places:
        groups.setdefault(zones[p.id], []).append(p)
    centre = {z: (sum(p.lat for p in ps) / len(ps), sum(p.lng for p in ps) / len(ps)) for z, ps in groups.items()}
    lines = ["## AREAS", "",
             f"Places in one area are a few minutes from each other. Choose all stops from one area, or from areas "
             f"less than about {hop} km apart, so the user does not spend the day in traffic. Prefer the area nearest "
             f"to the start when the places there are as good.", ""]
    for z, ps in groups.items():
        far = R.metres(lat, lng, *centre[z]) / 1000
        near = sorted((R.metres(*centre[z], *centre[o]) / 1000, o) for o in groups if o != z)
        close = ", ".join(f"{o} {km:.0f} km" for km, o in near if km <= hop * 1.5) or "none"
        lines.append(f"- Area {z}: {far:.0f} km from the start, {len(ps)} places ({', '.join(p.id for p in ps)}); "
                     f"areas near it: {close}")
    return "\n".join(lines)


def build_prompt(r: R.Research, *, lat: float, lng: float, location: str, mood: str, mode: str,
                 companions: str, time_available: str, retry: str = "") -> str:
    zones = R.areas(r.places)
    values = {
        "location": location, "now": r.now.strftime("%A %d %B %Y, ") + R.clock(r.now),
        "weather": r.weather.text + (" (the user wants indoor places only; do not say that it rains unless it does)" if R.indoors_only(mode)
                                       else "" if r.weather.wet else " (outdoor places are fine)" if r.weather.live or "told" in r.weather.text
                                       else " (mix indoor and outdoor places, and do not mention the weather in your text)"), "sunset": R.clock(r.sunset) if r.sunset else "none today",
        "time_available": time_available, "until": R.clock(r.until), "mood": mood, "mode": mode,
        "companions": companions, "transportation": ("by car: one drive out of the town and back to the start. Choose stops that follow each other, "
                           "in driving order. Nobody has checked the roads, so do not describe them"
                           if r.drive else "walking for short hops, otherwise by car or taxi"
                           + (". No drive out of the town is possible today, so do not call this a drive"
                              if mode.strip().lower() == "scenic drive" else "")),
        "near_rule": "close to one of the chosen stops" if r.drive else "close to the start",
        "stops": "%d to %d" % _stops(r),
        "radius": "35 km (Scenic Drive, approved)" if r.drive else "15 km",
        "food_rule": _food_rule(r, mode),
        "food_check": _food_check(r, mode),
        "food_quest_rule": (" In Food Quest several food stops are fine, each a different kind of food or drink."
                            if _food_quest(mode) else ""),
        "retry": retry,
        "places": "\n".join(R.describe(p, lat, lng, r.now, r.until) + _beside(p, r)
                            + (f" | area {zones[p.id]}" if not r.drive else "") for p in r.places),
        "areas": "" if r.drive else _areas_text(r, zones, lat, lng),
    }
    return re.sub(r"\{(\w+)\}", lambda m: str(values.get(m.group(1), m.group(0))),
                  _PROMPT.read_text(encoding="utf-8"))


async def _ask(prompt: str, api_key: str, stops: tuple = (1, 7), spare: int = 0) -> dict:
    body = {
        "contents": [{"role": "user", "parts": [{"text": prompt}]}],
        "generationConfig": {
            "thinkingConfig": {"thinkingBudget": 1024}, "temperature": 0.7, "maxOutputTokens": 6144,
            "responseMimeType": "application/json", "responseSchema": _schema(*stops, spare),
        },
    }
    last: Optional[Exception] = None
    async with httpx.AsyncClient(timeout=90.0) as client:
        for model in _MODELS:
            try:
                async with telemetry.track("gemini", f"discovery_itinerary:{model}", sku="gemini_flash_generate") as t:
                    resp = await client.post(
                        f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
                        json=body, headers={"x-goog-api-key": api_key})
                    t.upstream(resp)
                resp.raise_for_status()
                parts = resp.json()["candidates"][0]["content"]["parts"]
                answer = json.loads("".join(p.get("text", "") for p in parts if not p.get("thought")))
                if answer.get("stops"):
                    return answer
                last = ValueError("no stops")
            except (httpx.HTTPError, KeyError, IndexError, json.JSONDecodeError) as e:
                last = e
            logger.warning("Discovery %s failed: %s", model, type(last).__name__)
            await asyncio.sleep(1)
    raise ValueError(f"Gemini gave no plan: {type(last).__name__}")


def _clean(text) -> str:
    """The model's prose: one line, no links, no list ids, no brackets."""
    text = re.sub(r"https?://\S+", "", str(text or ""))
    text = re.sub(r"\s*[\(\[]\s*P\d+(?:\s*,\s*P\d+)*\s*[\)\]]|\bP\d+\b", "", text)
    text = text.replace("[[", "").replace("]]", "").replace("—", ", ").replace("*", "")
    return re.sub(r"\s+([,.!?])", r"\1", re.sub(r"\s+", " ", text)).strip().lstrip("#").strip()


# Nobody has checked how busy a place is, and Flash says it anyway.
_UNCHECKED = re.compile(r"\b(an?\s+)?(?:quiet|tranquil|peaceful|serene|uncrowded|calm)(?:,?\s+(?:and\s+)?(?:quiet|tranquil|peaceful|serene|calm))*,?\s+"
                        r"(?=(?!and\b|or\b|your\b|for\b|to\b|in\b|down\b|mind\b)([a-z]))", re.I)


_UNCHECKED_AND = re.compile(r"(\ban?\s+)(?:quiet|tranquil|peaceful|serene|uncrowded|calm)\s+and\s+(?=[b-df-hj-np-tv-z]\w+\s+\w)", re.I)


def _honest(text) -> str:
    """The prose without "quiet", "peaceful" and the like before a noun."""
    def swap(m):
        if not m.group(1):
            return ""
        article = "an " if m.group(2).lower() in "aeiou" else "a "
        return article.capitalize() if m.group(1)[0] == "A" else article
    text = _UNCHECKED_AND.sub(r"\1", _clean(text))
    # "comfortable, quiet places" and "warm and quiet places" lose the word, not the sense.
    # "spaces, quiet greenery" is a list and keeps its comma.
    _calm = r"(?:quiet|tranquil|peaceful|serene|uncrowded|calm)"
    text = re.sub(r"(\b(?:\w+(?:able|ible|ful|ive|ous|al|y|ing)|warm|soft|cool))(?:,|\s+and)\s+" + _calm + r"\s+(?=[a-z])",
                  r"\1 ", text, flags=re.I)
    text = re.sub(r",\s+" + _calm + r"\s+(?=[a-z])", ", ", text, flags=re.I)
    text = _UNCHECKED.sub(swap, text)
    return text[:1].upper() + text[1:]


def _took(minutes: int) -> str:
    h, m = divmod(int(minutes), 60)
    return f"{h} h {m} min" if h and m else (f"{h} hour" + ("s" if h > 1 else "")) if h else f"{m} min"


def _leg(leg: dict) -> str:
    far = f"{leg['m'] / 1000:.1f} km" if leg["m"] >= 1000 else f"{round(leg['m'], -1)} m"
    return f"about {leg['min']} min {'walk' if leg['mode'] == 'walk' else 'by car'} ({far})"


_SITUATIONS = {"rain": "🌧️ If it rains", "closure": "🚪 If a place is closed",
               "fatigue": "😴 If you get tired", "traffic": "🚗 If traffic is bad"}


_SAYS_INDOOR = re.compile(r"\bindoors?\b|under (a )?(cover|roof)|\bcovered\b", re.I)


def _rain_proof(p: Optional[R.Place], used: set) -> bool:
    return bool(p) and p.id not in used and (p.is_indoor or p.is_food and "rooftop" not in f"{p.name} {p.summary}".lower())


_SOCIAL = {"instagram.com", "facebook.com", "m.facebook.com", "fb.com", "tiktok.com", "x.com", "twitter.com", "linktr.ee",
           "wa.me", "api.whatsapp.com", "youtube.com", "linkedin.com", "threads.net", "t.me", "pinterest.com"}


def _social(url: str) -> bool:
    """A social page is someone's profile, not an official website (client, 2026-12-22)."""
    from urllib.parse import urlparse
    return (urlparse(url).hostname or "").removeprefix("www.") in _SOCIAL


def _name(p: R.Place, links: bool, title: bool = False) -> str:
    """Older apps open [[Name]] on our own map. Apps with links get Google Maps
    instead: a stop's title is plain (its Google Maps line is just below), any
    other place opens in Google Maps (client, 2026-12-22)."""
    if not links:
        return f"[[{p.name}]]"
    clean = p.name.replace("[", "(").replace("]", ")")
    return clean if title else f"[{clean}]({_map_url(p)})"


def _map_url(p: R.Place) -> str:
    """A Google Maps link that carries the place's position: the app opens it on
    our own map, so the user stays in the app (2026-12-22); anywhere else it
    still opens Google Maps at the place."""
    url = f"https://www.google.com/maps/search/?api=1&query={p.lat:.6f},{p.lng:.6f}"
    return url + (f"&query_place_id={p.google_id}" if p.google_id else "")


def _site_name(url: str) -> str:
    """"https://www.example.com/en/?utm=x" → "example.com"; a social page keeps its name."""
    from urllib.parse import urlparse
    u = urlparse(url)
    host = (u.hostname or "").removeprefix("www.")
    first = next((x for x in u.path.split("/") if x), "")
    return f"{host}/{first}" if host in _SOCIAL and first else host or url


_GENERIC_FOOD = {"restaurant", "cafe", "coffee_shop", "food", "bar", "meal_takeaway", "fast_food_restaurant",
                 "food_court", "diner", "bistro", "brunch_restaurant", "breakfast_restaurant", "family_restaurant"}


def _specialty(p: R.Place) -> str:
    """What Google says the kitchen is ("Seafood restaurant"), or nothing."""
    t = next((t for t in p.types if t.endswith(("_restaurant", "_shop", "_bakery")) and t not in _GENERIC_FOOD), "")
    return t.replace("_", " ").capitalize()


def render(a: dict, r: R.Research, stops: list, legs: list, times: list, *, links: bool,
           food_stop: bool = False) -> str:
    by_id = {p.id: p for p in r.places}
    texts = {s["id"]: s for s in a["stops"]}
    used = {p.id for p, _ in stops}
    quick = next((p for p, _ in stops if p.is_food), None) if food_stop else None
    out = ["# 🌟 Today's Discovery", "", f"**{_honest(a.get('title'))}**", "", _honest(a.get("intro")), "",
           "## Your Experience Mix", ""]
    out += [f"* {'Quick food stop' if p is quick else p.kind}" for p, _ in stops]
    out += ["", "## Your Journey", ""]
    for i, ((p, _), leg, (arrive, stay)) in enumerate(zip(stops, legs, times), 1):
        s = texts[p.id]
        out += [f"### **Stop {i}: {'🍽️ ' if p is quick else ''}{_name(p, links, title=True)}**",
                f"* **Arrival:** {R.clock(arrive)}",
                f"* **Time to Spend:** {_took(stay)}",
                f"* **Travel from {'Start' if i == 1 else 'Previous Stop'}:** {_leg(leg)}",
                f"* **Mood Connection:** {_honest(s.get('mood_connection'))}",
                f"* **Experience Category:** {p.kind}"]
        if p.is_food and _specialty(p):
            out.append(f"* **Food Specialty:** {_specialty(p)} (Google Maps category)")
        for key, label in (("why_category", "Why This Stop" if p is quick else "Why This Category"),
                           ("unique", "Unique Experience"), ("experience", "Experience")):
            if _clean(s.get(key)):
                out.append(f"* **{label}:** {_honest(s[key])}")
        if p.summary and _clean(s.get("dont_miss")):      # with no facts a tip is only filler
            out.append(f"* **Don't Miss:** {_honest(s['dont_miss'])}")
        food = by_id.get(s.get("food_id"))
        if food and food.is_food and food.id not in used and R.metres(p.lat, p.lng, food.lat, food.lng) <= 2500 \
                and (food.hours is None or any(x <= arrive and y >= arrive for x, y in food.hours)):
            out.append(f"* **Nearby Food/Coffee:** {_name(food, links)}")
        out.append(f"* **Opening Status:** {R.hours_text(p, arrive)}")
        if p.address:
            out.append(f"* **Location:** {p.address}")
        if links:
            out.append(f"* **Google Maps:** [Open in Google Maps]({_map_url(p)})")
        site = p.website if p.website.startswith("http") and not _social(p.website) else ""
        if site:
            out.append(f"* **Official Website:** " + (f"[{_site_name(site)}]({site.replace(')', '%29')})" if links
                                                      else _site_name(site)))
        out.append("* **Research Sources:** Google Maps listing (name, address, hours, category)"
                   + (", official website" if site else ""))
        out.append("")

    metres = sum(l["m"] for l in legs)
    out += ["## Before You Go", ""]
    if quick:
        stay = next(t for (p, _), t in zip(stops, times) if p is quick)[1]
        out += [f"* 🍽️ **Quick Food Stop:** {_name(quick, links)}" + (f", {_specialty(quick).lower()}" if _specialty(quick) else ""),
                f"* ⏱️ **Recommended Food Break:** {_took(stay)}"]
    elif food_stop:
        out.append("* 🍽️ **Quick Food Stop:** we could not find a checked place to eat on this route that is open in time")
    if _clean(a.get("must_try_food")):
        out.append(f"* 🍽️ **Must-Try Food:** {_clean(a['must_try_food'])}")
    def on_the_way(key):
        q = by_id.get(a.get(key))
        return q if q and any(R.metres(q.lat, q.lng, p.lat, p.lng) <= 3000 for p, _ in stops) else None

    coffee, photo, dusk = (on_the_way(k) for k in ("coffee_id", "photo_id", "sunset_id"))
    if coffee and coffee.is_food:
        out.append(f"* ☕ **Coffee:** {_name(coffee, links)}")
    if photo and not photo.is_food:
        out.append(f"* 📸 **Photo Spot:** {_name(photo, links)}")
    if (dusk and dusk.is_outdoor and r.sunset and r.now < r.sunset < r.until and not r.weather.wet
            and (dusk.hours is None or any(x <= r.sunset < y for x, y in dusk.hours))):
        out.append(f"* 🌅 **Sunset:** {_name(dusk, links)}, sunset is about {R.clock(r.sunset)}")
    if r.drive:
        out.append(f"* 🏁 **Drive Back to Start:** {_leg(legs[-1])}")
    out += [f"* 🚗 **Total Route Distance:** about {metres / 1000:.1f} km" + (", with the way back" if r.drive else ""),
            f"* ⏳ **Total Travel Time:** about {_took(sum(l['min'] for l in legs))}, traffic can change it",
            f"* 🌦️ **Weather:** {r.weather.text}", ""]

    backups, seen = [], set()
    asked = sorted(a.get("backups") or [], key=lambda b: str(b.get("situation") or "").strip().lower() != "rain")
    if not any(_rain_proof(by_id.get(b.get("id")), used) for b in asked[:1] if str(b.get("situation") or "").strip().lower() == "rain"):
        dry = min((p for p in r.places if _rain_proof(p, used)), default=None, key=lambda p: (
            p.is_food, min(R.metres(p.lat, p.lng, q.lat, q.lng) for q, _ in stops) > 5000, -R.fame(p)))
        asked = [b for b in asked if str(b.get("situation") or "").strip().lower() != "rain"]
        if dry:
            asked.insert(0, {"situation": "rain", "id": dry.id, "why": "It is indoors, so you can stay dry."})
    for b in asked:
        p, kind = by_id.get(b.get("id")), str(b.get("situation") or "").strip().lower()
        if not p or p.id in used or p.id in seen or kind not in _SITUATIONS or kind in seen:
            continue
        seen.update((p.id, kind))
        why = _honest(b.get("why"))
        if not p.is_indoor and _SAYS_INDOOR.search(why):
            why = "You can sit down and eat or drink here." if p.is_food else "You can go here instead."
        backups.append(f"* **{_SITUATIONS[kind]}:** {_name(p, links)}. {why}")
    if backups:
        out += ["## Backup Plan", "", *backups, ""]
    if _clean(a.get("final_note")):
        out.append(f"*{_clean(a['final_note'])}*")
    note = "Opening hours and places: Google Maps."
    if r.weather.live:
        note += " Weather: MET Norway."
    out += ["", note]
    return "\n".join(out).strip()


def _same_kind(p: R.Place, q: R.Place, mode: str) -> bool:
    if p.kind != q.kind or p.kind == R.SIGHTS:
        return False
    # In Food Quest food is the point: two places are the same only when Google
    # calls their kitchens the same.
    return not (p.is_food and _food_quest(mode)) or (p.types[:1] == q.types[:1])


def pick(answer: dict, r: R.Research, mode: str, start: Optional[tuple] = None) -> tuple:
    """The model's stops as (place, minutes), and what is wrong with them."""
    by_id = {p.id: p for p in r.places}
    chosen, seen = [], set()
    for s in answer.get("stops", [])[:7]:
        p = by_id.get(s.get("id"))
        if p and p.id not in seen:
            seen.add(p.id)
            m = max(20, min(180, int(s.get("minutes") or 45)))
            if p.is_food and needs_food_stop(r, mode):
                m = max(15, min(40, m))
            chosen.append((p, m))
    problems = []
    for i, (p, _) in enumerate(chosen):
        twin = next((q for q, _ in chosen[:i] if _same_kind(p, q, mode)), None)
        if twin:
            problems.append(f"{p.id} ({p.name}) is the same kind of place as {twin.id} ({twin.name}): {p.kind}.")
    food = [p for p, _ in chosen if p.is_food]
    if needs_food_stop(r, mode) and not food and any(q.is_food for q in r.places):
        problems.append("There is no quick food stop.")
    if start and not r.drive and len(chosen) > 1:
        hop, whole = R.spread_limits(r.minutes)
        order, longest, total = R.spread(chosen, r, start)
        if longest > hop or total > whole:
            problems.append(f"The stops are too far apart: about {total:.0f} km of road between them, up to "
                            f"{longest:.0f} km between two stops. Choose stops from one area or from neighbouring "
                            f"areas, at most about {hop} km apart and {whole} km in all.")
    return chosen, problems


def keep_close(chosen: list, r: R.Research, start: tuple, food_stop: bool) -> list:
    """Drops the stop that saves the most road until the plan is compact. The
    one place to eat stays when the user needs a food stop."""
    hop, whole = R.spread_limits(r.minutes)
    chosen = list(chosen)
    while len(chosen) > R.fewest_stops(r.minutes):
        _, longest, total = R.spread(chosen, r, start)
        if longest <= hop and total <= whole:
            break
        keep_food = food_stop and sum(p.is_food for p, _ in chosen) == 1
        options = [i for i, (p, _) in enumerate(chosen) if not (keep_food and p.is_food)] or list(range(len(chosen)))
        drop = min(options, key=lambda i: R.spread(chosen[:i] + chosen[i + 1:], r, start)[2])
        chosen.pop(drop)
    return chosen


def keep_different(chosen: list, mode: str, food_stop: bool) -> list:
    """No two stops of the same kind: the first one stays, the later one goes."""
    out = []
    for p, m in chosen:
        if not any(_same_kind(p, q, mode) for q, _ in out):
            out.append((p, m))
    return out


async def write_plan(*, location: str, lat: float, lng: float, mood: str, mode: str, companions: str,
                     time_available: str, user_weather: str, gemini_key: str, google_key: str,
                     links: bool = False, trace: Optional[dict] = None, country: Optional[str] = None,
                     drive: bool = True) -> str:
    mood = R.OLD_MOODS.get((mood or "").strip().lower(), mood)
    if not lat and not lng:
        raise NothingOpen("no location")       # the app sends 0, 0 when it has none
    r = await R.collect(lat=lat, lng=lng, mood=mood, mode=mode, time_available=time_available,
                        user_weather=user_weather, api_key=google_key, country=country, drive=drive)
    if not r.places:
        raise NothingOpen("no open place found")
    kw = dict(lat=lat, lng=lng, location=location, mood=mood, mode=mode, companions=companions,
              time_available=time_available)
    answer = await _ask(build_prompt(r, **kw), gemini_key, _stops(r), len(r.places) - _stops(r)[1])
    start = (lat, lng)
    chosen, problems = pick(answer, r, mode, start)
    if problems:          # once more, told what was wrong; then the server drops what still is
        logger.info("Discovery plan asked again: %s", " ".join(problems))
        retry = ("9. Your first answer had these problems; fix them: " + " ".join(problems)
                 + " Use other places from the list, of a different category, or fewer stops.")
        again = await _ask(build_prompt(r, retry=retry, **kw), gemini_key, _stops(r), len(r.places) - _stops(r)[1])
        chosen2, problems2 = pick(again, r, mode, start)
        if len(problems2) <= len(problems) and chosen2:
            answer, chosen = again, chosen2
    chosen = keep_different(chosen, mode, needs_food_stop(r, mode))
    if not r.drive:
        chosen = keep_close(chosen, r, start, needs_food_stop(r, mode))
    stops, legs, times = await R.plan_route(chosen, r, lat, lng, google_key)
    if trace is not None:
        trace.update(research=r, answer=answer, chosen=chosen, stops=stops)
    if r.drive and not stops:
        # No road there and back in the time: the sights nearer by, then.
        logger.info("Discovery drive not possible, using the usual plan")
        return await write_plan(location=location, lat=lat, lng=lng, mood=mood, mode=mode, companions=companions,
                                time_available=time_available, user_weather=user_weather, gemini_key=gemini_key,
                                google_key=google_key, links=links, trace=trace, drive=False)
    if not stops:
        raise NothingOpen("no chosen place can be visited in time")
    return render(answer, r, stops, legs, times, links=links, food_stop=needs_food_stop(r, mode))
