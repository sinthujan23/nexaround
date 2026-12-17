"""Neva's ready-made questions: neva_question_categories + neva_questions

Loads the client's 473 questions (app/data/neva_questions.json) as drafts:
nothing is shown in the app until it is tested and switched on in the panel.

Revision ID: c1e3a5b7d9f2
Revises: b9d1f3a5c7e9
Create Date: 2026-12-17 12:00:00.000000
"""
import json
from pathlib import Path
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

import app


revision: str = 'c1e3a5b7d9f2'
down_revision: Union[str, None] = 'b9d1f3a5c7e9'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

SEED = Path(app.__path__[0]) / "data" / "neva_questions.json"


def upgrade() -> None:
    bind = op.get_bind()
    # The API creates missing tables when it starts, so it may have been first.
    existing = set(sa.inspect(bind).get_table_names())
    if 'neva_question_categories' not in existing:
        op.create_table(
            'neva_question_categories',
            sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
            sa.Column('name', sa.String(120), nullable=False, unique=True),
            sa.Column('rule', sa.Text(), nullable=False, server_default=''),
            sa.Column('sort_order', sa.Integer(), nullable=False, server_default='0'),
            sa.Column('is_active', sa.Boolean(), nullable=False, server_default=sa.true()),
            sa.Column('created_at', sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        )
    if 'neva_questions' not in existing:
        op.create_table(
            'neva_questions',
            sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
            sa.Column('ref', sa.Integer(), nullable=True, unique=True),
            sa.Column('category_id', sa.Integer(),
                      sa.ForeignKey('neva_question_categories.id', ondelete='CASCADE'), nullable=False),
            sa.Column('text', sa.String(300), nullable=False),
            sa.Column('needs', sa.String(16), nullable=False, server_default='places'),
            sa.Column('must_search', sa.Boolean(), nullable=False, server_default=sa.false()),
            sa.Column('status', sa.String(12), nullable=False, server_default='draft'),
            sa.Column('is_live', sa.Boolean(), nullable=False, server_default=sa.false()),
            sa.Column('note', sa.Text(), nullable=False, server_default=''),
            sa.Column('checked_at', sa.DateTime(timezone=True), nullable=True),
            sa.Column('checked_by', sa.String(80), nullable=True),
            sa.Column('sort_order', sa.Integer(), nullable=False, server_default='0'),
            sa.Column('taps', sa.Integer(), nullable=False, server_default='0'),
            sa.Column('created_at', sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
            sa.Column('updated_at', sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
            sa.CheckConstraint("NOT is_live OR status = 'correct'", name='ck_neva_questions_live_is_correct'),
            sa.CheckConstraint(
                "status IN ('draft', 'correct', 'needs_fix', 'hidden')", name='ck_neva_questions_status'),
            sa.CheckConstraint(
                "needs IN ('places', 'better_search', 'app_feature', 'no_service')",
                name='ck_neva_questions_needs'),
        )
        op.create_index('ix_neva_questions_category_id', 'neva_questions', ['category_id'])
    seed(bind)


def seed(bind) -> None:
    """Every category and question not there yet; what is there is left alone."""
    for order, cat in enumerate(json.loads(SEED.read_text(encoding="utf-8"))["categories"], start=1):
        bind.execute(sa.text(
            "INSERT INTO neva_question_categories (name, rule, sort_order) VALUES (:n, :r, :o) "
            "ON CONFLICT (name) DO NOTHING"), {"n": cat["name"], "r": cat["rule"], "o": order})
        bind.execute(sa.text(
            "INSERT INTO neva_questions (ref, category_id, text, needs, must_search, status, note, sort_order) "
            "SELECT :ref, id, :text, :needs, :must, :status, :note, :ref "
            "FROM neva_question_categories WHERE name = :cat ON CONFLICT (ref) DO NOTHING"),
            [{"ref": q["ref"], "text": q["text"], "needs": q["needs"], "must": q["must_search"],
              "status": q["status"], "note": q.get("note", ""), "cat": cat["name"]} for q in cat["questions"]])


def downgrade() -> None:
    op.drop_table('neva_questions')
    op.drop_table('neva_question_categories')
