"""Add optional color_hex to kb_pages.

Revision ID: 0007_add_kb_page_color
Revises: 0006_add_kb_and_contacts
Create Date: 2026-12-03 20:00:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0007_add_kb_page_color"
down_revision: Union[str, None] = "0006_add_kb_and_contacts"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column("kb_pages", sa.Column("color_hex", sa.String(length=7), nullable=True))


def downgrade() -> None:
    op.drop_column("kb_pages", "color_hex")
