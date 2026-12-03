"""NearBuzz settings: the switch, the caps that keep it inside free tiers, keys.

Re-read once a minute, like plan_service, because the API runs two worker
processes and the admin's edit lands in only one of them directly.
"""
import logging
import time
from datetime import datetime, timezone

logger = logging.getLogger(__name__)

K_MODE = "nearbuzz"                       # off | on (testers always see it)
K_DAILY_PAGES = "nearbuzz_daily_pages"    # pages Gemini may read a day
K_TAVILY_MONTHLY = "nearbuzz_tavily_monthly"
K_BLOCKED = "nearbuzz_blocked_domains"    # comma-separated
K_TAVILY_KEY = "tavily_api_key"
K_TESTERS = "nearbuzz_testers"            # comma-separated emails (Admin › NearBuzz › Testing)
K_TEST_AREA = "nearbuzz_test_area"        # area cell testers see; "" = the one with most listings

MODES = ("off", "on")
DEFAULT_DAILY_PAGES = 400                 # ≈ $0.33/day at most on Flash-Lite
DEFAULT_TAVILY_MONTHLY = 950              # the free plan has 1,000
GEO_DAILY = 400                           # NearBuzz's share of Geoapify's free 3,000/day

RADIUS_KM = 20                            # food offers
EVENT_RADIUS_KM = 30                      # events: big ones in the nearest city count too (2026-12-03)
DAYS = 5                                  # today + 4
ACTIVE_AREA_DAYS = 14                     # areas re-read while explorers were there this recently
PUSH_USER_DAYS = 7                        # last-known place used for the morning push
REDISCOVER_DAYS = 2                       # new Tavily search per active area (was 7; short festivals slipped by)
REREAD_HOURS = 20                         # pages re-read about once a day
FIRST_READ_MAX_S = 20 * 60                # a new area counts as "preparing" this long at most while its pages are read
GEMINI_RETRY_MIN = 60                     # a page Gemini could not read is tried again this soon

# Never read: social sites (their terms forbid it and they need a login) and
# sellers of tours/rooms, which are not events or food offers.
SKIP_DOMAINS = (
    "facebook.com", "instagram.com", "tiktok.com", "x.com", "twitter.com", "youtube.com",
    "linkedin.com", "pinterest.", "reddit.com", "threads.net", "whatsapp.com",
    "tripadvisor.", "viator.com", "getyourguide.", "klook.com", "trip.com", "booking.com",
    "agoda.com", "expedia.", "airbnb.", "hotels.com", "kayak.", "wikipedia.org",
)

_cfg: dict = {}
_cfg_at = 0.0
_TTL = 60


async def load(force: bool = False) -> dict:
    global _cfg, _cfg_at
    now = time.time()
    if not force and _cfg and now - _cfg_at < _TTL:
        return _cfg
    try:
        from app.core.database import async_session
        from app.services.settings_service import SettingsService

        async with async_session() as db:
            s = SettingsService(db)
            mode = (await s.get_setting_fresh(K_MODE, "off") or "off").strip().lower()
            _cfg = {
                "mode": mode if mode in MODES else "off",
                "daily_pages": _int(await s.get_setting_fresh(K_DAILY_PAGES, ""), DEFAULT_DAILY_PAGES),
                "tavily_monthly": _int(await s.get_setting_fresh(K_TAVILY_MONTHLY, ""), DEFAULT_TAVILY_MONTHLY),
                "blocked": {
                    d.strip().lower() for d in (await s.get_setting_fresh(K_BLOCKED, "") or "").split(",")
                    if d.strip()
                },
                "tavily_key": (await s.get_setting_fresh(K_TAVILY_KEY, "") or "").strip(),
                "gemini_key": (await s.get_setting_fresh("gemini_api_key", "") or "").strip().strip('"').strip("'"),
                "geoapify_key": (await s.get_setting_fresh("geoapify_api_key", "") or "").strip(),
                "testers": _emails(await s.get_setting_fresh(K_TESTERS, "")),
                "test_area": (await s.get_setting_fresh(K_TEST_AREA, "") or "").strip(),
            }
            _cfg["tester_ids"] = await _ids_of(db, _cfg["testers"])
            _cfg_at = now
    except Exception as e:
        logger.warning("nearbuzz: could not load settings: %s", e)
        _cfg = _cfg or {"mode": "off", "daily_pages": DEFAULT_DAILY_PAGES,
                        "tavily_monthly": DEFAULT_TAVILY_MONTHLY, "blocked": set(),
                        "tavily_key": "", "gemini_key": "", "geoapify_key": "",
                        "testers": [], "test_area": "", "tester_ids": set()}
    return _cfg


def _emails(raw) -> list[str]:
    out: list[str] = []
    for e in (raw or "").replace("\n", ",").replace(";", ",").split(","):
        e = e.strip().lower()
        if e and e not in out:
            out.append(e)
    return out


async def _ids_of(db, emails: list[str]) -> set[str]:
    if not emails:
        return set()
    from sqlalchemy import func, select

    from app.models.user import User

    rows = await db.execute(select(User.id).where(func.lower(User.email).in_(emails)))
    return {str(r[0]) for r in rows.all()}


def _int(raw, default: int) -> int:
    try:
        return max(0, int(str(raw).strip()))
    except (TypeError, ValueError):
        return default


async def is_tester(user_id) -> bool:
    """One of the NearBuzz testers (Admin › NearBuzz › Testing): they always
    get NearBuzz and see the test area instead of where they are."""
    return bool(user_id) and str(user_id) in (await load()).get("tester_ids", set())


async def enabled_for(user_id) -> bool:
    """On for everyone, or this is a NearBuzz tester (Admin › NearBuzz ›
    Testing), who sees it even while it is Off. The old "test" setting
    (Payments › Testing accounts) was dropped on 2026-12-02: one tester
    list is enough, and it was empty."""
    cfg = await load()
    return cfg["mode"] == "on" or await is_tester(user_id)


def redis():
    from app.services import telemetry
    return telemetry._get_redis()


def day_key(now: datetime | None = None) -> str:
    return (now or datetime.now(timezone.utc)).strftime("%Y%m%d")


def month_key(now: datetime | None = None) -> str:
    return (now or datetime.now(timezone.utc)).strftime("%Y%m")


async def count(key: str, by: int = 1, ttl: int = 3 * 86400) -> int:
    try:
        r = redis()
        v = await r.incrby(key, by)
        await r.expire(key, ttl)
        return int(v)
    except Exception:
        return 0


async def used(key: str) -> int:
    try:
        return int(await redis().get(key) or 0)
    except Exception:
        return 0


def pages_key() -> str:
    return f"nearbuzz:pages:{day_key()}"


def geo_key() -> str:
    return f"nearbuzz:geo:{day_key()}"


def tavily_key() -> str:
    return f"nearbuzz:tavily:{month_key()}"


def skipped_domain(host: str, blocked: set[str]) -> bool:
    host = (host or "").lower()
    if host.startswith("www."):
        host = host[4:]
    if any(s in host for s in SKIP_DOMAINS):
        return True
    return any(host == b or host.endswith("." + b) for b in blocked)
