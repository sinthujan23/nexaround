"""NearBuzz: the checks that decide what an explorer may see.

Pure functions plus locate/serve helpers with their lookups stubbed: no
network, no Redis, no database writes.
"""
import asyncio
from datetime import date, datetime, timezone

from bs4 import BeautifulSoup

from app.services.nearbuzz import areas, config, extract, locate, runner, serve, store, testing, web

TODAY = date(2026, 12, 1)
PAGE = ("Saptha Swara is happening on Saturday, 5 December 2026 from 6:30 PM at Musaeus College "
        "Auditorium. Tickets from LKR 3,500. Use code XMAS10 at checkout. "
        "Buy 2 and get a free coffee at all BreadTalk outlets from 1 to 31 December.")
PAGE_NORM = extract.norm(PAGE)


def _item(**kw):
    base = {"kind": "event", "title": "Saptha Swara", "verified_by": "page",
            "evidence": "happening on Saturday, 5 December 2026 from 6:30 PM",
            "start_date": "2026-12-05"}
    base.update(kw)
    return base


# ── extract.check ──────────────────────────────────────────────────────────

def test_kept_when_evidence_is_on_the_page():
    it = _item()
    assert extract.check(it, PAGE_NORM, TODAY) is None
    assert it["_start"] == date(2026, 12, 5)


def test_dropped_when_evidence_is_not_on_the_page():
    # The Trincomalee "Tuesday BOGO" case: words the page never said.
    it = _item(evidence="Every Tuesday buy one get one free until 29 December 2026")
    assert extract.check(it, PAGE_NORM, TODAY) == "evidence_not_on_page"


def test_evidence_match_ignores_spacing_and_punctuation():
    it = _item(evidence="happening on Saturday,  5 December 2026 — from 6:30 PM")
    assert extract.check(it, PAGE_NORM, TODAY) is None


def test_coupon_code_removed_unless_on_the_page():
    ok = _item(coupon_code="XMAS10")
    assert extract.check(ok, PAGE_NORM, TODAY) is None and ok["coupon_code"] == "XMAS10"
    made_up = _item(coupon_code="SAVE50")
    assert extract.check(made_up, PAGE_NORM, TODAY) is None and made_up["coupon_code"] is None


def test_no_date_past_and_junk_are_dropped():
    assert extract.check(_item(start_date="", end_date=""), PAGE_NORM, TODAY) == "no_date"
    assert extract.check(_item(start_date="2026-11-20", end_date="2026-11-21"), PAGE_NORM, TODAY) == "past"
    assert extract.check(_item(title="Prueba 1"), PAGE_NORM, TODAY) == "junk"


def test_ongoing_offer_kept_without_dates_but_never_an_event():
    page = extract.norm("Ila Restaurant Beirut Cafe, Aluva. Offers FLAT 25% OFF No booking required Valid all day")
    offer = {"kind": "offer", "title": "Flat 25% off at Ila Restaurant Beirut Cafe", "verified_by": "page",
             "evidence": "FLAT 25% OFF No booking required Valid all day", "ongoing": True}
    assert extract.check(offer, page, TODAY) is None
    assert offer["_start"] is None and offer["_end"] is None
    event = dict(offer, kind="event", title="Live music night at Ila")
    assert extract.check(event, page, TODAY) == "no_date"
    old = extract.norm("Meal deals are back, January 2022. FLAT 25% OFF No booking required Valid all day")
    assert extract.check(dict(offer, ongoing=False), old, TODAY) == "no_date"


def test_multi_day_event_keeps_every_day():
    it = _item(start_date="2026-12-03", all_dates=["2026-12-03", "2026-12-05", "2026-12-06"])
    assert extract.check(it, PAGE_NORM, TODAY) is None
    assert it["_dates"] == ["2026-12-03", "2026-12-05", "2026-12-06"]
    assert it["_end"] == date(2026, 12, 6)


def test_markup_items_need_their_name_visible_on_the_page():
    it = {"kind": "event", "title": "Saptha Swara", "verified_by": "markup", "start_date": "2026-12-05"}
    assert extract.check(it, PAGE_NORM, TODAY) is None
    hidden = {"kind": "event", "title": "The Imperial", "verified_by": "markup", "start_date": "2026-12-05"}
    assert extract.check(hidden, PAGE_NORM, TODAY) == "markup_not_visible"


# ── schema.org markup ──────────────────────────────────────────────────────

def test_markup_events_read_from_json_ld():
    html = """<html><head><script type="application/ld+json">
    {"@context":"https://schema.org","@graph":[{"@type":"MusicEvent","name":"Four Notes",
     "startDate":"2026-12-04T19:30","endDate":"2026-12-04T22:30",
     "location":{"@type":"Place","name":"Musaeus College Auditorium",
       "address":{"@type":"PostalAddress","streetAddress":"Rosmead Place","addressLocality":"Colombo"}},
     "offers":{"@type":"Offer","price":"4500","priceCurrency":"LKR","url":"https://t.example/four-notes"}},
     {"@type":"Event","name":"Online talk","startDate":"2026-12-02",
      "location":{"@type":"VirtualLocation","url":"https://zoom.example"}}]}
    </script></head><body></body></html>"""
    out = extract.markup_events(BeautifulSoup(html, "html.parser"), "https://t.example/list")
    assert len(out) == 1  # the online-only event is skipped
    ev = out[0]
    assert ev["title"] == "Four Notes" and ev["town"] == "Colombo"
    assert ev["start_date"] == "2026-12-04" and ev["times"] == "19:30"
    assert ev["price_text"] == "4500 LKR" and ev["booking_url"] == "https://t.example/four-notes"


# ── finding and following pages ────────────────────────────────────────────

def test_social_and_booking_sites_are_never_read():
    results = [{"url": "https://www.facebook.com/events/1"}, {"url": "https://www.instagram.com/p/x"},
               {"url": "https://www.tripadvisor.com/x"}, {"url": "https://www.ticketsministry.com/a"},
               {"url": "https://blocked.example/a"}, {"url": "ftp://x.example/a"}]
    assert web.pick_urls(results, {"blocked.example"}) == ["https://www.ticketsministry.com/a"]


def test_list_page_links_to_its_detail_pages_only():
    html = """<a href="/promotions/food/breadtalk/promotion/25674/buy-2">BreadTalk</a>
              <a href="/about">About</a><a href="https://other.example/promotions/x/1">x</a>
              <a href="/promotions/food">same level</a>"""
    links = web.follow_links(BeautifulSoup(html, "html.parser"),
                             "https://www.mypromo.lk/promotions/food", set())
    assert links == ["https://www.mypromo.lk/promotions/food/breadtalk/promotion/25674/buy-2"]


def test_queries_name_place_and_dates():
    q = web.queries_for("Colombo", "Sri Lanka", TODAY)
    assert [k for k, _ in q] == ["event", "event", "event", "offer"]
    assert q[0][1] == "festivals fairs exhibitions in Colombo Sri Lanka 01 to 05 December 2026"
    assert "Colombo Sri Lanka December 2026" in q[3][1]


def test_queries_use_the_towns_and_city_not_the_village():
    # 2026-12-03: an area named after the village Puthiyedam found only
    # national blogs; the client's ChatGPT search said "Aluva, Kochi".
    q = web.queries_for("Puthiyedam", "India", TODAY, ["Kalady", "Perumbavoor"], "Kochi")
    assert q[0][1] == "festivals fairs exhibitions in Kochi India 01 to 05 December 2026"
    assert q[1][1].startswith("concerts live music shows in Kochi India")
    assert q[2][1] == "events this weekend in Kalady, Kochi India 05-06 December 2026"
    assert q[3][1].endswith("Kalady, Perumbavoor, Kochi India December 2026")
    assert all("Puthiyedam" not in text for _, text in q)


def test_page_must_name_a_place_of_the_area():
    names = ["Puthiyedam", "Kalady", "Kochi", "Cochin"]
    assert web.mentions("Live at Bolgatty Palace, Cochin on 5 Dec", names)
    assert not web.mentions("Fast-food value meals return to menus across the US", names)
    assert not web.mentions("Kochin-style curry", ["Kochi"])  # whole words only


def test_area_city_is_the_biggest_close_by(monkeypatch):
    async def fake_places(lat, lng, categories, within_km, key):
        if categories == "populated_place.city":
            return [{"name": "Ernakulam", "names": ["Ernakulam"], "pop": 612343, "km": 27.0},
                    {"name": "Kochi", "names": ["Kochi", "Cochin"], "pop": 677381, "km": 28.0},
                    {"name": "Thrissur", "names": ["Thrissur"], "pop": 315596, "km": 55.0}]
        return [{"name": n, "names": [n], "pop": 0, "km": k}
                for n, k in [("Kalady", 2.9), ("Perumbavoor", 5.3), ("Angamaly", 7.8), ("Aluva", 9.5)]]

    class FakeRedis:
        async def hset(self, *a, **k):
            return 1

    monkeypatch.setattr(areas, "_places", fake_places)
    monkeypatch.setattr(config, "redis", lambda: FakeRedis())
    a = asyncio.run(areas.nearby_names("10.00_76.25", {"lat": "10.14", "lng": "76.43", "place": "Puthiyedam"}, "k"))
    assert a["city"] == "Kochi"
    assert a["towns"] == "Kalady|Perumbavoor|Angamaly"
    assert {"Puthiyedam", "Cochin", "Kochi"} <= set(a["names"].split("|"))


class _Redis:
    """Just enough Redis for areas.touch and runner.discover."""

    def __init__(self):
        self.h: dict[str, dict] = {}
        self.z: dict[str, dict] = {}

    async def hset(self, key, field=None, value=None, mapping=None):
        self.h.setdefault(key, {}).update(mapping or {field: value})
        return 1

    async def hgetall(self, key):
        return dict(self.h.get(key, {}))

    async def hdel(self, key, *fields):
        for f in fields:
            self.h.get(key, {}).pop(f, None)
        return 1

    async def expire(self, *a):
        return 1

    async def zadd(self, key, mapping, nx=False):
        z = self.z.setdefault(key, {})
        for m, v in mapping.items():
            if not (nx and m in z):
                z[m] = v
        return 1


def test_picked_place_does_not_move_the_push_spot(monkeypatch):
    r = _Redis()
    monkeypatch.setattr(config, "redis", lambda: r)
    asyncio.run(areas.touch(7, 51.5072, -0.1276, 0, picked=True))
    assert "nearbuzz:user:7" not in r.h and "7" not in r.z.get("nearbuzz:users", {})
    london = areas.cell_of(51.5072, -0.1276)
    assert london in r.z["nearbuzz:areas"] and london in r.z["nearbuzz:pending"]
    asyncio.run(areas.touch(7, 10.12231, 76.33203, 330))
    assert r.h["nearbuzz:user:7"]["cell"] == areas.cell_of(10.12231, 76.33203)


def test_new_area_stays_preparing_while_its_first_pages_are_read(monkeypatch):
    r = _Redis()
    cell = "51.50_-0.25"
    seen = []

    async def fresh(c):
        return {"cell": c}

    async def named(c, a, key):
        return {**a, "place": "Westminster", "country": "United Kingdom"}

    async def crawl(ids, cfg):
        seen.append(dict(r.h[f"nearbuzz:area:{cell}"]))

    class Db:
        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def commit(self):
            pass

    async def no_sites(db):
        return set()

    async def asked(q):
        return True

    async def found(*a, **k):
        return [{"url": "https://example.org/events"}]

    async def added(*a, **k):
        return 1

    monkeypatch.setattr(config, "redis", lambda: r)
    monkeypatch.setattr(areas, "area", fresh)
    monkeypatch.setattr(areas, "name_area", named)
    monkeypatch.setattr(areas, "nearby_names", named)
    monkeypatch.setattr(runner, "async_session", Db)
    monkeypatch.setattr(runner, "_shut_sites", no_sites)
    monkeypatch.setattr(runner, "_first_ask", asked)
    monkeypatch.setattr(runner, "_add_source", added)
    monkeypatch.setattr(runner, "crawl_ids", crawl)
    monkeypatch.setattr(web, "tavily_search", found)
    monkeypatch.setattr(web, "pick_urls", lambda results, skip: [x["url"] for x in results])
    cfg = {"geoapify_key": "k", "blocked": set(), "tavily_key": "t", "tavily_monthly": 950}
    asyncio.run(runner.discover(cell, cfg))
    # While the first pages were read the area said so; after, it no longer does.
    assert seen and seen[0].get("first_read_at") and seen[0].get("discovered_at")
    assert "first_read_at" not in r.h[f"nearbuzz:area:{cell}"]


def test_events_reach_30_km_and_offers_20_km():
    class Row:
        def __init__(self, d):
            self._mapping = d

    class Res:
        def __init__(self, rows):
            self.rows = rows

        def all(self):
            return self.rows

    class DB:
        async def execute(self, *a, **k):
            return Res([Row(r) for r in rows])

    def row(i, kind, km):
        return {"id": i, "kind": kind, "title": f"{kind} number {i}", "place_precision": "venue",
                "verified_by": "page", "start_date": TODAY, "end_date": None, "dates": None,
                "dist_m": km * 1000, "source_url": "https://example.org/p", "checked_at": None}

    rows = [row(1, "event", 25), row(2, "offer", 25), row(3, "offer", 15)]
    res = asyncio.run(serve.nearby(DB(), 10.14, 76.43, TODAY))
    assert [c["id"] for c in res["events"]] == [1]
    assert [c["id"] for c in res["offers"]] == [3]


def test_area_cells_are_quarter_degrees():
    assert areas.cell_of(6.9271, 79.8612) == "6.75_79.75"
    assert areas.cell_of(-33.8688, 151.2093) == "-34.00_151.00"


# ── town-first placing ─────────────────────────────────────────────────────

def test_item_dropped_when_its_town_is_not_found(monkeypatch):
    async def no_town(*a, **k):
        return None
    monkeypatch.setattr(locate, "town_point", no_town)
    it = {"title": "Kendare", "venue": "Kadolkale Ground", "town": "unknown"}
    assert asyncio.run(locate.place(None, it, "Sri Lanka", (8.58, 81.21), "k")) == "town_not_found"


def test_town_centre_used_when_venue_cannot_be_pinned(monkeypatch):
    async def town(*a, **k):
        return (7.2083, 79.8358)  # Negombo
    async def no_venue(*a, **k):
        return None
    monkeypatch.setattr(locate, "town_point", town)
    monkeypatch.setattr(locate, "venue_point", no_venue)
    monkeypatch.setattr(locate, "address_point", no_venue)
    it = {"title": "Kendare", "venue": "Kadolkale Ground", "town": "Negombo"}
    assert asyncio.run(locate.place(None, it, "Sri Lanka", (8.58, 81.21), "k")) is None
    assert (it["latitude"], it["longitude"], it["place_precision"]) == (7.2083, 79.8358, "town")


def test_markup_point_used_only_inside_its_town(monkeypatch):
    async def town(*a, **k):
        return (6.9271, 79.8612)  # Colombo
    async def no_venue(*a, **k):
        return None
    monkeypatch.setattr(locate, "town_point", town)
    monkeypatch.setattr(locate, "venue_point", no_venue)
    monkeypatch.setattr(locate, "address_point", no_venue)
    near = {"title": "x", "town": "Colombo", "lat": 6.90, "lng": 79.86}
    asyncio.run(locate.place(None, near, "Sri Lanka", (6.9, 79.8), "k"))
    assert near["place_precision"] == "venue"
    far = {"title": "x", "town": "Colombo", "lat": 6.03, "lng": 80.21}  # Galle: wrong pin
    asyncio.run(locate.place(None, far, "Sri Lanka", (6.9, 79.8), "k"))
    assert far["place_precision"] == "town" and far["latitude"] == 6.9271


# ── duplicates, ranking text, push ─────────────────────────────────────────

def test_fingerprint_ignores_year_and_punctuation():
    a = store.fingerprint("JEWELS 2026 — International Gem & Jewellery Exhibition", date(2026, 12, 4))
    b = store.fingerprint("Jewels: International Gem & Jewellery Exhibition", date(2026, 12, 4))
    assert a == b


def _row(i, title, start, precision="venue", kind="event", dist=1000):
    return {"id": i, "kind": kind, "title": title, "start_date": start, "end_date": None,
            "place_precision": precision, "verified_by": "page", "dist_m": dist}


def test_same_event_from_two_sites_is_shown_once():
    rows = [_row(1, "BTS WORLD TOUR 'ARIRANG' IN BANGKOK", date(2026, 12, 3), "town"),
            _row(2, "BTS World Tour Arirang in Bangkok", date(2026, 12, 3)),
            _row(3, "BTS World Tour Arirang in Bangkok", date(2026, 12, 5)),
            _row(4, "Kings of Convenience", date(2026, 12, 3))]
    kept = serve._merge(rows)
    assert sorted(r["id"] for r in kept) == [2, 3, 4]  # the venue-pinned copy wins


def test_same_event_with_a_longer_name_is_shown_once():
    base = {"kind": "event", "place_precision": "venue", "verified_by": "page",
            "start_date": TODAY, "end_date": None}
    rows = [dict(base, title="Manorama Hortus"),
            dict(base, title="Manorama Hortus | Art & Literature Festival")]
    assert len(serve._merge(rows)) == 1


def test_card_lists_only_days_inside_the_window():
    r = _row(9, "Eat Street CMB", date(2026, 12, 5))
    r.update({"_days": ["2026-12-05"], "source_url": "https://www.allevents.in/colombo/x",
              "checked_at": datetime(2026, 12, 1, tzinfo=timezone.utc)})
    card = serve._card(r, TODAY)
    assert card["next_date"] == "2026-12-05" and card["source_site"] == "allevents.in"
    assert card["distance_km"] == 1.0 and card["booking_url"] == "https://www.allevents.in/colombo/x"


def test_push_text():
    title, body = runner.push_text(
        [{"title": "Saptha Swara"}, {"title": "x"}, {"title": "y"}], "Colombo")
    assert title == "NearBuzz: happening near Colombo"
    assert body == "Saptha Swara + 2 more this week"
    _, offer = runner.push_text([{"title": "Free coffee", "discount_percent": 15}], None)
    assert offer == "15% off: Free coffee"


def test_skipped_domain_matches_subdomains_of_blocked():
    assert config.skipped_domain("events.blocked.example", {"blocked.example"})
    assert not config.skipped_domain("notblocked.example", {"blocked.example"})


def test_roundups_and_non_food_offers_are_dropped():
    assert extract.not_wanted("event", "London's hottest restaurants - December 2026") == "roundup"
    assert extract.not_wanted("event", "Concerts and Christmas markets") == "roundup"
    assert extract.not_wanted("offer", "Stay Longer and Save More") == "not_food"
    assert extract.not_wanted("offer", "Festive Hampers Discount") == "not_food"
    assert extract.not_wanted("offer", "25% savings with Amex", venue="Golden Dragon restaurant") is None
    assert extract.not_wanted("offer", "Tattoo at Rs.369 per inch") == "not_food"
    assert extract.not_wanted("offer", "Up to 25% Discount On Day Outing at Pride Resorts") == "not_food"
    assert extract.not_wanted("offer", "Christmas Day Lunch Early Bird Discount") is None
    assert extract.not_wanted("event", "Christmas Tree Lighting") is None


def test_same_offer_with_different_end_dates_is_shown_once():
    a = _row(1, "Stay Longer and Save More", date(2026, 12, 1), kind="offer")
    b = _row(2, "Stay Longer and Save More", date(2026, 12, 1), kind="offer")
    b["end_date"] = date(2027, 9, 30)
    assert len(serve._merge([a, b])) == 1


def test_street_address_beats_a_metro_centre(monkeypatch):
    async def town(*a, **k):
        return (-33.8688, 151.2093)  # "Sydney"
    async def no_venue(*a, **k):
        return None
    async def addr(*a, **k):
        return (-33.876, 150.86, "venue")  # Abbotsbury, Western Sydney
    monkeypatch.setattr(locate, "town_point", town)
    monkeypatch.setattr(locate, "venue_point", no_venue)
    monkeypatch.setattr(locate, "address_point", addr)
    it = {"title": "LIMA Family Funday", "town": "Sydney", "venue": "The Corella Shelter",
          "address": "749 Elizabeth Drive, Abbotsbury NSW 2170"}
    asyncio.run(locate.place(None, it, "Australia", (-33.87, 151.2), "k"))
    assert it["place_precision"] == "venue" and it["longitude"] == 150.86
    assert locate.km(-33.8688, 151.2093, it["latitude"], it["longitude"]) > 20


def test_tester_emails_are_split_and_lowercased():
    assert config._emails(" A@x.com, b@y.com;\nA@X.com ,, ") == ["a@x.com", "b@y.com"]
    assert config._emails("") == []


def test_testers_get_new_ids_each_minute_for_the_same_listings():
    res = {"events": [{"id": 12}], "offers": [{"id": 7}]}
    testing.fresh_ids(res, now=600)
    first = [res["events"][0]["id"], res["offers"][0]["id"]]
    assert first == [10 * testing.ID_STEP + 12, 10 * testing.ID_STEP + 7]
    res2 = {"events": [{"id": 12}], "offers": [{"id": 7}]}
    testing.fresh_ids(res2, now=660)
    assert res2["events"][0]["id"] != first[0]
    assert res2["events"][0]["id"] % testing.ID_STEP == 12
    assert res2["events"][0]["id"] < 2 ** 53


def test_switch_is_off_or_everyone_and_testers_always_see_it(monkeypatch):
    async def cfg(mode):
        async def load(force=False):
            return {"mode": mode}
        return load

    async def tester(uid):
        return uid == "t"

    monkeypatch.setattr(config, "is_tester", tester)
    for mode, uid, want in [("on", "x", True), ("off", "x", False), ("off", "t", True),
                            ("test", "x", False)]:  # an old stored "test" counts as Off
        monkeypatch.setattr(config, "load", asyncio.run(cfg(mode)))
        assert asyncio.run(config.enabled_for(uid)) is want
    assert config.MODES == ("off", "on")



def test_page_picture_only_for_a_page_with_one_listing():
    og = "https://site.example/og.jpg"
    many = [{"image_url": og}, {"image_url": og}, {"image_url": "https://site.example/own.jpg"}]
    out = runner.page_image_only_if_alone(many, og)
    assert [r["image_url"] for r in out] == [None, None, "https://site.example/own.jpg"]
    one = [{"image_url": og}]
    assert runner.page_image_only_if_alone(one, og)[0]["image_url"] == og


# ── Real photos and own links (media) ──────────────────────────────────────

from app.services.nearbuzz import media  # noqa: E402

LIST_HTML = """<html><head><meta property="og:image" content="https://site.example/page.jpg"></head><body>
<article><a href="/events/1409-fashion-week"><img src="data:image/svg+xml,x" data-lazy-src="/up/fashion.jpg"
  alt="FASHION WEEK SRI LANKA 2026"></a><h3>FASHION WEEK SRI LANKA 2026</h3>
  <a href="/events/1409-fashion-week">View event</a></article>
<article><img srcset="/up/six-300.jpg 300w, /up/six-1024.jpg 1024w" alt="Six the musical">
  <a href="https://tickets.example/six">SIX the Musical tickets</a></article>
<img src="/img/logo.png" alt="Site logo"></body></html>"""


def test_scores_match_names_not_strangers():
    assert media.score("SIX the Musical", "Six the musical") == 1.0
    assert media.score("Musaeus College Auditorium", "Peter De Abrew Memorial Auditorium - Musaeus College") == 1.0
    assert media.score("Sugathadasa Outdoor Stadium", "Sugathadasa Stadium") >= 0.6
    assert media.score("Golden Dragon", "Dragon Boat Festival Hong Kong") < 0.6
    assert media.score("Christmas by the Harbour", "Christmas") == 0.0


def test_each_listing_gets_its_own_picture_and_link_from_the_page():
    soup = BeautifulSoup(LIST_HTML, "html.parser")
    base = "https://site.example/whats-on"
    imgs, links = media.page_images(soup, base), media.page_links(soup, base)
    assert all("logo" not in u for _, u in imgs)
    rows = [{"title": "FASHION WEEK SRI LANKA 2026", "image_url": None, "booking_url": None},
            {"title": "SIX the Musical", "image_url": None, "booking_url": base},
            {"title": "Something not on the page", "image_url": None, "booking_url": None}]
    media.attach(rows, imgs, links, base, "https://site.example/page.jpg")
    assert rows[0]["image_url"] == "https://site.example/up/fashion.jpg"      # lazy data-lazy-src, not the svg
    assert rows[0]["booking_url"] == "https://site.example/events/1409-fashion-week"
    assert rows[1]["image_url"] == "https://site.example/up/six-1024.jpg"     # largest in srcset
    assert rows[1]["booking_url"] == "https://tickets.example/six"
    assert rows[2]["image_url"] is None and rows[2]["booking_url"] is None


def test_site_default_picture_on_own_pages_is_dropped(monkeypatch):
    store = {}

    class R:
        async def get(self, k): return store.get(k)
        async def set(self, k, v, ex=None): store[k] = v

    async def fake_fetch(client, url):
        return "ok", '<meta property="og:image" content="https://site.example/default-card.jpg">'
    monkeypatch.setattr(media.config, "redis", lambda: R())
    monkeypatch.setattr(media.web, "fetch", fake_fetch)
    rows = [{"title": "A", "image_url": None, "booking_url": "https://site.example/a"},
            {"title": "B", "image_url": None, "booking_url": "https://site.example/b"}]
    asyncio.run(media.own_page_images(None, rows, "https://site.example/list", None))
    assert [r["image_url"] for r in rows] == [None, None]


def test_photon_takes_only_a_named_place_near_the_town(monkeypatch):
    feats = {"features": [
        {"properties": {"name": "Waters Edge", "osm_key": "place"}, "geometry": {"coordinates": [-91.1, 30.56]}},
        {"properties": {"name": "Chookhouse Trail", "osm_key": "highway"}, "geometry": {"coordinates": [151.2, -33.87]}},
        {"properties": {"name": "Theatre Royal Sydney", "osm_key": "amenity"}, "geometry": {"coordinates": [151.2089, -33.8687]}},
    ]}

    class Resp:
        status_code = 200
        def json(self): return feats

    class Client:
        def __init__(self, *a, **k): pass
        async def __aenter__(self): return self
        async def __aexit__(self, *a): return False
        async def get(self, *a, **k): return Resp()

    monkeypatch.setattr(locate.httpx, "AsyncClient", Client)
    pt = asyncio.run(locate._photon("Theatre Royal Sydney", "Sydney", (-33.8688, 151.2093)))
    assert pt == (-33.8687, 151.2089)
    feats["features"] = feats["features"][:2]
    assert asyncio.run(locate._photon("Waters Edge", "Battaramulla", (6.90, 79.92))) is None
