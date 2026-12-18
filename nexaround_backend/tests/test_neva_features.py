"""Neva and NexAround's own features (step 5 of the client's ready-made questions).

Taxis, luggage, tours, events, deals, trip plans and "I want to offer…" are
answered from Experiences, Near Buzz, City Guides, the ride-app lookup and
Radical Storage. Apps up to 1.0.26 open any button type they don't know as
the Living Map, so new buttons go only to an app that says it has them.
"""
import asyncio
from datetime import date

import pytest

from app.api.v1.neva import NevaChatRequest, NevaChatResponse
from app.services import neva_features, neva_service
from tests.test_neva_places import AL_DANAH, EXCHANGES, _place, scripted  # noqa: F401

NEW_APP = frozenset({"experiences", "nearbuzz", "city_guides", "list_experience", "links"})
DB = object()  # The tools are faked; chat only needs to know there is one.


def _calls(*calls, text=None):
    parts = [{"functionCall": {"name": n, "args": a}} for n, a in calls]
    if text:
        parts.append({"text": text})
    return {"candidates": [{"content": {"role": "model", "parts": parts}}]}


def _say(text):
    return _calls(text=text)


@pytest.fixture
def tools(monkeypatch, scripted):  # noqa: F811
    """Every new tool on, each answered from a table."""
    data = {"experiences": [], "listings": [], "rides": ({"country": "", "apps": []}, []),
            "luggage": None, "cities": ["London", "Paris"], "asked": []}

    async def _declarations(db, user_id):
        return [neva_features.FIND_EXPERIENCES, neva_features.FIND_EVENTS,
                neva_features.RIDE_APPS, neva_features.LUGGAGE_STORAGE] if db is not None else []

    async def _experiences(db, lat, lng):
        data["asked"].append("experiences")
        return data["experiences"]

    async def _listings(db, lat, lng, kind, when):
        data["asked"].append(f"near_buzz:{kind}:{when}")
        return data["listings"]

    async def _rides(db, lat, lng, api_key):
        data["asked"].append("rides")
        return data["rides"]

    async def _luggage(db, lat, lng):
        data["asked"].append("radical")
        return data["luggage"]

    async def _cities(db):
        return data["cities"]

    monkeypatch.setattr(neva_features, "declarations", _declarations)
    monkeypatch.setattr(neva_features, "nearby_experiences", _experiences)
    monkeypatch.setattr(neva_features, "nearbuzz_listings", _listings)
    monkeypatch.setattr(neva_features, "ride_app_rows", _rides)
    monkeypatch.setattr(neva_features, "radical_storage_row", _luggage)
    monkeypatch.setattr(neva_features, "city_guide_cities", _cities)
    return scripted, data


def _chat(message, **kw):
    args = dict(api_key="k", latitude=AL_DANAH[0], longitude=AL_DANAH[1], area="Al Danah", db=DB)
    args.update(kw)
    return asyncio.run(neva_service.chat(message, **args))


def _sent(calls, n=1):
    """What her n-th tool results were."""
    return [p["functionResponse"] for p in calls["gemini"][n]["body"]["contents"][-1]["parts"]]


# ── Which buttons an app gets ────────────────────────────────────────────────

def test_only_known_features_count():
    assert neva_features.app_features(["Experiences", "links", "teleport", 3]) == {"experiences", "links"}
    assert neva_features.app_features(None) == frozenset()
    assert neva_features.app_features("experiences") == frozenset()


def test_an_old_app_never_gets_a_button_it_would_open_as_the_map():
    text = "Try the dolphin trip ✨\n[action:experiences|Open Experiences]"
    assert neva_features.keep_actions(text, frozenset()) == "Try the dolphin trip ✨"
    assert neva_features.keep_actions(text, NEW_APP) == text
    old = "Plan it here\n[action:plans|Open Odyssey Planner]"
    assert neva_features.keep_actions(old, frozenset()) == old


def test_the_request_and_reply_carry_features_and_links():
    body = NevaChatRequest(message="taxi", features=["links", "experiences"])
    assert body.features == ["links", "experiences"]
    assert NevaChatRequest(message="taxi").features is None
    reply = NevaChatResponse(text="hi", links=[{"kind": "luggage", "label": "Book", "url": "https://x"}])
    assert reply.links[0].url == "https://x" and reply.links[0].ios_url == ""
    assert NevaChatResponse(text="hi").links == []


def test_she_is_told_only_about_the_buttons_this_app_has():
    full = neva_features.prompt(NEW_APP, ["London", "Paris"])
    for tag in ("[action:experiences|", "[action:nearbuzz|", "[action:city_guides|", "[action:list_experience|"):
        assert tag in full
    assert "London, Paris" in full and "Never suggest it for another city" in full
    assert "does not list car, scooter" in full
    assert neva_features.prompt(frozenset(), ["London"]) == ""
    only = neva_features.prompt(frozenset({"experiences"}), ["London"])
    assert "[action:experiences|" in only and "nearbuzz" not in only and "City Guides" not in only
    assert "City Guides" not in neva_features.prompt(frozenset({"city_guides"}), [])


def test_old_apps_get_the_tools_but_not_the_buttons(tools):
    (calls, script, _), _data = tools
    script.append(_say("Hello ✨"))
    _chat("hi")
    system = calls["gemini"][0]["body"]["system_instruction"]["parts"][0]["text"]
    names = [d["name"] for d in calls["gemini"][0]["body"]["tools"][0]["function_declarations"]]
    assert names == ["find_places", "find_experiences", "find_events", "ride_apps", "luggage_storage"]
    assert "NEXAROUND'S OWN DATA" in system and "MORE NEXAROUND FEATURES" not in system


def test_without_a_database_she_has_only_find_places(scripted):  # noqa: F811
    calls, script, _ = scripted
    script.append(_say("Hello"))
    asyncio.run(neva_service.chat("hi", api_key="k", latitude=1.0, longitude=2.0))
    names = [d["name"] for d in calls["gemini"][0]["body"]["tools"][0]["function_declarations"]]
    assert names == ["find_places"]


def test_no_events_tool_while_near_buzz_is_off(monkeypatch):
    from app.services.nearbuzz import config

    async def _off(user_id):
        return False
    monkeypatch.setattr(config, "enabled_for", _off)
    names = [t["name"] for t in asyncio.run(neva_features.declarations(DB, "u"))]
    assert names == ["find_experiences", "ride_apps", "luggage_storage"]
    assert asyncio.run(neva_features.declarations(None, "u")) == []


# ── Taxis ────────────────────────────────────────────────────────────────────

RIDES = (
    {"country": "United Arab Emirates", "apps": ["Careem", "Uber"],
     "note": "NexAround cannot book a taxi. Name these apps; the user books in the app."},
    [{"kind": "ride_app", "label": "Careem", "ios_url": "https://apps.apple.com/careem",
      "android_url": "https://play.google.com/careem", "icon_url": ""}],
)


def test_a_taxi_question_names_the_countrys_apps_with_store_buttons(tools):
    (calls, script, results), data = tools
    data["rides"] = RIDES
    script.append(_calls(("ride_apps", {})))
    script.append(_say("I can't book taxis, but **Careem** and **Uber** work here — tap below ✨"))
    reply = _chat("Find me a taxi available right now.", features=NEW_APP)
    assert reply["links"] == RIDES[1]
    assert reply["places"] == [] and calls["search"] == []
    assert _sent(calls) == [{"name": "ride_apps", "response": RIDES[0]}]


def test_an_old_app_gets_the_answer_without_buttons(tools, monkeypatch):
    (calls, script, _), data = tools

    async def _rows(db, lat, lng, api_key):
        return RIDES
    monkeypatch.setattr(neva_features, "ride_app_rows", _rows)
    script.append(_calls(("ride_apps", {})))
    script.append(_say("Careem and Uber work here."))
    reply = _chat("taxi please")
    assert "links" not in reply


# ── Tours and activities ─────────────────────────────────────────────────────

DOLPHINS = {"name": "Dolphin Watching Adventure", "provider": "Blue Ocean Adventures",
            "kind": "wildlife", "where": "Trincomalee", "distance": "4.2 km",
            "price": "LKR 28,000 / group", "duration": "2 h 30 min"}


def test_a_tour_question_gets_our_experiences_and_google_places_with_pins(tools):
    (calls, script, results), data = tools
    data["experiences"] = [DOLPHINS]
    results[3000] = EXCHANGES[:2]
    script.append(_calls(("find_experiences", {"place_query": "boat tour"})))
    script.append(_say("**Dolphin Watching Adventure** is 4.2 km away ✨\n[pins:1]\n[action:experiences|Open Experiences]"))
    reply = _chat("Find a sunset cruise or boat ride.", features=NEW_APP)
    assert calls["search"][0]["query"] == "boat tour"
    sent = _sent(calls)[0]["response"]
    assert sent["nexaround_experiences"] == [DOLPHINS]
    assert [p["pin"] for p in sent["google_places"]["places"]] == [1, 2]
    assert reply["text"].endswith("[action:experiences|Open Experiences]")
    assert [p.name for p in reply["places"]] == ["LuLu Exchange"]
    assert reply["query"] == "boat tour"


def test_no_experience_near_says_so(tools):
    (calls, script, results), data = tools
    script.append(_calls(("find_experiences", {"place_query": "pottery workshop"})))
    script.append(_say("No NexAround experience nearby, but…"))
    _chat("Find a pottery, art or craft workshop.")
    sent = _sent(calls)[0]["response"]
    assert sent["nexaround_experiences"] == [] and "No NexAround experience" in sent["note_experiences"]


def test_only_one_map_search_per_answer(tools):
    (calls, script, results), data = tools
    results[3000] = EXCHANGES[:2]
    script.append(_calls(("find_experiences", {"place_query": "food tour"}), ("find_places", {"query": "cooking class"})))
    script.append(_say("Here you go"))
    reply = _chat("Find a local food tour.")
    assert [c["query"] for c in calls["search"]] == ["food tour"]
    first, second = _sent(calls)
    assert first["name"] == "find_experiences" and second["name"] == "find_places"
    assert second["response"] == {"note": "Only one map search per answer; this one was skipped."}
    assert reply["query"] == "food tour"


# ── Events and offers ────────────────────────────────────────────────────────

GIG = {"title": "Jazz Night", "venue": "Blue Room", "distance": "2.1 km",
       "dates": "2026-12-18", "times": "8 pm"}


def test_events_come_from_near_buzz_with_venues_beside_them(tools):
    (calls, script, results), data = tools
    data["listings"] = [GIG]
    results[3000] = EXCHANGES[:1]
    script.append(_calls(("find_events", {"kind": "events", "when": "today", "place_query": "live music bar"})))
    script.append(_say("**Jazz Night** at Blue Room, 8 pm 🎶\n[action:nearbuzz|Open Near Buzz]"))
    reply = _chat("Find live music events happening tonight.", features=NEW_APP)
    assert data["asked"] == ["near_buzz:events:today"]
    # Venues too: Colombo had six listings and no comedy (2026-12-18).
    assert [c["query"] for c in calls["search"]] == ["live music bar"]
    sent = _sent(calls)[0]["response"]
    assert sent["near_buzz"] == [GIG] and sent["google_places"]["query"] == "live music bar"
    assert "[action:nearbuzz|" in reply["text"]


def test_no_listing_falls_back_to_venues(tools):
    (calls, script, results), data = tools
    results[3000] = EXCHANGES[:1]
    script.append(_calls(("find_events", {"kind": "events", "when": "bogus", "place_query": "comedy club"})))
    script.append(_say("No listed show, but…"))
    _chat("Find a comedy show nearby.")
    sent = _sent(calls)[0]["response"]
    assert data["asked"] == ["near_buzz:events:next_days"]
    assert sent["note"] == "Near Buzz has no events near the user for next days."
    assert sent["google_places"]["query"] == "comedy club"


def test_offers_are_asked_as_offers(tools):
    (calls, script, _), data = tools
    script.append(_calls(("find_events", {"kind": "offers", "when": "tomorrow"})))
    script.append(_say("None listed"))
    _chat("Show me special offers from local businesses.")
    assert data["asked"] == ["near_buzz:offers:tomorrow"]
    assert "google_places" not in _sent(calls)[0]["response"]


@pytest.mark.parametrize("card, day, on", [
    ({"days": ["2026-12-18", "2026-12-20"]}, "2026-12-19", False),
    ({"days": ["2026-12-18", "2026-12-20"]}, "2026-12-20", True),
    ({"start_date": "2026-12-17", "end_date": "2026-12-19"}, "2026-12-19", True),
    ({"start_date": "2026-12-18"}, "2026-12-19", False),
    ({"kind": "offer", "start_date": "2026-12-01"}, "2026-12-19", True),
    ({}, "2026-12-19", True),
])
def test_which_day_a_listing_is_on(card, day, on):
    assert neva_features._on(card, date.fromisoformat(day)) is on


# ── Luggage ──────────────────────────────────────────────────────────────────

ROW = {"kind": "luggage", "label": "Book luggage storage in London", "url": "https://tp.media/r?u=x",
       "city": "London", "price": "GBP 5.5"}


def test_luggage_gets_google_places_and_the_radical_storage_button(tools):
    (calls, script, results), data = tools
    data["luggage"] = ROW
    results[3000] = EXCHANGES[:1]
    script.append(_calls(("luggage_storage", {})))
    script.append(_say("You can book Radical Storage — tap below"))
    reply = _chat("Find luggage storage available right now.", features=NEW_APP)
    assert calls["search"][0]["query"] == "luggage storage"
    sent = _sent(calls)[0]["response"]
    assert sent["radical_storage"]["from_price"] == "GBP 5.5 a bag per day"
    assert reply["links"] == [{"kind": "luggage", "label": "Book luggage storage in London",
                               "url": "https://tp.media/r?u=x"}]


def test_no_location_no_lookups(tools):
    (calls, script, _), data = tools
    script.append(_calls(("luggage_storage", {})))
    script.append(_say("Where are you?"))
    _chat("luggage", latitude=None, longitude=None)
    assert data["asked"] == [] and _sent(calls)[0]["response"] == {"error": "The user's location is unknown."}


# ── Trip plans and hosts ─────────────────────────────────────────────────────

def test_a_new_app_hears_about_city_guides_and_the_application(tools):
    (calls, script, _), _data = tools
    script.append(_say("London has a City Guide ✨\n[action:city_guides|Open City Guides]"))
    reply = _chat("Create a walking tour covering nearby attractions.", features=NEW_APP,
                  area="Covent Garden, London")
    system = calls["gemini"][0]["body"]["system_instruction"]["parts"][0]["text"]
    assert "only for London, Paris" in system and "[action:list_experience|" in system
    assert reply["text"].endswith("[action:city_guides|Open City Guides]")


def test_an_old_app_loses_a_new_button_she_adds_anyway(tools):
    (calls, script, _), _data = tools
    script.append(_say("Apply in the app ✨\n[action:list_experience|List your experience]"))
    reply = _chat("I want to offer cooking classes.")
    assert reply["text"] == "Apply in the app ✨"


def test_luggage_pages_are_tried_by_city_then_county():
    # Geoapify calls Soho's city "City of Westminster" and its county "London".
    assert neva_features._city_slugs({"city": "City of Westminster", "county": "London"}) == [
        "westminster", "london"]
    assert neva_features._city_slugs({"city": "New York", "county": "New York County"}) == ["new-york"]
    assert neva_features._city_slugs({"city": "Colombo", "county": "Colombo District"}) == ["colombo"]
    assert neva_features._city_slugs({"city": "", "county": ""}) == []


def test_near_buzz_cards_are_cleaned_and_filtered_by_day(monkeypatch):
    from app.services.nearbuzz import serve

    async def _nearby(db, lat, lng, today, country):
        return {"events": [
            {"kind": "event", "title": "Heart of the Mountain &#8211; Marrickville", "venue": "Rich St",
             "distance_km": 0.1, "days": [today.isoformat()], "times": "11 am"},
            {"kind": "event", "title": "Later gig", "venue": "Hall", "distance_km": 2.0,
             "start_date": "2099-01-01", "end_date": "2099-01-01"},
        ], "offers": []}
    monkeypatch.setattr(serve, "nearby", _nearby)
    got = asyncio.run(neva_features.nearbuzz_listings(DB, -33.9, 151.2, "events", "today"))
    assert got == [{"title": "Heart of the Mountain – Marrickville", "venue": "Rich St",
                    "distance": "0.1 km", "dates": neva_features.local_today(151.2).isoformat(),
                    "times": "11 am"}]
    assert len(asyncio.run(neva_features.nearbuzz_listings(DB, -33.9, 151.2, "events", "next_days"))) == 2


def test_a_city_guide_button_only_in_a_guide_city(tools):
    (calls, script, _), _data = tools
    script.append(_say("Walk the old town ✨\n[action:city_guides|Open City Guides]"))
    reply = _chat("Create a walking tour covering nearby attractions.", features=NEW_APP)
    assert reply["text"] == "Walk the old town ✨"


def test_a_button_without_a_label_gets_one_or_goes():
    # Seen in the 2026-12-18 test: "[action:list_experience]", "[action:ride_apps]".
    assert neva_features.keep_actions("Apply here\n\n[action:list_experience]", NEW_APP) == (
        "Apply here\n\n[action:list_experience|List your experience]")
    assert neva_features.keep_actions("Tap below\n[action:ride_apps]", NEW_APP) == "Tap below"
    assert neva_features.keep_actions("Hi [action:plans|] there", frozenset()) == (
        "Hi [action:plans|Open Odyssey Planner]\nthere")


def test_feature_buttons_need_something_found():
    nothing = {"buttons": set(), "experiences": [], "nearbuzz": []}
    text = "Nothing is listed today ✨\n[action:nearbuzz|Open Near Buzz]"
    assert neva_features.keep_actions(text, NEW_APP, nothing) == "Nothing is listed today ✨"
    assert neva_features.keep_actions("Apply\n[action:list_experience|List your experience]", NEW_APP, nothing) \
        .endswith("[action:list_experience|List your experience]")
    found = {"buttons": {"experiences"}, "experiences": ["Dolphin Watching Adventure"], "nearbuzz": []}
    assert neva_features.keep_actions("Try **Dolphin Watching Adventure** ✨", NEW_APP, found) == (
        "Try **Dolphin Watching Adventure** ✨\n\n[action:experiences|Open Experiences]")
    assert neva_features.keep_actions("Try **Dolphin Watching Adventure** ✨", frozenset(), found) == (
        "Try **Dolphin Watching Adventure** ✨")


def test_near_buzz_button_goes_when_nothing_was_listed(tools):
    (calls, script, results), data = tools
    script.append(_calls(("find_events", {"kind": "offers", "when": "today", "place_query": "restaurant"})))
    script.append(_say("No deals listed today.\n[action:nearbuzz|Open Near Buzz]"))
    reply = _chat("Show me special offers from local businesses.", features=NEW_APP)
    assert reply["text"] == "No deals listed today."


def test_a_second_lookup_she_asks_for_is_run_once(tools):
    """São Paulo, 2026-12-18: no offers listed, then a find_places call and no words."""
    (calls, script, results), data = tools
    results[3000] = EXCHANGES[:2]
    script.append(_calls(("find_events", {"kind": "offers", "when": "today", "place_query": ""})))
    script.append(_calls(("find_places", {"query": "free things to do"})))
    script.append(_say("Nothing listed, but try **LuLu Exchange** ✨\n[pins:1]"))
    reply = _chat("Suggest something low-cost I can do.", features=NEW_APP)
    assert [c["operation"] for c in calls["gemini"]] == ["neva_chat", "neva_chat_places", "neva_chat_places_more"]
    assert reply["text"].startswith("Nothing listed") and [p.name for p in reply["places"]] == ["LuLu Exchange"]
    last = calls["gemini"][2]["body"]["contents"]
    assert last[-1]["parts"][0]["functionResponse"]["name"] == "find_places"


def test_venues_beside_listings_are_pinned_only_when_named(tools):
    (calls, script, results), data = tools
    data["listings"] = [GIG]
    results[3000] = EXCHANGES[:3]
    script.append(_calls(("find_events", {"kind": "events", "when": "today", "place_query": "live music bar"})))
    script.append(_say("**Jazz Night** at Blue Room, 8 pm 🎶"))
    assert _chat("Find live music events happening tonight.", features=NEW_APP)["places"] == []
    script.append(_calls(("find_events", {"kind": "events", "when": "today", "place_query": "live music bar"})))
    script.append(_say("**Jazz Night**, or try **LuLu Exchange** 🎶"))
    reply = _chat("Find live music events happening tonight.", features=NEW_APP)
    assert [p.name for p in reply["places"]] == ["LuLu Exchange"]
