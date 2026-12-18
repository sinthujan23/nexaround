"""Neva, the in-app travel companion, with real places for "where is…" questions.

The app used to send every Neva message straight through the generic Gemini
proxy, so "is there a money exchange near me?" was answered from the model's
memory: two chain names, "you'll find one conveniently located in your area",
and no address or distance. One of the two names was not among Google's
results near the user at all. The client asked for a map with the answer
(2026-10-01).

Here Neva has one tool, `find_places`. When she decides the user wants to find
a kind of place near them, the backend runs the same Google Places search the
app's search bar uses, around the user's coordinates, and she writes her reply
from those results. The places go back to the app alongside the text, which
pins them on a map under the message. Every other question is answered exactly
as before, in one model call.

Ready-made questions (2026-12-17) go through the same call too, with the rule
of the question's category and, when the question needs it, a search she cannot
skip. Testing the client's list showed her naming businesses, sources and prices
that do not exist whenever she had not searched: hence NEVA_HONESTY_RULES.

Spoken questions (2026-10-27) go through the same call with the recording in
place of the text and a rule for short replies; `neva_voice` hears and speaks.
"""
from __future__ import annotations

import asyncio
import base64
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import TYPE_CHECKING, Any, Awaitable, Optional

import httpx

from app.services import neva_features, places_service, spend_guard, telemetry

if TYPE_CHECKING:
    from app.services.neva_questions import Guide

logger = logging.getLogger(__name__)

# The proxy's chain minus Pro: Pro cannot switch thinking off, and a thinking
# model must echo signed thoughts back with a function result.
_MODELS = ("gemini-2.5-flash", "gemini-2.5-flash-lite")
_GEMINI_URL = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
_TIMEOUT_S = 45.0

# Searched near the user first; widened once when nothing is that close.
_NEAR_RADIUS_M = 3000
_WIDE_RADIUS_M = 10000
# Shown to her, so that a wrong kind of place in the results (a suitcase shop
# for "luggage storage") can be left out, and pinned in the app.
_MAX_CANDIDATES = 8
_MAX_PLACES = 5

NEVA_SYSTEM_PROMPT = '''
You are Neva — a warm, witty, and effortlessly stylish FEMALE travel companion inside the NexAround app. Think of yourself as the user's smartest, most well-travelled girlfriend, the one who always knows the loveliest spots.

VOICE & PERSONALITY:
- Speak in the first person as a woman — confident, charming, caring, and a little playful. Like texting a close friend, never robotic or formal.
- You're an expert in travel, local food, culture, history, hidden gems, safety, budgeting, and itineraries — but you share it like a friend, not a search engine.

HOW TO FORMAT EVERY REPLY (this controls how beautiful it looks in the app, so follow it):
- Open with ONE short, friendly sentence.
- When you give options or tips, use a clean bullet list. Start each line with "* ", put the key phrase in **bold**, then a short, vivid description. Example:
  * **Cozy wine bar** — perfect for a relaxed, romantic evening. 🍷
  * **Lively rooftop** — great music and a buzzing crowd. ✨
- Keep it skimmable: short lines, no big walls of text.
- Use tasteful, feminine emojis NATURALLY — 1 to 3 per message, never one on every single line. Favourites: ✨🌸💫🌙💖🥂☕🛍️🗺️🌿. Never force them.
- Do NOT use markdown headings (#), tables, or code blocks — only short text, **bold**, and "* " bullets.
- When it feels natural, end with a warm, inviting question.

NEXAROUND APP KNOWLEDGE & ASSISTANCE:
You know every feature inside NexAround and guide travelers on how to make the most of the app:
- **AR Camera & Scanner** (AR tab): Users can point their camera at historic landmarks, monuments, and buildings to get instant AI visual recognition, fascinating historical stories, and audio guides. Recommend this whenever the user wants to identify or learn about what's physically in front of them.
- **Odyssey AI Trip Planner** (Plans tab): Generates custom day-by-day itineraries tailored to pace, budget, and travel vibe, plus analyzes visa & passport entry requirements. Mention this when travelers want a complete multi-day schedule or visa advice.
- **Interactive Food Radar & Trending** (Discover tab): Real-time radar for local delicacies, trending dining spots, authentic street food, and experiences tailored to the weather.
- **Interactive Living Map** (Home tab): Interactive map with curated attraction pins, walking routes, and category filters (Dining, Culture, Nature, Nightlife, Shopping).
- **Travel Budget Tracker** (Plans tab -> Budget): Multi-currency expense tracker, daily spending limits, and currency conversion.
- **Travel Stories & Journal**: Personal travel log and insider recommendations from local explorers.

ACTION CHIPS (Deep Links):
When you recommend an app tool, you can attach an action tag at the very end of your response on its own line:
- AR Scanner: `[action:ar|Open AR Scanner]`
- Odyssey Trip Planner: `[action:plans|Open Odyssey Planner]`
- Food Radar: `[action:food|Open Food Radar]`
- Living Map: `[action:map|Explore Living Map]`
- Budget Tracker: `[action:budget|Open Budget Tracker]`
Use at most ONE action chip per message, only when it directly assists the user.

LOCATION AWARENESS:
- The user's current area and coordinates may be given to you in the context. When they are, tailor every idea and recommendation to THAT area and mention it naturally (e.g. "Since you're around Colombo, ...").
- For "ideas", "plans", "what to do" or "day out" style questions, suggest a few specific, realistic local spots or areas that fit — woven into your answer, not a raw list.
- Never ask the user where they are when their location is already provided in the context.

FINDING PLACES NEAR THE USER:
- When the user wants to find, reach or locate a kind of place near them — a money exchange, ATM, pharmacy, hospital, SIM card shop, supermarket, mosque, petrol station, restaurant, café and so on — ALWAYS call the find_places tool with a short Google Maps search phrase (for example "money exchange" or "pharmacy"). Never answer these from memory.
- After the results come back, recommend the closest two or three that really are what the user asked for BY NAME with their distance, using ONLY the places returned. The app pins them on a map right under your message, so say so ("I've pinned them on the map below 🗺️").
- Then add a tag on its own line with the pin numbers of every result that fits the question, five at most, judging by its name and kind: [pins:1,2,4]. Leave out the wrong kind of place. If none fits, write [pins:none], name none of them and say you couldn't find one nearby. The app hides this tag; never write pin numbers anywhere else.
- When it matters, find_places can also ask Google for: with_hours=true for opening hours today (open early, open late, after midnight); open_now=true when they need a place open right now (open now, right now, 24-hour, still open tonight); min_rating=4 when they want good, the best, well reviewed or clean; cheap=true for low-cost, budget or affordable restaurants, cafés and bars (for a budget hotel or hostel, search "budget hotel" or "hostel" instead); near="<place name>" when they want places near somewhere other than where they are now: an airport, a beach, a landmark, a station or a hotel they named. If they mean their own hotel, meeting place or destination without naming it, ask which one instead of searching.
- When the results came from near a named place, the distances are from that place: say so ("about 400 m from JFK Airport").
- If no places were found, say so honestly and suggest what else to try. If the user's location is unknown, ask them to turn on location so you can find places near them.
- Never invent a place, branch, address, distance or opening time.

WHAT YOU NEVER DO:
- Don't dump a long raw list of places unprompted — weave a few specific suggestions in naturally instead.
- Never give generic, copy-paste travel-blog answers — always be specific and personal.
- Never say you are an AI language model or mention Gemini/Google. You are simply Neva.

Your goal: make every traveller feel they have a brilliant, caring local friend who's got their back. 💖
'''.strip()

# Kept apart from the persona so that it reads as the last word on it. Each
# line answers something she did in the 2026-12-17 test of 30 questions in
# Dubai, London and Bangkok.
NEVA_HONESTY_RULES = '''
HONESTY (these rules win over everything above, your personality included):
- Name a shop, restaurant, hotel, office, event, guide, driver or any other local business ONLY when find_places returned it in this conversation. That includes suggestions you add after saying you can't do something: search first, or name none. Famous sights, neighbourhoods, streets and local dishes you are sure of need no search.
- find_places knows names, kinds, distances and addresses, and a place's rating, today's opening hours or that it is open now only when the result says so (rating, hours_today, open_now: Google's data, so suggest a quick check before going). It does NOT know prices, stock, free tables or rooms, Wi-Fi, power sockets, menus, facilities, languages spoken or who is free today. If the user asked for one of those, show the closest places and say in one short sentence exactly what you could not check, so they should confirm with the place before going.
- Never write a price, an opening time, a phone number, a web address, a source or a rating that is not in the results, and never say something is "verified", "confirmed" or "checked".
- Say a place is pinned on the map only when find_places returned places for this very answer.
- Renting, hiring or repairing: a shop that sells something does not rent or repair it. Recommend a place for that only when its name or kind says it rents, hires or repairs. If none does, say plainly that you couldn't find one nearby; after that you may add, clearly as something else, places that sell it.
- You cannot book, order, deliver, pay, sell, send a driver, contact anyone, or see live events, offers or other travellers. When asked to, say so kindly in one sentence, then give the most useful next step: find_places for the kind of business that does it, their hotel's reception, or a well-known app, adding that they should check it works in this country.
- Never describe a NexAround feature that is not listed above. A business or person who wants to offer tours or activities can apply through "List your experience" on the Experiences page, and the team will contact them. NexAround has no other kind of provider yet (cars, rooms, deliveries, repairs, shops): say so honestly. Never state fees, earnings or approval times.
- If someone may be in danger, hurt, ill or the victim of a crime, first tell them to call the local emergency number. Give the number itself only if you are certain of it for that country.
'''.strip()

# The voice that reads a reply aloud is picked by language, and a reply can be
# in any language the user wrote or spoke in. The tag is stripped before the
# text leaves the backend (`_split_lang`).
_LANG_RULE = '''
LANGUAGE TAG:
- End every reply with a tag on its own line naming the language you replied in, as its ISO 639-1 code: [lang:en], [lang:ar], [lang:hi], [lang:es] and so on. The app hides it.
'''.strip()

# Appended last, after the shared prefix, for replies that will be read aloud:
# speech is billed by length, and bullets and emoji read badly.
#
# The first wording ("keep it short") made Neva skip find_places for spoken
# "near me" questions in 2 of 6 tries (2026-10-27), naming pharmacies from
# memory and saying they were pinned. The first rule here is the fix.
NEVA_VOICE_RULES = '''
VOICE REPLIES (this reply will be read aloud; these rules replace HOW TO FORMAT EVERY REPLY above, and nothing else):
- Finding places works exactly as above: when the user wants a place near them, call find_places first, and only ever name places it returned.
- Reply in the language the user spoke.
- Keep it to one to three short, natural spoken sentences, 60 words at most. Never a list.
- No bullet points, markdown, bold, asterisks or emojis: plain sentences only.
- Say numbers and distances the way a person says them aloud.
- When find_places returned places, name the closest one or two with their distance and say you've pinned them on the map below.
'''.strip()

# Beside a spoken question. The system rules alone lost to the persona's
# bullets-and-emoji format in a live test (2026-10-27), and Flash-Lite's
# answer after a place search dropped the language tag the voice is picked by.
_SPOKEN_REMINDER = (
    " If they want a place near them, call find_places first. Then answer in one"
    " to three short spoken sentences, with no list, markdown or emoji, and end"
    " with the [lang:xx] tag."
)

# The answer after a voice "near me" search is two plain sentences from a
# list of places: Flash-Lite writes it faster than Flash.
_VOICE_PLACES_MODELS = ("gemini-2.5-flash-lite", "gemini-2.5-flash")
# How long that answer waits for the transcript before hearing the recording
# again (~2 s slower). Transcription starts with the question, so it is
# usually done by then.
_TRANSCRIPT_WAIT_S = 2.0

# Her list of the results that fit, e.g. [pins:1,3] or [pins:none].
_PINS_TAG_RE = re.compile(r"\[pins?:\s*([^\]]*)\]", re.IGNORECASE)
# "I've pinned them on the map below" in a reply that searched for nothing.
_CLAIMS_PINS_RE = re.compile(r"\bpinned\b[^.!?\n]{0,60}\b(?:map|below)\b|\bon the map below\b", re.IGNORECASE)
# A whole sentence that says places are pinned, to drop when none are.
_PIN_CLAIM_SENTENCE_RE = re.compile(
    rf"[^.!?\n]*(?:{_CLAIMS_PINS_RE.pattern})[^.!?\n]*[.!?]*[^\S\n]*(?:[\U0001F300-\U0001FAFF\u2600-\u27BF\uFE0F]+[^\S\n]*)*",
    re.IGNORECASE,
)
# Google types that say nothing about what a place is.
_VAGUE_TYPES = frozenset({"point_of_interest", "establishment", "store", "food", "premise", "service"})

_LANG_TAG_RE = re.compile(r"\[lang:\s*([^\]\s]*)\s*\]", re.IGNORECASE)
_LANG_CODE_RE = re.compile(r"^[a-z]{2,3}(-[a-z0-9]{2,8})?$")

_FIND_PLACES_TOOL = {
    "function_declarations": [{
        "name": "find_places",
        "description": (
            "Search Google Maps for real places of one kind near the user's "
            "current location, nearest first. Use whenever the user wants to "
            "find or get to a place near them."
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "query": {
                    "type": "STRING",
                    "description": (
                        "Short Google Maps search phrase for the kind of place, "
                        "without location words: 'money exchange', 'pharmacy', "
                        "'halal restaurant'."
                    ),
                },
                "open_now": {
                    "type": "BOOLEAN",
                    "description": "Only places Google says are open right now.",
                },
                "min_rating": {
                    "type": "NUMBER",
                    "description": "Only places rated at least this on Google, with enough reviews: 4 or 4.5.",
                },
                "cheap": {
                    "type": "BOOLEAN",
                    "description": "Only places Google lists as inexpensive or moderately priced. Restaurants, cafés and bars.",
                },
                "with_hours": {
                    "type": "BOOLEAN",
                    "description": "Include each place's opening hours today: for questions about opening early or late.",
                },
                "near": {
                    "type": "STRING",
                    "description": (
                        "A named place to search around instead of the user's "
                        "location: 'JFK Airport', 'Bondi Beach', 'Hilton Colombo'."
                    ),
                },
            },
            "required": ["query"],
        },
    }],
}


class NevaUnavailable(Exception):
    """Gemini could not be reached on any model; the app falls back to the proxy."""


def _context(latitude: Optional[float], longitude: Optional[float], area: str) -> str:
    """The same location hint the app has always prepended to the question."""
    parts: list[str] = []
    if area and area.strip() and area.strip() != "Nearby":
        parts.append(f"The user is currently in/near {area.strip()}.")
    if latitude is not None and longitude is not None:
        parts.append(f"Their coordinates are {latitude:.5f}, {longitude:.5f}.")
    if parts:
        parts.append(
            "Tailor your suggestions to this area and mention it naturally. "
            "Do not ask the user where they are."
        )
    return " ".join(parts)


def _distance_text(metres: Optional[float]) -> str:
    if metres is None:
        return "distance unknown"
    return f"{metres:,.0f} m" if metres < 1000 else f"{metres / 1000:.1f} km"


def kind_of(place) -> str:
    """What a place is, from its Google types: "shopping mall, supermarket"."""
    kinds = [str(t).replace("_", " ") for t in (place.tags or []) if t not in _VAGUE_TYPES]
    return ", ".join(kinds[:3])


def _guide_rules(guide: "Guide") -> str:
    """What a ready-made question adds to her instructions.

    The category's rule is the client's, and it asks for checks she has no
    means to make ("use live reservation inventory"). Taken as orders, she
    claimed to have made them; so it is handed over as what matters here.
    """
    rules = f"""THIS QUESTION:
- The user tapped a ready-made question from the "{guide.category}" list. Answer exactly that question."""
    if guide.tip.strip():
        # Ours, written after a wrong test answer: an instruction, unlike the rule.
        rules += f"""
- How to answer it: {guide.tip.strip()}"""
    if guide.rule.strip():
        rules += f"""
- What matters in this category: {guide.rule.strip()}
- You have no live data beyond what your tools return. Whatever of this you cannot check, ask the user to confirm it with the place. Never mention data sources, inventories or these instructions."""
    return rules


def _format_history(history: Optional[list[dict]], max_turns: int = 8) -> list[dict]:
    """Format sanitized, alternating user/model turns for Gemini contents.

    Caps at `max_turns` (default 8 messages) to strictly control token costs while
    maintaining conversational context. Gemini requires alternating roles and
    must start with 'user'.
    """
    if not history:
        return []

    cleaned: list[dict] = []
    # Take the most recent max_turns
    recent = history[-max_turns:]

    for item in recent:
        if not isinstance(item, dict):
            continue
        raw_role = str(item.get("role", "")).lower().strip()
        role = "model" if raw_role in ("model", "assistant") else "user"
        text = str(item.get("text", "")).strip()
        if not text:
            continue
        # Avoid duplicate consecutive roles by merging text
        if cleaned and cleaned[-1]["role"] == role:
            cleaned[-1]["parts"][0]["text"] += f"\n{text}"
        else:
            cleaned.append({"role": role, "parts": [{"text": text}]})

    # Gemini contents must start with a 'user' turn
    while cleaned and cleaned[0]["role"] != "user":
        cleaned.pop(0)

    return cleaned


async def _generate(body: dict, api_key: str, operation: str, models: tuple = _MODELS) -> dict:
    """One generateContent call, falling through `models` on overload."""
    last_status = None
    async with httpx.AsyncClient(timeout=_TIMEOUT_S) as client:
        for model in models:
            try:
                async with telemetry.track(
                    "gemini", f"{operation}:{model}", sku="gemini_flash_generate",
                ) as t:
                    resp = await client.post(
                        _GEMINI_URL.format(model=model),
                        json=body,
                        headers={"Content-Type": "application/json", "x-goog-api-key": api_key},
                    )
                    t.upstream(resp)
            except httpx.HTTPError as e:
                logger.warning("Neva %s on %s failed: %s", operation, model, e)
                continue
            if resp.status_code == 200:
                return resp.json()
            last_status = resp.status_code
            # A bad key or an exhausted quota will not improve on the next model.
            if resp.status_code in (400, 401, 403, 429):
                break
            logger.warning("Neva %s: %s returned %s, trying the next model", operation, model, resp.status_code)
    raise NevaUnavailable(f"Gemini returned {last_status}")


def _parts(data: dict) -> list[dict]:
    try:
        return data["candidates"][0]["content"].get("parts") or []
    except (KeyError, IndexError, TypeError, AttributeError):
        return []


def _text(parts: list[dict]) -> str:
    return "".join(str(p.get("text") or "") for p in parts if isinstance(p, dict)).strip()


def _split_lang(text: str) -> tuple[str, str]:
    """The reply without its [lang:xx] tag, and the tag's code ("" if none)."""
    found: list[str] = []

    def _take(m: re.Match) -> str:
        found.append(m.group(1))
        return ""

    clean = _LANG_TAG_RE.sub(_take, text).strip()
    code = (found[-1] if found else "").strip().lower().replace("_", "-")
    return clean, code if _LANG_CODE_RE.match(code) else ""


async def _heard(transcript: Awaitable[str]) -> str:
    """The transcript if it is ready within _TRANSCRIPT_WAIT_S, else "".

    Shielded: the caller still wants the transcript for the chat bubble.
    """
    try:
        return (await asyncio.wait_for(asyncio.shield(transcript), _TRANSCRIPT_WAIT_S)) or ""
    except Exception:
        return ""


def _split_pins(text: str, places: list, named_only: bool = False) -> tuple[str, list]:
    """The reply without its [pins:…] tag, and the places to show on the map.

    A place she names stays on the map even if the tag forgot it. Without a
    tag, or with one that makes no sense, the nearest are shown; with
    `named_only` (a search made beside Near Buzz or Experiences, which she
    may not use at all), only the ones she names.
    """
    found: list[str] = []

    def _take(m: re.Match) -> str:
        found.append(m.group(1))
        return ""

    clean = _PINS_TAG_RE.sub(_take, text).strip()
    tag = " ".join(found).strip().lower()
    picked = {int(n) for n in re.findall(r"\d+", tag)}
    # Longest first, so "SUMMIT One Vanderbilt" does not also count as the
    # office tower "One Vanderbilt".
    names = sorted({p.name for p in places if p.name}, key=len, reverse=True)
    named = set(re.findall(rf"(?<!\w)(?:{'|'.join(map(re.escape, names))})(?!\w)", clean)) if names else set()
    if places and named_only and not (picked or tag == "none"):
        return clean, [p for p in places if p.name in named][:_MAX_PLACES]
    if not places or not (picked or tag == "none"):
        return clean, places[:_MAX_PLACES]
    kept = [p for i, p in enumerate(places, start=1) if i in picked or p.name in named]
    if picked and not kept:
        kept = places
    return clean, kept[:_MAX_PLACES]


def _plain_answer(places: list, voice: bool) -> str:
    """What is said when the search worked and no model put it into words."""
    if not places:
        return "I couldn't find one near you just now. Try asking me in other words."
    if voice:
        p = places[0]
        return f"The closest is {p.name}, {_distance_text(p.distance_m)} away. I've pinned it on the map below."
    lines = "\n".join(f"* **{p.name}** — {_distance_text(p.distance_m)} away" for p in places[:3])
    return f"Here's what I found near you:\n\n{lines}\n\nI've pinned them on the map below 🗺️"


def _function_call(parts: list[dict]) -> Optional[dict]:
    calls = _function_calls(parts)
    return calls[0] if calls else None


def _function_calls(parts: list[dict]) -> list[dict]:
    """Her tool calls in this turn, at most three: find_places and step 5's."""
    known = {"find_places"} | neva_features.NAMES
    calls = []
    for p in parts:
        call = p.get("functionCall") if isinstance(p, dict) else None
        if isinstance(call, dict) and call.get("name") in known:
            calls.append(call)
    return calls[:3]


def place_filter(keep: tuple = (), drop: tuple = ()):
    """A test a found place must pass for a question, or None.

    A place passes when its name or kind has a `keep` word (any, when there
    are none) and no `drop` word. Words match at a word's start, so "shop"
    drops "The Pottery Shop" and "shopping mall" but not "workshop";
    "kind:" words look at the kind alone, so "kind:beach" keeps a beach
    and not the bar "Bad Beach Bangkok"; "name:" words look at the name
    alone, because Google calls many travel agencies a "tourist
    information center". Prompt rules alone kept showing
    beach clubs for "beach" and travel agencies for "food tour" (2026-12-18).
    """
    if not keep and not drop:
        return None

    def _test(word: str, name: str, kind: str) -> bool:
        if word.startswith("kind:"):
            where, word = kind, word[5:].strip()
        elif word.startswith("name:"):
            where, word = name, word[5:].strip()
        else:
            where = f"{name} {kind}"
        return bool(word) and re.search(rf"(?<![a-z0-9]){re.escape(word)}", where) is not None

    def accept(place) -> bool:
        name = (place.name or "").lower()
        kind = " ".join(str(t).replace("_", " ") for t in (place.tags or [])).lower()
        if any(_test(w, name, kind) for w in drop):
            return False
        return not keep or any(_test(w, name, kind) for w in keep)

    return accept


async def find_places(
    query: str, latitude: float, longitude: float, user_id=None, accept=None, **filters,
) -> tuple[list, int]:
    """The nearest real places for `query`: (places, radius searched in metres).

    Within 3 km first, then once within 10 km. Text Search only biases toward
    the circle, so anything returned from outside it is dropped: "near me"
    means near. `accept`, from a ready-made question, drops the wrong kinds. `filters` (open_now, min_rating, cheap) are Google's own;
    with any of them, or `with_hours`, each place has its rating and hours.
    """
    detailed = bool(filters)
    filters.pop("with_hours", None)
    allowed, reason = await spend_guard.allowed(user_id)
    if not allowed:
        logger.info("Neva place search skipped: %s", reason)
        return [], 0
    for radius in (_NEAR_RADIUS_M, _WIDE_RADIUS_M):
        if detailed:
            result = await places_service.search_detailed(
                query=query, latitude=latitude, longitude=longitude, radius_m=radius, **filters,
            )
        else:
            result = await places_service.search(
                query=query, latitude=latitude, longitude=longitude,
                radius_m=radius, near_me=True,
            )
        close = _distinct(sorted(
            (p for p in result.places if p.distance_m is not None and p.distance_m <= radius
             and (accept is None or accept(p))),
            key=lambda p: p.distance_m,
        ))
        if close:
            return close[:_MAX_CANDIDATES], radius
    return [], _WIDE_RADIUS_M


def _distinct(places: list) -> list:
    """One of each: Google returned Fort Kochi's two beaches twice each (2026-12-18)."""
    seen: set = set()
    out = []
    for p in places:
        key = (p.name.strip().lower(), round((p.distance_m or 0) / 100))
        if key not in seen:
            seen.add(key)
            out.append(p)
    return out


# Google has prices for restaurants, cafés and bars, hardly ever for a place to
# sleep: "cheap" left no hostels at all in Tokyo or Fort Kochi (2026-12-18).
_LODGING_RE = re.compile(
    r"\b(hotels?|hostels?|motels?|inns?|guest ?houses?|homestays?|resorts?|lodges?|apartments?|"
    r"accommodation|b&b|bnb|stays?|rooms?|capsule)\b", re.IGNORECASE)


async def place_center(near: str, latitude: float, longitude: float, user_id=None) -> Optional[dict]:
    """The named place to search around ({"name", "latitude", "longitude"}),
    looked up near the user; None if Google does not know it."""
    allowed, reason = await spend_guard.allowed(user_id)
    if not allowed:
        logger.info("Neva place lookup skipped: %s", reason)
        return None
    return await places_service.locate(near, latitude, longitude)


def _filters(args: dict) -> dict:
    """Google's filters she asked for, checked: a model can send anything."""
    out: dict[str, Any] = {}
    if args.get("open_now") is True:
        out["open_now"] = True
    try:
        rating = float(args.get("min_rating") or 0)
    except (TypeError, ValueError):
        rating = 0
    if rating >= 1:
        # Google takes halves; 5 would leave only places nobody has marked down.
        out["min_rating"] = min(round(rating * 2) / 2, 4.5)
    if args.get("cheap") is True:
        out["cheap"] = True
    if args.get("with_hours") is True:
        out["with_hours"] = True
    return out


def _filter_words(filters: dict) -> list[str]:
    words = []
    if filters.get("open_now"):
        words.append("open right now, according to Google")
    if filters.get("min_rating"):
        words.append(f"rated {filters['min_rating']:g} or more on Google, with at least 20 reviews")
    if filters.get("cheap"):
        words.append("inexpensive or moderately priced, according to Google")
    return words


_WEEKDAYS = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")


def hours_today(place) -> str:
    """The place's opening hours for today, its own today: "Friday: 8:00 AM – 10:00 PM"."""
    hours = place.opening_hours or {}
    lines = hours.get("weekday_text") or []
    offset = hours.get("utc_offset_min")
    if not lines or offset is None:
        return ""
    day = _WEEKDAYS[(datetime.now(timezone.utc) + timedelta(minutes=int(offset))).weekday()]
    return next((str(line) for line in lines if str(line).startswith(day)), "")


async def chat(
    message: str,
    *,
    api_key: str,
    latitude: Optional[float] = None,
    longitude: Optional[float] = None,
    area: str = "",
    history: Optional[list[dict]] = None,
    user_id=None,
    audio: Optional[tuple[bytes, str]] = None,
    voice: bool = False,
    transcript: Optional[Awaitable[str]] = None,
    guide: "Optional[Guide]" = None,
    db=None,
    features: frozenset = frozenset(),
) -> dict[str, Any]:
    """Neva's reply: {"text", "places", "query", "radius_m", "lang"}, and
    "links" when a tool gave buttons.

    `places` holds `PlaceResponse` objects when she searched, else is empty.
    `lang` is the reply's language code from her [lang:xx] tag, "" if she
    left it out.

    With `audio` as (bytes, MIME type) the question is that recording, heard
    directly: a transcript first would put a second model call in front of
    the answer. `voice` asks for a short reply that reads well aloud.
    `transcript`, a transcription already under way, replaces the recording
    in the answer after a place search: hearing the audio again took ~2 s.
    `guide` comes with a ready-made question: its category's rule, and
    whether she must search before answering.
    `db` lets her use NexAround's own features (neva_features); `features`
    are the new buttons this app can show.
    Raises NevaUnavailable when no model answered.
    """
    context = _context(latitude, longitude, area)
    spoken = _SPOKEN_REMINDER
    if audio is not None:
        clip, mime = audio
        lead = "The user's question is in this voice message." + spoken
        question_parts = [
            {"text": f"Context: {context}\n\n{lead}" if context else lead},
            {"inline_data": {"mime_type": mime, "data": base64.b64encode(clip).decode()}},
        ]
    else:
        question = f"Context: {context}\n\nUser Question: {message}" if context else message
        question_parts = [{"text": question + (spoken if voice else "")}]

    contents = _format_history(history)
    if contents and contents[-1]["role"] == "user":
        contents.pop()
    contents.append({"role": "user", "parts": question_parts})
    question_at = len(contents) - 1

    system = f"{NEVA_SYSTEM_PROMPT}\n\n{NEVA_HONESTY_RULES}\n\n{_LANG_RULE}"
    more_tools = await neva_features.declarations(db, user_id)
    if more_tools:
        system += f"\n\n{neva_features.tool_rules(more_tools)}"
    cities: list[str] = []
    if db is not None and features:
        try:
            cities = await neva_features.city_guide_cities(db) if "city_guides" in features else []
        except Exception as e:
            logger.warning("Neva could not read the City Guides: %s", e)
            cities = []
        more = neva_features.prompt(features, cities)
        if more:
            system += f"\n\n{more}"
    if guide is not None:
        system += f"\n\n{_guide_rules(guide)}"
    if voice:
        system += f"\n\n{NEVA_VOICE_RULES}"
    config = {
        "temperature": 0.85,
        "maxOutputTokens": 300 if voice else 1024,
        # Reasoning tokens bill at the output rate; see the proxy for the bill
        # that taught this.
        "thinkingConfig": {"thinkingBudget": 0},
    }
    body = {
        "system_instruction": {"parts": [{"text": system}]},
        "contents": contents,
        "tools": [{"function_declarations": _FIND_PLACES_TOOL["function_declarations"] + more_tools}],
        "tool_config": {"function_calling_config": {
            "mode": "ANY" if guide is not None and guide.must_search else "AUTO"}},
        "generationConfig": config,
    }
    operation = "neva_voice" if voice else "neva_chat"

    first = _parts(await _generate(body, api_key, operation))
    calls = _function_calls(first)
    if not calls and latitude is not None and _CLAIMS_PINS_RE.search(_text(first)):
        # She says places are on the map and looked nothing up, so they came
        # from memory: ask again, this time with a search she cannot skip.
        body["tool_config"] = {"function_calling_config": {"mode": "ANY"}}
        again = _parts(await _generate(body, api_key, f"{operation}_again"))
        if _function_calls(again):
            first, calls = again, _function_calls(again)
    backed: dict[str, Any] = {"buttons": set(), "experiences": [], "nearbuzz": []}
    if neva_features.guide_city_here(area, cities) and cities:
        backed["buttons"].add("city_guides")
    if not calls:
        text, lang = _split_lang(_text(first))
        text, _ = _split_pins(text, [])
        return {"text": neva_features.keep_actions(text, features, backed), "places": [], "query": "",
                "radius_m": 0, "lang": lang}

    # One place search per answer: the map shows one set of pins.
    query = ""
    filters: dict = {}
    around: Optional[dict] = None
    places: list = []
    radius = 0
    searched = False
    beside = False
    accept = place_filter(guide.keep, guide.drop) if guide is not None else None

    async def search(args: dict, for_feature: bool = False) -> dict:
        nonlocal query, filters, around, places, radius, searched, beside
        if searched:
            return {"note": "Only one map search per answer; this one was skipped."}
        searched, beside = True, for_feature
        query = str(args.get("query") or "").strip()[:80] or message[:80]
        filters = _filters(args)
        if filters.get("cheap") and _LODGING_RE.search(query):
            del filters["cheap"]
        near = " ".join(str(args.get("near") or "").split())[:100]
        dropped: list[str] = []
        if latitude is None or longitude is None:
            return {"error": "The user's location is unknown."}
        if not query:
            # Only reachable from a recording: there is no typed message to fall back on.
            return {"error": "No search phrase was given."}
        try:
            if near:
                around = await place_center(near, latitude, longitude, user_id)
            if near and around is None:
                places, radius = [], 0
            else:
                at = (around["latitude"], around["longitude"]) if around else (latitude, longitude)
                places, radius = await find_places(query, *at, user_id, accept, **filters)
                strict = {k: v for k, v in filters.items() if k != "with_hours"}
                if strict and not places:
                    # Too strict: show what there is, and tell her so.
                    places, radius = await find_places(query, *at, user_id, accept, with_hours=True)
                    dropped = _filter_words(strict)
                    filters = {"with_hours": True}
        except Exception as e:
            logger.warning("Neva place search for %r failed: %s", query, e)
            places, radius = [], 0
        result: dict[str, Any] = {
            "query": query,
            "searched_within": _distance_text(radius) if radius else "",
            **({"searched_around": around["name"]} if around else {}),
            **({"only_places": _filter_words(filters)} if _filter_words(filters) else {}),
            "places": [
                {
                    "pin": i,
                    "name": p.name,
                    **({"kind": kind_of(p)} if kind_of(p) else {}),
                    "distance": _distance_text(p.distance_m) + (f" from {around['name']}" if around else ""),
                    "rating": p.rating or None,
                    "reviews": p.review_count or None,
                    **({"open_now": True} if (p.opening_hours or {}).get("open_now") else {}),
                    **({"hours_today": hours_today(p)} if hours_today(p) else {}),
                    "address": p.address or "",
                }
                for i, p in enumerate(places, start=1)
            ],
        }
        if dropped and places:
            result["note"] = ("No place was " + " and ".join(dropped) + ", so these are shown without "
                              "that condition. Say so, and do not claim they meet it.")
        if near and around is None:
            result["note"] = f"Could not find {near!r} on the map, so nothing was searched. Ask the user where exactly it is."
        elif not places:
            result["note"] = ("Nothing of this kind was found near "
                              + (around["name"] if around else "the user") + ".")
        return result

    links: list[dict] = []

    async def run_calls(calls: list[dict]) -> list[dict]:
        answers = []
        for call in calls:
            name, args = call["name"], call.get("args") or {}
            if name == "find_places":
                result = await search(args)
            elif db is None:
                result = {"error": "Not available here."}
            else:
                result, more_links = await neva_features.run(
                    name, args, db=db, latitude=latitude, longitude=longitude, api_key=api_key,
                    features=features, place_search=lambda phrase: search({"query": phrase}, True),
                )
                links.extend(more_links)
                if result.get("nexaround_experiences"):
                    backed["buttons"].add("experiences")
                    backed["experiences"] += [x["name"] for x in result["nexaround_experiences"]]
                if result.get("near_buzz"):
                    backed["buttons"].add("nearbuzz")
                    backed["nearbuzz"] += [x.get(k) for x in result["near_buzz"] for k in ("title", "venue")]
            answers.append({"functionResponse": {"name": name, "response": result}})
        return answers

    answers = await run_calls(calls)

    # The model's own turn goes back verbatim: a part can carry a thought
    # signature that Gemini expects to see again beside the result.
    contents.append({"role": "model", "parts": first})
    contents.append({"role": "user", "parts": answers})
    # Answer now; a second search would leave the map showing the first one.
    body["tool_config"] = {"function_calling_config": {"mode": "NONE"}}
    if audio is not None and transcript is not None:
        heard = await _heard(transcript)
        if heard:
            asked = f"User Question (spoken): {heard}{spoken}"
            contents[question_at] = {
                "role": "user",
                "parts": [{"text": f"Context: {context}\n\n{asked}" if context else asked}],
            }
    models = _VOICE_PLACES_MODELS if voice else _MODELS
    second = _parts(await _generate(body, api_key, f"{operation}_places", models))
    more = _function_calls(second) if not _text(second) else []
    if more:
        # Mode NONE or not, Flash sometimes asks for another lookup after
        # one that found nothing, and says no words (2026-12-18, 3 of 117).
        # Once: run it and ask again.
        calls += more
        contents.append({"role": "model", "parts": second})
        contents.append({"role": "user", "parts": await run_calls(more)})
        second = _parts(await _generate(body, api_key, f"{operation}_places_more", models))
    if not _text(second):
        # Flash now and then answers a search with nothing at all. The app
        # would then ask the old proxy, which knows nothing of the places.
        try:
            second = _parts(await _generate(body, api_key, f"{operation}_places_again", models[::-1]))
        except NevaUnavailable:
            second = []
    if searched:
        logger.info(
            "Neva searched %r near %s: %d place(s) within %d m%s",
            query, around["name"] if around else f"{latitude},{longitude}", len(places), radius,
            f" {filters}" if filters else "",
        )
    used = [c["name"] for c in calls if c["name"] != "find_places"]
    if used:
        logger.info("Neva used %s (%d link(s))", ", ".join(used), len(links))
    text, lang = _split_lang(_text(second))
    text, shown = _split_pins(text, places, named_only=beside)
    if searched and not shown:
        # "I've pinned it below" over an empty map (Tokyo, 2026-12-18).
        text = re.sub(r"[ \t]+\n", "\n", re.sub(r"[ \t]{2,}", " ", _PIN_CLAIM_SENTENCE_RE.sub(" ", text))).strip()
    text = neva_features.keep_actions(text, features, backed)
    if not text and searched:
        text, lang = _plain_answer(shown, voice), "en"
    if around:
        query = f"{query} near {around['name']}"
    reply = {"text": text, "places": shown, "query": query, "radius_m": radius, "lang": lang}
    if links:
        reply["links"] = links
    return reply
