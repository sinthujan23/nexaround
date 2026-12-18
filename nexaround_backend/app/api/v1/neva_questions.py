"""Neva's ready-made questions (app/services/neva_questions.py).

App:    GET /neva/questions
Admin:  /admin/neva-questions — list, add, edit, test, and the categories
"""
import logging
import time
from datetime import datetime, timezone
from typing import Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.api.v1.admin import require_admin, verify_admin_token
from app.core.database import get_db
from app.models.neva_question import NevaQuestion, NevaQuestionCategory
from app.models.user import User
from app.services import neva_questions, neva_service
from app.services.settings_service import SettingsService

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/neva/questions", tags=["neva"])
admin_router = APIRouter(prefix="/admin/neva-questions", tags=["Admin Neva questions"])

Needs = Literal["places", "better_search", "app_feature", "no_service"]
Status = Literal["draft", "correct", "needs_fix", "hidden"]


@router.get("")
async def questions(db: AsyncSession = Depends(get_db), _: User = Depends(get_current_user)):
    """The questions a traveller can tap, by category. Only live ones."""
    return await neva_questions.live(db)


# ── Admin ───────────────────────────────────────────────────────────────────

def _one_line(v: Optional[str]) -> Optional[str]:
    if v is None:
        return None
    v = " ".join(v.split())
    if not v:
        raise ValueError("Please write something.")
    return v


class QuestionCreate(BaseModel):
    category_id: int
    text: str = Field(..., max_length=300)
    needs: Needs = "places"
    must_search: bool = True
    tip: str = Field("", max_length=1000)
    keep_words: str = Field("", max_length=500)
    drop_words: str = Field("", max_length=500)
    note: str = Field("", max_length=2000)

    _text = field_validator("text")(_one_line)


class QuestionUpdate(BaseModel):
    category_id: Optional[int] = None
    text: Optional[str] = Field(None, max_length=300)
    needs: Optional[Needs] = None
    must_search: Optional[bool] = None
    tip: Optional[str] = Field(None, max_length=1000)
    keep_words: Optional[str] = Field(None, max_length=500)
    drop_words: Optional[str] = Field(None, max_length=500)
    status: Optional[Status] = None
    is_live: Optional[bool] = None
    note: Optional[str] = Field(None, max_length=2000)

    _text = field_validator("text")(_one_line)


class CategoryUpdate(BaseModel):
    name: Optional[str] = Field(None, max_length=120)
    short_name: Optional[str] = Field(None, max_length=24)
    rule: Optional[str] = Field(None, max_length=2000)
    is_active: Optional[bool] = None

    _name = field_validator("name", "short_name")(_one_line)


class QuestionTest(BaseModel):
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    area: str = Field("", max_length=200)


def _question(q: NevaQuestion) -> dict:
    return {
        "id": q.id, "ref": q.ref, "category_id": q.category_id, "text": q.text, "needs": q.needs,
        "must_search": q.must_search, "tip": q.tip, "keep_words": q.keep_words, "drop_words": q.drop_words,
        "status": q.status, "is_live": q.is_live, "note": q.note,
        "checked_at": q.checked_at, "checked_by": q.checked_by, "taps": q.taps,
    }


def _category(c: NevaQuestionCategory) -> dict:
    return {"id": c.id, "name": c.name, "short_name": c.short_name, "rule": c.rule, "is_active": c.is_active}


async def _get(db: AsyncSession, model, row_id: int):
    row = await db.get(model, row_id)
    if row is None:
        raise HTTPException(status_code=404, detail="That no longer exists. Please reload the page.")
    return row


async def _no_same_text(db: AsyncSession, text: str, skip_id: Optional[int] = None) -> None:
    same = select(NevaQuestion.id).where(func.lower(NevaQuestion.text) == text.lower())
    if skip_id is not None:
        same = same.where(NevaQuestion.id != skip_id)
    if (await db.execute(same.limit(1))).first():
        raise HTTPException(status_code=409, detail="This question is already in the list.")


@admin_router.get("")
async def list_questions(db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token)):
    """Every category and question; the page searches and filters them itself."""
    cats = (await db.execute(select(NevaQuestionCategory).order_by(
        NevaQuestionCategory.sort_order, NevaQuestionCategory.id))).scalars().all()
    rows = (await db.execute(select(NevaQuestion).order_by(
        NevaQuestion.sort_order, NevaQuestion.id))).scalars().all()
    return {"categories": [_category(c) for c in cats], "questions": [_question(q) for q in rows]}


@admin_router.post("", status_code=201)
async def add_question(
    data: QuestionCreate, db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token),
):
    await _get(db, NevaQuestionCategory, data.category_id)
    await _no_same_text(db, data.text)
    last = await db.scalar(select(func.max(NevaQuestion.sort_order)))
    q = NevaQuestion(**data.model_dump(), status="draft", is_live=False, sort_order=(last or 0) + 1, taps=0)
    db.add(q)
    await db.commit()
    await db.refresh(q)
    return _question(q)


@admin_router.patch("/categories/{category_id}")
async def update_category(
    category_id: int, data: CategoryUpdate, request: Request,
    db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token),
):
    c = await _get(db, NevaQuestionCategory, category_id)
    changes = {k: v for k, v in data.model_dump().items() if v is not None}
    request.state.audit_detail = {"category": c.name, "fields": sorted(changes)}
    name = changes.get("name")
    if name and (await db.execute(select(NevaQuestionCategory.id).where(
            func.lower(NevaQuestionCategory.name) == name.lower(),
            NevaQuestionCategory.id != c.id))).first():
        raise HTTPException(status_code=409, detail="Another category has this name.")
    for k, v in changes.items():
        setattr(c, k, v)
    await db.commit()
    return _category(c)


@admin_router.patch("/{question_id}")
async def update_question(
    question_id: int, data: QuestionUpdate, request: Request,
    db: AsyncSession = Depends(get_db), admin: str = Depends(require_admin),
):
    q = await _get(db, NevaQuestion, question_id)
    changes = {k: v for k, v in data.model_dump().items() if v is not None}
    request.state.audit_detail = {
        "question": q.text[:120],
        **{k: changes[k] for k in ("status", "is_live") if k in changes},
        "fields": sorted(changes),
    }
    if "category_id" in changes:
        await _get(db, NevaQuestionCategory, changes["category_id"])
    if "text" in changes:
        await _no_same_text(db, changes["text"], skip_id=q.id)
    status = changes.get("status", q.status)
    if changes.get("is_live") and status != "correct":
        raise HTTPException(status_code=422, detail="Test it and mark it Correct first.")
    if status != "correct":
        changes["is_live"] = False
    if "status" in changes:
        q.checked_at = datetime.now(timezone.utc) if status != "draft" else None
        q.checked_by = admin[:80] if status != "draft" else None
    for k, v in changes.items():
        setattr(q, k, v)
    await db.commit()
    await db.refresh(q)
    return _question(q)


@admin_router.post("/{question_id}/test")
async def test_question(
    question_id: int, data: QuestionTest,
    db: AsyncSession = Depends(get_db), _=Depends(verify_admin_token),
):
    """Neva's real answer to this question at a chosen spot. Saves nothing;
    it costs what a traveller's question costs (about one US cent)."""
    q = await _get(db, NevaQuestion, question_id)
    guide = neva_questions.guide_for(q, await _get(db, NevaQuestionCategory, q.category_id))
    api_key = ((await SettingsService(db).get_setting("gemini_api_key")) or "").strip().strip('"').strip("'")
    if not api_key:
        raise HTTPException(status_code=503, detail="The Gemini key is missing. Add it in Settings.")
    started = time.monotonic()
    try:
        reply = await neva_service.chat(
            q.text, api_key=api_key, latitude=data.latitude, longitude=data.longitude,
            area=data.area, guide=guide,
        )
    except neva_service.NevaUnavailable as e:
        logger.warning("Neva question test: %s", e)
        raise HTTPException(status_code=503, detail="Neva could not answer right now. Please try again.")
    return {
        "text": reply["text"], "query": reply["query"], "radius_m": reply["radius_m"],
        "seconds": round(time.monotonic() - started, 1),
        "places": [
            {"name": p.name, "distance_m": round(p.distance_m or 0), "address": p.address or "",
             "kind": neva_service.kind_of(p), "latitude": p.latitude, "longitude": p.longitude}
            for p in reply["places"]
        ],
    }
