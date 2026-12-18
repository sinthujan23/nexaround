"""Neva questions: keep/drop words for the places a question may show

Revision ID: f7a9c1e3b5d8
Revises: e5b7d9f1a3c6
Create Date: 2026-12-18 14:00:00.000000
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = 'f7a9c1e3b5d8'
down_revision: Union[str, None] = 'e5b7d9f1a3c6'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

TABLE = 'neva_questions'
COLUMNS = ('keep_words', 'drop_words')


def upgrade() -> None:
    # Already there when the API made the tables on a new database.
    have = {c['name'] for c in sa.inspect(op.get_bind()).get_columns(TABLE)}
    for name in COLUMNS:
        if name not in have:
            op.add_column(TABLE, sa.Column(name, sa.Text(), nullable=False, server_default=''))


def downgrade() -> None:
    for name in COLUMNS:
        op.drop_column(TABLE, name)
