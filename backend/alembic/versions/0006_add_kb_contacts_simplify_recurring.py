"""Simplify recurring tasks (days only, drop run_time) and add Knowledge Base & Contacts modules.

Revision ID: 0006_add_kb_and_contacts
Revises: 0005_add_recurring_tasks
Create Date: 2026-12-03 18:00:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0006_add_kb_and_contacts"
down_revision: Union[str, None] = "0005_add_recurring_tasks"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

MYSQL_KWARGS = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def upgrade() -> None:
    op.add_column(
        "recurring_task_rules",
        sa.Column("deadline_offset_days", sa.Integer(), server_default="1", nullable=False),
    )
    conn = op.get_bind()
    conn.execute(
        sa.text(
            "UPDATE recurring_task_rules "
            "SET deadline_offset_days = GREATEST(1, CEIL(deadline_offset_hours / 24.0))"
        )
    )
    op.drop_column("recurring_task_rules", "deadline_offset_hours")
    op.drop_column("recurring_task_rules", "run_time")

    op.create_table(
        "kb_pages",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("parent_id", sa.Integer(), nullable=True),
        sa.Column("title", sa.String(length=255), nullable=False),
        sa.Column("content", sa.Text(), nullable=False),
        sa.Column("position", sa.Integer(), server_default="0", nullable=False),
        sa.Column("edit_policy", sa.String(length=32), server_default="all", nullable=False),
        sa.Column("created_by_id", sa.Integer(), nullable=False),
        sa.Column("updated_by_id", sa.Integer(), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(),
            server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"),
            nullable=False,
        ),
        sa.ForeignKeyConstraint(["parent_id"], ["kb_pages.id"], name="fk_kb_pages_parent_id_kb_pages", ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["created_by_id"], ["users.id"], name="fk_kb_pages_created_by_id_users", ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["updated_by_id"], ["users.id"], name="fk_kb_pages_updated_by_id_users", ondelete="RESTRICT"),
        sa.PrimaryKeyConstraint("id", name="pk_kb_pages"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_kb_pages_parent_id", "kb_pages", ["parent_id"], unique=False)
    op.create_index("ix_kb_pages_position", "kb_pages", ["position"], unique=False)

    op.create_table(
        "kb_page_editors",
        sa.Column("page_id", sa.Integer(), nullable=False),
        sa.Column("user_id", sa.Integer(), nullable=False),
        sa.ForeignKeyConstraint(["page_id"], ["kb_pages.id"], name="fk_kb_page_editors_page_id_kb_pages", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["user_id"], ["users.id"], name="fk_kb_page_editors_user_id_users", ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("page_id", "user_id", name="pk_kb_page_editors"),
        **MYSQL_KWARGS,
    )

    op.create_table(
        "kb_page_revisions",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("page_id", sa.Integer(), nullable=False),
        sa.Column("edited_by_id", sa.Integer(), nullable=False),
        sa.Column("edited_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.ForeignKeyConstraint(["page_id"], ["kb_pages.id"], name="fk_kb_page_revisions_page_id_kb_pages", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["edited_by_id"], ["users.id"], name="fk_kb_page_revisions_edited_by_id_users", ondelete="RESTRICT"),
        sa.PrimaryKeyConstraint("id", name="pk_kb_page_revisions"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_kb_page_revisions_page_id_edited_at", "kb_page_revisions", ["page_id", "edited_at"], unique=False)

    op.create_table(
        "contacts",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("full_name", sa.String(length=150), nullable=False),
        sa.Column("phones", sa.JSON(), nullable=False),
        sa.Column("organization", sa.String(length=200), nullable=True),
        sa.Column("department", sa.String(length=200), nullable=True),
        sa.Column("created_by_id", sa.Integer(), nullable=True),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(),
            server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"),
            nullable=False,
        ),
        sa.ForeignKeyConstraint(["created_by_id"], ["users.id"], name="fk_contacts_created_by_id_users", ondelete="SET NULL"),
        sa.PrimaryKeyConstraint("id", name="pk_contacts"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_contacts_full_name", "contacts", ["full_name"], unique=False)

    conn.execute(
        sa.text(
            "INSERT IGNORE INTO app_settings (`key`, `value`) VALUES "
            "('kb_module_enabled', 'true'), "
            "('contacts_module_enabled', 'true')"
        )
    )


def downgrade() -> None:
    op.drop_index("ix_contacts_full_name", table_name="contacts")
    op.drop_table("contacts")
    op.drop_index("ix_kb_page_revisions_page_id_edited_at", table_name="kb_page_revisions")
    op.drop_table("kb_page_revisions")
    op.drop_table("kb_page_editors")
    op.drop_index("ix_kb_pages_position", table_name="kb_pages")
    op.drop_index("ix_kb_pages_parent_id", table_name="kb_pages")
    op.drop_table("kb_pages")
    op.add_column("recurring_task_rules", sa.Column("run_time", sa.String(length=5), server_default="09:00", nullable=False))
    op.add_column("recurring_task_rules", sa.Column("deadline_offset_hours", sa.Integer(), server_default="24", nullable=False))
    op.drop_column("recurring_task_rules", "deadline_offset_days")
