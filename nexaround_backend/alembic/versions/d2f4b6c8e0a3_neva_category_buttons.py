"""Neva question categories: short_name + icon, the category's button in the app

Revision ID: d2f4b6c8e0a3
Revises: c1e3a5b7d9f2
Create Date: 2026-12-17 14:00:00.000000
"""
import json
from pathlib import Path
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa

import app


revision: str = 'd2f4b6c8e0a3'
down_revision: Union[str, None] = 'c1e3a5b7d9f2'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

SEED = Path(app.__path__[0]) / "data" / "neva_questions.json"
TABLE = 'neva_question_categories'


def upgrade() -> None:
    bind = op.get_bind()
    # Already there when the API made the tables on a new database.
    existing = {c['name'] for c in sa.inspect(bind).get_columns(TABLE)}
    for name in ('short_name', 'icon'):
        if name not in existing:
            op.add_column(TABLE, sa.Column(name, sa.String(24), nullable=False, server_default=''))
    for cat in json.loads(SEED.read_text(encoding="utf-8"))["categories"]:
        bind.execute(sa.text(
            f"UPDATE {TABLE} SET short_name = :s, icon = :i WHERE name = :n AND short_name = ''"),
            {"s": cat["short_name"], "i": cat["icon"], "n": cat["name"]})


def downgrade() -> None:
    op.drop_column(TABLE, 'icon')
    op.drop_column(TABLE, 'short_name')
