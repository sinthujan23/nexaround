"""Facts from one page: schema.org Event markup first (exact, free), else
Gemini Flash-Lite with no Google Search reads the page text.

Gemini is told to use only the page. Code then checks what it returned:
  * its `evidence` quote (the date/validity words) must really be on the page,
  * a coupon code is kept only if the page shows it,
  * test/dummy pages and items without any date are dropped.
"""
import json
import logging
import re
from datetime import date, datetime, timedelta

from bs4 import BeautifulSoup

from app.services.nearbuzz import config

logger = logging.getLogger(__name__)

MAX_TEXT = 15000
MODELS = ("gemini-2.5-flash-lite", "gemini-2.5-flash")
_JUNK_TITLE = re.compile(r"\b(test|testing|prueba|lorem|ipsum|dummy|sample event)\b", re.I)
# Articles and round-ups, not one event: "London's hottest restaurants",
# "Concerts and Christmas markets", "Top 10 things to do".
_ROUNDUP = re.compile(
    r"\b(hottest|best|top \d+|things to do|what'?s on|guide to|events in|round-?up|"
    r"concerts and|markets and|restaurants (in|for)|places to)\b", re.I)
# Offers that are not food or drink: rooms, stays, spa, shopping, hampers.
_NOT_FOOD = re.compile(
    r"\b(stay|stays|room|rooms|suite|nights?|accommodation|check-?in|spa|massage|"
    r"hampers?|shopping|fashion|electronics|installments?|flights?|tickets? to|salons?|beauty|"
    r"parlou?r|haircuts?|furniture|decor|gym|fitness|clothing|apparel|phones?|laptops?|courses?|classes)\b", re.I)


# An offer must say it is about food or drink somewhere in its words: deal
# sites list salons, tattoos and medical scans as "offers" too.
_FOOD = re.compile(
    r"(restaurant|caf[eé]|coffee|\bbar\b|\bpub\b|dining|\bdine\b|buffet|brunch|lunch|dinner|"
    r"breakfast|\bmeals?\b|menu|\bfood|pizza|burger|biryani|baker|cake|\btea\b|high tea|drinks?|"
    r"cocktail|happy hour|beer|wine|kitchen|grill|bbq|barbecue|\beat|sushi|noodle|chicken|"
    r"dessert|ice cream|a la carte|bistro|steak|seafood|lamprais|kottu|\\brice\\b|curry|shawarma|"
    r"taco|bakery|donut|doughnut|juice|smoothie|patisserie|roast|tapas|ramen|dim sum|kfc|"
    r"mcdonald|domino|subway|starbucks|pizza hut|breadtalk|chef|cuisine|culinary|brew|eatery|dhaba|"
    r"canteen|diner\b|food court|tiffin|shake)", re.I)


def not_wanted(kind: str, title: str, description: str | None = None,
               venue: str | None = None, category: str | None = None) -> str | None:
    """A listing that is not one event or one food offer, by its words."""
    if _JUNK_TITLE.search(title or ""):
        return "junk"
    if _ROUNDUP.search(title or ""):
        return "roundup"
    if kind == "offer":
        if _NOT_FOOD.search(title or ""):
            return "not_food"
        words = " ".join(x for x in (title, description, venue, category) if x)
        if not _FOOD.search(words):
            return "not_food"
    return None

SYSTEM = (
    "You read ONE web page and list only what the page itself states, in two kinds:\n"
    "(a) event: something happening at a set place on set dates — concert, festival, show, "
    "exhibition, market, fair, sports match, food festival, party, cultural programme;\n"
    "(b) offer: a food or drink offer from a restaurant, cafe, bar, bakery or hotel restaurant — "
    "discount, buy-one-get-one, set-price buffet, happy hour, meal deal, bank-card dining offer.\n"
    "Do NOT list: tours or experiences sold every day, hotel room or holiday packages, product "
    "sales, courses, online-only events, job ads, or past news.\n"
    "Never guess or add anything that is not on the page: no invented dates, prices, codes, "
    "venues or towns. For every item copy `evidence`: 8 to 30 words copied exactly, character "
    "for character, from the page, that state its date or validity. If the page gives no date or "
    "validity for an item, leave the item out, with one exception: a restaurant's offer that the "
    "page shows as available now with no end date (for example its current \"Flat 25% off, valid "
    "all day\") is listed with ongoing true and no dates, and its evidence is the offer's own words. "
    "On a page that lists many restaurants with their current offers (a dine-out list), list each "
    "restaurant's main food offer as its own item: title \"<offer in a few words> at <restaurant name>\" "
    "(for example \"Flat 25% off at Ila Restaurant\", without \"+ 3 more\"), venue = "
    "the restaurant's name, town = the area or town shown with it, discount_percent from the offer, "
    "ongoing true. Skip bank-card, wallet and coupon-app extras. "
    "Events always need dates. Dates as YYYY-MM-DD; when the page gives a day and "
    "month without a year, use the next such date on or after today. `town`: the town or city "
    "where the venue is, as the page says or as the venue name makes certain; otherwise "
    "\"unknown\". For an offer valid at all outlets of a chain, set all_outlets true and brand to "
    "the chain's name. Keep descriptions under 160 characters. Return JSON only."
)

SCHEMA = {
    "type": "OBJECT",
    "properties": {"items": {"type": "ARRAY", "items": {
        "type": "OBJECT",
        "properties": {
            "kind": {"type": "STRING", "enum": ["event", "offer"]},
            "title": {"type": "STRING"},
            "description": {"type": "STRING"},
            "category": {"type": "STRING"},
            "venue": {"type": "STRING"},
            "address": {"type": "STRING"},
            "town": {"type": "STRING"},
            "start_date": {"type": "STRING"},
            "end_date": {"type": "STRING"},
            "all_dates": {"type": "ARRAY", "items": {"type": "STRING"}},
            "times": {"type": "STRING"},
            "valid_days": {"type": "STRING"},
            "price_text": {"type": "STRING"},
            "original_price": {"type": "STRING"},
            "discounted_price": {"type": "STRING"},
            "discount_percent": {"type": "INTEGER"},
            "coupon_code": {"type": "STRING"},
            "conditions": {"type": "STRING"},
            "all_outlets": {"type": "BOOLEAN"},
            "ongoing": {"type": "BOOLEAN"},
            "brand": {"type": "STRING"},
            "evidence": {"type": "STRING"},
        },
        "required": ["kind", "title", "evidence", "town"],
    }}},
    "required": ["items"],
}


def norm(s) -> str:
    return re.sub(r"[^a-z0-9%]+", " ", str(s or "").lower()).strip()


def parse_day(s) -> date | None:
    s = str(s or "").strip()[:10]
    try:
        return datetime.strptime(s, "%Y-%m-%d").date()
    except ValueError:
        return None


def _clip(v, n: int):
    v = (str(v).strip() if v is not None else "") or None
    return v[:n] if v else None


# ── schema.org markup ───────────────────────────────────────────────────────

def markup_events(soup: BeautifulSoup, page_url: str) -> list[dict]:
    found: list[dict] = []

    def walk(o):
        if isinstance(o, list):
            for x in o:
                walk(x)
        elif isinstance(o, dict):
            t = o.get("@type")
            ts = t if isinstance(t, list) else [t]
            if any(isinstance(x, str) and x.endswith("Event") for x in ts):
                found.append(o)
            for k in ("@graph", "itemListElement", "item", "subEvent"):
                if k in o:
                    walk(o[k])

    for s in soup.find_all("script", type="application/ld+json"):
        try:
            walk(json.loads(s.string or s.get_text() or ""))
        except Exception:
            continue

    out = []
    for e in found:
        loc = e.get("location") or {}
        if isinstance(loc, list):
            loc = loc[0] if loc else {}
        if not isinstance(loc, dict):
            loc = {"name": str(loc)}
        if str(loc.get("@type") or "").lower() == "virtuallocation":
            continue
        addr = loc.get("address")
        town = None
        if isinstance(addr, dict):
            town = addr.get("addressLocality") if isinstance(addr.get("addressLocality"), str) else None
            addr = ", ".join(str(addr.get(k)) for k in ("streetAddress", "addressLocality", "addressRegion")
                             if isinstance(addr.get(k), str) and addr.get(k))
        offers = e.get("offers") or {}
        if isinstance(offers, list):
            offers = offers[0] if offers else {}
        if not isinstance(offers, dict):
            offers = {}
        geo = loc.get("geo") if isinstance(loc.get("geo"), dict) else {}
        img = e.get("image")
        if isinstance(img, list):
            img = img[0] if img else None
        if isinstance(img, dict):
            img = img.get("url")
        price = offers.get("price") or offers.get("lowPrice")
        out.append({
            "kind": "event", "verified_by": "markup",
            "title": e.get("name"), "description": e.get("description"),
            "venue": loc.get("name"), "address": addr if isinstance(addr, str) else None, "town": town,
            "start_date": str(e.get("startDate") or "")[:10], "end_date": str(e.get("endDate") or "")[:10],
            "times": str(e.get("startDate") or "")[11:16] or None,
            "price_text": f"{'From ' if offers.get('lowPrice') else ''}{price} {offers.get('priceCurrency') or ''}".strip()
                          if price not in (None, "", 0, "0") else None,
            "booking_url": offers.get("url") or e.get("url") or page_url,
            "image_url": img if isinstance(img, str) else None,
            "lat": geo.get("latitude"), "lng": geo.get("longitude"),
        })
    return out


# ── Gemini reading the page ─────────────────────────────────────────────────

async def read_page(text: str, place: str, country: str, today: date, api_key: str) -> list[dict]:
    from app.services import odyssey_ai_service

    last = today + timedelta(days=config.DAYS - 1)
    prompt = (
        f"Today is {today:%A %d %B %Y}. This page was found for {place}, {country}. "
        f"List every dated item on it (we filter dates later; {today:%d %b}–{last:%d %b %Y} matters most), "
        f"and restaurants' current food offers even when they show no end date (ongoing true for those).\n\n"
        f"PAGE TEXT:\n{text[:MAX_TEXT]}"
    )
    raw, _ = await odyssey_ai_service._call_gemini(
        prompt, api_key, max_tokens=4000, thinking_budget=0, response_schema=SCHEMA,
        operation="nearbuzz_extract", timeout_s=60, models=MODELS, system=SYSTEM, temperature=0,
    )
    try:
        items = json.loads(raw).get("items") or []
    except (ValueError, AttributeError):
        return []
    for it in items:
        it["verified_by"] = "page"
    return items


def visible(title: str, page_norm: str) -> bool:
    """The title (or its first four words) is in the page's visible text."""
    t = norm(title)
    if not t:
        return False
    if t in page_norm:
        return True
    words = t.split()
    return len(words) >= 4 and " ".join(words[:4]) in page_norm


def check(item: dict, page_norm: str, today: date) -> str | None:
    """Why this item must be dropped, or None to keep it."""
    title = (item.get("title") or "").strip()
    if len(title) < 3:
        return "junk"
    if item.get("kind") not in ("event", "offer"):
        return "kind"
    why = not_wanted(item["kind"], title, item.get("description"), item.get("venue"), item.get("category"))
    if why:
        return why
    if item.get("verified_by") == "markup" and not visible(title, page_norm):
        # The page's hidden event data names something its readers can't
        # see (seen on allevents.in and district.in, 2026-12-01).
        return "markup_not_visible"
    if item.get("verified_by") == "page":
        ev = norm(item.get("evidence"))
        if len(ev) < 8 or ev not in page_norm:
            return "evidence_not_on_page"
        code = item.get("coupon_code")
        if code and norm(code) not in page_norm:
            item["coupon_code"] = None
    start, end = parse_day(item.get("start_date")), parse_day(item.get("end_date"))
    days = sorted(d for d in (parse_day(x) for x in item.get("all_dates") or []) if d)
    if days:
        start, end = start or days[0], max(end or days[-1], days[-1])
    if not start and not end:
        if item.get("kind") == "offer" and (item.get("ongoing") is True or current_page(page_norm, today)):
            # A restaurant's standing offer ("Flat 25% off, valid all day" on
            # district.in / Swiggy Dineout, 2026-12-03): shown only while the
            # page, re-read every day, still shows it (serve: checked in the
            # last 2 days). Never from a page that only names past years.
            item["_start"], item["_end"], item["_dates"] = None, None, None
            return None
        return "no_date"
    if (end or start) < today:
        return "past"
    if start and start > today + timedelta(days=365):
        return "too_far_ahead"
    item["_start"], item["_end"], item["_dates"] = start, end, [d.isoformat() for d in days] or None
    return None


def current_page(page_norm: str, today: date) -> bool:
    """The page names no year, or this year or later: a live list, not an
    old article (a 2022 news story about meal deals)."""
    years = [int(y) for y in re.findall(r"\b(20\d\d)\b", page_norm)]
    return not years or max(years) >= today.year


def clean(item: dict) -> dict:
    """The stored fields, clipped to the column sizes."""
    pct = item.get("discount_percent")
    if pct in (None, "") and item.get("kind") == "offer":
        m = re.search(r"(\d{1,2})\s?%\s?off", item.get("title") or "", re.I)
        pct = m.group(1) if m else None
    try:
        pct = int(pct) if pct not in (None, "") else None
        pct = pct if pct is not None and 0 < pct <= 100 else None
    except (TypeError, ValueError):
        pct = None
    return {
        "kind": item["kind"],
        "title": _clip(item.get("title"), 300),
        "description": _clip(item.get("description"), 400),
        "category": _clip(item.get("category"), 60),
        "venue": _clip(item.get("venue"), 300),
        "address": _clip(item.get("address"), 500),
        "times": _clip(item.get("times"), 160),
        "valid_days": _clip(item.get("valid_days"), 160),
        "price_text": _clip(item.get("price_text"), 160),
        "original_price": _clip(item.get("original_price"), 60),
        "discounted_price": _clip(item.get("discounted_price"), 60),
        "discount_percent": pct,
        "coupon_code": _clip(item.get("coupon_code"), 60),
        "conditions": _clip(item.get("conditions"), 600),
        "booking_url": _clip(item.get("booking_url"), 1000),
        "image_url": _clip(item.get("image_url"), 1000),
        "verified_by": item.get("verified_by") or "page",
        "evidence": _clip(item.get("evidence"), 400),
        "start_date": item.get("_start"),
        "end_date": item.get("_end"),
        "dates": item.get("_dates"),
    }


async def fill_towns(items: list[dict], country: str, api_key: str) -> None:
    """Markup events without an addressLocality: one small Flash-Lite call
    names the town from the venue/address words, or "unknown"."""
    from app.services import odyssey_ai_service

    need = [(i, it) for i, it in enumerate(items) if not (it.get("town") or "").strip()]
    if not need:
        return
    rows = [{"i": i, "title": it.get("title"), "venue": it.get("venue"), "address": it.get("address")}
            for i, it in need]
    prompt = ("For each row give the town or city where the venue is, from the row's words or the "
              f"venue's well-known location. If unsure, \"unknown\". Country: {country}.\n"
              + json.dumps(rows, ensure_ascii=False))
    schema = {"type": "OBJECT", "properties": {"rows": {"type": "ARRAY", "items": {
        "type": "OBJECT", "properties": {"i": {"type": "INTEGER"}, "town": {"type": "STRING"}},
        "required": ["i", "town"]}}}, "required": ["rows"]}
    try:
        raw, _ = await odyssey_ai_service._call_gemini(
            prompt, api_key, max_tokens=2000, thinking_budget=0, response_schema=schema,
            operation="nearbuzz_towns", timeout_s=45, models=MODELS,
            system="You answer with JSON only.", temperature=0,
        )
        towns = {r["i"]: r["town"] for r in json.loads(raw).get("rows") or []}
    except Exception as e:
        logger.warning("nearbuzz: town lookup failed: %s", e)
        return
    for i, it in need:
        it["town"] = towns.get(i)
