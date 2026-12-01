"""Saving one page's items.

A listing's fingerprint is its title (years and punctuation removed) plus its
first day, so the same concert read from the ticket site and from a listings
site is one row: whichever page found it first owns it. When a page changes,
its rows are updated, new items added, and items it no longer states removed,
except rows the admin hid, which stay hidden.
"""
import re
from datetime import datetime, timezone

from geoalchemy2.elements import WKTElement
from sqlalchemy import delete, select, update
from sqlalchemy.dialects.postgresql import insert

from app.models.nearbuzz import NearbuzzListing, NearbuzzSource


def fingerprint(title: str, start) -> str:
    t = re.sub(r"\b(19|20)\d\d\b", " ", (title or "").lower())
    t = re.sub(r"[^a-z0-9]+", " ", t).strip()
    return f"{t[:100]}|{start.isoformat() if start else 'none'}"


async def save(db, source: NearbuzzSource, items: list[dict]) -> int:
    """Upsert this page's items. Returns how many rows the page now owns."""
    now = datetime.now(timezone.utc)
    existing = {
        row.fingerprint: row for row in (await db.execute(
            select(NearbuzzListing).where(NearbuzzListing.source_id == source.id)
        )).scalars().all()
    }
    keep: set[str] = set()
    for it in items:
        fp = fingerprint(it["title"], it.get("start_date"))
        if fp in keep:
            continue
        values = {k: it.get(k) for k in (
            "kind", "title", "description", "category", "venue", "address", "town", "country",
            "latitude", "longitude", "place_precision", "chain_brand", "start_date", "end_date",
            "dates", "times", "valid_days", "price_text", "original_price", "discounted_price",
            "discount_percent", "coupon_code", "conditions", "booking_url", "image_url",
            "verified_by", "evidence",
        )}
        values["source_url"] = source.url
        values["booking_url"] = values.get("booking_url") or source.url
        values["location"] = (
            WKTElement(f"POINT({it['longitude']} {it['latitude']})", srid=4326)
            if it.get("latitude") is not None and it.get("longitude") is not None else None
        )
        values["checked_at"] = now
        if fp in existing:
            await db.execute(update(NearbuzzListing).where(NearbuzzListing.id == existing[fp].id).values(**values))
            keep.add(fp)
            continue
        res = await db.execute(
            insert(NearbuzzListing).values(source_id=source.id, fingerprint=fp, **values)
            .on_conflict_do_nothing(index_elements=["fingerprint"])
            .returning(NearbuzzListing.id)
        )
        if res.scalar_one_or_none() is not None:
            keep.add(fp)
        else:
            # Another page already owns it: that page saying it again keeps it fresh.
            await db.execute(update(NearbuzzListing).where(NearbuzzListing.fingerprint == fp)
                             .values(checked_at=now))
    gone = [row.id for fp, row in existing.items() if fp not in keep and not row.hidden]
    if gone:
        await db.execute(delete(NearbuzzListing).where(NearbuzzListing.id.in_(gone)))
    return len(keep) + sum(1 for fp, row in existing.items() if fp not in keep and row.hidden)


async def still_says(db, source: NearbuzzSource) -> None:
    """The page is unchanged: its rows were re-confirmed just now."""
    await db.execute(update(NearbuzzListing).where(NearbuzzListing.source_id == source.id)
                     .values(checked_at=datetime.now(timezone.utc)))
