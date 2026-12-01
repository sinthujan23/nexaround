"""NearBuzz: nearbuzz_sources + nearbuzz_listings

Events and food offers near the explorer, read from public web pages
(app/models/nearbuzz.py).

Revision ID: b9d1f3a5c7e9
Revises: a7c9e1b3d5f7
Create Date: 2026-12-01 12:00:00.000000
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from geoalchemy2 import Geometry
from sqlalchemy.dialects.postgresql import JSONB


revision: str = 'b9d1f3a5c7e9'
down_revision: Union[str, None] = 'a7c9e1b3d5f7'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        'nearbuzz_sources',
        sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column('url', sa.String(1000), nullable=False, unique=True),
        sa.Column('domain', sa.String(255), nullable=False),
        sa.Column('kind', sa.String(8), nullable=False, server_default='event'),
        sa.Column('cell', sa.String(24), nullable=False),
        sa.Column('found_by', sa.String(12), nullable=False, server_default='tavily'),
        sa.Column('country', sa.String(80), nullable=True),
        sa.Column('status', sa.String(10), nullable=False, server_default='active'),
        sa.Column('content_hash', sa.String(64), nullable=True),
        sa.Column('last_fetched_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('last_changed_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('fail_count', sa.SmallInteger(), nullable=False, server_default='0'),
        sa.Column('last_error', sa.String(80), nullable=True),
        sa.Column('listings_count', sa.Integer(), nullable=False, server_default='0'),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
    )
    op.create_index('ix_nearbuzz_sources_domain', 'nearbuzz_sources', ['domain'])
    op.create_index('ix_nearbuzz_sources_cell', 'nearbuzz_sources', ['cell'])
    op.create_index('ix_nearbuzz_sources_status', 'nearbuzz_sources', ['status'])

    op.create_table(
        'nearbuzz_listings',
        sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column('source_id', sa.Integer(),
                  sa.ForeignKey('nearbuzz_sources.id', ondelete='CASCADE'), nullable=True),
        sa.Column('kind', sa.String(8), nullable=False),
        sa.Column('title', sa.String(300), nullable=False),
        sa.Column('description', sa.Text(), nullable=True),
        sa.Column('category', sa.String(60), nullable=True),
        sa.Column('venue', sa.String(300), nullable=True),
        sa.Column('address', sa.String(500), nullable=True),
        sa.Column('town', sa.String(120), nullable=True),
        sa.Column('country', sa.String(80), nullable=True),
        sa.Column('latitude', sa.Float(), nullable=True),
        sa.Column('longitude', sa.Float(), nullable=True),
        sa.Column('location', Geometry(geometry_type='POINT', srid=4326, spatial_index=False), nullable=True),
        sa.Column('place_precision', sa.String(8), nullable=False, server_default='town'),
        sa.Column('chain_brand', sa.String(120), nullable=True),
        sa.Column('start_date', sa.Date(), nullable=True),
        sa.Column('end_date', sa.Date(), nullable=True),
        sa.Column('dates', JSONB(), nullable=True),
        sa.Column('times', sa.String(160), nullable=True),
        sa.Column('valid_days', sa.String(160), nullable=True),
        sa.Column('price_text', sa.String(160), nullable=True),
        sa.Column('original_price', sa.String(60), nullable=True),
        sa.Column('discounted_price', sa.String(60), nullable=True),
        sa.Column('discount_percent', sa.SmallInteger(), nullable=True),
        sa.Column('coupon_code', sa.String(60), nullable=True),
        sa.Column('conditions', sa.Text(), nullable=True),
        sa.Column('booking_url', sa.String(1000), nullable=True),
        sa.Column('source_url', sa.String(1000), nullable=False),
        sa.Column('image_url', sa.String(1000), nullable=True),
        sa.Column('verified_by', sa.String(10), nullable=False, server_default='page'),
        sa.Column('evidence', sa.Text(), nullable=True),
        sa.Column('fingerprint', sa.String(120), nullable=False, unique=True),
        sa.Column('hidden', sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column('first_seen_at', sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.Column('checked_at', sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
    )
    op.create_index('ix_nearbuzz_listings_source_id', 'nearbuzz_listings', ['source_id'])
    op.create_index('ix_nearbuzz_listings_chain_brand', 'nearbuzz_listings', ['chain_brand'])
    op.create_index('ix_nearbuzz_listings_start_date', 'nearbuzz_listings', ['start_date'])
    op.create_index('ix_nearbuzz_listings_end_date', 'nearbuzz_listings', ['end_date'])
    op.create_index('ix_nearbuzz_listings_hidden', 'nearbuzz_listings', ['hidden'])
    # The 20 km query filters on (location::geography), like open_places.
    op.execute(
        "CREATE INDEX ix_nearbuzz_listings_location_geog ON nearbuzz_listings "
        "USING gist ((location::geography))"
    )


def downgrade() -> None:
    op.execute("DROP INDEX IF EXISTS ix_nearbuzz_listings_location_geog")
    op.drop_table('nearbuzz_listings')
    op.drop_table('nearbuzz_sources')
