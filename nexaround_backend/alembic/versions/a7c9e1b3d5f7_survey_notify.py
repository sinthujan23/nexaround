"""Survey "new survey" notification: asked for when opened, sent once

Revision ID: a7c9e1b3d5f7
Revises: f5c7e9a1b3d5
Create Date: 2026-11-30 12:00:00.000000
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision: str = 'a7c9e1b3d5f7'
down_revision: Union[str, None] = 'f5c7e9a1b3d5'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column('survey_rounds', sa.Column('notify_on_open', sa.Boolean(), nullable=False, server_default=sa.false()))
    op.add_column('survey_rounds', sa.Column('notified_at', sa.DateTime(timezone=True), nullable=True))
    op.add_column('survey_rounds', sa.Column('notify_broadcast_id', postgresql.UUID(as_uuid=True), nullable=True))


def downgrade() -> None:
    op.drop_column('survey_rounds', 'notify_broadcast_id')
    op.drop_column('survey_rounds', 'notified_at')
    op.drop_column('survey_rounds', 'notify_on_open')
