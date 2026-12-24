"""Where Should I Go Today? from real data: the client's master prompt chooses
from the places discovery_research found, and this module writes the page.

Place names, times, travel, opening status, addresses and links are all filled
in here, never by the model, so it cannot make one up.
"""
from __future__ import annotations

import asyncio
import dataclasses
import json
import logging
import math
import re
from datetime import timedelta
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
# No "food or coffee nearby" on each stop: the plan has its own food stop (client, 2026-12-22).
_STOP = {
    "type": "OBJECT",
    "properties": {"id": _S, "minutes": {"type": "INTEGER"}, "mood_connection": _S, "why_category": _S,
                   "unique": _S, "experience": _S, "dont_miss": _S},
    "required": ["id", "minutes", "mood_connection", "why_category", "unique", "experience", "dont_miss"],
    "propertyOrdering": ["id", "minutes", "mood_connection", "why_category", "unique", "experience", "dont_miss"]}
_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "title": _S, "intro": _S,
        "stops": {"type": "ARRAY", "items": _STOP},
        # Ready to add when the plan would end early (client, 2026-12-22: "5 hours" was 2.5).
        "reserves": {"type": "ARRAY", "items": _STOP, "maxItems": "3"},
        "must_try_food": _S, "coffee_id": _S, "photo_id": _S, "sunset_id": _S,
        "backups": {"type": "ARRAY", "items": {
            "type": "OBJECT", "properties": {"situation": _S, "id": _S, "why": _S},
            "required": ["situation", "id", "why"]}},
        "final_note": _S,
    },
    "required": ["title", "intro", "stops", "reserves", "must_try_food", "coffee_id", "photo_id", "sunset_id",
                 "backups", "final_note"],
    "propertyOrdering": ["title", "intro", "stops", "reserves", "must_try_food", "coffee_id", "photo_id", "sunset_id",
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
    """Which sight a place to eat is near: the model put Kottuvally's food stop
    18 km of road from the beach it went with (2026-12-22)."""
    sights = [q for q in r.places if not q.is_food]
    if not (p.is_food and sights):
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
                 companions: str, time_available: str, retry: str = "", adding: Optional[tuple] = None) -> str:
    """`adding`: (fewest, most) stops to add to a plan already made, from what is left in `r`."""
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
        "stops": "%d to %d" % (adding or _stops(r)),
        "radius": "35 km (Scenic Drive, approved)" if r.drive else "15 km",
        "food_rule": _food_rule(r, mode) if not adding or _food_quest(mode) else
        "The plan already has its food stop: no stop is a place to eat or drink.",
        "food_check": _food_check(r, mode) if not adding or _food_quest(mode) else "None is a place to eat or drink.",
        "food_quest_rule": (" In Food Quest several food stops are fine, each a different kind of food or drink."
                            if _food_quest(mode) else ""),
        "reserve_rule": "" if _food_quest(mode) else ", and not places to eat or drink",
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


_UNCHECKED_AND = re.compile(r"(\ban?\s+)(?:quiet|tranquil|peaceful|serene|uncrowded|calm)\s+and\s+(?=[b-df-hj-np-tv-z][\w-]+\s+\w)", re.I)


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


def _rating(p: R.Place) -> str:
    return f"{p.rating:.1f} ({p.reviews:,} review{'s' if p.reviews != 1 else ''})" if p.rating and p.reviews else ""


def _span(arrive, stay) -> str:
    return f"{R.clock(arrive)} – {R.clock(arrive + timedelta(minutes=stay))}"


# Every stop has a "Don't Miss" (client, 2026-12-24). When the model has none, a
# plain tip for that kind of place, which claims nothing about the place itself.
_TIPS = {
    R.FOOD_KIND: "Ask the staff what they would recommend.",
    "Scenic viewpoints and waterfronts": "Take a little time to watch the water and the landscape around it.",
    "Nature and greenery": "Walk slowly and stop for a few minutes to look around.",
    "Historical and heritage exploration": "Look closely at the old details of the place.",
    "Museums and cultural discovery": "Ask at the entrance which part is the highlight.",
    "Art and galleries": "Choose one work and spend a few minutes with it.",
    "Animals and aquariums": "Spend a few minutes watching the animals up close.",
    "Books and libraries": "Browse a shelf you would not usually pick.",
}
_TIP = "Take a few minutes to look around before you move on."


def render(a: dict, r: R.Research, stops: list, legs: list, times: list, *, links: bool,
           food_stop: bool = False, time_available: str = "") -> str:
    by_id = {p.id: p for p in r.places}
    texts = {s.get("id"): s for s in list(a.get("reserves") or []) + list(a["stops"])}
    texts.update(a.get("server_texts") or {})
    used = {p.id for p, _ in stops}
    quick = next((p for p, _ in stops if p.is_food), None) if food_stop else None
    dinner = bool(quick) and stops[-1][0] is quick and _is_dinner(times[-1])
    out = ["# 🌟 Today's Discovery", "", f"**{_honest(a.get('title'))}**", "", _honest(a.get("intro")), "",
           "## Your Experience Mix", ""]
    out += [f"* {('Dinner' if dinner else 'Quick food stop') if p is quick else p.kind}" for p, _ in stops]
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
        tip = _honest(s.get("dont_miss")) if _clean(s.get("dont_miss")) else ""
        out.append(f"* **Don't Miss:** {tip or _TIPS.get(p.kind, _TIP)}")
        out.append(f"* **Opening Status:** {R.hours_text(p, arrive)}")
        if _rating(p):
            out.append(f"* **Google Rating:** {_rating(p)}")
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
    out += ["## Your Timetable", ""]
    for i, ((p, _), (arrive, stay)) in enumerate(zip(stops, times), 1):
        out.append(f"* **{_span(arrive, stay)}:** {'🍽️ ' if p is quick else ''}{p.name.replace('[', '(').replace(']', ')')}")
    end = times[-1][0] + timedelta(minutes=times[-1][1]) + (timedelta(minutes=legs[-1]["min"]) if r.drive else timedelta())
    if r.drive:
        out.append(f"* **{R.clock(end)}:** back at the start")
    if time_available:
        out.append(f"* ⏰ **Time Available:** {time_available}, until about {R.clock(r.until)}")
    if r.until - end > timedelta(minutes=FILL_GAP):
        out.append(f"* 🌙 **After {R.clock(end)}:** free time. The other places we checked near this route are "
                   f"closed or too dark to enjoy by then.")
    out += ["", "## Before You Go", ""]
    if quick:
        stay = next(t for (p, _), t in zip(stops, times) if p is quick)[1]
        out += [f"* 🍽️ **{'Dinner' if dinner else 'Quick Food Stop'}:** {_name(quick, links)}"
                + (f", {_specialty(quick).lower()}" if _specialty(quick) else ""),
                f"* ⏱️ **{'Time for Dinner' if dinner else 'Recommended Food Break'}:** {_took(stay)}"]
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
        out.append(f"*{_honest(a['final_note'])}*")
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


FOOD_NEAR_KM = 3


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
            chosen.append((p, max(m, p.min_stay)))
    problems = []
    for i, (p, _) in enumerate(chosen):
        twin = next((q for q, _ in chosen[:i] if _same_kind(p, q, mode)), None)
        if twin:
            problems.append(f"{p.id} ({p.name}) is the same kind of place as {twin.id} ({twin.name}): {p.kind}.")
    food = [p for p, _ in chosen if p.is_food]
    if needs_food_stop(r, mode) and not food and any(q.is_food for q in r.places):
        problems.append("There is no quick food stop.")
    sights = [q for q, _ in chosen if not q.is_food]
    if needs_food_stop(r, mode) and len(food) == 1 and sights and not r.drive:
        near = min(R.metres(food[0].lat, food[0].lng, q.lat, q.lng) for q in sights) / 1000
        if near > FOOD_NEAR_KM:      # Kottuvally's dinner was 19 km of road from its beach (2026-12-22)
            problems.append(f"{food[0].id} ({food[0].name}), the quick food stop, is {near:.0f} km from every other "
                            f"stop. Choose a place to eat within about {FOOD_NEAR_KM} km of the stop before or after it.")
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
        # The least known of the stops whose loss makes the plan compact, not the
        # best beach just because it is the furthest (Kottuvally, 2026-12-22).
        enough = [i for i in options
                  if (lambda sp: sp[1] <= hop and sp[2] <= whole)(R.spread(chosen[:i] + chosen[i + 1:], r, start))]
        drop = min(enough, key=lambda i: R.fame(chosen[i][0])) if enough else \
            min(options, key=lambda i: R.spread(chosen[:i] + chosen[i + 1:], r, start)[2])
        chosen.pop(drop)
    return chosen


FILL_GAP = 45          # minutes left at the end that are worth filling
MAX_STAY = 120         # a stay is never stretched past this, nor past twice the model's own


def _end(times: list, legs: list, r: R.Research):
    arrive, stay = times[-1]
    return arrive + timedelta(minutes=stay) + (timedelta(minutes=legs[-1]["min"]) if r.drive else timedelta())


def reserves_of(answer: dict, r: R.Research, mode: str) -> list:
    """The model's spare stops as (place, minutes): never a second place to eat
    when the plan has its one quick food stop."""
    by_id = {p.id: p for p in r.places}
    out = []
    for s in answer.get("reserves") or []:
        p = by_id.get(s.get("id"))
        if p and (not p.is_food or _food_quest(mode)) and p not in [q for q, _ in out]:
            out.append((p, max(20, min(180, int(s.get("minutes") or 45)))))
    return out


def _dark(stops: list, times: list, r: R.Research) -> float:
    """Minutes spent outdoors well after sunset: a longer stay must not add any,
    there or by pushing the next park later."""
    if not r.sunset:
        return 0
    total = 0.0
    for (p, _), (a, m) in zip(stops, times):
        # A bridge or a square is open air too: London's bridge grew to 1.5 hours at night.
        light = R.last_light(p, r.sunset) if p.is_outdoor else \
            None if p.is_indoor or p.is_food else r.sunset + timedelta(minutes=30)
        if light:
            total += max(0.0, (a + timedelta(minutes=m) - max(a, light)).total_seconds() / 60)
    return total


def stretch(stops: list, legs: list, times: list, r: R.Research) -> tuple:
    """Longer stays where the plan ends early: never a quick food stop, never
    past closing, and nobody stays in a park long after dark."""
    stops, base = list(stops), [m for _, m in stops]
    stuck: set = set()
    while r.until - _end(times, legs, r) > timedelta(minutes=20) and len(stuck) < len(stops):
        i = min((i for i in range(len(stops)) if i not in stuck), key=lambda i: times[i][1])
        p, m = stops[i]
        cap = max(base[i], min(MAX_STAY, base[i] * 2))
        trial = stops[:i] + [(p, m + 15)] + stops[i + 1:]
        new, bad = R.schedule(trial, legs, r)
        late = bad is None and _dark(trial, new, r) > _dark(stops, times, r)
        quick_food = p.is_food and not all(q.is_food for q, _ in stops)     # Food Quest meals may grow
        unknown = p.hours is None and not p.is_outdoor                       # maybe it closes soon
        shorter = bad is None and any(b[1] < a[1] for a, b in zip(times, new))     # not at a later stop's cost
        if quick_food or unknown or m + 15 > cap or bad is not None or late or shorter \
                or new[i][1] <= times[i][1] or _end(new, legs, r) > r.until:
            stuck.add(i)
            continue
        stops, times = trial, new
    return stops, times


async def fill_time(stops: list, legs: list, times: list, reserves: list, r: R.Research, start: tuple,
                    key: str, mode: str, food_stop: bool) -> tuple:
    """The client chose 5 hours and got 2.5 (Kottuvally, 2026-12-22): when a
    plan would end early, the model's spare stops go in where they fit, then
    the stays grow."""
    if not stops:
        return stops, legs, times
    asked = 0
    hop, whole = R.spread_limits(r.minutes)
    for cand in reserves:
        if r.drive or r.until - _end(times, legs, r) <= timedelta(minutes=FILL_GAP) or len(stops) >= 7 or asked >= 2:
            break
        p = cand[0]
        if p in [q for q, _ in stops] or any(_same_kind(p, q, mode) for q, _ in stops) \
                or (p.is_food and food_stop and any(q.is_food for q, _ in stops)):
            continue
        order, longest, total = R.spread(stops + [cand], r, start)
        if longest > hop or total > whole:
            continue
        pts = R._points(order, start, r)
        guess = [R.estimate_leg(a, b) for a, b in zip(pts, pts[1:])]
        if R.schedule(order, guess, r)[1] is not None:
            continue
        real, asked = await R.route_legs(pts, key), asked + 1
        new, bad = R.schedule(order, real or guess, r)
        if bad is None and _end(new, real or guess, r) > _end(times, legs, r):
            stops, legs, times = order, real or guess, new
    stops, times = stretch(stops, legs, times, r)
    return stops, legs, times


# ── The food stop where it belongs ───────────────────────────────────────────

DINNER_FROM, DINNER_TILL = 18, 22     # local hours: a plan that runs on past six may end with dinner
DINNER_AFTER = 14                     # only when the plan starts in the afternoon: never a lunch lost
DINNER_STAYS = (60, 45, 30)
FOOD_SEARCH = "popular local restaurant or cafe"
_DRINKS = re.compile(r"\b(bar|pub|toddy|brewery|tavern|lounge|wine|beer)\b", re.I)


def _is_dinner(time: tuple) -> bool:
    arrive, stay = time
    return DINNER_FROM <= arrive.hour < DINNER_TILL and stay > 40


def _km(p: R.Place, q: R.Place) -> float:
    return R.metres(p.lat, p.lng, q.lat, q.lng) / 1000


def _good_food(p: R.Place, mood: str, mode: str) -> bool:
    if not p.is_food or p.rating < 4.0 or p.reviews < 30:
        return False
    drinks = bool(set(p.types[:1]) & {"bar", "pub", "night_club"})
    if (mood or "").strip().lower() in R._LOW_MOODS and (drinks or _DRINKS.search(p.name)):
        return False
    return not ((mode or "").strip().lower().startswith("family") and (p.children is False or drinks))


async def _foods_near(anchors: list, r: R.Research, start: tuple, key: str, mood: str, mode: str,
                      searched: dict) -> list:
    """Good places to eat within FOOD_NEAR_KM of a stop, best first: from the
    list, else from one Google search by the first stop (the list's places to
    eat were all found around the start)."""
    def near(places):
        out = [(p, min(_km(p, a) for a in anchors)) for p in places if _good_food(p, mood, mode)]
        out = [(p, km) for p, km in out if km <= FOOD_NEAR_KM]
        return [p for p, km in sorted(out, key=lambda x: -(x[0].rating * 10 + min(math.log10(x[0].reviews + 1), 3.5) * 4
                                                             - x[1] * 3))]
    found = near(r.places)
    if found or searched.get("done"):
        return found
    searched["done"] = True
    a = anchors[0]
    try:
        raws = await R._search(FOOD_SEARCH, a.lat, a.lng, FOOD_NEAR_KM * 1000, key)
    except Exception as e:
        logger.warning("Discovery food search failed: %s", type(e).__name__)
        return []
    low = (mood or "").strip().lower() in R._LOW_MOODS
    known = {p.google_id: p for p in r.places}
    return near([known.get(p.google_id, p) for p in R._group(raws, FOOD_SEARCH, start[0], start[1], r.now, low)])


def _fits(order: list, r: R.Research, start: tuple) -> Optional[list]:
    pts = R._points(order, start, r)
    times, bad = R.schedule(order, [R.estimate_leg(a, b) for a, b in zip(pts, pts[1:])], r)
    return times if bad is None else None


async def place_food(stops: list, legs: list, times: list, r: R.Research, start: tuple, key: str,
                     mood: str, mode: str) -> tuple:
    """The one quick food stop where it belongs, as the model often puts it
    wrong: Kottuvally's was 8 km from every other stop and the day ended 72
    minutes early (2026-12-22); Dubai's full day had none. An afternoon plan
    that runs on into the evening ends with dinner by its last stop. Returns
    the plan and the place to eat it now has, when that changed."""
    same = (stops, legs, times, None)
    if not needs_food_stop(r, mode) or r.drive or not stops:
        return same
    sights = [(p, m) for p, m in stops if not p.is_food]
    food = next(((p, m) for p, m in stops if p.is_food), None)
    if not sights:
        return same
    searched, end, google = {}, _end(times, legs, r), [0]
    i = stops.index(food) if food else 0
    around = [stops[j][0] for j in (i - 1, i + 1) if 0 <= j < len(stops)] if food else []
    far = bool(around) and min(_km(food[0], q) for q in around) > FOOD_NEAR_KM

    async def routed(order):
        # Two tries for dinner leave one for swapping a far food stop (Kottuvally, 2026-12-24).
        if google[0] >= 3:
            return None
        google[0] += 1
        pts = R._points(order, start, r)
        real = await R.route_legs(pts, key)
        new, bad = R.schedule(order, real or [R.estimate_leg(a, b) for a, b in zip(pts, pts[1:])], r)
        return (order, real or [R.estimate_leg(a, b) for a, b in zip(pts, pts[1:])], new) if bad is None else None

    def take(q):
        if q not in r.places:
            q.id = f"P{len(r.places) + 1}"
            r.places.append(q)
        return q

    # Evening: the time runs on after the sights, so the day ends with dinner near the last one.
    if r.until - end > timedelta(minutes=FILL_GAP) and r.now.hour >= DINNER_AFTER and len(sights) < 7 \
            and _fits(sights, r, start):
        for q in (await _foods_near([sights[-1][0]], r, start, key, mood, mode, searched))[:2]:
            for stay in DINNER_STAYS:
                t = _fits(sights + [(q, stay)], r, start)
                if t and _is_dinner(t[-1]) and t[-1][1] == stay:
                    got = await routed(sights + [(q, stay)])
                    # A far food stop makes the day look longer only by its drive: Kottuvally's
                    # dinner by the beach was turned down for ending 5 minutes before a café 19 km
                    # away (2026-12-24).
                    if got and _is_dinner(got[2][-1]) and (far or _end(got[2], got[1], r) >= end):
                        return (*got, take(q))
                    break
    # A missing food stop, or one far from the stops around it: the best place
    # to eat near them, in the middle of the plan if it fits there.
    if food:
        if not far:
            return same
    elif len(sights) >= 7:
        weakest = min(range(1, len(sights)), key=lambda j: R.fame(sights[j][0]))
        sights = sights[:weakest] + sights[weakest + 1:]
    stay = food[1] if food else 30
    for k in sorted(range(1, len(sights) + 1), key=lambda k: abs(k - len(sights) / 2)):
        anchors = [sights[k - 1][0]] + ([sights[k][0]] if k < len(sights) else [])
        for q in (await _foods_near(anchors, r, start, key, mood, mode, searched))[:2]:
            order = sights[:k] + [(q, stay)] + sights[k:]
            if _fits(order, r, start):
                got = await routed(order)
                if got:
                    return (*got, take(q))
                if google[0] >= 3:
                    return same
    return same


def _food_text(p: R.Place, dinner: bool) -> dict:
    """What the page says about a place to eat the server chose: nobody has
    checked its menu, so nothing about its food."""
    return {"id": p.id,
            "mood_connection": "A sit-down meal to end the day without hurrying." if dinner
            else "A short sit-down break to eat and rest.",
            "why_category": "It is close to your last stop, so there is no long drive to eat." if dinner
            else "It is close to the stops around it, so there is no detour.",
            "unique": "Your dinner stop, close to where the day ends." if dinner
            else "The one sit-down meal on your route.",
            "experience": "Sit down for dinner before you head back." if dinner
            else "Sit down for a quick meal or a snack.",
            "dont_miss": _TIPS[R.FOOD_KIND]}


def keep_different(chosen: list, mode: str, food_stop: bool) -> list:
    """No two stops of the same kind: the first one stays, the later one goes."""
    out = []
    for p, m in chosen:
        if not any(_same_kind(p, q, mode) for q, _ in out):
            out.append((p, m))
    return out


ASK_MORE_GAP = 60


async def _ask_more(stops: list, times: list, legs: list, r: R.Research, key: str, kw: dict, mode: str) -> Optional[dict]:
    """Once, places to add after a plan that ends early; None when that fails."""
    end = _end(times, legs, r)
    plan = ", ".join(f"{p.id} ({p.name}, {R.clock(a)}-{R.clock(a + timedelta(minutes=m))})"
                     for (p, _), (a, m) in zip(stops, times))
    used = {p.id for p, _ in stops}

    def could_fit(p: R.Place) -> bool:
        dark = r.sunset is not None and end > r.sunset
        return (p.id not in used and not any(_same_kind(p, q, mode) for q, _ in stops)
                and (not p.is_food or _food_quest(mode)) and not (p.is_outdoor and dark)
                and R.open_span(p, end, r.until) is not None)
    # Only places that could still fit: asked with the plan's own, the model gave
    # them again; with the rest, two more museums after a museum (London).
    rest = dataclasses.replace(r, places=[p for p in r.places if could_fit(p)])
    left = len(rest.places)
    if not left:
        return None
    retry = (f"10. A plan has been made: {plan}. It ends at {R.clock(end)}, but the user has until about "
             f"{R.clock(r.until)}. Answer with 1 to 3 NEW stops only, from the list, to come after these: open "
             f"after {R.clock(end)}, near the last stop, of categories the plan does not have yet"
             + ("" if _food_quest(mode) else ", and not places to eat or drink (the plan has its food stop)")
             + ". Outdoor places only if they are before sunset. If no place in the list fits, give one stop anyway: "
               "the best of them; the server will check it.")
    try:
        more = await _ask(build_prompt(rest, retry=retry, adding=(1, min(3, left)), **kw), key, (1, min(3, left)))
    except ValueError:
        return None
    more["stops"] = [x for x in more.get("stops") or [] if x.get("id") not in used]
    return more if more["stops"] else None


def _fixed(chosen: list, r: R.Research, start: tuple, mode: str) -> list:
    """The stops with repeats dropped and, in town, kept close together."""
    chosen = keep_different(chosen, mode, needs_food_stop(r, mode))
    return chosen if r.drive else keep_close(chosen, r, start, needs_food_stop(r, mode))


def _fills(chosen: list, r: R.Research, start: tuple, mode: str) -> int:
    return R.covered(R.feasible(_fixed(chosen, r, start, mode), r, start), r, start) if chosen else 0


async def write_plan(*, location: str, lat: float, lng: float, mood: str, mode: str, companions: str,
                     time_available: str, user_weather: str, gemini_key: str, google_key: str,
                     links: bool = False, trace: Optional[dict] = None, country: Optional[str] = None,
                     drive: bool = True) -> str:
    mood = R.OLD_MOODS.get((mood or "").strip().lower(), mood)
    if not lat and not lng:
        raise NothingOpen("no location")       # the app sends 0, 0 when it has none
    r = await R.collect(lat=lat, lng=lng, mood=mood, mode=mode, time_available=time_available,
                        user_weather=user_weather, api_key=google_key, country=country, drive=drive,
                        companions=companions)
    if not r.places:
        raise NothingOpen("no open place found")
    kw = dict(lat=lat, lng=lng, location=location, mood=mood, mode=mode, companions=companions,
              time_available=time_available)
    answer = await _ask(build_prompt(r, **kw), gemini_key, _stops(r), len(r.places) - _stops(r)[1])
    start = (lat, lng)
    chosen, problems = pick(answer, r, mode, start)
    if problems:          # once more, told what was wrong; then the server drops what still is
        logger.info("Discovery plan asked again: %s", " ".join(problems))
        retry = ("10. Your first answer had these problems; fix them: " + " ".join(problems)
                 + " Use other places from the list, of a different category, or fewer stops.")
        again = await _ask(build_prompt(r, retry=retry, **kw), gemini_key, _stops(r), len(r.places) - _stops(r)[1])
        chosen2, problems2 = pick(again, r, mode, start)
        # The answer whose plan, once fixed, fills more of the time; fewer problems on a tie.
        if chosen2 and (_fills(chosen2, r, start, mode), -len(problems2)) >= (_fills(chosen, r, start, mode), -len(problems)):
            answer, chosen = again, chosen2
    chosen = _fixed(chosen, r, start, mode)
    stops, legs, times = await R.plan_route(chosen, r, lat, lng, google_key)
    # Spare stops: the model's own, then those it chose that did not fit where it put them.
    spare = reserves_of(answer, r, mode) + [c for c in chosen if c[0] not in [p for p, _ in stops]]
    stops, legs, times = await fill_time(stops, legs, times, spare, r, start, google_key,
                                         mode, needs_food_stop(r, mode))
    if stops and not r.drive and r.until - _end(times, legs, r) > timedelta(minutes=ASK_MORE_GAP):
        # Still ends early (London, Full Day: 4:35 PM of 9:54): the model adds places after the last stop.
        more = await _ask_more(stops, times, legs, r, gemini_key, kw, mode)
        if more:
            answer = {**answer, "reserves": list(answer.get("reserves") or []) + more["stops"]}
            extra = reserves_of({"reserves": more["stops"]}, r, mode)
            stops, legs, times = await fill_time(stops, legs, times, extra, r, start, google_key,
                                                 mode, needs_food_stop(r, mode))
    stops, legs, times, food = await place_food(stops, legs, times, r, start, google_key, mood, mode)
    if food:
        # Nobody knows what the server's place to eat serves: no dish beside it.
        answer = {**answer, "must_try_food": "",
                  "server_texts": {food.id: _food_text(food, stops[-1][0] is food and _is_dinner(times[-1]))}}
    if trace is not None:
        trace.update(research=r, answer=answer, chosen=chosen, stops=stops, times=times)
    if r.drive and not stops:
        # No road there and back in the time: the sights nearer by, then.
        logger.info("Discovery drive not possible, using the usual plan")
        return await write_plan(location=location, lat=lat, lng=lng, mood=mood, mode=mode, companions=companions,
                                time_available=time_available, user_weather=user_weather, gemini_key=gemini_key,
                                google_key=google_key, links=links, trace=trace, drive=False)
    if not stops:
        raise NothingOpen("no chosen place can be visited in time")
    return render(answer, r, stops, legs, times, links=links, food_stop=needs_food_stop(r, mode),
                  time_available=time_available)
