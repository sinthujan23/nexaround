import asyncio
from datetime import datetime, timedelta, timezone

import pytest

from app.services import discovery_research as R, discovery_writer as W

NOW = datetime(2026, 12, 21, 13, 0)  # a Monday


def place(pid, name="Place", lat=51.5, lng=-0.12, types=("museum",), hours=None, **kw):
    p = R.Place(pid, name, lat, lng, R.metres(51.5, -0.12, lat, lng), list(types), hours=hours, **kw)
    p.id = pid
    return p


def research(places=(), minutes=300, sunset=datetime(2026, 12, 21, 15, 53), wet=False):
    return R.Research(NOW, NOW + timedelta(minutes=minutes), minutes, sunset, R.Weather("cloudy, 5°C", wet, True), list(places))


@pytest.mark.parametrize("text, want", [("1 Hour", 60), ("5 Hours", 300), ("Full Day", 600), ("", 300), ("90 min", 90)])
def test_time_available(text, want):
    assert R.minutes_available(text) == want


def test_regular_hours_past_midnight():
    # Google's Monday is day 1; open 18:00, closed Tuesday 02:00.
    h = R.parse_hours(None, {"periods": [{"open": {"day": 1, "hour": 18}, "close": {"day": 2, "hour": 2}}]}, NOW)
    assert (datetime(2026, 12, 21, 18), datetime(2026, 12, 22, 2)) in h


def test_this_weeks_hours_win_and_a_holiday_is_closed():
    current = {"periods": [{"open": {"date": {"year": 2026, "month": 12, "day": 22}, "day": 2, "hour": 9},
                            "close": {"date": {"year": 2026, "month": 12, "day": 22}, "day": 2, "hour": 17}}]}
    regular = {"periods": [{"open": {"day": 1, "hour": 9}, "close": {"day": 1, "hour": 17}}]}
    p = place("P1", hours=R.parse_hours(current, regular, NOW))
    assert R.open_span(p, NOW, NOW + timedelta(hours=5)) is None


def test_always_open_and_not_listed():
    p = place("P1", hours=R.parse_hours(None, {"periods": [{"open": {"day": 0, "hour": 0}}]}, NOW))
    assert R.hours_text(p, NOW) == "Open 24 hours"
    assert R.parse_hours(None, None, NOW) is None
    assert "please check" in R.hours_text(place("P2"), NOW)


@pytest.mark.parametrize("lat, lng, off, want", [
    (51.5, -0.12, 0, datetime(2026, 12, 21, 15, 54)),       # London
    (-33.87, 151.21, 660, datetime(2026, 12, 21, 20, 5)),   # Sydney
    (6.93, 79.84, 330, datetime(2026, 12, 21, 17, 58)),     # Colombo
])
def test_sunset(lat, lng, off, want):
    assert abs(R.sunset_local(lat, lng, NOW, off) - want) < timedelta(minutes=6)


def test_no_sunset_in_polar_night():
    assert R.sunset_local(78.2, 15.6, NOW, 60) is None


def _met(rain, symbol="rain"):
    base = datetime(2026, 12, 21, 13, tzinfo=timezone.utc)
    return {"properties": {"timeseries": [
        {"time": (base + timedelta(hours=i)).isoformat().replace("+00:00", "Z"),
         "data": {"instant": {"details": {"air_temperature": 5.4 + i, "wind_speed": 3}},
                  "next_1_hours": {"summary": {"symbol_code": symbol}, "details": {"precipitation_amount": rain}}}}
        for i in range(8)]}}


def test_weather_line():
    at = datetime(2026, 12, 21, 13, tzinfo=timezone.utc)
    dry = R.summarise_weather(_met(0, "clearsky_day"), at, 180)
    assert dry.text.startswith("clear") and not dry.wet and "5–8°C" in dry.text
    assert R.summarise_weather(_met(2), at, 180).wet


def test_shortlist_leaves_out_closed_far_and_dark_places():
    shut = [(NOW - timedelta(hours=5), NOW - timedelta(hours=1))]
    ok = dict(rating=4.5, reviews=100, summary="x")
    group = [place("a", "Museum", **ok), place("b", "Shut", hours=shut, **ok), place("c", "Far", lat=51.7, **ok),
             place("d", "Garden", types=("park",), **ok)]
    def names(start):
        return [p.name for p in R.shortlist([group], start=start, end=start + timedelta(hours=5),
                                            sunset=datetime(2026, 12, 21, 15, 53), radius_m=15000, wet=False)]
    assert sorted(names(NOW)) == ["Garden", "Museum"]
    assert names(NOW + timedelta(hours=6)) == ["Museum"]


def test_a_place_closed_on_arrival_is_left_out(monkeypatch):
    async def legs(points, key):
        return [R.estimate_leg(a, b) for a, b in zip(points, points[1:])]
    monkeypatch.setattr(R, "route_legs", legs)
    early = [(NOW - timedelta(hours=4), NOW + timedelta(minutes=25))]
    a, b, c = place("P1", "A"), place("P2", "B", hours=early), place("P3", "C", lat=51.51)
    r = research([a, b, c])
    stops, lg, times = asyncio.run(R.plan_route([(a, 60), (b, 45), (c, 45)], r, 51.5, -0.12, "k"))
    assert [p.name for p, _ in stops] == ["A", "C"] and len(lg) == len(times) == 2
    assert times[0][0] == NOW + timedelta(minutes=5)


def test_nothing_runs_past_the_time_available(monkeypatch):
    async def legs(points, key):
        return [R.estimate_leg(a, b) for a, b in zip(points, points[1:])]
    monkeypatch.setattr(R, "route_legs", legs)
    ps = [place(f"P{i}", f"N{i}") for i in range(4)]
    stops, _, times = asyncio.run(R.plan_route([(p, 60) for p in ps], research(ps, minutes=120), 51.5, -0.12, "k"))
    assert len(stops) == 2 and times[-1][0] + timedelta(minutes=times[-1][1]) <= NOW + timedelta(minutes=125)


def _answer(**kw):
    base = {"title": "T", "intro": "I", "must_try_food": "", "coffee_id": "", "photo_id": "", "sunset_id": "",
            "backups": [], "final_note": "Bye", "stops": [
                {"id": "P1", "minutes": 60, "mood_connection": "Calm [[Fake Cafe]] (P9)", "experience": "See https://fake.example/x it.",
                 "dont_miss": "", "food_id": "P9"}]}
    return {**base, **kw}


def test_the_page_has_only_real_places_and_links():
    p = place("P1", "Tate", maps_url="https://maps.google.com/?cid=1", website="https://tate.org.uk")
    park = place("P2", "Green Park", types=("park",))
    r = research([p, park])
    a = _answer(backups=[{"situation": "rain", "id": "P2", "why": "x"}, {"situation": "closure", "id": "P77", "why": "x"}])
    legs, times = [{"mode": "walk", "min": 5, "m": 400, "estimate": True}], [(NOW, 60)]
    page = W.render(a, r, [(p, 60)], legs, times, links=True)
    assert "### **Stop 1: [[Tate]]**" in page and "(https://maps.google.com/?cid=1)" in page
    assert "fake.example" not in page and "[[Fake" not in page and "P9" not in page
    assert "Backup Plan" not in page          # a park is no rain backup, P77 does not exist
    plain = W.render(a, r, [(p, 60)], legs, times, links=False)
    assert "http" not in plain and "[[Tate]]" in plain


def test_every_placeholder_is_filled_and_places_are_listed():
    p = place("P1", "Tate", hours=[(NOW - timedelta(hours=3), NOW + timedelta(hours=5))], rating=4.6, reviews=900)
    text = W.build_prompt(research([p]), lat=51.5, lng=-0.12, location="London", mood="Sad", mode="Hidden Gems",
                          companions="Solo", time_available="5 Hours")
    assert "P1 | Tate | museum" in text and "open 10:00 AM to 6:00 PM" in text
    assert not __import__("re").search(r"\{\w+\}", text)


def test_a_museum_with_a_cafe_is_not_food_and_light_rain_is_not_wet():
    m = place("P1", types=("museum", "cafe", "gift_shop"))
    assert not m.is_food and place("P2", types=("cafe", "food")).is_food
    at = datetime(2026, 12, 21, 13, tzinfo=timezone.utc)
    light = R.summarise_weather(_met(0.3), at, 300)
    assert "umbrella" in light.text and not light.wet


@pytest.mark.parametrize("mood", list(R._MOODS))
@pytest.mark.parametrize("mode", list(R._MODES) + ["Family Time", "Unknown"])
def test_at_most_six_searches(mood, mode):
    for wet in (True, False):
        for dark, late in ((False, False), (True, False), (True, True)):
            assert 3 <= len(R.queries(mood, mode, wet, dark, late)) <= 6


def test_unchecked_words_are_taken_out():
    assert W._honest("A quiet garden with a peaceful, calm atmosphere.") == "A garden with an atmosphere."
    assert W._honest("Calm your mind in quiet green spaces.") == "Calm your mind in green spaces."


def test_the_number_of_stops_follows_the_time_and_the_list():
    ps = [place(f"P{i}") for i in range(3)]
    assert W._stops(research(ps)) == (3, 3) and R.stop_range(300) == (5, 6) and W._schema(3, 3)["properties"]["stops"]["minItems"] == "3"
    assert "minItems" not in W._SCHEMA["properties"]["stops"]


@pytest.fixture
def no_google(monkeypatch):
    async def legs(points, key):
        return [R.estimate_leg(a, b) for a, b in zip(points, points[1:])]
    monkeypatch.setattr(R, "route_legs", legs)


def test_an_early_start_waits_for_the_first_place_to_open(no_google):
    m = place("P1", hours=[(NOW + timedelta(hours=3), NOW + timedelta(hours=9))])
    stops, _, times = asyncio.run(R.plan_route([(m, 60)], research([m], minutes=600, sunset=None), 51.5, -0.12, "k"))
    assert times == [(NOW + timedelta(hours=3), 60)]


def test_the_order_changes_when_a_place_would_be_closed(no_google):
    soon = place("P2", "Closes soon", hours=[(NOW - timedelta(hours=4), NOW + timedelta(minutes=50))])
    a = place("P1", "A")
    stops, _, _ = asyncio.run(R.plan_route([(a, 60), (soon, 40)], research([a, soon]), 51.5, -0.12, "k"))
    assert [p.name for p, _ in stops] == ["Closes soon", "A"]


def test_a_zigzag_is_straightened(no_google):
    near, far, near2 = place("P1", "N1", lat=51.51), place("P2", "F", lat=51.58), place("P3", "N2", lat=51.512)
    stops, _, _ = asyncio.run(R.plan_route([(near, 45), (far, 45), (near2, 45)], research([near, far, near2], minutes=600), 51.5, -0.12, "k"))
    assert [p.name for p, _ in stops][-1] == "F"


def test_sunrise():
    assert abs(R.sunset_local(51.5, -0.12, NOW, 0, rise=True) - datetime(2026, 12, 21, 8, 4)) < timedelta(minutes=6)


def test_a_tip_needs_facts():
    p, r = place("P1", "Tate"), research([])
    a = _answer(); a["stops"][0]["dont_miss"] = "Look around."
    args = (r, [(p, 60)], [{"mode": "walk", "min": 5, "m": 400}], [(NOW, 60)])
    assert "Don't Miss" not in W.render(a, *args, links=False)
    p.summary = "Modern art."
    assert "Don't Miss" in W.render(a, *args, links=False)


def test_seven_stops_are_ordered_quickly():
    import time
    ps = [place(f"P{i}", lat=51.5 + (i * 7 % 5) / 100) for i in range(7)]
    t = time.time()
    R.best_order([(p, 45) for p in ps], (51.5, -0.12), research(ps, minutes=600, sunset=None))
    assert time.time() - t < 1.0


def test_a_sunset_place_must_be_open_at_sunset():
    p = place("P1", "Park", types=("park",), hours=[(NOW - timedelta(hours=4), NOW + timedelta(hours=2))])
    r = research([p])
    args = (r, [(p, 60)], [{"mode": "walk", "min": 5, "m": 400}], [(NOW, 60)])
    assert "Sunset" not in W.render(_answer(sunset_id="P1"), *args, links=False)
    p.hours = None
    assert "🌅" in W.render(_answer(sunset_id="P1"), *args, links=False)


def test_the_least_known_place_goes_when_time_is_short(no_google):
    temple = place("P1", "Golden Temple", rating=4.7, reviews=30000)
    park = place("P2", "Small Park", rating=4.2, reviews=60)
    r = research([temple, park], minutes=75)
    stops, _, _ = asyncio.run(R.plan_route([(park, 60), (temple, 60)], r, 51.5, -0.12, "k"))
    assert [p.name for p, _ in stops] == ["Golden Temple"]


def test_six_stops_that_do_not_fit_are_settled_quickly(no_google):
    import time
    ps = [place(f"P{i}", lat=51.5 + (i * 7 % 5) / 100, rating=4, reviews=100 * i) for i in range(7)]
    t = time.time()
    stops, _, _ = asyncio.run(R.plan_route([(p, 90) for p in ps], research(ps, minutes=300, sunset=None), 51.5, -0.12, "k"))
    assert stops and time.time() - t < 2.0


def test_a_car_park_is_not_a_visit():
    raw = {"displayName": {"text": "Golden temple parking and entry"}, "location": {"latitude": 1, "longitude": 1}}
    assert R.to_place(raw, 1, 1) is None and R._HEAVY.search("Museum of Anaesthesia")
    assert not R._HEAVY.search("Warwick Garden")


def test_the_apps_default_rain_is_not_believed():
    assert not R.told_weather("🌧️ Rainy").wet and "not checked" in R.told_weather("🌧️ Rainy").text
    assert R.told_weather("❄️ Snowy").wet and R.told_weather("☀️ Sunny").text == "sunny, as you told us"
    R_ = research([place("P1", rating=4.5, reviews=90)])
    R_.weather = R.told_weather("🌧️ Rainy")
    kw = dict(lat=51.5, lng=-0.12, location="L", mood="Sad", mode="Explore", companions="Solo", time_available="1 Hour")
    assert "do not mention the weather" in W.build_prompt(R_, **kw)


def test_weather_is_not_asked_without_a_name(monkeypatch):
    monkeypatch.setattr(R, "WEATHER_USER_AGENT", "")
    monkeypatch.setattr(R.httpx, "AsyncClient", None)
    assert asyncio.run(R.fetch_weather(51.5, -0.1, 60)) is None


@pytest.mark.parametrize("outcome", ["plan", "nothing", "error"])
def test_the_feature_saves_the_new_plan(monkeypatch, outcome):
    import uuid
    from types import SimpleNamespace as NS
    from app.api.v1 import discovery as api
    from app.schemas.discovery_history import DiscoveryGenerateRequest
    saved, asked = [], {}

    class Db:
        async def __aenter__(self): return self
        async def __aexit__(self, *a): return False
        async def execute(self, q): return NS(scalar_one_or_none=lambda: None)

    class Repo:
        def __init__(self, db): pass
        async def create(self, item):
            saved.append(item)
            return item

    class Settings:
        def __init__(self, db): pass
        async def get_setting(self, k): return k

    async def write(**kw):
        asked.update(kw)
        if outcome == "nothing":
            raise W.NothingOpen("x")
        if outcome == "error":
            raise RuntimeError("google down")
        return "THE PLAN"

    monkeypatch.setattr(api, "async_session", Db)
    monkeypatch.setattr(api, "DiscoveryHistoryRepository", Repo)
    monkeypatch.setattr(api, "SettingsService", Settings)
    monkeypatch.setattr(W, "write_plan", write)
    req = DiscoveryGenerateRequest(location="Fort", mode="Explore", latitude=6.9, longitude=79.8, companions="Solo",
                                   weather="🌧️ Rainy", time_available="5 Hours", mood="Happy", time_of_day="3:00 PM")
    asyncio.run(api._run_discovery_generation(uuid.uuid4(), req))
    assert asked["google_key"] == "google_maps_api_key" and not asked.get("links")
    assert [i.result for i in saved] == {"plan": ["THE PLAN"], "nothing": [W.NOTHING_OPEN], "error": []}[outcome]


def test_rainy_day_is_indoors_even_under_a_clear_sky():
    asked = R.queries("Happy", "Rainy Day", False, False, False)
    assert "museum" in asked and not any("viewpoint" in q for q in asked)
    kw = dict(lat=51.5, lng=-0.12, location="L", mood="Happy", companions="Solo", time_available="5 Hours")
    r = research([place("P1", rating=4.5, reviews=90)])
    assert "indoor places only" in W.build_prompt(r, mode="Rainy Day", **kw)
    assert "outdoor places are fine" in W.build_prompt(r, mode="Explore", **kw)


# ── Scenic drive and the rain backup (2026-12-21) ────────────────────────────

def _raw(pid, lat, lng, kind="scenic_spot", reviews=2000, country="PT"):
    return {"id": pid, "displayName": {"text": pid}, "location": {"latitude": lat, "longitude": lng},
            "types": [kind], "primaryType": kind, "rating": 4.7, "userRatingCount": reviews, "utcOffsetMinutes": 0,
            "regularOpeningHours": {"periods": [{"open": {"day": 0, "hour": 0}}]},
            "addressComponents": [{"shortText": country, "types": ["country", "political"]}]}


def _drive(monkeypatch, sights, minutes=300, country="PT", **kw):
    asked = []

    async def search(q, box, key):
        asked.append(q)
        pool = sights if "viewpoint" in q else [_raw("Palace", 38.79, -9.42, "museum")] if "attraction" in q \
            else [_raw("Cafe", 38.78, -9.45, "cafe")]
        return [p for p in pool if box[0] <= p["location"]["latitude"] <= box[2] and box[1] <= p["location"]["longitude"] <= box[3]]
    monkeypatch.setattr(R, "_search_box", search)
    guess = datetime.now(timezone.utc).replace(tzinfo=None)
    r = asyncio.run(R.collect_drive(lat=38.7223, lng=-9.1393, minutes=minutes, near=False, low=False, country=country,
                                    weather=R.Weather("clear", False, True), api_key="k", guess=guess, **kw))
    return r, asked


WEST = [_raw("Roca", 38.78, -9.498, reviews=72000), _raw("Boca", 38.69, -9.43, reviews=52000), _raw("Azenhas", 38.84, -9.46)]


def _daylight(monkeypatch):
    monkeypatch.setattr(R, "sunset_local", lambda lat, lng, day, off, rise=False: day + timedelta(hours=-9 if rise else 9))


def test_a_drive_leaves_town_and_goes_one_way(monkeypatch):
    _daylight(monkeypatch)
    r, asked = _drive(monkeypatch, WEST + [_raw("City park", 38.725, -9.14), _raw("East view", 38.72, -8.85)])
    names = {p.name for p in r.places}
    assert r.drive and {"Roca", "Boca", "Azenhas", "Palace", "Cafe"} == names
    assert len(asked) == 6                    # no dearer than the usual plan


def test_a_shop_is_no_reason_to_drive(monkeypatch):
    _daylight(monkeypatch)
    for kind, want in (("toy_store", False), ("doctor", False), ("castle", True), ("history_museum", True)):
        assert place("P1", types=(kind, "tourist_attraction")).is_sight is want
    monkeypatch.setattr(R, "to_place", lambda raw, lat, lng, real=R.to_place: real(
        {**raw, "primaryType": "toy_store"} if raw["id"] == "Palace" else raw, lat, lng))
    assert _drive(monkeypatch, WEST[:2])[0] is None


def test_a_drive_stays_in_the_country(monkeypatch):
    _daylight(monkeypatch)
    abroad = [_raw(f"Abroad {i}", 38.72 + i / 50, -8.85, reviews=90000, country="ES") for i in range(4)]
    for country in ("PT", None):
        r, _ = _drive(monkeypatch, WEST + abroad + [_raw("Near", 38.72, -9.23)], country=country)
        assert r and not any("Abroad" in p.name for p in r.places)
    assert _drive(monkeypatch, abroad)[0] is None


def test_no_drive_without_enough_to_see(monkeypatch):
    _daylight(monkeypatch)
    assert _drive(monkeypatch, WEST[:1])[0] is None
    r, _ = _drive(monkeypatch, WEST[:2])                # two views and a palace nearby are enough
    assert {p.name for p in r.places} == {"Roca", "Boca", "Palace", "Cafe"}
    assert _drive(monkeypatch, [])[0] is None


def test_the_drive_is_only_for_scenic_drive_in_dry_daylight(monkeypatch):
    calls = []

    async def drive(**kw):
        calls.append(kw)

    async def search(*a):
        return [_raw("P", 38.72, -9.14, "museum")]
    monkeypatch.setattr(R, "collect_drive", drive)
    monkeypatch.setattr(R, "_search", search)

    def go(mode="Scenic Drive", wet=False, left=9, **kw):
        async def weather(*a):
            return R.Weather("x", wet, True)
        monkeypatch.setattr(R, "fetch_weather", weather)
        monkeypatch.setattr(R, "sunset_local", lambda lat, lng, day, off, rise=False: day + timedelta(hours=-9 if rise else left))
        lng = (12 - datetime.now(timezone.utc).hour) * 15          # where it is noon
        calls.clear()
        r = asyncio.run(R.collect(lat=38.7, lng=lng, mood="Happy", mode=mode, time_available="5 Hours",
                                  user_weather="", api_key="k", **kw))
        assert not r.drive                                          # the usual plan when there is no drive
        return len(calls)
    assert go() == 1
    assert go("Explore") == go(wet=True) == go(left=1) == go(drive=False) == 0


def _trip(monkeypatch, legs, minutes=300, stops=3):
    far = [place(f"P{i}", f"V{i}", lat=51.5, lng=-0.12 + i * 0.12, types=("scenic_spot",), rating=4.7, reviews=900)
           for i in range(1, stops + 1)]
    r = research(far, minutes=minutes, sunset=datetime(2026, 12, 21, 20, 0))
    r.drive = True
    sent = []

    async def route(points, key, drive=False):
        sent.append(points)
        got = legs(points)
        return got and [{"mode": "drive", "min": m, "m": m * 900, "estimate": False} for m in got]
    monkeypatch.setattr(R, "route_legs", route)
    return r, asyncio.run(R.plan_route([(p, 45) for p in far], r, 51.5, -0.12, "k")), sent


def test_the_way_back_fits_in_the_time(monkeypatch):
    r, (stops, legs, times), sent = _trip(monkeypatch, lambda pts: [20] * (len(pts) - 1))
    assert len(legs) == len(stops) + 1 and sent[0][0] == sent[0][-1] == (51.5, -0.12)
    assert times[-1][0] + timedelta(minutes=times[-1][1] + legs[-1]["min"]) <= r.until


def test_a_drive_is_not_all_driving(monkeypatch):
    _, (stops, legs, _), sent = _trip(monkeypatch, lambda pts: [45] * (len(pts) - 1))
    assert len(stops) == 3 and sum(l["min"] for l in legs) <= 180
    _, (stops, legs, _), sent = _trip(monkeypatch, lambda pts: [55] * (len(pts) - 1))
    assert 0 < len(stops) < 3 and len(sent) > 1 and sum(l["min"] for l in legs) <= 180


def test_no_road_means_no_drive(monkeypatch):
    assert _trip(monkeypatch, lambda pts: None)[1] == ([], [], [])


@pytest.mark.parametrize("answer", [{"status": "ZERO_RESULTS"}, {"status": "OK", "routes": [{"legs": [
    {"distance": {"value": 9000}, "duration": {"value": 900}, "steps": [{"maneuver": "ferry"}]}]}]}])
def test_a_ferry_is_not_a_road(monkeypatch, answer):
    from types import SimpleNamespace as NS

    class Client:
        def __init__(self, **kw): pass
        async def __aenter__(self): return self
        async def __aexit__(self, *a): return False
        async def get(self, *a, **kw): return NS(json=lambda: answer, status_code=200, headers={}, content=b"")
    monkeypatch.setattr(R.httpx, "AsyncClient", Client)
    pts = [(51.5, -0.12), (51.5, 0.0)]
    assert asyncio.run(R.route_legs(pts, "k", True)) is None
    assert asyncio.run(R.route_legs(pts, "k"))[0]["mode"] == "drive"


def test_the_usual_plan_when_the_drive_cannot_be_made(monkeypatch):
    tried = []

    async def collect(drive=True, **kw):
        tried.append(drive)
        r = research([place("P1", rating=4.5, reviews=90)])
        r.drive = drive
        return r

    async def ask(*a):
        return {"stops": [{"id": "P1", "minutes": 45}], "backups": []}

    async def route(chosen, r, *a):
        return ([], [], []) if r.drive else (chosen, [R.estimate_leg((51.5, -0.12), (51.51, -0.12))], [(NOW, 45)])
    monkeypatch.setattr(R, "collect", collect)
    monkeypatch.setattr(R, "plan_route", route)
    monkeypatch.setattr(W, "_ask", ask)
    text = asyncio.run(W.write_plan(location="L", lat=51.5, lng=-0.12, mood="Happy", mode="Scenic Drive", companions="Solo",
                                    time_available="5 Hours", user_weather="", gemini_key="g", google_key="k"))
    assert tried == [True, False] and "Stop 1" in text and "Drive Back" not in text


@pytest.mark.parametrize("types, name, summary, indoor", [
    (("castle", "historical_place", "museum"), "Castelo de São Jorge", "Moorish castle", False),
    (("museum",), "Open Air Museum", "", False), (("art_museum",), "Tate", "Modern art", True),
    (("aquarium",), "Oceanário", "", True), (("history_museum",), "City Museum", "Museum with palace ruins", False),
    (("tourist_attraction",), "LX Factory", "", False), (("scenic_spot",), "View", "", False),
    (("shopping_mall",), "Trafalgar Place Flower Market", "", False), (("shopping_mall",), "City Mall", "", True)])
def test_what_is_indoors(types, name, summary, indoor):
    assert place("P1", name, types=types, summary=summary).is_indoor is indoor


def _backup(picked, places):
    r = research([place("P1", "Stop", rating=4.5, reviews=90)] + places)
    a = {"title": "T", "intro": "I", "stops": [{"id": "P1"}], "backups": [{"situation": "closure", "id": "P9", "why": "x."},
                                                                       {"situation": "Rain", "id": picked, "why": "A dry indoor site."}]}
    return W.render(a, r, [(r.places[0], 45)], [R.estimate_leg((51.5, -0.12), (51.51, -0.12))], [(NOW, 45)], links=False)


def test_the_rain_backup_is_really_indoors():
    castle, gallery = place("P2", "Old Castle", types=("castle", "museum")), place("P3", "Gallery", types=("art_gallery",))
    text = _backup("P2", [castle, gallery])
    assert "[[Gallery]]. It is indoors" in text and "Old Castle" not in text
    assert "[[Gallery]]. A dry indoor site." in _backup("P3", [castle, gallery])
    assert "If it rains" not in _backup("P2", [castle])


def test_the_drive_back_is_shown():
    r = research([place("P1", "View", types=("scenic_spot",))])
    r.drive = True
    leg = {"mode": "drive", "min": 40, "m": 32000, "estimate": False}
    text = W.render({"title": "T", "intro": "I", "stops": [{"id": "P1"}]}, r, [(r.places[0], 45)], [leg, leg], [(NOW, 45)], links=False)
    assert "Drive Back to Start:** about 40 min by car (32.0 km)" in text and "64.0 km, with the way back" in text


def test_a_backup_is_not_called_indoor_without_proof():
    market = place("P9", "Flower Market", types=("shopping_mall",))
    r = research([place("P1", "Stop", rating=4.5, reviews=90), market])
    a = {"title": "T", "intro": "I", "stops": [{"id": "P1"}], "backups": [{"situation": "fatigue", "id": "P9", "why": "A close indoor market."}]}
    text = W.render(a, r, [(r.places[0], 45)], [R.estimate_leg((51.5, -0.12), (51.51, -0.12))], [(NOW, 45)], links=False)
    assert "[[Flower Market]]. You can go here instead." in text


def test_a_drive_shortens_the_stops_before_it_drops_one(monkeypatch):
    far = [place(f"P{i}", f"V{i}", lat=51.5, lng=-0.12 + i * 0.12, types=("scenic_spot",), rating=4.7, reviews=900) for i in (1, 2, 3)]
    r = research(far, sunset=datetime(2026, 12, 21, 20, 0))
    r.drive = True

    async def route(points, key, drive=False):
        return [{"mode": "drive", "min": 40, "m": 30000, "estimate": False}] * (len(points) - 1)
    monkeypatch.setattr(R, "route_legs", route)
    stops, legs, times = asyncio.run(R.plan_route([(p, 90) for p in far], r, 51.5, -0.12, "k"))
    assert len(stops) == 3 and all(stay >= R.MIN_STAY for _, stay in times)


def test_the_rain_backup_is_a_known_place_not_the_nearest_door():
    shop = place("P2", "Museum shop", types=("book_store",), rating=4.9, reviews=60)
    small = place("P3", "Small Gallery", types=("art_gallery",), rating=4.2, reviews=60)
    big = place("P4", "Big Museum", lat=51.52, types=("museum",), rating=4.7, reviews=9000)
    assert "[[Big Museum]]. It is indoors" in _backup("P9", [shop, small, big])
