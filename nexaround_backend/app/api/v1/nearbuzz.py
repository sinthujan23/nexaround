"""NearBuzz: events and food offers near the explorer (app/services/nearbuzz).

App:    GET /nearbuzz?lat&lng&tz_offset
Admin:  /admin/nearbuzz/settings | stats | listings | sources | read-now
"""
import time
import urllib.parse
from datetime import datetime, timezone
from typing import Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel, Field
from sqlalchemy import func, or_, select, text, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.api.v1.admin import verify_admin_token
from app.core.database import get_db
from app.models.nearbuzz import NearbuzzListing, NearbuzzSource
from app.models.user import User
from app.services.nearbuzz import areas, config, serve, testing, web
from app.services.settings_service import SettingsService

router = APIRouter(prefix="/nearbuzz", tags=["NearBuzz"])
admin_router = APIRouter(prefix="/admin/nearbuzz", tags=["Admin NearBuzz"])


@router.get("")
async def nearbuzz(
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    tz_offset: int = Query(0, ge=-720, le=840, description="Minutes east of UTC"),
    picked: bool = Query(False, description="A place picked in the app's EXPLORING badge, not the phone's spot"),
    db: AsyncSession = Depends(get_db),
    user: User = Depends(get_current_user),
):
    """Events within 30 km and food offers within 20 km, today and the next four days.

    `preparing`: this area's pages are being found and read for the first
    time (a few minutes); the app shows what there is and asks again soon.
    `picked`: the place picked in EXPLORING; the push keeps the own spot.
    NearBuzz testers get the test area's answer wherever they are."""
    if not await config.enabled_for(user.id):
        return {"status": "off", "events": [], "offers": []}
    test = None
    tester = await config.is_tester(user.id)
    if tester:
        test = await testing.spot(db, await config.load())
        if test:
            lat, lng = test["lat"], test["lng"]
    # A place picked in EXPLORING never replaces the explorer's own spot for
    # the morning push (testers: the test spot still does, as before).
    area = await areas.touch(user.id, lat, lng, tz_offset, picked=picked and not test)
    today = web.local_today(tz_offset)
    res = await serve.nearby(db, lat, lng, today, area.get("country"))
    if test:
        testing.fresh_ids(res)
    status = "ready"
    reading = time.time() - float(area.get("first_read_at") or 0) < config.FIRST_READ_MAX_S
    if reading or (not res["events"] and not res["offers"] and not area.get("discovered_at")):
        status = "preparing"
    return {
        "status": status,
        "place": area.get("place"),
        "today": today.isoformat(),
        "radius_km": config.RADIUS_KM,
        "event_radius_km": config.EVENT_RADIUS_KM,
        "days": config.DAYS,
        # Testers' app shows the Home pop-up every time they come in, so it
        # can be checked again and again (user, 2026-12-02).
        "tester": tester,
        **res,
    }


# ── Admin ───────────────────────────────────────────────────────────────────

class NearbuzzSettings(BaseModel):
    mode: Literal["off", "on"]
    daily_pages: int
    tavily_monthly: int
    blocked_domains: str
    tavily_key_set: bool
    testers: str = ""
    test_area: str = ""


class NearbuzzSettingsUpdate(BaseModel):
    mode: Optional[Literal["off", "on"]] = None
    daily_pages: Optional[int] = Field(None, ge=0, le=5000)
    tavily_monthly: Optional[int] = Field(None, ge=0, le=100000)
    blocked_domains: Optional[str] = Field(None, max_length=990)
    testers: Optional[str] = Field(None, max_length=2000)
    test_area: Optional[str] = Field(None, max_length=40, pattern=r"^$|^-?\d+\.\d{2}_-?\d+\.\d{2}$")


async def _settings() -> NearbuzzSettings:
    cfg = await config.load(force=True)
    return NearbuzzSettings(
        mode=cfg["mode"], daily_pages=cfg["daily_pages"], tavily_monthly=cfg["tavily_monthly"],
        blocked_domains=", ".join(sorted(cfg["blocked"])), tavily_key_set=bool(cfg["tavily_key"]),
        testers=", ".join(cfg.get("testers") or []), test_area=cfg.get("test_area") or "",
    )


@admin_router.get("/settings", response_model=NearbuzzSettings)
async def get_settings(_=Depends(verify_admin_token)):
    return await _settings()


@admin_router.put("/settings", response_model=NearbuzzSettings)
async def put_settings(
    data: NearbuzzSettingsUpdate, request: Request,
    db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token),
):
    request.state.audit_detail = {"fields": sorted(k for k, v in data.model_dump().items() if v is not None)}
    s = SettingsService(db)
    if data.mode is not None:
        await s.set_setting(config.K_MODE, data.mode, "NearBuzz: off / everyone (testers always see it)")
    if data.daily_pages is not None:
        await s.set_setting(config.K_DAILY_PAGES, str(data.daily_pages), "NearBuzz: pages Gemini may read a day")
    if data.tavily_monthly is not None:
        await s.set_setting(config.K_TAVILY_MONTHLY, str(data.tavily_monthly), "NearBuzz: Tavily searches a month")
    if data.blocked_domains is not None:
        doms = sorted({d.strip().lower().removeprefix("www.") for d in data.blocked_domains.split(",") if d.strip()})
        await s.set_setting(config.K_BLOCKED, ",".join(doms), "NearBuzz: sites never read")
        if doms:
            await db.execute(update(NearbuzzSource).where(
                NearbuzzSource.status == "active",
                or_(*[or_(NearbuzzSource.domain == d, NearbuzzSource.domain == "www." + d,
                          NearbuzzSource.domain.like("%." + d)) for d in doms]),
            ).values(status="blocked", last_error="blocked domain"))
            await db.commit()
    if data.testers is not None:
        emails = config._emails(data.testers)
        known = {r[0] for r in (await db.execute(
            select(func.lower(User.email)).where(func.lower(User.email).in_(emails)))).all()} if emails else set()
        missing = [e for e in emails if e not in known]
        if missing:
            raise HTTPException(status_code=422, detail="No explorer account with: " + ", ".join(missing))
        before = set((await config.load(force=True)).get("tester_ids") or set())
        await s.set_setting(config.K_TESTERS, ",".join(emails), "NearBuzz: tester emails (see the test area)")
        after = set((await config.load(force=True)).get("tester_ids") or set())
        # Someone taken off the list: forget the test area as their place, so
        # the morning push doesn't use it; their real place comes back on
        # their next visit.
        gone = before - after
        if gone:
            try:
                r = config.redis()
                for uid in gone:
                    await r.delete(f"nearbuzz:user:{uid}")
                await r.zrem("nearbuzz:users", *gone)
            except Exception:
                pass
    if data.test_area is not None:
        await s.set_setting(config.K_TEST_AREA, data.test_area, "NearBuzz: area testers see (empty = busiest)")
    return await _settings()


@admin_router.get("/test-areas")
async def get_test_areas(db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token)):
    """Areas with events or offers now, most first, for the testers' area."""
    cfg = await config.load()
    lst = await testing.test_areas(db, force=True)
    using = await testing.spot(db, cfg)
    return {
        "areas": [{k: a[k] for k in ("cell", "place", "country", "events", "offers")} for a in lst],
        "chosen": cfg.get("test_area") or "",
        "using": {k: using.get(k) for k in ("cell", "place", "country", "events", "offers")} if using else None,
        "testers_found": len(cfg.get("tester_ids") or ()),
    }


@admin_router.post("/test-push")
async def test_push(request: Request, db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token)):
    """The NearBuzz push, now, to the testers."""
    res = await testing.send_test_push(db)
    request.state.audit_detail = {"sent": res.get("sent"), "testers": res.get("testers")}
    return res


@admin_router.get("/stats")
async def stats(db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token)):
    cfg = await config.load()
    src = {r[0]: r[1] for r in (await db.execute(
        select(NearbuzzSource.status, func.count()).group_by(NearbuzzSource.status))).all()}
    today = datetime.now(timezone.utc).date()
    lst = (await db.execute(text(
        "SELECT count(*) FILTER (WHERE NOT hidden), count(*) FILTER (WHERE hidden), "
        "count(*) FILTER (WHERE NOT hidden AND kind='event' AND coalesce(end_date,start_date) >= :t), "
        "count(*) FILTER (WHERE NOT hidden AND kind='offer' AND coalesce(end_date,start_date) >= :t) "
        "FROM nearbuzz_listings"), {"t": today})).first()
    r = config.redis()
    try:
        pending = await r.zcard("nearbuzz:pending")
        users_7d = await r.zcount("nearbuzz:users", time.time() - 7 * 86400, "+inf")
    except Exception:
        pending, users_7d = None, None
    return {
        "mode": cfg["mode"],
        "sources": src,
        "listings": {"shown": lst[0], "hidden": lst[1], "upcoming_events": lst[2], "upcoming_offers": lst[3]},
        "areas_active_14d": len(await areas.active_cells()),
        "areas_waiting": pending,
        "explorers_7d": users_7d,
        "pages_read_today": await config.used(config.pages_key()),
        "pages_cap": cfg["daily_pages"],
        "tavily_this_month": await config.used(config.tavily_key()),
        "tavily_cap": cfg["tavily_monthly"],
        "geocodes_today": await config.used(config.geo_key()),
        "geocodes_cap": config.GEO_DAILY,
    }


@admin_router.get("/listings")
async def listings(
    q: str = "", kind: Optional[Literal["event", "offer"]] = None,
    show: Literal["upcoming", "hidden", "all"] = "upcoming",
    page: int = Query(1, ge=1), db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token),
):
    stmt = select(NearbuzzListing)
    if q.strip():
        like = f"%{q.strip()}%"
        stmt = stmt.where(or_(NearbuzzListing.title.ilike(like), NearbuzzListing.town.ilike(like),
                              NearbuzzListing.venue.ilike(like), NearbuzzListing.source_url.ilike(like)))
    if kind:
        stmt = stmt.where(NearbuzzListing.kind == kind)
    if show == "hidden":
        stmt = stmt.where(NearbuzzListing.hidden.is_(True))
    elif show == "upcoming":
        today = datetime.now(timezone.utc).date()
        stmt = stmt.where(NearbuzzListing.hidden.is_(False),
                          func.coalesce(NearbuzzListing.end_date, NearbuzzListing.start_date) >= today)
    total = (await db.execute(select(func.count()).select_from(stmt.subquery()))).scalar() or 0
    rows = (await db.execute(stmt.order_by(NearbuzzListing.start_date.asc().nullslast(), NearbuzzListing.id)
                             .offset((page - 1) * 50).limit(50))).scalars().all()
    return {"total": total, "page": page, "items": [{
        "id": x.id, "kind": x.kind, "title": x.title, "venue": x.venue, "town": x.town,
        "country": x.country, "place_precision": x.place_precision, "chain_brand": x.chain_brand,
        "start_date": x.start_date.isoformat() if x.start_date else None,
        "end_date": x.end_date.isoformat() if x.end_date else None,
        "times": x.times, "price_text": x.price_text, "discount_percent": x.discount_percent,
        "coupon_code": x.coupon_code, "evidence": x.evidence, "verified_by": x.verified_by,
        "source_url": x.source_url, "booking_url": x.booking_url, "image_url": x.image_url,
        "hidden": x.hidden, "checked_at": x.checked_at.isoformat() if x.checked_at else None,
    } for x in rows]}


class HideIn(BaseModel):
    hidden: bool


@admin_router.post("/listings/{listing_id}/hide")
async def hide_listing(listing_id: int, data: HideIn, db: AsyncSession = Depends(get_db),
                       _=Depends(verify_admin_token)):
    row = await db.get(NearbuzzListing, listing_id)
    if not row:
        raise HTTPException(status_code=404, detail="Listing not found")
    row.hidden = data.hidden
    await db.commit()
    return {"ok": True, "hidden": row.hidden}


@admin_router.get("/sources")
async def sources(
    q: str = "", status: Optional[Literal["active", "blocked", "dead"]] = None,
    page: int = Query(1, ge=1), db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token),
):
    stmt = select(NearbuzzSource)
    if q.strip():
        stmt = stmt.where(NearbuzzSource.url.ilike(f"%{q.strip()}%"))
    if status:
        stmt = stmt.where(NearbuzzSource.status == status)
    total = (await db.execute(select(func.count()).select_from(stmt.subquery()))).scalar() or 0
    rows = (await db.execute(stmt.order_by(NearbuzzSource.listings_count.desc(), NearbuzzSource.id.desc())
                             .offset((page - 1) * 50).limit(50))).scalars().all()
    return {"total": total, "page": page, "items": [{
        "id": x.id, "url": x.url, "domain": x.domain, "kind": x.kind, "found_by": x.found_by,
        "country": x.country, "status": x.status, "listings": x.listings_count,
        "last_error": x.last_error, "fail_count": x.fail_count,
        "last_fetched_at": x.last_fetched_at.isoformat() if x.last_fetched_at else None,
        "last_changed_at": x.last_changed_at.isoformat() if x.last_changed_at else None,
    } for x in rows]}


class SourceIn(BaseModel):
    url: str = Field(..., max_length=1000)
    kind: Literal["event", "offer"] = "event"
    country: str = Field(..., min_length=2, max_length=80)


@admin_router.post("/sources")
async def add_source(data: SourceIn, db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token)):
    url = data.url.strip()
    p = urllib.parse.urlsplit(url)
    if p.scheme not in ("http", "https") or not p.netloc:
        raise HTTPException(status_code=422, detail="Enter a full web address (https://…)")
    if config.skipped_domain(p.netloc, set()):
        raise HTTPException(status_code=422, detail="Social and booking sites can't be read")
    if (await db.execute(select(NearbuzzSource.id).where(NearbuzzSource.url == url))).first():
        raise HTTPException(status_code=409, detail="This page is already in the list")
    s = NearbuzzSource(url=url, domain=p.netloc.lower(), kind=data.kind, cell="admin",
                       country=data.country.strip(), found_by="admin")
    db.add(s)
    await db.commit()
    return {"ok": True, "id": s.id}


class SourceStatusIn(BaseModel):
    status: Literal["active", "blocked"]


@admin_router.post("/sources/{source_id}/status")
async def set_source_status(source_id: int, data: SourceStatusIn, db: AsyncSession = Depends(get_db),
                            _=Depends(verify_admin_token)):
    s = await db.get(NearbuzzSource, source_id)
    if not s:
        raise HTTPException(status_code=404, detail="Page not found")
    s.status = data.status
    if data.status == "active":
        s.fail_count, s.last_error, s.content_hash = 0, None, None
    else:
        s.last_error = "blocked by admin"
        await db.execute(update(NearbuzzListing).where(NearbuzzListing.source_id == s.id).values(hidden=True))
    await db.commit()
    return {"ok": True}


@admin_router.post("/sources/{source_id}/read-now")
async def read_now(source_id: int, db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token)):
    """Read one page now (the admin added it or wants to check it)."""
    from app.services.nearbuzz import runner

    s = await db.get(NearbuzzSource, source_id)
    if not s:
        raise HTTPException(status_code=404, detail="Page not found")
    s.content_hash = None
    await db.commit()
    cfg = await config.load()
    async with web.client() as c:
        result = await runner.crawl_one(c, source_id, cfg)
    await db.refresh(s)
    return {"result": result, "listings": s.listings_count, "last_error": s.last_error}
