"""Real data for Where Should I Go Today?, collected before the AI writes.

The client's master prompt (2026-12-21) asks for verified places, opening
hours, live weather and routes. The model has none of these, so asked alone it
makes them up. Here the server gets them: places and hours from Google, weather
from MET Norway, sunset by calculation, travel from Google Directions. The
model then only chooses from the list and writes.
"""
from __future__ import annotations

import asyncio
import itertools
import json
import logging
import math
import re
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Optional

import httpx

from app.services import google_places_client, place_cache_service, telemetry

logger = logging.getLogger(__name__)

RADIUS_M = 15_000
MIN_REVIEWS = 50
MIN_REVIEWS_GEMS = 15
NEAR_M = 6_000              # moods that ask for little travel stay this close
LONG_TRIP = 300             # minutes: from here further out, and a plan that runs into the evening
NEAR_LONG_M = 10_000        # those moods on a long trip: 15 km brought Kochi's city sights, none of
                            # Kottuvally's own (2026-12-22), as Google ranks the busy city first
_NEAR_MOODS = {"stressed", "tired", "sad", "quiet day"}
MIN_STAY = 30
FILM_MINUTES = 120          # a cinema is a film: Bangkok got one for 55 minutes (2026-12-22)
DUSK_WATER = 45             # a beach or a viewpoint is for the sunset: until 45 minutes after it
EVENING_CLOSE = 19          # local hour: a museum or gallery whose hours are not listed is not planned
                            # after this (Kottuvally's mural studio at 8 PM, 2026-12-22)
FAMILY_HOME = 22            # local hour: a family day ends by then (Dubai, Full Day at 4 PM: 1:15 AM)
DUSK_PARK = 15              # a park or a garden: out soon after sunset (a lonely solo traveller in
                            # Nairobi's Central Park until 7:05 PM, sunset 6:37, 2026-12-22)
MIN_RATING = 3.8
PER_QUERY = 8
# MET Norway requires the app's name on each request; the owner agreed to give it
# (2026-12-21). Empty = weather is not asked at all.
WEATHER_USER_AGENT = "NexAround/1.0"

# What to search for: (in fair weather, when it is wet). Two searches for the
# mood, two for the mode, one for somewhere to eat, never the same words twice.
_MOODS = {
    # The client's 10 moods (master prompt 2.1, 2026-12-22): three different kinds
    # of place for each, in fair weather and when it is wet or dark.
    "sad": (["waterfront promenade or beach", "botanical garden or public garden", "art gallery"],
            ["art gallery", "bookshop cafe", "aquarium or conservatory"]),
    "stressed": (["botanical garden or nature park", "tea house", "waterfront promenade"],
                 ["tea house", "art gallery", "botanical conservatory"]),
    "bored": (["escape room or bowling alley", "unusual attraction", "street food market"],
              ["interactive museum or science centre", "escape room or bowling alley", "cinema"]),
    "happy": (["scenic viewpoint", "beach or waterfront", "live music venue"],
              ["famous museum", "food market hall", "live music venue"]),
    "lonely": (["board game cafe", "community park", "cultural centre"],
               ["board game cafe", "cultural centre", "food market hall"]),
    "romantic": (["waterfront promenade", "beautiful garden", "sunset viewpoint"],
                 ["art gallery", "romantic restaurant", "historic theatre"]),
    "adventurous": (["outdoor adventure activity", "nature trail", "kayaking or water sports"],
                    ["indoor climbing", "adventure park", "unusual attraction"]),
    "curious": (["museum", "historical landmark", "traditional market"],
                ["museum", "science centre", "historic building tour"]),
    "creative": (["art gallery", "famous architecture", "pottery or craft workshop"],
                 ["art gallery", "design museum", "craft workshop"]),
    "tired": (["park or garden with benches", "scenic waterfront", "cinema"],
              ["cinema", "art gallery", "aquarium"]),
}
# Older apps still offer these four; each is read as the nearest of the ten.
OLD_MOODS = {"relaxed": "Stressed", "quiet day": "Stressed", "celebrating": "Happy", "cozy / rainy": "Tired"}

_MODES = {
    "explore": (["top tourist attraction", "historical landmark"], ["museum", "historical landmark"]),
    "hidden gems": (["local museum or heritage site", "historic house or secret garden"], ["small local museum", "historic house"]),
    "food quest": (["traditional local food restaurant", "food market"], ["traditional local food restaurant", "food market hall"]),
    "photo hunt": (["scenic viewpoint", "beautiful architecture"], ["beautiful architecture", "indoor garden or conservatory"]),
    "rainy day": (["museum", "aquarium or conservatory"], ["museum", "aquarium or conservatory"]),
    "scenic drive": (["scenic viewpoint", "lake, beach or nature reserve"], ["scenic viewpoint", "historic house"]),
    "culture": (["museum", "famous temple, church or heritage site"], ["museum", "famous temple, church or heritage site"]),
    "family": (["family attraction for children", "park with playground"], ["children's museum", "aquarium"]),
    "romantic": (["waterfront promenade", "sunset viewpoint"], ["art gallery", "historic theatre"]),
    "surprise me": (["unusual attraction", "quirky small museum"], ["unusual museum", "historic house"]),
}
# A search with none of these words wants somewhere to see, so a café that
# only has "waterside" or "gem" in its name is left out of its results.
_FOOD_QUERY = re.compile(r"restaurant|cafe|food|bakery|dessert|tea house|dining|market", re.I)
_LATE = ["late night restaurant or cafe", "night market or evening attraction"]

_OUTDOOR = {
    "park", "beach", "hiking_area", "garden", "botanical_garden", "national_park", "state_park", "lake",
    "natural_feature", "observation_deck", "scenic_spot", "nature_preserve", "wildlife_park", "playground",
    "picnic_ground", "marina", "river", "woods", "island", "mountain_peak", "dog_park", "city_park",
}
# Worth driving out for, by what Google calls the place first: in a small town
# "top tourist attraction" also finds the comic shop and the car dealer.
_SIGHT = _OUTDOOR | {
    "tourist_attraction", "museum", "art_gallery", "castle", "palace", "historical_landmark", "historical_place",
    "cultural_landmark", "monument", "sculpture", "church", "cathedral", "monastery", "mosque", "hindu_temple", "buddhist_temple",
    "synagogue", "aquarium", "zoo", "bridge", "fountain", "winery", "vineyard", "farm", "lighthouse", "plaza", "waterfall",
}
# The client's experience categories (prompt 2.1, section 9.2), by what Google
# calls a place first. Two stops never share one, so "different business
# names" can't hide three libraries (Mumbai, Tired + Hidden Gems, 2026-12-21).
_KINDS = [
    ("Gaming and interactive entertainment", {"amusement_center", "video_arcade", "bowling_alley", "escape_room",
                                               "game_center", "internet_cafe", "laser_tag_center"}),
    ("Adventure and physical activities", {"adventure_sports_center", "amusement_park", "water_park", "climbing_gym",
                                           "zipline", "go_kart_track", "go_karting_venue", "race_course", "skate_park",
                                           "ski_resort", "paintball_center"}),
    ("Animals and aquariums", {"zoo", "aquarium", "wildlife_park", "wildlife_refuge", "farm"}),
    ("Nature and greenery", {"park", "city_park", "garden", "botanical_garden", "national_park", "state_park",
                             "nature_preserve", "hiking_area", "woods", "picnic_ground", "dog_park", "playground"}),
    ("Scenic viewpoints and waterfronts", {"scenic_spot", "observation_deck", "beach", "marina", "lake", "river",
                                           "island", "mountain_peak", "natural_feature", "fountain", "bridge"}),
    ("Books and libraries", {"library", "book_store"}),
    ("Art and galleries", {"art_gallery", "art_studio", "sculpture"}),
    ("Museums and cultural discovery", {"museum", "planetarium", "cultural_center", "visitor_center"}),
    ("Historical and heritage exploration", {"historical_landmark", "historical_place", "monument", "castle", "palace",
                                             "cultural_landmark", "church", "cathedral", "mosque", "hindu_temple",
                                             "buddhist_temple", "synagogue", "monastery", "shrine", "place_of_worship",
                                             "plaza", "lighthouse"}),
    ("Shopping and markets", {"market", "shopping_mall", "flea_market", "farmers_market", "department_store", "store"}),
    ("Cinema and live entertainment", {"movie_theater", "performing_arts_theater", "concert_hall", "opera_house",
                                       "live_music_venue", "comedy_club", "theater", "auditorium"}),
    ("Wellness and relaxation", {"spa", "yoga_studio", "wellness_center", "massage", "sauna", "public_bath"}),
    ("Community and social experiences", {"community_center", "board_game_cafe"}),
    ("Outdoor recreation", {"sports_complex", "golf_course", "sports_activity_location", "swimming_pool", "stadium",
                            "cycling_park", "athletic_field"}),
]
FOOD_KIND = "Food and culinary experiences"
SIGHTS = "Sights and landmarks"       # Google says only "attraction": two of these may differ
# A place Google calls only an attraction takes one of these from its other
# types; not "bowling alley" from a wharf with a bowling alley in it.
_CLEAR_KINDS = {"Animals and aquariums", "Nature and greenery", "Scenic viewpoints and waterfronts", "Books and libraries",
                "Art and galleries", "Museums and cultural discovery", "Historical and heritage exploration"}
_WORKSHOP = re.compile(r"\b(workshop|pottery|ceramics?|craft studio|painting class|cooking class)\b", re.I)
_PLAY = re.compile(r"\b(escape room|bowling|arcade|board game|laser ?tag|trampoline|rage room|gamers? lounge|gaming)\b", re.I)

_FOOD = {"restaurant", "cafe", "coffee_shop", "bakery", "bar", "food_court", "tea_house", "dessert_shop",
         "ice_cream_shop", "meal_takeaway", "fast_food_restaurant", "pub"}
_NEVER = {"lodging", "hotel", "travel_agency", "real_estate_agency", "corporate_office", "hospital", "school",
          "gas_station", "apartment_complex", "funeral_home", "tour_agency", "supermarket", "convenience_store",
          "gift_shop", "clothing_store", "event_venue", "association_or_organization", "coworking_space", "spa",
          "service", "amusement_center", "store", "gym", "fitness_center", "banquet_hall", "garden_center",
          "consultant", "grocery_store", "wedding_venue",
          "private_guest_room", "guest_house", "bed_and_breakfast", "farmstay", "resort_hotel", "hostel", "cottage"}
# Under a roof for sure, by what Google calls the place first. A castle that also
# counts as a museum is not here, nor is a museum that is mostly grounds.
_INDOOR = {"museum", "art_gallery", "aquarium", "library", "shopping_mall", "movie_theater", "opera_house",
           "performing_arts_theater", "concert_hall", "planetarium", "indoor_playground", "bowling_alley",
           "church", "cathedral"}
_PARTLY_OUT = re.compile(r"open[- ]?air|outdoor|\b(gardens?|ruins?|castles?|fort|fortress|park|farm|village|viewpoint|"
                         r"tower|rooftop|ship|railway|archaeological site|market|waterfront|harbou?r|promenade)\b", re.I)
_VAGUE = {"point_of_interest", "establishment", "food", "store", "tourist_attraction", "service"}
_ODD_TYPES = {"athletic_field", "sports_activity_location", "association_or_organization", "premise", "route"}
_WATER_NAME = re.compile(r"\b(beach|view ?point|lake ?view|lakeshore|lakeside|backwaters?|waterfront|waterfall|"
                         r"promenade|marine drive|riverside|seafront|bay|falls)\b", re.I)
_OUTDOOR_NAME = re.compile(_WATER_NAME.pattern + r"|\b(gardens?|park|forest|hill ?top|meadow|padam)\b", re.I)
# Places a visitor cannot simply walk into: a working college, an office, a bank.
# A women's college in Aluva was a "sight" for a sad traveller (client, 2026-12-22).
# A pitch is booked for a game, not visited: Kottuvally's "Beach Gateway Turf" at 9:15 PM (2026-12-22).
_BOOKED = re.compile(r"\b(turf|futsal|box cricket|cricket nets?|badminton courts?)\b", re.I)
_DAYTIME_KINDS = {"Museums and cultural discovery", "Art and galleries", "Books and libraries",
                  "Workshops and creative activities"}
_CINEMA = re.compile(r"\b(cinemas?|cineplex|multiplex|movie theat(?:er|re))\b", re.I)
_NOT_FOR_VISITORS = {
    "university", "school", "primary_school", "secondary_school", "preschool", "educational_institution",
    "government_office", "local_government_office", "courthouse", "embassy", "police", "fire_station", "post_office",
    "city_hall", "bank", "atm", "accounting", "insurance_agency", "lawyer", "doctor", "dentist", "dental_clinic",
    "medical_lab", "medical_clinic", "pharmacy", "drugstore", "physiotherapist", "veterinary_care", "car_dealer",
    "car_repair", "car_wash", "car_rental", "parking", "electric_vehicle_charging_station", "rest_stop",
    "apartment_building", "housing_complex", "condominium_complex", "storage", "moving_company", "military_base",
    "office", "manufacturer", "factory", "warehouse", "industrial_area",
    # A community hall is for its members' events: Nairobi's Visa Oshwal Community Centre (2026-12-22).
    "community_center", "wedding_venue",
}
# A shop is for buying, not a stop: Google calls Aluva's "Back Water Aquatics -
# Aquascaping and Aquarium Shop" a pet store that is also an "aquarium" (client, 2026-12-22).
_SHOP_NAME = re.compile(r"\b(shops?|stores?|showrooms?|boutiques?)\b", re.I)
_INSTITUTION = re.compile(
    r"\b(college|school|universit(?:y|ies)|campus|polytechnic|secretariat|ministry|headquarters|collectorate|"
    r"(?:head|branch|government|govt\.?|district|municipal|panchayat|village|registrar|post) office|"
    r"court|police|hospital|clinic|bank|factory|company|pvt\.? ltd|private limited)\b", re.I)
# Famous enough that visitors do go in: Trinity College Dublin, Stockholm City Hall.
_VISITED = {"tourist_attraction", "historical_landmark", "historical_place", "cultural_landmark", "museum"}
FAMOUS_REVIEWS = 1000


_VISITOR_TYPES = _SIGHT | _FOOD | {t for _, types in _KINDS for t in types}


def food_types(types: list) -> bool:
    """A place to eat or drink, by what Google calls it first."""
    main = types[0] if types else ""
    return main in _FOOD or main.endswith(("_restaurant", "_bar", "_house")) and main not in {"opera_house"} \
        or main.endswith("_shop") and "food" in types


_SHOPS_TO_SEE = (dict(_KINDS)["Shopping and markets"] | dict(_KINDS)["Books and libraries"]) - {"store"}
_THINGS_TO_DO = _VISITOR_TYPES - _FOOD - _SHOPS_TO_SEE - {"store"}


def is_shop(name: str, types: list) -> bool:
    """A shop by its main type or its name; not a café, a bookshop, a mall or a market."""
    main = types[0] if types else ""
    if food_types(types) or main in _SHOPS_TO_SEE or "food" in types:
        return False
    return main.endswith(("_store", "_shop")) or bool(_SHOP_NAME.search(name))


def open_to_visitors(name: str, types: list, reviews: int) -> bool:
    """Not a working college, office, clinic, shop or the like, unless it is famous as a sight."""
    main = types[0] if types else ""
    if bool(set(types) & _VISITED) and reviews >= FAMOUS_REVIEWS:
        return True
    if main in _NOT_FOR_VISITORS or _BOOKED.search(name):
        return False
    # Unless it is also a well-known thing to do: Cape Town's Scratch Patch and Cave Golf is a "jewelry store".
    if is_shop(name, types) and not (reviews >= FAMOUS_REVIEWS and set(types[1:]) & _THINGS_TO_DO):
        return False
    clear = main and main not in _VAGUE and (main in _VISITOR_TYPES or main.endswith(("_museum", "_restaurant")))
    return bool(clear) or not _INSTITUTION.search(name)


_MASK = (
    "places.id,places.displayName,places.location,places.types,places.primaryType,places.formattedAddress,"
    "places.businessStatus,places.googleMapsUri,places.websiteUri,places.rating,places.userRatingCount,"
    "places.regularOpeningHours.periods,places.currentOpeningHours.periods,places.utcOffsetMinutes,"
    "places.editorialSummary,places.goodForChildren,places.outdoorSeating,places.addressComponents"
)


@dataclass
class Place:
    google_id: str
    name: str
    lat: float
    lng: float
    distance_m: float
    types: list
    address: str = ""
    maps_url: str = ""
    website: str = ""
    rating: float = 0.0
    reviews: int = 0
    summary: str = ""
    children: Optional[bool] = None
    outdoor_seating: Optional[bool] = None
    hours: Optional[list] = None      # [(open, close)] local, None = not listed
    id: str = ""

    @property
    def is_food(self) -> bool:
        return food_types(self.types)

    @property
    def _named_outdoors(self) -> bool:
        """Google calls Kuzhupilly beach an "athletic field" and a viewpoint an
        "attraction": the name says what it is when the type says little."""
        main = self.types[0] if self.types else ""
        return (main in _VAGUE or main in _ODD_TYPES or not main) and bool(_OUTDOOR_NAME.search(self.name))

    @property
    def is_outdoor(self) -> bool:
        return ((bool(set(self.types) & _OUTDOOR) or self._named_outdoors)
                and not self.is_food and "museum" not in self.types)

    @property
    def kind(self) -> str:
        """The experience category of the client's list this place belongs to."""
        main = self.types[0] if self.types else ""
        if _PLAY.search(self.name):
            return "Community and social experiences" if "board game" in self.name.lower() else _KINDS[0][0]
        if self.is_food:
            return FOOD_KIND
        if _WORKSHOP.search(f"{self.name} {self.summary}"):
            return "Workshops and creative activities"
        if main.endswith("_museum"):
            return "Art and galleries" if main == "art_museum" else "Museums and cultural discovery"
        if self._named_outdoors:
            return "Scenic viewpoints and waterfronts" if _WATER_NAME.search(self.name) else "Nature and greenery"
        for label, types in _KINDS:
            if main in types:
                return label
        for label, types in _KINDS:           # an unusual main type: a clear kind among the others
            if label in _CLEAR_KINDS and set(self.types[1:]) & types:
                return label
        return SIGHTS

    @property
    def is_film(self) -> bool:
        main = self.types[0] if self.types else ""
        return main == "movie_theater" or (main in _VAGUE and bool(_CINEMA.search(self.name)))

    @property
    def min_stay(self) -> int:
        return FILM_MINUTES if self.is_film else MIN_STAY

    @property
    def is_sight(self) -> bool:
        main = self.types[0] if self.types else ""
        return main in _SIGHT or main.endswith("_museum")

    @property
    def is_indoor(self) -> bool:
        main = self.types[0] if self.types else ""
        return ((main in _INDOOR or main.endswith("_museum")) and not self.is_outdoor
                and not _PARTLY_OUT.search(f"{self.name} {self.summary}"))


@dataclass
class Weather:
    text: str
    wet: bool = False
    live: bool = False


@dataclass
class Research:
    now: datetime
    until: datetime
    minutes: int
    sunset: Optional[datetime]
    weather: Weather
    places: list = field(default_factory=list)
    sunrise: Optional[datetime] = None
    drive: bool = False               # out of town by car and back to the start


def metres(a_lat, a_lng, b_lat, b_lng) -> float:
    p = math.pi / 180
    a = (0.5 - math.cos((b_lat - a_lat) * p) / 2
         + math.cos(a_lat * p) * math.cos(b_lat * p) * (1 - math.cos((b_lng - a_lng) * p)) / 2)
    return 12742000 * math.asin(math.sqrt(a))


def minutes_available(text: str) -> int:
    """"5 Hours" → 300; "Full Day" → 600; unknown → 300."""
    t = (text or "").lower()
    if "day" in t:
        return 600
    m = re.search(r"(\d+(?:\.\d+)?)\s*(h|m)", t)
    if not m:
        return 300
    return max(45, min(720, int(float(m.group(1)) * (60 if m.group(2) == "h" else 1))))


def reach(minutes: int) -> int:
    """How far to look: an hour is not spent travelling 15 km."""
    return 3_000 if minutes <= 60 else 8_000 if minutes <= 180 else RADIUS_M


def drive_reach(minutes: int) -> tuple:
    """A scenic drive: how far out it goes, and how far the town is left behind."""
    # The client's prompt: never beyond 15 km, Scenic Drive too (2026-12-22).
    return (10_000, 2_000) if minutes <= 60 else (RADIUS_M, 4_000) if minutes <= 180 else (RADIUS_M, 5_000)


def stop_range(minutes: int, drive: bool = False) -> tuple:
    if drive and minutes > 60:
        return (2, 3) if minutes <= 180 else (3, 4) if minutes <= 360 else (4, 6)
    # The last one is left out when the times do not work. Five hours may be
    # four good stops with longer stays: six sent Kottuvally all over Kochi.
    return (1, 2) if minutes <= 60 else (4, 4) if minutes <= 180 else (4, 6) if minutes <= 360 else (6, 7)


def indoors_only(mode: str) -> bool:
    """"Rainy Day" promises indoor places, whatever the sky does."""
    return (mode or "").strip().lower() == "rainy day"


EVENING_SEARCH = "illuminated landmark or night view"


def queries(mood: str, mode: str, wet: bool, dark: bool, late: bool, evening: bool = False) -> list:
    """`evening`: it is light now, but the time runs well past sunset, so the
    later stops need places that work after dark (Kottuvally, 2026-12-22)."""
    i = 1 if wet or dark or late or indoors_only(mode) else 0
    mo = _MOODS.get((mood or "").strip().lower(), _MOODS["happy"])[i]
    key = (mode or "").strip().lower()
    md = _MODES.get("family" if key.startswith("family") else key, _MODES["explore"])[i]
    quest = key == "food quest"
    if late:
        first = _LATE + ([md[0]] if quest else ["illuminated landmark or night view"])
    elif dark and not quest:
        first = [mo[0], mo[1], md[1], "illuminated landmark or night view"]
    else:
        first = [mo[0], md[0], mo[1], md[1]]
    if not (late or quest or key == "hidden gems"):
        first.append("top tourist attraction")     # never miss the place a town is known for
    elif not late:
        first.append(mo[2])                        # a third kind of place for the mood
    if evening and not (wet or dark or late or indoors_only(mode)):
        after_dark = _MOODS.get((mood or "").strip().lower(), _MOODS["happy"])[1]
        first.append(next((q for q in after_dark if q not in first), after_dark[0]))
        first.append(EVENING_SEARCH)
    first.append("bakery or dessert shop" if quest else "popular local restaurant or cafe")
    return list(dict.fromkeys(first))


# ── Hours ────────────────────────────────────────────────────────────────────

def parse_hours(current: Optional[dict], regular: Optional[dict], now: datetime) -> Optional[list]:
    """Google's opening periods as local (open, close) pairs from yesterday to
    the day after tomorrow. This week's own hours win: they know the holidays."""
    periods = (current or {}).get("periods") or []
    if periods and all((p.get("open") or {}).get("date") for p in periods):
        out = []
        for p in periods:
            o, c = p["open"], p.get("close")
            start = _at(o)
            if not c or not c.get("date"):
                return [(now - timedelta(days=1), now + timedelta(days=2))]
            end = _at(c)
            if o.get("truncated"):
                start -= timedelta(days=1)
            if c.get("truncated"):
                end += timedelta(minutes=1)
            out.append((start, end))
        return sorted(out)
    periods = (regular or {}).get("periods") or []
    if not periods:
        return None
    if any(not p.get("close") for p in periods):
        return [(now - timedelta(days=1), now + timedelta(days=2))]
    out = []
    today = now.replace(hour=0, minute=0, second=0, microsecond=0)
    for back in range(-1, 3):
        day = today + timedelta(days=back)
        google_day = (day.weekday() + 1) % 7
        for p in periods:
            o, c = p["open"], p["close"]
            if o.get("day") != google_day:
                continue
            start = day.replace(hour=o.get("hour", 0), minute=o.get("minute", 0))
            days = (c.get("day", google_day) - google_day) % 7
            end = (day + timedelta(days=days)).replace(hour=c.get("hour", 0), minute=c.get("minute", 0))
            if end <= start:
                end += timedelta(days=1)
            out.append((start, end))
    return sorted(out)


def _at(point: dict) -> datetime:
    d = point["date"]
    return datetime(d["year"], d["month"], d["day"], point.get("hour", 0) % 24, point.get("minute", 0))


def open_span(place: Place, start: datetime, end: datetime) -> Optional[tuple]:
    """The first opening of at least 20 minutes between start and end."""
    if place.hours is None:
        return (start, end)
    for a, b in place.hours:
        lo, hi = max(a, start), min(b, end)
        if hi - lo >= timedelta(minutes=MIN_STAY):
            return (a, b)
    return None


def last_light(place: Place, sunset: Optional[datetime]) -> Optional[datetime]:
    """When an outdoor stop must be over: a beach or a viewpoint is for the
    sunset, a park or a garden is left soon after it."""
    if sunset is None or not place.is_outdoor:
        return None
    return sunset + timedelta(minutes=DUSK_WATER if place.kind == "Scenic viewpoints and waterfronts" else DUSK_PARK)


def clock(t: datetime) -> str:
    return t.strftime("%I:%M %p").lstrip("0")


def hours_text(place: Place, at: datetime) -> str:
    if place.hours is None:
        return "Hours not listed, please check"
    for a, b in place.hours:
        if a <= at < b:
            if b - a >= timedelta(hours=23, minutes=50):
                return "Open 24 hours"
            return f"Open until {clock(b)}"
    return "Hours could not be confirmed, please check"


# ── Sun and weather ──────────────────────────────────────────────────────────

def sunset_local(lat: float, lng: float, day: datetime, utc_offset_min: int, rise: bool = False) -> Optional[datetime]:
    """Sunset (or sunrise) to within a few minutes (NOAA's formula); None in polar day or night."""
    n = day.timetuple().tm_yday
    g = 2 * math.pi / 365 * (n - 1 + 0.5)
    eq = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g)
                   - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g))
    decl = (0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g) - 0.006758 * math.cos(2 * g)
            + 0.000907 * math.sin(2 * g) - 0.002697 * math.cos(3 * g) + 0.00148 * math.sin(3 * g))
    la = math.radians(lat)
    x = math.cos(math.radians(90.833)) / (math.cos(la) * math.cos(decl)) - math.tan(la) * math.tan(decl)
    if not -1 <= x <= 1:
        return None
    turn = math.degrees(math.acos(x))
    utc_min = 720 - 4 * (lng + (turn if rise else -turn)) - eq
    return day.replace(hour=0, minute=0, second=0, microsecond=0) + timedelta(minutes=round(utc_min + utc_offset_min))


def summarise_weather(data: dict, start_utc: datetime, minutes: int) -> Optional[Weather]:
    """MET Norway's hours for the outing, as one line."""
    end = start_utc + timedelta(minutes=minutes)
    temps, rain, wind, symbols = [], 0.0, 0.0, []
    for h in ((data.get("properties") or {}).get("timeseries") or []):
        at = datetime.fromisoformat(h["time"].replace("Z", "+00:00"))
        if at < start_utc - timedelta(hours=1) or at > end:
            continue
        d = h.get("data") or {}
        now = ((d.get("instant") or {}).get("details") or {})
        if "air_temperature" in now:
            temps.append(now["air_temperature"])
        wind = max(wind, now.get("wind_speed") or 0)
        nxt = d.get("next_1_hours") or {}
        rain += ((nxt.get("details") or {}).get("precipitation_amount") or 0)
        if (nxt.get("summary") or {}).get("symbol_code"):
            symbols.append(nxt["summary"]["symbol_code"])
    if not temps or not symbols:
        return None
    joined = " ".join(symbols)
    storm, snow = "thunder" in joined, "snow" in joined or "sleet" in joined
    per_hour = rain / max(1, len(symbols))
    wet = storm or per_hour >= 0.5
    lo, hi = round(min(temps)), round(max(temps))
    if storm:
        sky = "thunderstorms possible"
    elif snow:
        sky = "snow or sleet possible"
        wet = True
    elif per_hour >= 0.5:
        sky = "rain"
    elif rain >= 1:
        sky = "light rain at times, take an umbrella"
    elif rain > 0:
        sky = "mostly dry, a light shower possible"
    elif sum(s.startswith(("clearsky", "fair")) for s in symbols) * 2 >= len(symbols):
        sky = "clear, no rain expected"
    else:
        sky = "cloudy, no rain expected"
    temp = f"{lo}°C" if lo == hi else f"{lo}–{hi}°C"
    text = f"{sky}, {temp}"
    if wind >= 10:
        text += ", strong wind"
    if hi >= 35:
        text += ", very hot"
    return Weather(text, wet, True)


def told_weather(user_weather: str) -> Weather:
    """What the user picked in the app. The app starts on "Rainy" whatever the
    sky, so that one says nothing."""
    w = " ".join(re.sub(r"[^\w /]", "", user_weather or "").split()).lower()
    if not w or w == "rainy":
        return Weather("not checked, please look at the forecast")
    return Weather(f"{w}, as you told us", "snow" in w)


async def fetch_weather(lat: float, lng: float, minutes: int) -> Optional[Weather]:
    if not WEATHER_USER_AGENT:
        return None
    key = f"weather:met:{lat:.2f}:{lng:.2f}"
    try:
        raw = await place_cache_service.get_raw(key)
        if raw:
            data = json.loads(raw)
        else:
            async with httpx.AsyncClient(timeout=8.0) as client:
                async with telemetry.track("met_norway", "forecast", sku="free") as t:
                    resp = await client.get(
                        "https://api.met.no/weatherapi/locationforecast/2.0/compact",
                        params={"lat": f"{lat:.2f}", "lon": f"{lng:.2f}"},
                        headers={"User-Agent": WEATHER_USER_AGENT})
                    t.upstream(resp)
            resp.raise_for_status()
            data = resp.json()
            data["properties"]["timeseries"] = data["properties"]["timeseries"][:30]
            await place_cache_service.set_raw(key, json.dumps(data), ttl=3600)
        return summarise_weather(data, datetime.now(timezone.utc), minutes)
    except Exception as e:
        logger.warning("Discovery weather failed: %s", e)
        return None


# ── Places ───────────────────────────────────────────────────────────────────

def _degrees(m: float, lat: float) -> tuple:
    return m / 111_320, m / (111_320 * max(0.05, math.cos(math.radians(lat))))


async def _search(query: str, lat: float, lng: float, radius_m: int, key: str) -> list:
    dlat, dlng = _degrees(radius_m, lat)
    return await _search_box(query, (lat - dlat, lng - dlng, lat + dlat, lng + dlng), key)


async def _search_box(query: str, box: tuple, key: str) -> list:
    """`box` is south, west, north, east."""
    body = {
        "textQuery": query, "languageCode": "en", "pageSize": 20,
        "locationRestriction": {"rectangle": {
            "low": {"latitude": max(-90, box[0]), "longitude": max(-180, box[1])},
            "high": {"latitude": min(90, box[2]), "longitude": min(180, box[3])}}},
    }
    client = await google_places_client._get_http_client()
    async with google_places_client._google_call_semaphore:
        async with telemetry.track("google_maps", "discovery_search", sku="text_search_atmosphere",
                                   cache_key=f"disc:{query}", params=body) as t:
            resp = await client.post(
                "https://places.googleapis.com/v1/places:searchText", json=body,
                headers={"Content-Type": "application/json", "X-Goog-Api-Key": key, "X-Goog-FieldMask": _MASK})
            t.upstream(resp)
    resp.raise_for_status()
    return resp.json().get("places") or []


_NOT_A_VISIT = re.compile(r"\b(parking|car park|toilets?|entry gate|entrance|ticket (office|counter))\b", re.I)
_HEAVY = re.compile(r"an(a)?esthe|medical|medicine|surg|hospital|patholog|prison|clink|jail|crime|police|torture|dungeon|"
                    r"\bwar\b|military|bunker|holocaust|genocide|death|funeral|cemetery|graveyard|assassinat|horror", re.I)
_LOW_MOODS = {"sad", "stressed", "lonely", "tired"}


def to_place(raw: dict, lat: float, lng: float) -> Optional[Place]:
    loc = raw.get("location") or {}
    name = re.sub(r"[\[\]\n*]", "", (raw.get("displayName") or {}).get("text") or "").strip()
    if not name or _NOT_A_VISIT.search(name) or "latitude" not in loc or raw.get("businessStatus", "OPERATIONAL") != "OPERATIONAL":
        return None
    types = list(raw.get("types") or [])
    primary = raw.get("primaryType") or ""
    if primary in _NEVER or (not primary and set(types) & _NEVER):
        return None
    if primary:
        types = [primary] + [t for t in types if t != primary]
    if not open_to_visitors(name, types, int(raw.get("userRatingCount") or 0)):
        return None
    return Place(
        google_id=raw.get("id") or "", name=name, lat=loc["latitude"], lng=loc["longitude"],
        distance_m=metres(lat, lng, loc["latitude"], loc["longitude"]), types=types,
        address=raw.get("formattedAddress") or "", maps_url=re.sub(r"&g_mp=[^&]*", "", raw.get("googleMapsUri") or ""),
        website=raw.get("websiteUri") or "", rating=float(raw.get("rating") or 0),
        reviews=int(raw.get("userRatingCount") or 0),
        summary=((raw.get("editorialSummary") or {}).get("text") or "").strip(),
        children=raw.get("goodForChildren"), outdoor_seating=raw.get("outdoorSeating"),
    )


def shortlist(groups: list, *, start: datetime, end: datetime, sunset: Optional[datetime], radius_m: int,
              wet: bool, gems: bool = False, family: bool = False, per_km: float = 1.2) -> list:
    """Each search's best places that can really be visited, without repeats."""
    def fits(p: Place, strict: bool) -> bool:
        if p.distance_m > radius_m or open_span(p, start, end) is None:
            return False
        if p.is_outdoor and (wet or (sunset is not None and start > sunset - timedelta(minutes=20))):
            return False
        if family and (p.children is False or set(p.types[:1]) & {"bar", "pub", "night_club"}):
            return False
        if strict and (p.reviews < (MIN_REVIEWS_GEMS if gems else MIN_REVIEWS) or p.rating < MIN_RATING):
            return False
        return not (strict and gems and not p.is_food and p.reviews > 3000)

    def worth(p: Place) -> float:
        return (p.rating * 10 + min(math.log10(p.reviews + 1), 3 if gems else 4.5) * 4 - p.distance_m / 1000 * per_km
                - (4 if p.hours is None and not p.is_outdoor else 0)
                + (3 if p.is_sight or p.kind != SIGHTS else 0))   # a real sight before a plain listing

    for strict in (True, False):
        out, seen = [], set()
        for group in groups:
            good = sorted((p for p in group if fits(p, strict)), key=worth, reverse=True)
            taken = 0
            for p in good:
                name = p.name.casefold()
                if p.google_id in seen or name in seen:
                    continue
                seen.update((p.google_id, name))
                out.append(p)
                taken += 1
                if taken == PER_QUERY:
                    break
        if len(out) >= 8:
            break
    for i, p in enumerate(out, 1):
        p.id = f"P{i}"
    return out


def _country(raw: dict) -> str:
    return next((c.get("shortText") or "" for c in raw.get("addressComponents") or []
                 if "country" in (c.get("types") or [])), "").upper()


def _group(raws: list, query: str, lat: float, lng: float, now: datetime, low: bool) -> list:
    out = []
    for raw in raws:
        p = to_place(raw, lat, lng)
        if p and low and _HEAVY.search(f"{p.name} {p.summary}"):
            continue
        if p and (not p.is_food or _FOOD_QUERY.search(query)):
            p.hours = parse_hours(raw.get("currentOpeningHours"), raw.get("regularOpeningHours"), now)
            out.append(p)
    return out


def _bearing(p: Place, lat: float, lng: float) -> float:
    return math.degrees(math.atan2((p.lng - lng) * math.cos(math.radians(lat)), p.lat - lat)) % 360


def fame(p: Place) -> float:
    return math.log10(p.reviews + 1) * max(0.1, p.rating - 3.5)


def one_direction(sights: list, lat: float, lng: float, far: float) -> list:
    """The best sights that lie the same way out of town: a drive, not a zigzag."""
    best, top = 0.0, []
    for centre in range(0, 360, 15):
        ps = [p for p in sights if abs((_bearing(p, lat, lng) - centre + 180) % 360 - 180) <= 40]
        ps.sort(key=lambda p: fame(p) * (1 - 0.4 * p.distance_m / far), reverse=True)
        score = sum(fame(p) * (1 - 0.4 * p.distance_m / far) for p in ps[:5])
        if score > best:
            best, top = score, ps[:PER_QUERY]
    return top


async def collect_drive(*, lat: float, lng: float, minutes: int, near: bool, low: bool, weather: Weather,
                        api_key: str, country: Optional[str], guess: datetime) -> Optional[Research]:
    """Viewpoints outside the town on its four sides, then what else is worth a
    stop on the best side. None when there is no drive to make here."""
    far, hole = drive_reach(minutes)
    if near:
        far, hole = min(far, 12_000), min(hole, 4_000)
    (fy, fx), (hy, hx) = _degrees(far, lat), _degrees(hole, lat)
    sides = [(lat - fy, lng - fx, lat + fy, lng - hx), (lat - fy, lng + hx, lat + fy, lng + fx),
             (lat + hy, lng - hx, lat + fy, lng + hx), (lat - fy, lng - hx, lat - hy, lng + hx)]
    view = "scenic viewpoint"
    found = await asyncio.gather(*(_search_box(view, b, api_key) for b in sides), return_exceptions=True)
    raws = [p for g in found if not isinstance(g, BaseException) for p in g]
    offset = next((p["utcOffsetMinutes"] for p in raws if p.get("utcOffsetMinutes") is not None), None)
    if offset is None:
        return None
    if not country:       # the side of the border we are on is the one of the nearest place
        at = [p for p in raws if _country(p) and p.get("location")]
        country = _country(min(at, key=lambda p: metres(lat, lng, p["location"]["latitude"], p["location"]["longitude"]))) if at else ""

    def home(g):
        return [p for p in g if not country or _country(p) in ("", country.upper())]

    now = datetime.now(timezone.utc).replace(tzinfo=None, second=0, microsecond=0) + timedelta(minutes=offset)
    until = now + timedelta(minutes=minutes)
    sunset = sunset_local(lat, lng, now, offset)
    sights = {p.google_id: p for p in _group(home(raws), view, lat, lng, now, low)
              if hole <= p.distance_m <= far and p.rating >= MIN_RATING and open_span(p, now, until)}
    for least in (MIN_REVIEWS, MIN_REVIEWS_GEMS):
        way = one_direction([p for p in sights.values() if p.reviews >= least], lat, lng, far)
        if len(way) >= 3:
            break
    if len(way) < 2:
        return None
    my, mx = _degrees(2_000 if len(way) > 3 else 5_000, lat)
    box = (min(p.lat for p in way) - my, min(p.lng for p in way) - mx,
           max(p.lat for p in way) + my, max(p.lng for p in way) + mx)
    asked = ["top tourist attraction", "popular local restaurant or cafe"]
    more = await asyncio.gather(*(_search_box(q, box, api_key) for q in asked), return_exceptions=True)
    groups = [way] + [[p for p in _group(home(g), q, lat, lng, now, low) if p.is_food or p.is_sight]
                      for q, g in zip(asked, more) if not isinstance(g, BaseException)]
    places = shortlist(groups, start=now, end=until, sunset=sunset, radius_m=far, wet=False, per_km=0.1)
    if sum(not p.is_food for p in places) < 3:
        return None
    return Research(now, until, minutes, sunset, weather, places, sunset_local(lat, lng, now, offset, rise=True), True)


FEW = 3


async def _plainer(asked: list, found: list, lat: float, lng: float, radius: int, key: str) -> list:
    """Google finds nothing for "waterfront promenade or beach" near Kottuvally,
    with two beaches there (2026-12-22): a search with "or" that found little is
    asked once more with its last words alone ("beach")."""
    again = [i for i, (q, f) in enumerate(zip(asked, found))
             if " or " in q and not isinstance(f, BaseException) and len(f) < FEW]
    if not again:
        return found
    more = await asyncio.gather(*(_search(asked[i].split(" or ")[-1], lat, lng, radius, key) for i in again),
                                return_exceptions=True)
    found = list(found)
    for i, m in zip(again, more):
        if not isinstance(m, BaseException):
            ids = {x.get("id") for x in found[i]}
            found[i] = found[i] + [x for x in m if x.get("id") not in ids]
    return found


async def collect(*, lat: float, lng: float, mood: str, mode: str, time_available: str,
                  user_weather: str, api_key: str, fallback_now: Optional[datetime] = None,
                  country: Optional[str] = None, drive: bool = True, companions: str = "") -> Research:
    minutes = minutes_available(time_available)
    radius = reach(minutes)
    # Five hours and more are not filled 6 km from home (Kottuvally, 2026-12-22).
    if (mood or "").strip().lower() in _NEAR_MOODS and not (mode or "").lower().startswith("scenic"):
        radius = min(radius, NEAR_LONG_M if minutes >= LONG_TRIP else NEAR_M)
    weather = await fetch_weather(lat, lng, minutes)
    if weather is None:
        weather = told_weather(user_weather)
    # The clock there is known only from Google's answer, so the time of day
    # that picks the searches is first estimated from the longitude.
    guess = datetime.now(timezone.utc).replace(tzinfo=None) + timedelta(hours=round(lng / 15))
    late = guess.hour >= 20 or guess.hour < 5
    dusk = sunset_local(lat, lng, guess, round(lng / 15) * 60)
    dark = dusk is not None and (guess > dusk - timedelta(minutes=20) or guess.hour < 5)
    if (drive and (mode or "").strip().lower() == "scenic drive" and not (weather.wet or dark or late)
            and (dusk is None or dusk - guess >= timedelta(minutes=120))):
        feel = (mood or "").strip().lower()
        try:
            r = await collect_drive(lat=lat, lng=lng, minutes=minutes, near=feel in _NEAR_MOODS, low=feel in _LOW_MOODS,
                                    weather=weather, api_key=api_key, country=country, guess=guess)
        except Exception as e:
            logger.warning("Discovery drive search failed: %s", type(e).__name__)
            r = None
        if r:
            return r
    evening = (minutes >= LONG_TRIP and dusk is not None and not (dark or late)
               and guess + timedelta(minutes=minutes) > dusk + timedelta(minutes=60))
    asked = queries(mood, mode, weather.wet, dark, late, evening)
    found = await asyncio.gather(*(_search(q, lat, lng, radius, api_key) for q in asked), return_exceptions=True)
    found = await _plainer(asked, found, lat, lng, radius, api_key)
    asked = [q for q, r in zip(asked, found) if not isinstance(r, BaseException)]
    raws = [r for r in found if not isinstance(r, BaseException)]
    if not raws:
        raise RuntimeError(f"No place search worked: {found[0]!r}")
    offset = next((p["utcOffsetMinutes"] for g in raws for p in g if p.get("utcOffsetMinutes") is not None), None)
    now = (datetime.now(timezone.utc).replace(tzinfo=None, second=0, microsecond=0) + timedelta(minutes=offset)
           if offset is not None else (fallback_now or guess.replace(second=0, microsecond=0)))
    until = now + timedelta(minutes=minutes)
    home = now.replace(hour=FAMILY_HOME, minute=0)
    if ((mode or "").strip().lower().startswith("family") or (companions or "").strip().lower() == "family") \
            and now <= home - timedelta(minutes=60) and until > home:
        until = home
    sunset = sunset_local(lat, lng, now, offset if offset is not None else round(lng / 15) * 60)
    groups, low = [], (mood or "").strip().lower() in _LOW_MOODS
    for q, g in zip(asked, raws):
        groups.append(_group(g, q, lat, lng, now, low))
    m = (mode or "").lower()
    places = shortlist(groups, start=now, end=until, sunset=sunset, radius_m=radius,
                       wet=weather.wet or indoors_only(mode),
                       gems="gem" in m, family=m.startswith("family"))
    return Research(now, until, minutes, sunset, weather, places,
                    sunset_local(lat, lng, now, offset if offset is not None else round(lng / 15) * 60, rise=True))


_COMPASS = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]


def describe(p: Place, lat: float, lng: float, now: datetime, until: datetime) -> str:
    """One place, as the model sees it."""
    turn = _bearing(p, lat, lng)
    kinds = [t.replace("_", " ") for t in p.types if t not in _VAGUE][:3] or ["attraction"]
    if p._named_outdoors:      # not "athletic field": the model wrote of sports on Kuzhupilly beach
        kinds = [_OUTDOOR_NAME.search(p.name).group(0).lower()]
    bits = [f"{p.id} | {p.name} | category: {p.kind} | {', '.join(kinds)}",
            f"{p.distance_m / 1000:.1f} km {_COMPASS[round(turn / 45) % 8]}",
            "outdoors" if p.is_outdoor else "food or drink" if p.is_food else "indoors" if p.is_indoor else ""]
    span = open_span(p, now, until)
    if p.hours is None:
        bits.append("hours not listed")
    elif span[1] - span[0] >= timedelta(hours=23, minutes=50):
        bits.append("open 24 hours")
    else:
        bits.append(f"open {clock(span[0])} to {clock(span[1])}")
        if span[1] < until:          # the model is poor at "3:52 PM, closes 5 PM"
            left = int((span[1] - max(now, span[0])).total_seconds() // 60)
            bits[-1] += f" (only {left // 60} h {left % 60} min left after it opens)" if span[0] > now \
                else f" (closes in {left // 60} h {left % 60} min)" if left >= 60 else f" (closes in {left} min)"
    if p.rating:
        bits.append(f"rated {p.rating:.1f} by {p.reviews}")
    if p.is_film:
        bits.append("a film takes about 2 hours")
    if p.children:
        bits.append("good for children")
    if p.is_food and p.outdoor_seating:
        bits.append("outdoor seating")
    if p.summary:
        bits.append(p.summary[:220])
    return " | ".join(b for b in bits if b)


# ── Route and times ──────────────────────────────────────────────────────────

WALK_M = 1200


def estimate_leg(a, b, drive: bool = False) -> dict:
    road = metres(*a, *b) * 1.35
    if road <= WALK_M:
        return {"mode": "walk", "min": max(2, round(road / 75)), "m": round(road), "estimate": True}
    km = road / 1000
    took = km / 24 * 60 if not drive or km <= 5 else 12.5 + (km - 5) / 50 * 60      # out of town the road is faster
    return {"mode": "drive", "min": max(4, round(took)), "m": round(road), "estimate": True}


async def route_legs(points: list, key: str, drive: bool = False) -> Optional[list]:
    """Travel between the points in order: one Directions request for the whole
    route. A short leg is walked. Our own estimate when Google has no answer;
    for a drive out of town None then, and None when it needs a ferry."""
    guess = [estimate_leg(a, b, drive) for a, b in zip(points, points[1:])]
    if len(points) < 2:
        return guess
    params = {"origin": "%.5f,%.5f" % points[0], "destination": "%.5f,%.5f" % points[-1], "mode": "driving", "key": key}
    if len(points) > 2:
        params["waypoints"] = "|".join("%.5f,%.5f" % p for p in points[1:-1])
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            async with telemetry.track("google_maps", "directions:discovery", sku="directions") as t:
                resp = await client.get("https://maps.googleapis.com/maps/api/directions/json", params=params)
                t.upstream(resp)
        data = resp.json()
        legs = data["routes"][0]["legs"] if data.get("status") == "OK" else []
    except Exception as e:
        logger.warning("Discovery route failed: %s", type(e).__name__)
        legs = []
    if len(legs) != len(guess):
        return None if drive else guess
    if drive and any(str(s.get("maneuver") or "").startswith("ferry") for l in legs for s in l.get("steps") or []):
        return None
    out = []
    for g, leg in zip(guess, legs):
        m = int(leg["distance"]["value"])
        # A pin in the water or on a closed road sends the car round the town.
        if g["mode"] == "walk" or (m > 3 * g["m"] + 1000 and not drive):
            out.append(g)
        else:
            out.append({"mode": "drive", "min": max(2, round(leg["duration"]["value"] / 60)), "m": m, "estimate": False})
    return out


def _round5(t: datetime) -> datetime:
    return t + timedelta(minutes=(-t.minute) % 5)


def schedule(stops: list, legs: list, r: Research) -> tuple:
    """Arrival and minutes for each (place, minutes), and the index of the
    first stop that cannot be visited then, or None when all can. The day may
    start later, when the first place opens; nobody waits long after that. A
    drive has one leg more, the way back, and must be home in time."""
    t, out = r.now, []
    for i, ((place, minutes), leg) in enumerate(zip(stops, legs)):
        arrive = _round5(t + timedelta(minutes=leg["min"]))
        end = r.until
        if i == len(stops) - 1 and len(legs) > len(stops):
            end -= timedelta(minutes=legs[-1]["min"])
        need = place.min_stay
        if place.hours is not None:
            slot = next(((a, b) for a, b in place.hours if b - max(a, arrive) >= timedelta(minutes=need)), None)
            if slot is None or (i and slot[0] - arrive > timedelta(minutes=30)):
                return out, i
            arrive, end = max(arrive, slot[0]), min(end, slot[1])
        if place.is_outdoor and r.sunset and not (r.sunrise or r.now) <= arrive <= r.sunset + timedelta(minutes=10):
            return out, i
        light = last_light(place, r.sunset)
        if light and arrive < light:
            end = min(end, light)
        if place.hours is None and not place.is_food and (place.is_indoor or place.kind in _DAYTIME_KINDS):
            end = min(end, arrive if arrive.hour < 5 else arrive.replace(hour=EVENING_CLOSE, minute=0))
        stay = min(minutes, int((end - arrive).total_seconds() // 60) // 5 * 5)
        # Not a longer drive than the visit; a meal on the way may be twice as far.
        if stay < need or (i and stay < leg["min"] / (2 if place.is_food else 1) and not r.drive):
            return out, i
        out.append((arrive, stay))
        t = arrive + timedelta(minutes=stay)
    return out, None


def _points(stops: list, start: tuple, r: Research) -> list:
    return [start] + [(p.lat, p.lng) for p, _ in stops] + ([start] if r.drive else [])


def best_order(stops: list, start: tuple, r: Research) -> list:
    """The model's order when it works. Another order when some stop would be
    closed or dark in it, or when one saves a third of the travel."""
    def legs_of(ss):
        pts = _points(ss, start, r)
        return [estimate_leg(a, b, r.drive) for a, b in zip(pts, pts[1:])]

    legs = legs_of(stops)
    travel = sum(l["min"] for l in legs) if schedule(stops, legs, r)[1] is None else None
    best = None
    meals = [p.is_food for p, _ in stops]
    for order in itertools.permutations(stops):
        if travel is not None and not r.drive and [p.is_food for p, _ in order] != meals:
            continue
        ol = legs_of(order)
        if schedule(order, ol, r)[1] is not None:
            continue
        m = sum(l["min"] for l in ol)
        if best is None or m < best[0]:
            best = (m, list(order))
    if best and (travel is None or best[0] <= travel * (0.95 if r.drive else 0.67)):
        return best[1]
    return list(stops)


def feasible(stops: list, r: Research, start: tuple) -> list:
    """The most stops that can be done in some order, by our own estimate of the
    roads. A stop that would be closed, dark or too late in every order goes."""
    def works(ss):
        pts = _points(ss, start, r)
        return schedule(ss, [estimate_leg(a, b, r.drive) for a, b in zip(pts, pts[1:])], r)[1] is None

    # When not everything fits, the least known place goes, never simply the
    # last: Kushalnagar lost its Golden Temple to a small park that way.
    def worth(ss):
        return (sum(p.rating + 2 * math.log10(p.reviews + 1) for p, _ in ss)
                + (6 if r.minutes >= 300 and any(p.is_food for p, _ in ss) else 0))

    if r.drive:           # shorter looks before fewer views
        for cap in (60, DRIVE_STAY):
            stops = [(p, min(m, cap)) for p, m in stops]
            if works(best_order(stops, start, r)):
                break
    for size in range(len(stops), 0, -1):
        for group in sorted(itertools.combinations(stops, size), key=worth, reverse=True):
            order = best_order(list(group), start, r)
            if works(order):
                return order
    return []


def covered(stops: list, r: Research, start: tuple) -> int:
    """Minutes of the user's time a plan fills, by our own estimate."""
    pts = _points(stops, start, r)
    times, _ = schedule(stops, [estimate_leg(a, b, r.drive) for a, b in zip(pts, pts[1:])], r)
    if not times:
        return 0
    return int((times[-1][0] + timedelta(minutes=times[-1][1]) - r.now).total_seconds() // 60)


async def plan_route(stops: list, r: Research, lat: float, lng: float, key: str) -> tuple:
    """The stops that can really be done, with their legs and times. A stop that
    would be closed, dark or too late in every order is left out."""
    start = (lat, lng)

    def points(ss):
        return _points(ss, start, r)

    stops = feasible(stops, r, start)
    if not stops:
        return [], [], []
    if r.drive:
        return await _real_drive(stops, r, start, key)
    legs = await route_legs(points(stops), key)
    asked = 1
    while stops:
        times, bad = schedule(stops, legs, r)
        if bad is None:
            return stops, legs, times
        stops.pop(bad)
        pts = points(stops)
        if asked < 3 and stops:
            # Google again: our own guess said 7 km where the road is 15 (Aluva, 2026-12-22).
            legs, asked = await route_legs(pts, key), asked + 1
        else:
            legs = legs[:bad] + [estimate_leg(a, b) for a, b in list(zip(pts, pts[1:]))[bad:]]
    return [], [], []


def spread_limits(minutes: int) -> tuple:
    """Longest hop between two stops, and all the hops together, in km of road,
    so a plan is not 41 km of driving in Aluva (2026-12-22). Getting to the
    first stop is not counted: where the good places are is not up to us."""
    return (2, 4) if minutes <= 60 else (6, 12) if minutes <= 180 else (8, 20) if minutes <= 360 else (10, 30)


def fewest_stops(minutes: int) -> int:
    return 1 if minutes <= 60 else 2 if minutes <= 180 else 3


def spread(stops: list, r: Research, start: tuple) -> tuple:
    """(order, longest hop between stops, all hops between stops) in km of road,
    by our estimate, for the best order of these stops."""
    order = best_order(list(stops), start, r)
    pts = [(p.lat, p.lng) for p, _ in order]
    hops = [estimate_leg(a, b)["m"] / 1000 for a, b in zip(pts, pts[1:])]
    return order, max(hops or [0]), sum(hops)


AREA_M = 2_500


def areas(places: list) -> dict:
    """Places a few minutes from each other share an area: {place id: "A"}.
    The busiest spot leads each area, its neighbours join it."""
    left = [p for p in places]
    out, letter = {}, 0
    while left:
        lead = max(left, key=lambda p: sum(metres(p.lat, p.lng, q.lat, q.lng) <= AREA_M for q in left))
        name = chr(65 + letter) if letter < 26 else f"Z{letter}"
        for q in [q for q in left if metres(lead.lat, lead.lng, q.lat, q.lng) <= AREA_M]:
            out[q.id] = name
            left.remove(q)
        letter += 1
    return out


MAX_DRIVING = 0.6           # of the time; the rest is for looking
DRIVE_STAY = 40             # minutes at each stop when the day is tight


async def _real_drive(stops: list, r: Research, start: tuple, key: str) -> tuple:
    """The drive with Google's own times there and back. Far roads are too
    different for our estimate, so it is asked again when a stop has to go."""
    for _ in range(3):
        if not any(not p.is_food for p, _ in stops):
            break
        legs = await route_legs(_points(stops, start, r), key, True)
        if legs is None:
            break
        times, bad = schedule(stops, legs, r)
        if bad is not None:
            stops = [(p, min(m, DRIVE_STAY)) for p, m in stops]
            times, bad = schedule(stops, legs, r)
        if bad is None and sum(l["min"] for l in legs) > r.minutes * MAX_DRIVING:
            bad = max(range(len(stops)), key=lambda i: stops[i][0].distance_m)
        if bad is None:
            return stops, legs, times
        stops = best_order(stops[:bad] + stops[bad + 1:], start, r)
    return [], [], []
