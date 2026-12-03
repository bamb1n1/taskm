"""Add recurring_task_rules table, tasks.recurring_rule_id, nullable tasks.assignee_id and duty_module_enabled default.

Revision ID: 0005_add_recurring_tasks
Revises: 0004_add_duty_module
Create Date: 2026-12-03 14:00:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0005_add_recurring_tasks"
down_revision: Union[str, None] = "0004_add_duty_module"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

MYSQL_KWARGS = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def upgrade() -> None:
    op.create_table(
        "recurring_task_rules",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("title", sa.String(length=255), nullable=False),
        sa.Column("description", sa.Text(), nullable=False),
        sa.Column("task_type_id", sa.Integer(), nullable=False),
        sa.Column("priority", sa.String(length=16), server_default="medium", nullable=False),
        sa.Column("assignee_id", sa.Integer(), nullable=True),
        sa.Column("assign_to_current_duty", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("column_id", sa.Integer(), nullable=True),
        sa.Column("tags", sa.JSON(), nullable=False),
        sa.Column("checklist_template", sa.JSON(), nullable=False),
        sa.Column("schedule_type", sa.String(length=24), server_default="daily", nullable=False),
        sa.Column("interval_value", sa.Integer(), server_default="1", nullable=False),
        sa.Column("days_of_week", sa.JSON(), nullable=True),
        sa.Column("day_of_month", sa.Integer(), nullable=True),
        sa.Column("run_time", sa.String(length=5), server_default="09:00", nullable=False),
        sa.Column("deadline_offset_hours", sa.Integer(), server_default="24", nullable=False),
        sa.Column("is_active", sa.Boolean(), server_default=sa.text("1"), nullable=False),
        sa.Column("next_run_at", sa.DateTime(), nullable=True),
        sa.Column("last_run_at", sa.DateTime(), nullable=True),
        sa.Column("created_by_id", sa.Integer(), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(),
            server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"),
            nullable=False,
        ),
        sa.ForeignKeyConstraint(
            ["task_type_id"], ["task_types.id"], name="fk_recurring_rules_task_type_id_task_types", ondelete="RESTRICT"
        ),
        sa.ForeignKeyConstraint(
            ["assignee_id"], ["users.id"], name="fk_recurring_rules_assignee_id_users", ondelete="SET NULL"
        ),
        sa.ForeignKeyConstraint(
            ["column_id"], ["task_statuses.id"], name="fk_recurring_rules_column_id_task_statuses", ondelete="SET NULL"
        ),
        sa.ForeignKeyConstraint(
            ["created_by_id"], ["users.id"], name="fk_recurring_rules_created_by_id_users", ondelete="RESTRICT"
        ),
        sa.PrimaryKeyConstraint("id", name="pk_recurring_task_rules"),
        **MYSQL_KWARGS,
    )
    op.create_index(
        "ix_recurring_rules_active_next_run",
        "recurring_task_rules",
        ["is_active", "next_run_at"],
        unique=False,
    )
    op.create_index(
        "ix_recurring_rules_created_by_id",
        "recurring_task_rules",
        ["created_by_id"],
        unique=False,
    )

    op.alter_column(
        "tasks",
        "assignee_id",
        existing_type=sa.Integer(),
        nullable=True,
    )

    op.add_column(
        "tasks",
        sa.Column("recurring_rule_id", sa.Integer(), nullable=True),
    )
    op.create_foreign_key(
        "fk_tasks_recurring_rule_id_recurring_task_rules",
        "tasks",
        "recurring_task_rules",
        ["recurring_rule_id"],
        ["id"],
        ondelete="SET NULL",
    )
    op.create_index("ix_tasks_recurring_rule_id", "tasks", ["recurring_rule_id"], unique=False)

    op.get_bind().execute(
        sa.text(
            "INSERT IGNORE INTO app_settings (`key`, `value`) "
            "VALUES ('duty_module_enabled', 'true')"
        )
    )


def downgrade() -> None:
    op.drop_index("ix_tasks_recurring_rule_id", table_name="tasks")
    op.drop_constraint("fk_tasks_recurring_rule_id_recurring_task_rules", "tasks", type_="foreignkey")
    op.drop_column("tasks", "recurring_rule_id")
    op.drop_index("ix_recurring_rules_created_by_id", table_name="recurring_task_rules")
    op.drop_index("ix_recurring_rules_active_next_run", table_name="recurring_task_rules")
    op.drop_table("recurring_task_rules")
