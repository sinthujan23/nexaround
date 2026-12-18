"""Neva questions: tip, how Neva should answer one question

Revision ID: e5b7d9f1a3c6
Revises: d2f4b6c8e0a3
Create Date: 2026-12-18 10:00:00.000000
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = 'e5b7d9f1a3c6'
down_revision: Union[str, None] = 'd2f4b6c8e0a3'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

TABLE = 'neva_questions'


def upgrade() -> None:
    # Already there when the API made the tables on a new database.
    if 'tip' not in {c['name'] for c in sa.inspect(op.get_bind()).get_columns(TABLE)}:
        op.add_column(TABLE, sa.Column('tip', sa.Text(), nullable=False, server_default=''))


def downgrade() -> None:
    op.drop_column(TABLE, 'tip')
