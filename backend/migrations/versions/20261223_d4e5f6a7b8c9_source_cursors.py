"""source cursors: conditional-request validators per URL

Revision ID: d4e5f6a7b8c9
Revises: c1d2e3f4a5b6
Create Date: 2026-12-23 12:00:00.000000
"""
from __future__ import annotations

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op


revision: str = 'd4e5f6a7b8c9'
down_revision: str | None = 'c1d2e3f4a5b6'
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table('source_cursors',
    sa.Column('request_key', sa.String(length=1024), nullable=False),
    sa.Column('etag', sa.String(length=256), nullable=False),
    sa.Column('last_modified', sa.String(length=64), nullable=False),
    sa.Column('updated_at', sa.DateTime(timezone=True), nullable=False),
    sa.PrimaryKeyConstraint('request_key')
    )


def downgrade() -> None:
    op.drop_table('source_cursors')
