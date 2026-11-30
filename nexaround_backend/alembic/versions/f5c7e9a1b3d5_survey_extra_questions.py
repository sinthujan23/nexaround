"""Survey extra questions: up to 3 of the team's own questions per round

Revision ID: f5c7e9a1b3d5
Revises: e4b6d8f0a2c3
Create Date: 2026-11-30 09:00:00.000000
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision: str = 'f5c7e9a1b3d5'
down_revision: Union[str, None] = 'e4b6d8f0a2c3'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column('survey_rounds', sa.Column(
        'extra_questions', postgresql.JSONB(), nullable=False, server_default=sa.text("'[]'::jsonb")))
    op.add_column('survey_responses', sa.Column(
        'extra_answers', postgresql.JSONB(), nullable=False, server_default=sa.text("'{}'::jsonb")))


def downgrade() -> None:
    op.drop_column('survey_responses', 'extra_answers')
    op.drop_column('survey_rounds', 'extra_questions')
