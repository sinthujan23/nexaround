"""NearBuzz: events and food offers near the explorer, read from public web pages.

How rows get here (app/services/nearbuzz/):
  1. Tavily finds event and offer pages for an area (`NearbuzzSource`,
     found_by="tavily"); the admin can add pages by hand (found_by="admin");
     list pages lead to their detail pages (found_by="follow").
  2. Our worker reads each page (robots.txt, one request per domain every few
     seconds) and only re-reads it when its text changed.
  3. Facts come from the page's schema.org Event markup, or else Gemini
     Flash-Lite (no Google Search) reads the page text. An item is kept only
     if its date/validity quote is really on the page.
  4. Each item is placed town-first (its town must be found on the map; the
     venue is pinned inside that town when possible) and stored here.

The listings are our own data, so they may be shared by everyone near them
and sent in pushes, which Gemini-with-Google-Search answers may not.
"""
from datetime import date, datetime
from typing import Optional

from geoalchemy2 import Geometry
from sqlalchemy import (
    Boolean, Date, DateTime, Float, ForeignKey, Integer, SmallInteger, String, Text, func,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class NearbuzzSource(Base):
    """One web page NearBuzz reads."""
    __tablename__ = "nearbuzz_sources"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    url: Mapped[str] = mapped_column(String(1000), nullable=False, unique=True)
    domain: Mapped[str] = mapped_column(String(255), nullable=False, index=True)
    # event | offer — what the search that found it was looking for.
    kind: Mapped[str] = mapped_column(String(8), nullable=False, default="event")
    # The area it was found for ("<lat>_<lng>" of a 0.25° cell), or "admin".
    cell: Mapped[str] = mapped_column(String(24), nullable=False, index=True)
    # tavily | admin | follow
    found_by: Mapped[str] = mapped_column(String(12), nullable=False, default="tavily")
    # The area's country name, used for chain offers ("all outlets").
    country: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    # active | blocked (robots.txt or the admin) | dead (kept failing)
    status: Mapped[str] = mapped_column(String(10), nullable=False, default="active", index=True)
    content_hash: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
    last_fetched_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    last_changed_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    fail_count: Mapped[int] = mapped_column(SmallInteger, nullable=False, default=0)
    last_error: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    listings_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now(),
    )


class NearbuzzListing(Base):
    """One event or food offer, as its source page states it."""
    __tablename__ = "nearbuzz_listings"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    source_id: Mapped[Optional[int]] = mapped_column(
        ForeignKey("nearbuzz_sources.id", ondelete="CASCADE"), nullable=True, index=True,
    )
    # event | offer
    kind: Mapped[str] = mapped_column(String(8), nullable=False)
    title: Mapped[str] = mapped_column(String(300), nullable=False)
    description: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    category: Mapped[Optional[str]] = mapped_column(String(60), nullable=True)
    venue: Mapped[Optional[str]] = mapped_column(String(300), nullable=True)
    address: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    town: Mapped[Optional[str]] = mapped_column(String(120), nullable=True)
    country: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    latitude: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    longitude: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    # Indexed as (location::geography) by the migration. Null for a chain
    # offer valid at every outlet: those are matched to outlets near the
    # explorer when served.
    location = mapped_column(
        Geometry(geometry_type="POINT", srid=4326, spatial_index=False), nullable=True,
    )
    # venue (the venue itself was found) | town (only its town was)
    place_precision: Mapped[str] = mapped_column(String(8), nullable=False, default="town")
    # "All outlets" offers: the brand whose outlets it applies at.
    chain_brand: Mapped[Optional[str]] = mapped_column(String(120), nullable=True, index=True)
    # Events: first/last day. Offers: valid from/until.
    start_date: Mapped[Optional[date]] = mapped_column(Date, nullable=True, index=True)
    end_date: Mapped[Optional[date]] = mapped_column(Date, nullable=True, index=True)
    # Every day of an event that runs on separate days (["2026-12-03", ...]).
    dates: Mapped[Optional[list]] = mapped_column(JSONB, nullable=True)
    times: Mapped[Optional[str]] = mapped_column(String(160), nullable=True)
    valid_days: Mapped[Optional[str]] = mapped_column(String(160), nullable=True)
    price_text: Mapped[Optional[str]] = mapped_column(String(160), nullable=True)
    original_price: Mapped[Optional[str]] = mapped_column(String(60), nullable=True)
    discounted_price: Mapped[Optional[str]] = mapped_column(String(60), nullable=True)
    discount_percent: Mapped[Optional[int]] = mapped_column(SmallInteger, nullable=True)
    coupon_code: Mapped[Optional[str]] = mapped_column(String(60), nullable=True)
    conditions: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    booking_url: Mapped[Optional[str]] = mapped_column(String(1000), nullable=True)
    source_url: Mapped[str] = mapped_column(String(1000), nullable=False)
    image_url: Mapped[Optional[str]] = mapped_column(String(1000), nullable=True)
    # markup (schema.org on the page) | page (read from the page text) | partner
    verified_by: Mapped[str] = mapped_column(String(10), nullable=False, default="page")
    # The page's own words for the date/validity (page items only).
    evidence: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    # Same title + first day = the same listing, whichever page it came from.
    fingerprint: Mapped[str] = mapped_column(String(120), nullable=False, unique=True)
    hidden: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False, index=True)
    first_seen_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now(),
    )
    # When a page last still said this.
    checked_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now(),
    )
