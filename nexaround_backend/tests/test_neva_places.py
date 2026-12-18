"""Neva answers "where is…" questions with real places, which the app maps.

Client request, 2026-10-01: "Can we make it respond with map integrated when
asking help for location?" The reported reply to "is there a money exchange
near me?" (Al Danah, Abu Dhabi) named two chains from memory with no address
or distance. Google's nearest were LuLu Exchange at 337 m and Al Ansari
Exchange (Electra Branch) at 357 m.
"""
import asyncio
from datetime import datetime, timezone

import pytest

from app.api.v1.neva import NevaChatResponse
from app.schemas.place import PlaceResponse, PlacesNearbyResponse
from app.services import neva_service

AL_DANAH = (24.4870, 54.3660)


def _place(name, metres, rating=4.0):
    return PlaceResponse(
        id=name.lower().replace(" ", "-"), name=name, latitude=AL_DANAH[0] + metres / 111_000,
        longitude=AL_DANAH[1], rating=rating, review_count=100, distance_m=metres,
        address=f"{name}, Al Danah, Abu Dhabi", created_at=datetime.now(timezone.utc),
    )


EXCHANGES = [
    _place("Al Ansari Exchange, Electra Branch", 357, 4.1),
    _place("LuLu Exchange", 337),
    _place("AL JAZIRA EXCHANGE MADINAT ZAYED", 512, 4.9),
    _place("Al Dahab Exchange", 544, 4.6),
    _place("LuLu Exchange, Hamdan Al Yousuf Centre", 554),
    _place("Index Exchange LLC", 556, 3.8),
    _place("Far Away Exchange", 7400),
]


def _reply(text=None, call=None):
    parts = []
    if call:
        parts.append({"functionCall": {"name": "find_places", "args": {"query": call}}})
    if text:
        parts.append({"text": text})
    return {"candidates": [{"content": {"role": "model", "parts": parts}}]}


@pytest.fixture
def scripted(monkeypatch):
    """Gemini answers from a script; Places from a table; every call recorded."""
    calls = {"gemini": [], "search": []}
    script: list[dict] = []
    results: dict[int, list] = {}

    async def _generate(body, api_key, operation, models=None):
        calls["gemini"].append({"body": dict(body), "operation": operation, "models": models})
        return script.pop(0)

    async def _search(*, query, latitude, longitude, radius_m=None, near_me=False):
        calls["search"].append({"query": query, "radius_m": radius_m, "near_me": near_me})
        return PlacesNearbyResponse(places=list(results.get(int(radius_m), [])))

    async def _allowed(user_id=None):
        return True, None

    monkeypatch.setattr(neva_service, "_generate", _generate)
    monkeypatch.setattr(neva_service.places_service, "search", _search)
    monkeypatch.setattr(neva_service.spend_guard, "allowed", _allowed)
    return calls, script, results


def _chat(message="is there an money exchange near me?", **kw):
    args = dict(api_key="k", latitude=AL_DANAH[0], longitude=AL_DANAH[1], area="Al Danah")
    args.update(kw)
    return asyncio.run(neva_service.chat(message, **args))


def test_an_ordinary_question_is_one_call_and_no_map(scripted):
    calls, script, _ = scripted
    script.append(_reply(text="Since you're around Al Danah, try the Corniche at sunset ✨"))
    reply = _chat("what should I do this evening?")
    assert reply == {
        "text": "Since you're around Al Danah, try the Corniche at sunset ✨",
        "places": [], "query": "", "radius_m": 0, "lang": "",
    }
    assert len(calls["gemini"]) == 1 and calls["search"] == []
    body = calls["gemini"][0]["body"]
    assert body["tool_config"]["function_calling_config"]["mode"] == "AUTO"
    assert "Al Danah" in body["contents"][0]["parts"][0]["text"]


def test_the_reported_question_comes_back_with_the_nearest_real_places(scripted):
    calls, script, results = scripted
    results[3000] = EXCHANGES
    script.append(_reply(call="money exchange"))
    script.append(_reply(text="The closest is **LuLu Exchange**, just 337 m away. I've pinned them below 🗺️"))
    reply = _chat()

    assert calls["search"] == [{"query": "money exchange", "radius_m": 3000, "near_me": True}]
    assert [p.name for p in reply["places"]] == [
        "LuLu Exchange", "Al Ansari Exchange, Electra Branch", "AL JAZIRA EXCHANGE MADINAT ZAYED",
        "Al Dahab Exchange", "LuLu Exchange, Hamdan Al Yousuf Centre",
    ], "nearest first, five at most, the 7.4 km one dropped"
    assert reply["query"] == "money exchange" and reply["radius_m"] == 3000
    assert reply["text"].startswith("The closest is **LuLu Exchange**")

    second = calls["gemini"][1]["body"]
    assert second["tool_config"]["function_calling_config"]["mode"] == "NONE"
    model_turn, result_turn = second["contents"][1], second["contents"][2]
    assert model_turn["parts"][0]["functionCall"]["args"] == {"query": "money exchange"}
    found = result_turn["parts"][0]["functionResponse"]["response"]["places"]
    assert found[0] == {
        "pin": 1, "name": "LuLu Exchange", "distance": "337 m", "rating": 4.0,
        "reviews": 100, "address": "LuLu Exchange, Al Danah, Abu Dhabi",
    }


def test_nothing_close_widens_the_search_once(scripted):
    calls, script, results = scripted
    results[10000] = [_place("Airport Exchange", 8200)]
    script.extend([_reply(call="money exchange"), _reply(text="The nearest is 8.2 km away.")])
    reply = _chat()
    assert [c["radius_m"] for c in calls["search"]] == [3000, 10000]
    assert [p.name for p in reply["places"]] == ["Airport Exchange"]
    response = calls["gemini"][1]["body"]["contents"][2]["parts"][0]["functionResponse"]["response"]
    assert response["places"][0]["distance"] == "8.2 km"
    assert response["searched_within"] == "10.0 km"


def test_nothing_anywhere_is_said_honestly(scripted):
    calls, script, _ = scripted
    script.extend([_reply(call="camel milk shop"), _reply(text="I couldn't find one nearby.")])
    reply = _chat("camel milk shop near me?")
    assert reply["places"] == []
    response = calls["gemini"][1]["body"]["contents"][2]["parts"][0]["functionResponse"]["response"]
    assert response["note"] == "Nothing of this kind was found near the user."


def test_without_a_location_nothing_is_searched(scripted):
    calls, script, _ = scripted
    script.extend([_reply(call="pharmacy"), _reply(text="Turn on location and I'll find one 🌸")])
    reply = _chat("nearest pharmacy?", latitude=None, longitude=None)
    assert calls["search"] == [] and reply["places"] == []
    response = calls["gemini"][1]["body"]["contents"][2]["parts"][0]["functionResponse"]["response"]
    assert response == {"error": "The user's location is unknown."}


def test_a_spent_budget_skips_the_paid_search(scripted, monkeypatch):
    calls, script, results = scripted
    results[3000] = EXCHANGES

    async def _blocked(user_id=None):
        return False, "daily cap"

    monkeypatch.setattr(neva_service.spend_guard, "allowed", _blocked)
    script.extend([_reply(call="money exchange"), _reply(text="I can't search right now.")])
    assert _chat()["places"] == [] and calls["search"] == []


def test_the_reply_fits_the_endpoint_s_response_model(scripted):
    _, script, results = scripted
    results[3000] = EXCHANGES[:2]
    script.extend([_reply(call="money exchange"), _reply(text="Two close by!")])
    out = NevaChatResponse(**_chat()).model_dump()
    assert [p["name"] for p in out["places"]] == ["LuLu Exchange", "Al Ansari Exchange, Electra Branch"]
    assert out["places"][0]["distance_m"] == 337


def test_the_prompt_forbids_answering_place_questions_from_memory():
    prompt = neva_service.NEVA_SYSTEM_PROMPT
    assert "ALWAYS call the find_places tool" in prompt
    assert "Never invent a place" in prompt


def test_conversation_history_is_passed_to_gemini(scripted):
    calls, script, _ = scripted
    script.append(_reply(text="The second one is open until 10 PM! ✨"))
    history = [
        {"role": "user", "text": "What are some good coffee spots near me?"},
        {"role": "model", "text": "Try **Café Arabica** or **Brew Bar**! ☕"},
    ]
    reply = _chat("Are they open late?", history=history)
    assert reply["text"] == "The second one is open until 10 PM! ✨"
    assert len(calls["gemini"]) == 1
    contents = calls["gemini"][0]["body"]["contents"]
    assert len(contents) == 3
    assert contents[0] == {"role": "user", "parts": [{"text": "What are some good coffee spots near me?"}]}
    assert contents[1] == {"role": "model", "parts": [{"text": "Try **Café Arabica** or **Brew Bar**! ☕"}]}
    assert "Are they open late?" in contents[2]["parts"][0]["text"]


def test_system_prompt_includes_app_features_and_actions():
    prompt = neva_service.NEVA_SYSTEM_PROMPT
    assert "AR Camera & Scanner" in prompt
    assert "Odyssey AI Trip Planner" in prompt
    assert "Interactive Food Radar" in prompt
    assert "Interactive Living Map" in prompt
    assert "Travel Budget Tracker" in prompt
    assert "[action:ar|Open AR Scanner]" in prompt



# ── Nothing made up (client's question list, 2026-12-17) ────────────────────
#
# Thirty of the client's ready-made questions, asked in Dubai, London and
# Bangkok: she named businesses no one could find, quoted sources nobody had
# read and said places were "pinned below" under an answer with no map.

def _mode(call):
    return call["body"]["tool_config"]["function_calling_config"]["mode"]


def _tagged(name, metres, *types):
    p = _place(name, metres)
    p.tags = list(types)
    return p


def test_places_claimed_on_the_map_without_a_search_are_searched_for(scripted):
    calls, script, results = scripted
    results[3000] = EXCHANGES
    script.extend([
        _reply(text="Try **Made Up Exchange**! I've pinned it on the map below 🗺️"),
        _reply(call="money exchange"),
        _reply(text="**LuLu Exchange** is 337 m away.\n[pins:1]\n[lang:en]"),
    ])
    reply = _chat()
    assert [_mode(c) for c in calls["gemini"]] == ["AUTO", "ANY", "NONE"]
    assert [p.name for p in reply["places"]] == ["LuLu Exchange"]
    assert "Made Up" not in reply["text"]


def test_a_follow_up_about_earlier_pins_does_not_search_again(scripted):
    calls, script, _ = scripted
    script.append(_reply(text="Of the ones I pinned earlier, LuLu Exchange is the closest."))
    _chat("which of those is closest?")
    assert len(calls["gemini"]) == 1 and calls["search"] == []


def test_only_the_results_that_fit_are_pinned(scripted):
    calls, script, results = scripted
    results[3000] = [
        _tagged("Samsonite", 100, "luggage_store", "store", "point_of_interest", "establishment"),
        _tagged("Bounce Bag Storage", 250, "storage", "point_of_interest"),
        _tagged("Tumi", 300, "luggage_store", "store"),
        _tagged("Radical Storage", 420, "storage"),
    ]
    script.extend([
        _reply(call="luggage storage"),
        _reply(text="**Bounce Bag Storage** is 250 m away. I've pinned them below.\n[pins:2,4]\n[lang:en]"),
    ])
    reply = _chat("Find a place to store my bags for three hours.")
    assert [p.name for p in reply["places"]] == ["Bounce Bag Storage", "Radical Storage"]
    assert reply["text"] == "**Bounce Bag Storage** is 250 m away. I've pinned them below."
    assert reply["lang"] == "en"
    found = calls["gemini"][1]["body"]["contents"][2]["parts"][0]["functionResponse"]["response"]["places"]
    assert found[0]["kind"] == "luggage store" and found[1]["kind"] == "storage"


def test_no_result_that_fits_means_no_map(scripted):
    _, script, results = scripted
    results[3000] = [_tagged("Samsonite", 100, "luggage_store")]
    script.extend([
        _reply(call="luggage storage"),
        _reply(text="I couldn't find luggage storage near you.\n[pins:none]\n[lang:en]"),
    ])
    reply = _chat("Find luggage storage.")
    assert reply["places"] == [] and "[" not in reply["text"]


@pytest.mark.parametrize("tag, shown", [
    ("", ["A", "B", "C", "D", "E"]),          # no tag: the nearest five
    ("[pins:]", ["A", "B", "C", "D", "E"]),   # an empty one too
    ("[pins:99]", ["A", "B", "C", "D", "E"]),  # numbers that do not exist
    ("[pins: 3, 1]", ["A", "C"]),              # always nearest first
    ("[PINS:1-2]", ["A", "B"]),
    ("[pins:1,2,3,4,5,6,7]", ["A", "B", "C", "D", "E"]),  # five at most
])
def test_the_pins_tag(tag, shown):
    places = [_place(n, 100 * i) for i, n in enumerate("ABCDEFG", start=1)]
    text, kept = neva_service._split_pins(f"hello\n{tag}", places)
    assert text == "hello" and [p.name for p in kept] == shown


def test_a_place_she_names_stays_on_the_map():
    places = [_place("LuLu Exchange", 337), _place("Al Dahab Exchange", 544), _place("Index", 556)]
    _, kept = neva_service._split_pins("**Al Dahab Exchange** is in the index.\n[pins:1]", places)
    assert [p.name for p in kept] == ["LuLu Exchange", "Al Dahab Exchange"], "not a lower-case word"


def test_a_name_inside_a_longer_name_is_not_a_mention():
    # New York, 2026-12-17: the office tower was pinned as a sunset viewpoint.
    places = [_place("SUMMIT One Vanderbilt", 503), _place("One Vanderbilt", 511), _place("Top of The Rock", 628)]
    _, kept = neva_service._split_pins("**SUMMIT One Vanderbilt** is magical.\n[pins:1,3]", places)
    assert [p.name for p in kept] == ["SUMMIT One Vanderbilt", "Top of The Rock"]


def test_an_empty_answer_after_a_search_is_asked_for_once_more(scripted):
    calls, script, results = scripted
    results[3000] = EXCHANGES[:2]
    script.extend([_reply(call="money exchange"), _reply(text=""), _reply(text="LuLu Exchange, 337 m.")])
    assert _chat()["text"] == "LuLu Exchange, 337 m."
    assert calls["gemini"][2]["models"] == neva_service._MODELS[::-1], "the other model first"


def test_two_empty_answers_still_tell_the_user_what_was_found(scripted):
    _, script, results = scripted
    results[3000] = EXCHANGES[:2]
    script.extend([_reply(call="money exchange"), _reply(text=""), _reply(text="")])
    reply = _chat()
    assert "**LuLu Exchange** — 337 m away" in reply["text"] and len(reply["places"]) == 2
    script.extend([_reply(call="camel milk"), _reply(text=""), _reply(text="")])
    results.clear()
    assert "couldn't find one near you" in _chat()["text"]


def test_the_honesty_rules_are_always_there(scripted):
    calls, script, _ = scripted
    script.extend([_reply(text="Hi!"), _reply(text="Hi!")])
    _chat("hello")
    _chat("hello", voice=True)
    for call in calls["gemini"]:
        assert neva_service.NEVA_HONESTY_RULES in call["body"]["system_instruction"]["parts"][0]["text"]


# ── "Near me" searches ask Google, not our table of names ───────────────────

@pytest.fixture
def search_world(monkeypatch):
    """places_service.search with Redis, our database and Google replaced."""
    from app.services import places_service

    cache, asked = {}, {"db": 0, "text": [], "typed": []}

    async def _get(key):
        return cache.get(key)

    async def _set(key, value, *a, **k):
        cache[key] = value

    class _Repo:
        def __init__(self, session): ...

        async def search_by_name(self, **k):
            asked["db"] += 1
            return []

    def _raw(name, dlat):
        return {"id": name, "displayName": {"text": name}, "types": ["pharmacy"],
                "location": {"latitude": AL_DANAH[0] + dlat, "longitude": AL_DANAH[1]},
                "formattedAddress": f"{name} street"}

    async def _text(*, query, latitude, longitude, radius_m=None):
        asked["text"].append((query, radius_m))
        return [_raw("Text", 0.002)]

    async def _typed(*, latitude, longitude, place_type, radius):
        asked["typed"].append((place_type, radius))
        return [_raw("Far", 0.009), _raw("Near", 0.001)]

    async def _all(dicts):
        return [PlaceResponse(**d) for d in dicts]

    monkeypatch.setattr(places_service.place_cache_service, "get_cached", _get)
    monkeypatch.setattr(places_service.place_cache_service, "set_cached", _set)
    monkeypatch.setattr(places_service, "AttractionRepository", _Repo)
    monkeypatch.setattr(places_service, "_visible_responses", _all)
    monkeypatch.setattr(places_service, "spawn_background", lambda coro: coro.close())
    monkeypatch.setattr(places_service.google_places_client, "text_search", _text)
    monkeypatch.setattr(places_service.google_places_client, "nearby_search_typed", _typed)
    return places_service, asked


def _search(places_service, query, **kw):
    return asyncio.run(places_service.search(
        query=query, latitude=AL_DANAH[0], longitude=AL_DANAH[1], **kw)).places


def test_near_me_skips_the_name_match_and_keeps_each_radius_apart(search_world):
    ps, asked = search_world
    _search(ps, "playground", radius_m=3000, near_me=True)
    _search(ps, "playground", radius_m=10000, near_me=True)
    _search(ps, "playground", radius_m=3000, near_me=True)  # from the cache
    assert asked["db"] == 0
    assert asked["text"] == [("playground", 3000), ("playground", 10000)]


def test_a_search_by_name_still_looks_in_our_database_first(search_world):
    ps, asked = search_world
    _search(ps, "Kinniya Base Hospital")
    assert asked["db"] == 1 and asked["text"] == [("Kinniya Base Hospital", None)]


def test_typed_near_me_results_are_nearest_first_with_an_address(search_world):
    ps, asked = search_world
    found = _search(ps, "pharmacy", radius_m=3000, near_me=True)
    assert asked["typed"] == [("pharmacy", 3000)] and asked["db"] == 0
    assert [(p.name, p.address) for p in found] == [("Near", "Near street"), ("Far", "Far street")]


def test_google_ranks_errands_by_distance_and_outings_by_popularity():
    from app.services import google_places_client as g
    assert {"pharmacy", "atm", "police", "gas_station"} <= g.NEAREST_FIRST_TYPES
    assert "hospital" not in g.NEAREST_FIRST_TYPES, "nearest-first gave clinics: see MAIN_TYPES"
    assert not {"restaurant", "cafe", "lodging", "museum", "park", "beach"} & g.NEAREST_FIRST_TYPES
    assert g.NEAREST_FIRST_TYPES <= set(g.NEARBY_TERM_TYPES.values()), "no type we never ask for"



def test_hospital_answers_saved_before_the_main_type_rule_are_not_reused(search_world, monkeypatch):
    """Answers cached before 2026-12-18 hold clinics: hospitals get their own key."""
    ps, asked = search_world
    keys = []
    saved = ps.place_cache_service.set_cached

    async def _set(key, value, *a, **k):
        keys.append(key)
        return await saved(key, value, *a, **k)

    monkeypatch.setattr(ps.place_cache_service, "set_cached", _set)
    _search(ps, "hospital", radius_m=3000, near_me=True)
    _search(ps, "pharmacy", radius_m=3000, near_me=True)
    assert asked["typed"] == [("hospital", 3000), ("pharmacy", 3000)]
    assert any(":near:hospital:main:" in k for k in keys)
    assert any(":near:pharmacy:" in k for k in keys)


def test_yoga_and_tourist_information_are_searched_by_type():
    """"yoga wellness centre" missed studios 30 m away; "tourist information"
    gave a luggage service and a tour agency (2026-12-17)."""
    from app.services import google_places_client as g
    assert g.resolve_nearby_term("Yoga studio") == "yoga_studio"
    assert g.resolve_nearby_term("tourist information centre") == "tourist_information_center"
    assert g.MAIN_TYPES["tourist_information_center"] == ("tourist_information_center", "visitor_center")


# ── Step 4: open now, rating, cheap, near a named place (2026-12-18) ────────

@pytest.fixture
def detailed(scripted, monkeypatch):
    """`scripted`, plus Google's filtered search and the place lookup."""
    calls, script, results = scripted
    calls["detailed"], calls["locate"] = [], []

    async def _detailed(*, query, latitude, longitude, radius_m, **filters):
        calls["detailed"].append({"query": query, "at": (latitude, longitude), "radius_m": radius_m, **filters})
        return PlacesNearbyResponse(places=list(results.get(int(radius_m), [])))

    async def _locate(query, latitude, longitude):
        calls["locate"].append(query)
        return {"name": "Zayed International Airport", "latitude": 24.43, "longitude": 54.65} if "airport" in query.lower() else None

    monkeypatch.setattr(neva_service.places_service, "search_detailed", _detailed)
    monkeypatch.setattr(neva_service.places_service, "locate", _locate)
    return calls, script, results


def _call_with(**args):
    return {"candidates": [{"content": {"role": "model", "parts": [
        {"functionCall": {"name": "find_places", "args": args}}]}}]}


def _sent_to_her(calls):
    """What find_places answered, as she saw it."""
    return calls["gemini"][-1]["body"]["contents"][-1]["parts"][0]["functionResponse"]["response"]


def test_open_now_asks_google_and_tells_her_so(detailed):
    calls, script, results = detailed
    open_one = _place("LuLu Exchange", 337)
    open_one.opening_hours = {"open_now": True, "weekday_text": ["Monday: Open 24 hours"]}
    results[3000] = [open_one]
    script.extend([_call_with(query="pharmacy", open_now=True), _reply(text="LuLu is open.\n[pins:1]")])
    reply = _chat("Find a pharmacy open right now.")
    assert calls["search"] == [] and calls["detailed"] == [
        {"query": "pharmacy", "at": AL_DANAH, "radius_m": 3000, "open_now": True}]
    sent = _sent_to_her(calls)
    assert sent["only_places"] == ["open right now, according to Google"]
    assert sent["places"][0]["open_now"] is True
    assert [p.name for p in reply["places"]] == ["LuLu Exchange"]


def test_a_plain_search_is_unchanged(scripted):
    calls, script, results = scripted
    results[3000] = EXCHANGES
    script.extend([_reply(call="money exchange"), _reply(text="LuLu.\n[pins:2]")])
    _chat()
    assert "only_places" not in _sent_to_her(calls) and "searched_around" not in _sent_to_her(calls)


@pytest.mark.parametrize("args, sent", [
    ({"min_rating": 4.7}, {"min_rating": 4.5}),
    ({"min_rating": "4"}, {"min_rating": 4.0}),
    ({"min_rating": "great"}, {}),
    ({"min_rating": 0.5}, {}),
    ({"open_now": "yes", "cheap": True}, {"cheap": True}),
])
def test_her_filters_are_checked(args, sent):
    assert neva_service._filters(args) == sent


def test_near_a_named_place_searches_there_and_says_from_where(detailed):
    calls, script, results = detailed
    results[3000] = [_place("Airport Hotel", 400)]
    script.extend([_call_with(query="hotel", near="Abu Dhabi airport"), _reply(text="Airport Hotel.\n[pins:1]")])
    reply = _chat("Find accommodation near the airport.")
    assert calls["locate"] == ["Abu Dhabi airport"]
    assert calls["search"] == [{"query": "hotel", "radius_m": 3000, "near_me": True}]
    sent = _sent_to_her(calls)
    assert sent["searched_around"] == "Zayed International Airport"
    assert sent["places"][0]["distance"] == "400 m from Zayed International Airport"
    assert reply["query"] == "hotel near Zayed International Airport"


def test_a_place_google_does_not_know_is_not_guessed(detailed):
    calls, script, _ = detailed
    script.extend([_call_with(query="hotel", near="my cousin's house"), _reply(text="Where is it exactly?")])
    reply = _chat("Find a hotel near my cousin's house.")
    assert calls["search"] == [] and calls["detailed"] == []
    assert "Could not find" in _sent_to_her(calls)["note"] and reply["places"] == []


def test_hours_today_are_the_place_s_own_today():
    p = _place("Café", 100)
    days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    p.opening_hours = {"weekday_text": [f"{d}: 9 AM – 5 PM" for d in days], "utc_offset_min": 0}
    today = days[datetime.now(timezone.utc).weekday()]
    assert neva_service.hours_today(p) == f"{today}: 9 AM – 5 PM"
    p.opening_hours = {"weekday_text": ["Monday: 9 AM – 5 PM"]}
    assert neva_service.hours_today(p) == ""


def test_detailed_search_leaves_out_places_with_few_reviews(monkeypatch):
    """Fake "pharmacies" with 0-4 reviews were the only ones open at 5 am in London."""
    from app.services import places_service as ps
    stored = {}

    async def _get(key):
        return None

    async def _set(key, value, ttl=None):
        stored[key] = (value, ttl)

    async def _google(**kw):
        def raw(name, reviews, dlat):
            return {"id": name, "displayName": {"text": name}, "types": ["pharmacy"], "userRatingCount": reviews,
                    "rating": 4.2, "location": {"latitude": AL_DANAH[0] + dlat, "longitude": AL_DANAH[1]},
                    "regularOpeningHours": {"weekdayDescriptions": ["Monday: Open 24 hours"]}, "utcOffsetMinutes": 240}
        return [raw("Get Pills Online", 0, 0.001), raw("BIOTECH", 4, 0.002), raw("Online Only", 11, 0.02),
                raw("MediRush Pharmacy", 73, 0.03)]

    async def _all(dicts):
        return [PlaceResponse(**d) for d in dicts]

    monkeypatch.setattr(ps.place_cache_service, "get_cached", _get)
    monkeypatch.setattr(ps.place_cache_service, "set_cached", _set)
    monkeypatch.setattr(ps.google_places_client, "text_search_detailed", _google)
    monkeypatch.setattr(ps, "_visible_responses", _all)
    found = asyncio.run(ps.search_detailed(query="pharmacy", latitude=AL_DANAH[0], longitude=AL_DANAH[1],
                                           radius_m=10000, open_now=True)).places
    assert [p.name for p in found] == ["MediRush Pharmacy"]
    assert found[0].opening_hours == {"weekday_text": ["Monday: Open 24 hours"], "utc_offset_min": 240, "open_now": True}
    (key, (_, ttl)), = stored.items()
    assert ":pharmacy:o1r0c0" in key and ttl == 15 * 60
    cheap = asyncio.run(ps.search_detailed(query="cafe", latitude=AL_DANAH[0], longitude=AL_DANAH[1],
                                           radius_m=3000, cheap=True)).places
    assert len(cheap) == 4, "reviews only count for open now and rating"


def test_cheap_is_not_asked_for_places_to_stay(detailed):
    """Google prices restaurants, hardly ever hostels: 'cheap' found none in Tokyo."""
    calls, script, results = detailed
    results[3000] = [_place("Budget Hostel", 300)]
    script.extend([_call_with(query="hostel", cheap=True), _reply(text="Budget Hostel.\n[pins:1]")])
    _chat("Find a safe and affordable hostel nearby.")
    assert calls["detailed"] == [] and calls["search"][0]["query"] == "hostel"


def test_with_hours_brings_hours_without_filtering(detailed):
    calls, script, results = detailed
    results[3000] = [_place("Night Owl Diner", 200)]
    script.extend([_call_with(query="late night restaurant", with_hours=True), _reply(text="Night Owl.\n[pins:1]")])
    _chat("Find a restaurant open after midnight.")
    assert calls["detailed"] == [{"query": "late night restaurant", "at": AL_DANAH, "radius_m": 3000}]
    assert "only_places" not in _sent_to_her(calls)


def test_too_strict_a_search_shows_what_there_is_and_says_so(detailed, monkeypatch):
    calls, script, results = detailed
    results[3000] = [_place("Dim Sum House", 250)]

    async def _detailed(*, query, latitude, longitude, radius_m, **filters):
        calls["detailed"].append(filters)
        return PlacesNearbyResponse(places=[] if filters else list(results.get(int(radius_m), [])))

    monkeypatch.setattr(neva_service.places_service, "search_detailed", _detailed)
    script.extend([_call_with(query="restaurant", min_rating=4.5, cheap=True), _reply(text="Dim Sum House.\n[pins:1]")])
    reply = _chat("Find a cheap, well-rated restaurant.")
    assert calls["detailed"] == [{"min_rating": 4.5, "cheap": True}] * 2 + [{}]
    sent = _sent_to_her(calls)
    assert "only_places" not in sent and "do not claim they meet it" in sent["note"]
    assert [p.name for p in reply["places"]] == ["Dim Sum House"]


def test_a_place_google_returns_twice_is_shown_once():
    twice = [_place("Fort Kochi Beach", 558), _place("Fort Kochi Beach", 560), _place("Mahatma Gandhi Beach", 321)]
    assert [p.name for p in neva_service._distinct(twice)] == ["Fort Kochi Beach", "Mahatma Gandhi Beach"]



# ── A question's keep/drop words (2026-12-18) ───────────────────────────────

def _kind(name, metres, *tags):
    return _place(name, metres).model_copy(update={"tags": list(tags)})


@pytest.mark.parametrize("name, tags, keep, drop, ok", [
    ("The Pottery Shop", ["shopping_mall"], ("pottery",), ("shop",), False),
    ("Clay Pottery Workshop", ["art_studio"], ("pottery",), ("shop",), True),
    ("Bad Beach Bangkok", [], ("kind:beach",), (), False),
    ("Bondi Beach", ["beach", "tourist_attraction"], ("kind:beach",), ("club",), True),
    ("TRIBE Sky Beach Club", ["bar", "beach"], ("kind:beach",), ("club",), False),
    ("Bangkok PAC", ["tourist_information_center", "tour_agency"], (), ("kind:tour agency",), False),
    ("Bangkok PAC", ["tourist_information_center", "tour_agency"], ("name:information",), (), False),
    ("TfL Visitor Centre", ["tourist_information_center", "tour_agency"], ("name:information", "name:visitor"), (), True),
])
def test_a_place_must_pass_the_questions_words(name, tags, keep, drop, ok):
    accept = neva_service.place_filter(keep, drop)
    assert accept(_kind(name, 100, *tags)) is ok


def test_no_words_no_filter():
    assert neva_service.place_filter((), ()) is None


def test_the_wrong_kinds_never_reach_her_and_the_search_widens(scripted):
    from app.services.neva_questions import Guide
    calls, script, results = scripted
    results[3000] = [_kind("TRIBE Sky Beach Club", 891, "bar", "beach"), _kind("Bad Beach Bangkok", 155)]
    results[10000] = [_kind("Bang Kachao Beach", 7400, "beach")]
    script.append(_reply(call="beach"))
    script.append(_reply(text="The closest real beach is **Bang Kachao Beach** ✨"))
    guide = Guide("Couples", "", True, "", ("kind:beach",), ("club", "bar"))
    reply = _chat("Find a quiet beach away from crowds.", guide=guide)
    assert [c["radius_m"] for c in calls["search"]] == [3000, 10000]
    sent = calls["gemini"][1]["body"]["contents"][-1]["parts"][0]["functionResponse"]["response"]
    assert [p["name"] for p in sent["places"]] == ["Bang Kachao Beach"]
    assert [p.name for p in reply["places"]] == ["Bang Kachao Beach"]


def test_no_pinned_claim_over_an_empty_map(scripted):
    """Tokyo, 2026-12-18: "no boat rental nearby", then "I've pinned it below"."""
    calls, script, results = scripted
    script.append(_reply(call="boat rental"))
    script.append(_reply(text="I couldn't find a boat rental near Shinjuku. I've pinned it on the map below 🗺️. Try the river cruises instead!\n[pins:none]"))
    reply = _chat("Find a boat rental service.")
    assert reply["places"] == []
    assert reply["text"] == "I couldn't find a boat rental near Shinjuku. Try the river cruises instead!"
