"""Client feedback 2026-12-22 (Kottuvally, Sad + Hidden Gems, 5 hours): the plan
ended after 2.5 hours, a women's college was a stop, and each stop offered a
"food or coffee nearby" the client did not want."""
import asyncio
from datetime import datetime, timedelta

import pytest

from app.services import discovery_research as R, discovery_writer as W

NOW = datetime(2026, 12, 22, 15, 50)
SUNSET = datetime(2026, 12, 22, 18, 10)


def place(pid, name="Place", km_north=0.0, types=("museum",), hours=None, **kw):
    lat = 10.11 + km_north / 111
    p = R.Place(pid, name, lat, 76.35, R.metres(10.11, 76.35, lat, 76.35), list(types), hours=hours, **kw)
    p.id = pid
    return p


def research(places=(), minutes=300, sunset=SUNSET):
    return R.Research(NOW, NOW + timedelta(minutes=minutes), minutes, sunset, R.Weather("cloudy", False, True), list(places))


def stop(pid, minutes=45):
    return {"id": pid, "minutes": minutes, "mood_connection": "m", "why_category": "w", "unique": "u",
            "experience": "e", "dont_miss": ""}


def answer(stops, reserves=()):
    return {"title": "T", "intro": "I", "stops": [stop(*s) for s in stops], "reserves": [stop(*s) for s in reserves],
            "must_try_food": "", "coffee_id": "", "photo_id": "", "sunset_id": "", "backups": [], "final_note": "Bye"}


@pytest.fixture
def no_google(monkeypatch):
    async def legs(points, key, drive=False):
        return [R.estimate_leg(a, b) for a, b in zip(points, points[1:])]
    monkeypatch.setattr(R, "route_legs", legs)


@pytest.mark.parametrize("name, types, reviews, ok", [
    ("St. Xavier's College for Women (Autonomous) Aluva", ["university", "point_of_interest"], 300, False),
    ("St. Xavier's College", ["tourist_attraction", "point_of_interest"], 120, False),
    ("Union Christian College", ["point_of_interest", "establishment"], 80, False),
    ("Taluk Office", ["local_government_office"], 40, False),
    ("Federal Bank", ["bank", "atm"], 60, False),
    ("Trinity College Dublin", ["university", "tourist_attraction", "point_of_interest"], 30000, True),
    ("Stockholm City Hall", ["city_hall", "tourist_attraction"], 25000, True),
    ("Royal Academy of Arts", ["art_gallery", "museum"], 15000, True),
    ("Art Institute of Chicago", ["art_museum", "museum"], 40000, True),
    ("SUVARNODYANAM GOVT OF KERALA", ["park", "tourist_attraction"], 900, True),
    ("Lulu Food Court", ["food_court", "restaurant"], 500, True),
])
def test_places_visitors_cannot_walk_into_are_left_out(name, types, reviews, ok):
    assert R.open_to_visitors(name, types, reviews) is ok
    raw = {"id": "x", "displayName": {"text": name}, "location": {"latitude": 10.1, "longitude": 76.3},
           "types": types, "primaryType": types[0], "userRatingCount": reviews}
    assert (R.to_place(raw, 10.1, 76.3) is not None) is ok


def test_evening_searches_only_when_the_time_runs_into_the_dark():
    day = R.queries("Sad", "Hidden Gems", wet=False, dark=False, late=False)
    evening = R.queries("Sad", "Hidden Gems", wet=False, dark=False, late=False, evening=True)
    assert R.EVENING_SEARCH not in day and R.EVENING_SEARCH in evening and "bookshop cafe" in evening
    assert evening[-1] == "popular local restaurant or cafe" and len(evening) == len(day) + 2
    assert "local museum or heritage site" in day
    # Already dark or raining: the usual after-dark searches, nothing added.
    assert R.queries("Sad", "Hidden Gems", True, False, False, evening=True) == R.queries("Sad", "Hidden Gems", True, False, False)


def test_five_hours_look_15_km_out_whatever_the_mood(monkeypatch):
    seen = {}

    async def search(q, lat, lng, radius, key):
        seen[q] = radius
        return []

    async def weather(*a):
        return R.Weather("cloudy", False, True)
    monkeypatch.setattr(R, "_search", search)
    monkeypatch.setattr(R, "fetch_weather", weather)
    for time_available, want in (("5 Hours", R.NEAR_LONG_M), ("3 Hours", R.NEAR_M)):
        seen.clear()
        asyncio.run(R.collect(lat=10.11, lng=76.35, mood="Sad", mode="Hidden Gems", time_available=time_available,
                              user_weather="", api_key="k"))
        assert set(seen.values()) == {want}


def test_a_short_plan_gets_a_spare_stop_then_longer_stays(no_google):
    garden = place("P1", "Garden", 3, ("botanical_garden",))
    food = place("P2", "Cafe", 4, ("restaurant",))
    museum = place("P3", "Museum", 5, ("museum",), hours=[(NOW - timedelta(hours=6), NOW + timedelta(hours=3))])
    gallery = place("P4", "Gallery", 5.5, ("art_gallery",), hours=[(NOW - timedelta(hours=6), NOW + timedelta(hours=6))])
    second_food = place("P5", "Bakery", 5, ("bakery",))
    r = research([garden, food, museum, gallery, second_food])
    chosen = [(garden, 45), (food, 35), (museum, 30)]
    stops, legs, times = asyncio.run(R.plan_route(chosen, r, 10.11, 76.35, "k"))
    before = W._end(times, legs, r)
    assert r.until - before > timedelta(hours=2)
    reserves = W.reserves_of(answer([], [("P5", 40), ("P4", 60)]), r, "Hidden Gems")
    assert [p.id for p, _ in reserves] == ["P4"]          # never a second place to eat
    stops, legs, times = asyncio.run(W.fill_time(stops, legs, times, reserves, r, (10.11, 76.35), "k", "Hidden Gems", True))
    assert "P4" in [p.id for p, _ in stops]
    end = W._end(times, legs, r)
    assert end <= r.until and r.until - end <= timedelta(minutes=45)
    stays = {p.id: t[1] for (p, _), t in zip(stops, times)}
    assert stays["P2"] == 35                               # the quick food stop stays quick
    g = next(i for i, (p, _) in enumerate(stops) if p.id == "P1")
    assert times[g][0] + timedelta(minutes=times[g][1]) <= SUNSET + timedelta(minutes=30)    # no park long after dark
    m = next(i for i, (p, _) in enumerate(stops) if p.id == "P3")
    assert times[m][0] + timedelta(minutes=times[m][1]) <= NOW + timedelta(hours=3)          # not past closing


def test_a_full_plan_is_left_alone(no_google):
    ps = [place(f"P{i}", f"N{i}", i, ("museum",) if i % 2 else ("art_gallery",)) for i in range(1, 5)]
    r = research(ps, minutes=180, sunset=None)
    stops, legs, times = asyncio.run(R.plan_route([(p, 40) for p in ps], r, 10.11, 76.35, "k"))
    again = asyncio.run(W.fill_time(stops, legs, times, [], r, (10.11, 76.35), "k", "Explore", False))
    assert again[2] == times


def test_the_page_has_rating_timetable_and_no_food_beside_each_stop():
    p = place("P1", "Paliam Palace", 2, ("museum",), rating=3.7, reviews=1258,
              hours=[(NOW - timedelta(hours=6), NOW + timedelta(hours=2))])
    cafe = place("P2", "Aattayil", 3, ("restaurant",), rating=4.0, reviews=1)
    r = research([p, cafe])
    a = answer([("P1", 60), ("P2", 30)])
    a["stops"][0]["food_id"] = "P2"            # an older model answer still carrying it
    legs = [R.estimate_leg((10.11, 76.35), (p.lat, p.lng)), R.estimate_leg((p.lat, p.lng), (cafe.lat, cafe.lng))]
    times = [(NOW + timedelta(minutes=15), 60), (NOW + timedelta(minutes=80), 30)]
    page = W.render(a, r, [(p, 60), (cafe, 30)], legs, times, links=True, food_stop=True, time_available="5 Hours")
    assert "Nearby Food" not in page
    assert "* **Google Rating:** 3.7 (1,258 reviews)" in page and "* **Google Rating:** 4.0 (1 review)" in page
    assert "## Your Timetable" in page and "* **4:05 PM – 5:05 PM:** Paliam Palace" in page
    assert "* **5:10 PM – 5:40 PM:** 🍽️ Aattayil" in page
    assert "* ⏰ **Time Available:** 5 Hours, until about 8:50 PM" in page
    assert "After 5:40 PM:** free time" in page
    assert page.index("## Your Timetable") < page.index("## Before You Go")


def test_the_schema_and_prompt_ask_for_reserves_not_food_beside_stops():
    assert "food_id" not in W._SCHEMA["properties"]["stops"]["items"]["properties"]
    assert W._SCHEMA["properties"]["reserves"]["maxItems"] == "3"
    p = place("P1", "Tate", hours=[(NOW - timedelta(hours=3), NOW + timedelta(hours=5))])
    text = W.build_prompt(research([p]), lat=10.11, lng=76.35, location="Aluva", mood="Sad", mode="Hidden Gems",
                          companions="Solo", time_available="5 Hours")
    assert "`reserves`" in text and "not places to eat or drink" in text and "food_id" not in text
    assert "Fill the user's time" in text and "a working school or college" in text
    assert not __import__("re").search(r"\{\w+\}", text)


def test_a_search_with_or_that_finds_little_is_asked_plainer(monkeypatch):
    asked = []

    async def search(q, lat, lng, radius, key):
        asked.append(q)
        return [] if " or " in q else [{"id": q}]
    monkeypatch.setattr(R, "_search", search)
    qs = ["waterfront promenade or beach", "art gallery"]
    found = asyncio.run(R._plainer(qs, [[], [{"id": "a"}]], 10.1, 76.2, 10_000, "k"))
    assert asked == ["beach"] and found == [[{"id": "beach"}], [{"id": "a"}]]


def test_a_place_without_hours_is_not_kept_longer(no_google):
    gallery = place("P1", "Gallery", 2, ("art_gallery",))
    r = research([gallery])
    stops, legs, times = asyncio.run(R.plan_route([(gallery, 45)], r, 10.11, 76.35, "k"))
    assert W.stretch(stops, legs, times, r)[1] == times


def test_a_bridge_is_not_kept_longer_in_the_dark(no_google):
    bridge = place("P1", "Hungerford Bridge", 1, ("bridge",), hours=[(NOW - timedelta(days=1), NOW + timedelta(days=2))])
    r = research([bridge], minutes=600)
    r.now = SUNSET + timedelta(minutes=10)
    r.until = r.now + timedelta(minutes=600)
    stops, legs, times = asyncio.run(R.plan_route([(bridge, 30)], r, 10.11, 76.35, "k"))
    assert W.stretch(stops, legs, times, r)[1] == times


def test_a_plan_that_still_ends_early_asks_for_more_once(monkeypatch, no_google):
    garden = place("P1", "Garden", 2, ("botanical_garden",))
    gallery = place("P2", "Gallery", 2.5, ("art_gallery",), hours=[(NOW - timedelta(hours=6), NOW + timedelta(hours=8))])
    r = research([garden, gallery], minutes=180, sunset=None)
    prompts = []

    async def collect(**kw):
        return r

    async def ask(prompt, *a):
        prompts.append(prompt)
        return answer([("P1", 45)]) if len(prompts) == 1 else answer([("P1", 45), ("P2", 60)])
    monkeypatch.setattr(R, "collect", collect)
    monkeypatch.setattr(W, "_ask", ask)
    text = asyncio.run(W.write_plan(location="Aluva", lat=10.11, lng=76.35, mood="Curious", mode="Explore",
                                    companions="Solo", time_available="3 Hours", user_weather="", gemini_key="g",
                                    google_key="k", links=True))
    assert len(prompts) == 2 and "Answer with 1 to 3 NEW stops only" in prompts[1] and "P1 (Garden" in prompts[1]
    assert "### **Stop 2: Gallery**" in text


# ── Second round, 2026-12-22: the food stop, films, parks after dark ─────────

def food(pid, name="Food", km_north=0.0, rating=4.4, reviews=300, types=("restaurant",), **kw):
    return place(pid, name, km_north, types=types, rating=rating, reviews=reviews, **kw)


def test_an_afternoon_plan_that_runs_on_ends_with_dinner_by_the_last_stop(no_google):
    # Kottuvally at 3:50 PM: garden, beach at sunset, then a meal 8 km away and free time from 7:40.
    garden = place("P1", "Garden", 3, types=("garden",), rating=4.6, reviews=200)
    beach = place("P2", "Beach", 5, types=("beach",), rating=4.5, reviews=1259)
    far = food("P3", "Far Grill", -6)
    near = food("P4", "Beach Cafe", 5.5, rating=4.3, reviews=900)
    r = research([garden, beach, far, near])
    stops, legs, times = [(far, 30), (garden, 45), (beach, 60)], None, None
    pts = R._points(stops, (10.11, 76.35), r)
    legs = [R.estimate_leg(a, b) for a, b in zip(pts, pts[1:])]
    times, bad = R.schedule(stops, legs, r)
    assert bad is None and r.until - W._end(times, legs, r) > timedelta(minutes=W.FILL_GAP)
    got, legs2, times2, moved = asyncio.run(W.place_food(stops, legs, times, r, (10.11, 76.35), "k", "Sad", "Hidden Gems"))
    assert [p.id for p, _ in got] == ["P1", "P2", "P4"] and moved is near
    assert W._is_dinner(times2[-1]) and times2[-1][1] == 60
    # The beach is left by 45 minutes after sunset, the garden by 15.
    assert times2[1][0] + timedelta(minutes=times2[1][1]) <= SUNSET + timedelta(minutes=R.DUSK_WATER)
    text = W.render({**answer([("P1",), ("P2",), ("P3",)]), "server_texts": {"P4": W._food_text(near, True)}},
                    r, got, legs2, times2, links=True, food_stop=True, time_available="5 Hours")
    assert "* Dinner" in text and "🍽️ **Dinner:**" in text and "Time for Dinner:** 1 hour" in text
    assert "Stop 3: 🍽️ Beach Cafe" in text and "close to your last stop" in text


def test_a_morning_plan_keeps_its_lunch(no_google):
    global NOW
    garden = place("P1", "Garden", 3, types=("garden",))
    lunch = food("P2", "Lunch", 3.5)
    r = research([garden, lunch])
    r.now, r.until = datetime(2026, 12, 22, 11, 0), datetime(2026, 12, 22, 16, 0)
    stops = [(garden, 60), (lunch, 30)]
    pts = R._points(stops, (10.11, 76.35), r)
    legs = [R.estimate_leg(a, b) for a, b in zip(pts, pts[1:])]
    times, _ = R.schedule(stops, legs, r)
    got = asyncio.run(W.place_food(stops, legs, times, r, (10.11, 76.35), "k", "Happy", "Explore"))
    assert got[3] is None and got[0] == stops


def test_a_food_stop_far_from_its_neighbours_is_swapped_for_one_near_them(no_google):
    a = place("P1", "Museum", 1)
    b = place("P2", "Gallery", 2, types=("art_gallery",))
    far = food("P3", "Far", 9)
    near = food("P4", "Near", 1.5)
    bar = food("P5", "Toddy Bar", 1.6, rating=4.9, reviews=3000)
    r = research([a, b, far, near, bar], minutes=300)
    r.until = NOW + timedelta(minutes=200)       # no time to spare: no dinner, only the swap
    stops = [(a, 45), (far, 30), (b, 45)]
    pts = R._points(stops, (10.11, 76.35), r)
    legs = [R.estimate_leg(x, y) for x, y in zip(pts, pts[1:])]
    times, _ = R.schedule(stops, legs, r)
    got, _, times2, moved = asyncio.run(W.place_food(stops, legs, times, r, (10.11, 76.35), "k", "Sad", "Explore"))
    assert moved is near and [p.id for p, _ in got] == ["P1", "P4", "P2"]      # never the bar when sad


def test_a_missing_food_stop_is_added_from_a_search_near_the_plan(monkeypatch, no_google):
    a, b, c = place("P1", "A", 1), place("P2", "B", 2, types=("art_gallery",)), place("P3", "C", 3, types=("library",))
    r = research([a, b, c], minutes=300)
    r.until = NOW + timedelta(minutes=240)
    raw = {"id": "gF", "displayName": {"text": "Corner Cafe"}, "location": {"latitude": 10.11 + 2.2 / 111, "longitude": 76.35},
           "types": ["cafe"], "primaryType": "cafe", "rating": 4.5, "userRatingCount": 400}
    asked = []

    async def search(q, lat, lng, radius, key):
        asked.append(q)
        return [raw]
    monkeypatch.setattr(R, "_search", search)
    stops = [(a, 45), (b, 45), (c, 45)]
    pts = R._points(stops, (10.11, 76.35), r)
    legs = [R.estimate_leg(x, y) for x, y in zip(pts, pts[1:])]
    times, _ = R.schedule(stops, legs, r)
    got, _, _, moved = asyncio.run(W.place_food(stops, legs, times, r, (10.11, 76.35), "k", "Happy", "Family Time"))
    assert asked == [W.FOOD_SEARCH] and moved.name == "Corner Cafe" and moved in r.places and moved.id == "P4"
    assert [p.name for p, _ in got].count("Corner Cafe") == 1 and len(got) == 4


def test_a_cinema_is_a_whole_film_or_nothing():
    cinema = place("P1", "Paragon Cineplex", 1, types=("movie_theater",), hours=[(NOW, NOW + timedelta(hours=10))])
    r = research([cinema], minutes=120)
    r.until = NOW + timedelta(minutes=100)
    chosen, _ = W.pick(answer([("P1", 55)]), r, "Explore")
    assert chosen[0][1] == R.FILM_MINUTES
    assert R.schedule(chosen, [R.estimate_leg((10.11, 76.35), (cinema.lat, cinema.lng))], r)[1] == 0
    assert "a film takes about 2 hours" in R.describe(cinema, 10.11, 76.35, r.now, r.until)


def test_a_park_is_left_soon_after_sunset_a_beach_a_little_later():
    park = place("P1", "Central Park", 1, types=("park",))
    beach = place("P2", "Beach", 1, types=("beach",))
    r = research([park, beach])
    r.now = SUNSET - timedelta(minutes=20)
    leg = [R.estimate_leg((10.11, 76.35), (park.lat, park.lng))]
    t, bad = R.schedule([(park, 60)], leg, r)
    assert bad is None and t[0][0] + timedelta(minutes=t[0][1]) <= SUNSET + timedelta(minutes=R.DUSK_PARK)
    t, bad = R.schedule([(beach, 60)], leg, r)
    assert bad is None and t[0][0] + timedelta(minutes=t[0][1]) <= SUNSET + timedelta(minutes=R.DUSK_WATER)
    assert t[0][1] > 30


def test_a_community_hall_is_not_a_stop():
    assert not R.open_to_visitors("Visa Oshwal Community Centre", ["community_center", "event_venue"], 1916)


def test_the_closing_note_says_nothing_unchecked_about_crowds():
    r = research([place("P1", "Museum", 1)])
    stops = [(r.places[0], 45)]
    times = [(NOW + timedelta(minutes=10), 45)]
    a = {**answer([("P1",)]), "final_note": "Let the quiet sights of the city bring you some ease."}
    text = W.render(a, r, stops, [R.estimate_leg((10.11, 76.35), (10.12, 76.35))], times, links=True)
    assert "quiet" not in text.split("## Your Timetable")[1]


def test_a_pitch_you_book_is_not_a_stop():
    assert not R.open_to_visitors("Cherai Beach Gateway Turf", ["sports_complex", "athletic_field"], 55)
    assert R.open_to_visitors("Kuzhupilly beach", ["athletic_field", "sports_activity_location"], 1259)


def test_a_shop_is_not_a_stop():
    # Aluva, Sad + Hidden Gems, 2026-12-22: the client's "First one is a shop".
    raw = {"id": "ChIJkTCkTt4NCDsRbrqWPzfSAwA", "displayName": {"text": "Back Water Aquatics - Aquascaping and Aquarium Shop"},
           "location": {"latitude": 10.0696, "longitude": 76.3304}, "primaryType": "pet_store",
           "types": ["aquarium", "pet_store", "point_of_interest", "service", "store", "establishment"],
           "userRatingCount": 385}
    assert R.to_place(raw, 10.07, 76.33) is None
    assert not R.open_to_visitors("Reef Aquarium Shop", ["aquarium", "point_of_interest"], 200)
    assert not R.open_to_visitors("Kochi Barber Shop", ["barber_shop", "point_of_interest"], 120)
    assert not R.open_to_visitors("The Great Eastern Home", ["furniture_store", "home_goods_store"], 301)
    assert R.open_to_visitors("Scratch Patch and Cave Golf", ["jewelry_store", "golf_course", "athletic_field"], 1650)
    assert R.open_to_visitors("Indian Coffee House", ["coffee_shop", "cafe"], 900)
    assert R.open_to_visitors("Fresh Juice Shop", ["juice_shop", "food", "point_of_interest"], 80)
    assert R.open_to_visitors("Chickoos Restaurant & Coffee Shop", ["south_indian_restaurant"], 805)
    assert R.open_to_visitors("Steak House Shop", ["steak_house"], 300)
    assert R.open_to_visitors("DC Books Store", ["book_store"], 400)
    assert R.open_to_visitors("Lulu Mall", ["shopping_mall"], 50000)
    assert R.open_to_visitors("The Shops at Columbus Circle", ["shopping_mall"], 9000)


def test_a_gallery_without_hours_is_not_planned_at_night():
    studio = place("P1", "Mural Studio", 1, types=("art_gallery", "art_studio"))
    r = research([studio], minutes=300)
    leg = [R.estimate_leg((10.11, 76.35), (studio.lat, studio.lng))]
    r.now = datetime(2026, 12, 22, 19, 40)
    r.until = r.now + timedelta(hours=3)
    assert R.schedule([(studio, 60)], leg, r)[1] == 0
    r.now = datetime(2026, 12, 22, 17, 0)
    t, bad = R.schedule([(studio, 60)], leg, r)
    assert bad is None and t[0][0] + timedelta(minutes=t[0][1]) <= datetime(2026, 12, 22, 19, 0)


def test_a_beach_google_calls_a_sports_field_is_described_as_a_beach():
    beach = place("P1", "Kuzhupilly beach", 1, types=("athletic_field", "sports_activity_location"))
    line = R.describe(beach, 10.11, 76.35, NOW, NOW + timedelta(hours=5))
    assert "athletic" not in line and "| beach |" in line


def test_a_family_day_ends_by_ten_at_night(monkeypatch):
    raw = {"id": "g1", "displayName": {"text": "Aquarium"}, "location": {"latitude": 25.2, "longitude": 55.27},
           "types": ["aquarium"], "primaryType": "aquarium", "rating": 4.6, "userRatingCount": 900,
           "utcOffsetMinutes": 240}

    async def search(q, lat, lng, radius, key):
        return [raw]

    async def weather(*a):
        return R.Weather("clear", False, True)
    monkeypatch.setattr(R, "_search", search)
    monkeypatch.setattr(R, "fetch_weather", weather)

    class Clock(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 12, 22, 12, 8, tzinfo=tz)      # 4:08 PM in Dubai
    monkeypatch.setattr(R, "datetime", Clock)
    kw = dict(lat=25.2, lng=55.27, mood="Happy", time_available="Full Day", user_weather="", api_key="k", drive=False)
    family = asyncio.run(R.collect(mode="Family Time", companions="Family", **kw))
    friends = asyncio.run(R.collect(mode="Explore", companions="Friends", **kw))
    assert family.until.hour == R.FAMILY_HOME and family.until.minute == 0
    assert friends.until > family.until


def test_quiet_before_a_hyphenated_word_goes_too():
    assert W._honest("It offers a quiet and low-pressure environment.") == "It offers a low-pressure environment."


def test_an_evening_dinner_by_the_beach_beats_a_far_cafe_that_ends_later(no_google):
    # Kottuvally at 5:38 PM (2026-12-24): beach at sunset, then a café 19 km of road away,
    # ending 8:10 PM. The dinner by the beach ended 8:05 PM, so it was turned down.
    beach = place("P1", "Kuzhupilly beach", 5, types=("beach",), rating=4.5, reviews=1259)
    far = food("P2", "GRILLO", -9, reviews=290)
    near = food("P3", "Dessi Dumplings", 5.4, types=("cafe",), rating=4.2, reviews=73)
    other = food("P4", "Lilliput", 5.8, rating=4.3, reviews=3702)
    r = research([beach, far, near, other])
    r.now, r.until = datetime(2026, 12, 22, 17, 38), datetime(2026, 12, 22, 22, 38)
    stops = [(beach, 45), (far, 35)]
    pts = R._points(stops, (10.11, 76.35), r)
    legs = [R.estimate_leg(a, b) for a, b in zip(pts, pts[1:])]
    times, bad = R.schedule(stops, legs, r)
    assert bad is None
    got, legs2, times2, moved = asyncio.run(W.place_food(stops, legs, times, r, (10.11, 76.35), "k", "Sad", "Hidden Gems"))
    assert W._end(times2, legs2, r) < W._end(times, legs, r)          # ends earlier, without the long drive
    assert moved in (near, other) and [p for p, _ in got] == [beach, moved] and W._is_dinner(times2[-1])


def test_a_far_food_stop_is_still_swapped_after_two_dinner_tries(monkeypatch, no_google):
    beach = place("P1", "Beach", 5, types=("beach",))
    far = food("P2", "Far", -9)
    a, b = food("P3", "Cafe A", 5.4), food("P4", "Cafe B", 5.6)
    r = research([beach, far, a, b])
    r.now, r.until = datetime(2026, 12, 22, 17, 38), datetime(2026, 12, 22, 22, 38)
    stops = [(beach, 45), (far, 35)]
    pts = R._points(stops, (10.11, 76.35), r)
    legs = [R.estimate_leg(x, y) for x, y in zip(pts, pts[1:])]
    times, _ = R.schedule(stops, legs, r)
    calls = []

    async def road(points, key, drive=False):
        calls.append(1)
        out = [R.estimate_leg(x, y) for x, y in zip(points, points[1:])]
        if len(calls) <= 2:          # both dinner tries are too slow on the real road
            out = [{**leg, "min": 400} for leg in out]
        return out
    monkeypatch.setattr(R, "route_legs", road)
    got, _, _, moved = asyncio.run(W.place_food(stops, legs, times, r, (10.11, 76.35), "k", "Sad", "Hidden Gems"))
    assert len(calls) == 3 and moved in (a, b) and far not in [p for p, _ in got]
