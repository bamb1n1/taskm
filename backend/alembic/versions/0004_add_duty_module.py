"""Add duty management module and duty flags on users and tasks.

Revision ID: 0004_add_duty_module
Revises: 0003_add_app_settings
Create Date: 2026-11-28 14:00:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0004_add_duty_module"
down_revision: Union[str, None] = "0003_add_app_settings"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

MYSQL_KWARGS = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column("is_duty_eligible", sa.Boolean(), server_default=sa.text("0"), nullable=False),
    )
    op.create_index("ix_users_is_duty_eligible", "users", ["is_duty_eligible"], unique=False)

    op.add_column(
        "tasks",
        sa.Column("is_duty_task", sa.Boolean(), server_default=sa.text("0"), nullable=False),
    )
    op.create_index("ix_tasks_is_duty_task", "tasks", ["is_duty_task"], unique=False)

    op.create_table(
        "duty_templates",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("name", sa.String(length=150), nullable=False),
        sa.Column("checklist_schema", sa.JSON(), nullable=False),
        sa.Column("fields_schema", sa.JSON(), nullable=False),
        sa.Column("updated_by_id", sa.Integer(), nullable=True),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(),
            server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"),
            nullable=False,
        ),
        sa.ForeignKeyConstraint(
            ["updated_by_id"], ["users.id"], name="fk_duty_templates_updated_by_id_users", ondelete="SET NULL"
        ),
        sa.PrimaryKeyConstraint("id", name="pk_duty_templates"),
        **MYSQL_KWARGS,
    )

    op.create_table(
        "duty_state",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("current_user_id", sa.Integer(), nullable=True),
        sa.Column("shift_started_at", sa.DateTime(), nullable=True),
        sa.Column("updated_by_id", sa.Integer(), nullable=True),
        sa.Column(
            "updated_at",
            sa.DateTime(),
            server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"),
            nullable=False,
        ),
        sa.ForeignKeyConstraint(
            ["current_user_id"], ["users.id"], name="fk_duty_state_current_user_id_users", ondelete="RESTRICT"
        ),
        sa.ForeignKeyConstraint(
            ["updated_by_id"], ["users.id"], name="fk_duty_state_updated_by_id_users", ondelete="SET NULL"
        ),
        sa.PrimaryKeyConstraint("id", name="pk_duty_state"),
        **MYSQL_KWARGS,
    )

    op.create_table(
        "duty_handovers",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("handover_type", sa.String(length=32), server_default="regular", nullable=False),
        sa.Column("status", sa.String(length=32), server_default="submitted", nullable=False),
        sa.Column("shift_started_at", sa.DateTime(), nullable=False),
        sa.Column("shift_ended_at", sa.DateTime(), nullable=True),
        sa.Column("from_user_id", sa.Integer(), nullable=True),
        sa.Column("to_user_id", sa.Integer(), nullable=True),
        sa.Column("approved_by_id", sa.Integer(), nullable=True),
        sa.Column("approved_at", sa.DateTime(), nullable=True),
        sa.Column("submitted_at", sa.DateTime(), nullable=True),
        sa.Column("accepted_at", sa.DateTime(), nullable=True),
        sa.Column("receiver_notes", sa.Text(), nullable=True),
        sa.Column("emergency_reason", sa.Text(), nullable=True),
        sa.Column("snapshot_payload", sa.JSON(), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(),
            server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"),
            nullable=False,
        ),
        sa.ForeignKeyConstraint(
            ["from_user_id"], ["users.id"], name="fk_duty_handovers_from_user_id_users", ondelete="RESTRICT"
        ),
        sa.ForeignKeyConstraint(
            ["to_user_id"], ["users.id"], name="fk_duty_handovers_to_user_id_users", ondelete="RESTRICT"
        ),
        sa.ForeignKeyConstraint(
            ["approved_by_id"], ["users.id"], name="fk_duty_handovers_approved_by_id_users", ondelete="SET NULL"
        ),
        sa.PrimaryKeyConstraint("id", name="pk_duty_handovers"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_duty_handovers_status", "duty_handovers", ["status"], unique=False)
    op.create_index(
        "ix_duty_handovers_shift_range",
        "duty_handovers",
        ["shift_started_at", "shift_ended_at"],
        unique=False,
    )
    op.create_index("ix_duty_handovers_from_user_id", "duty_handovers", ["from_user_id"], unique=False)
    op.create_index("ix_duty_handovers_to_user_id", "duty_handovers", ["to_user_id"], unique=False)
    op.create_index("ix_duty_handovers_created_at", "duty_handovers", ["created_at"], unique=False)

    # Для уже существующих БД фиксируем флаг, чтобы seed.py не пересоздавал удалённые типы задач
    conn = op.get_bind()
    users_count = conn.execute(sa.text("SELECT COUNT(*) FROM users")).scalar() or 0
    if users_count > 0:
        conn.execute(
            sa.text(
                "INSERT IGNORE INTO app_settings (`key`, `value`) "
                "VALUES ('default_task_types_seeded', 'true')"
            )
        )


def downgrade() -> None:
    op.drop_index("ix_duty_handovers_created_at", table_name="duty_handovers")
    op.drop_index("ix_duty_handovers_to_user_id", table_name="duty_handovers")
    op.drop_index("ix_duty_handovers_from_user_id", table_name="duty_handovers")
    op.drop_index("ix_duty_handovers_shift_range", table_name="duty_handovers")
    op.drop_index("ix_duty_handovers_status", table_name="duty_handovers")
    op.drop_table("duty_handovers")
    op.drop_table("duty_state")
    op.drop_table("duty_templates")
    op.drop_index("ix_tasks_is_duty_task", table_name="tasks")
    op.drop_column("tasks", "is_duty_task")
    op.drop_index("ix_users_is_duty_eligible", table_name="users")
    op.drop_column("users", "is_duty_eligible")
