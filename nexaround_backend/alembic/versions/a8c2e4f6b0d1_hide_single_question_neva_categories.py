"""Hide single-question Neva categories (Delivery, Buy & sell) and keep their live questions in Business / Shopping.

Revision ID: a8c2e4f6b0d1
Revises: f7a9c1e3b5d8
Create Date: 2026-12-18 15:30:00.000000
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = 'a8c2e4f6b0d1'
down_revision: Union[str, None] = 'f7a9c1e3b5d8'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    bind = op.get_bind()

    # Move the single live Delivery question (ref 146) into Business.
    bind.execute(sa.text("""
        UPDATE neva_questions q
        SET category_id = b.id,
            sort_order = COALESCE((SELECT MAX(sort_order) FROM neva_questions WHERE category_id = b.id), 0) + 1
        FROM neva_question_categories b
        WHERE q.ref = 146
          AND b.name = 'Business travellers'
    """))

    # Move the single live Buy & sell question (ref 419) into Shopping.
    bind.execute(sa.text("""
        UPDATE neva_questions q
        SET category_id = s.id,
            sort_order = COALESCE((SELECT MAX(sort_order) FROM neva_questions WHERE category_id = s.id), 0) + 1
        FROM neva_question_categories s
        WHERE q.ref = 419
          AND s.name = 'Shopping and local products'
    """))

    # Deactivate the two 1-question categories so they do not appear in the app.
    bind.execute(sa.text("""
        UPDATE neva_question_categories
        SET is_active = false
        WHERE name IN ('Delivery and on-demand errands', 'Buy, sell and exchange')
    """))


def downgrade() -> None:
    bind = op.get_bind()

    bind.execute(sa.text("""
        UPDATE neva_question_categories
        SET is_active = true
        WHERE name IN ('Delivery and on-demand errands', 'Buy, sell and exchange')
    """))

    bind.execute(sa.text("""
        UPDATE neva_questions q
        SET category_id = d.id,
            sort_order = 146
        FROM neva_question_categories d
        WHERE q.ref = 146
          AND d.name = 'Delivery and on-demand errands'
    """))

    bind.execute(sa.text("""
        UPDATE neva_questions q
        SET category_id = b.id,
            sort_order = 419
        FROM neva_question_categories b
        WHERE q.ref = 419
          AND b.name = 'Buy, sell and exchange'
    """))
