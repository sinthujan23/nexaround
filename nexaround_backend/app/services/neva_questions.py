"""Neva's ready-made questions: what the app lists, and what a tap adds to her
instructions. Managed on the admin panel's Neva Questions page."""
from __future__ import annotations

import logging
from typing import NamedTuple, Optional

from sqlalchemy import select, text as sql
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.database import async_session
from app.models.neva_question import NevaQuestion, NevaQuestionCategory

logger = logging.getLogger(__name__)


class Guide(NamedTuple):
    """What a ready-made question adds to Neva's instructions."""
    category: str
    rule: str
    must_search: bool
    tip: str = ""
    # Words a found place must have / must not have (see words()).
    keep: tuple = ()
    drop: tuple = ()


def words(raw: Optional[str]) -> tuple:
    """"beach, kind:beach ,, Club" → ("beach", "kind:beach", "club")."""
    return tuple(w for w in (" ".join(x.split()).lower() for x in (raw or "").split(",")) if w)


def guide_for(question: NevaQuestion, category: NevaQuestionCategory) -> Guide:
    return Guide(category.name, category.rule or "", bool(question.must_search), question.tip or "",
                 words(question.keep_words), words(question.drop_words))


# The welcome screen shows this many popular questions.
_POPULAR = 3


async def live(db: AsyncSession) -> dict:
    """What the app may show: `categories` with their questions, empty ones
    left out, and `popular`, the most tapped questions. `popular` stays empty
    until enough questions were ever tapped, so the word is never a lie."""
    rows = (await db.execute(
        select(NevaQuestionCategory, NevaQuestion.id, NevaQuestion.text, NevaQuestion.taps)
        .join(NevaQuestion, NevaQuestion.category_id == NevaQuestionCategory.id)
        .where(NevaQuestionCategory.is_active, NevaQuestion.is_live, NevaQuestion.status == "correct")
        .order_by(NevaQuestionCategory.sort_order, NevaQuestionCategory.id,
                  NevaQuestion.sort_order, NevaQuestion.id)
    )).all()
    out: list[dict] = []
    for cat, qid, text, _ in rows:
        if not out or out[-1]["id"] != cat.id:
            out.append({"id": cat.id, "name": cat.name, "short_name": cat.short_name or cat.name,
                        "icon": cat.icon, "questions": []})
        out[-1]["questions"].append({"id": qid, "text": text})
    tapped = sorted((r for r in rows if r[3] > 0), key=lambda r: -r[3])[:_POPULAR]
    popular = [{"id": qid, "text": text, "category_id": cat.id} for cat, qid, text, _ in tapped]
    return {"categories": out, "popular": popular if len(popular) == _POPULAR else []}


async def live_guide(db: AsyncSession, question_id: int) -> Optional[Guide]:
    """The guide for a question the app was shown; None once it is switched
    off, and then the words the traveller sent are answered like any others."""
    row = (await db.execute(
        select(NevaQuestion, NevaQuestionCategory)
        .join(NevaQuestionCategory, NevaQuestion.category_id == NevaQuestionCategory.id)
        .where(NevaQuestion.id == question_id, NevaQuestion.is_live, NevaQuestionCategory.is_active)
    )).first()
    return guide_for(*row) if row else None


async def count_tap(question_id: int) -> None:
    """One more answered tap. Never in the way of the answer itself."""
    try:
        async with async_session() as db:
            # Plain SQL: a tap is not an edit, so `updated_at` stays.
            await db.execute(sql("UPDATE neva_questions SET taps = taps + 1 WHERE id = :id"), {"id": question_id})
            await db.commit()
    except Exception as e:
        logger.warning("Neva question %s: tap not counted: %s", question_id, e)
