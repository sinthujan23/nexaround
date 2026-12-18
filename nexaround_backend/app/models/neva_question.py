"""Neva's ready-made questions: what a traveller can tap instead of typing.

The client's list (2026-12-17): 473 questions in 28 categories. Every question
came with the same long prompt; only one rule line differed, and only by
category, so the rule lives on the category.

A question is shown in the app only while `is_live`, and it can only be live
once it was tested and marked Correct. Neva's answers are never stored: they
depend on where the traveller is and on what is there that day.
"""
from datetime import datetime
from typing import Optional

from sqlalchemy import (
    Boolean, CheckConstraint, DateTime, ForeignKey, Integer, String, Text, func,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base

# What a question needs before Neva can answer it.
NEEDS = ("places", "better_search", "app_feature", "no_service")
STATUSES = ("draft", "correct", "needs_fix", "hidden")


class NevaQuestionCategory(Base):
    __tablename__ = "neva_question_categories"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False, unique=True)
    # The button in the app: a word or two, and a key of the app's icon list.
    short_name: Mapped[str] = mapped_column(String(24), nullable=False, default="", server_default="")
    icon: Mapped[str] = mapped_column(String(24), nullable=False, default="", server_default="")
    # What Neva must be careful about in this category, in the client's words.
    rule: Mapped[str] = mapped_column(Text, nullable=False, default="", server_default="")
    sort_order: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    is_active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True, server_default="true")
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now())


class NevaQuestion(Base):
    __tablename__ = "neva_questions"
    __table_args__ = (
        CheckConstraint("NOT is_live OR status = 'correct'", name="ck_neva_questions_live_is_correct"),
        CheckConstraint(
            "status IN ('draft', 'correct', 'needs_fix', 'hidden')", name="ck_neva_questions_status"),
        CheckConstraint(
            "needs IN ('places', 'better_search', 'app_feature', 'no_service')",
            name="ck_neva_questions_needs"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    # The number in the client's Excel; empty for questions added in the panel.
    ref: Mapped[Optional[int]] = mapped_column(Integer, nullable=True, unique=True)
    category_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("neva_question_categories.id", ondelete="CASCADE"), nullable=False, index=True)
    text: Mapped[str] = mapped_column(String(300), nullable=False)
    needs: Mapped[str] = mapped_column(String(16), nullable=False, default="places", server_default="places")
    # Neva must look places up for this one instead of answering from memory.
    must_search: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False, server_default="false")
    # How to answer this one, for Neva: what to search for, what not to show.
    # Added when a test answer was wrong (2026-12-18); empty for most.
    tip: Mapped[str] = mapped_column(Text, nullable=False, default="", server_default="")
    # Comma-separated words a found place's name or kind must have (keep) or
    # must not have (drop) to reach Neva; "kind:" matches the kind alone.
    keep_words: Mapped[str] = mapped_column(Text, nullable=False, default="", server_default="")
    drop_words: Mapped[str] = mapped_column(Text, nullable=False, default="", server_default="")
    status: Mapped[str] = mapped_column(String(12), nullable=False, default="draft", server_default="draft")
    is_live: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False, server_default="false")
    note: Mapped[str] = mapped_column(Text, nullable=False, default="", server_default="")
    checked_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    checked_by: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    sort_order: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    taps: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now(), onupdate=func.now())
