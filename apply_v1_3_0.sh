#!/usr/bin/env bash
set -euo pipefail

cd /opt/taskm

log()  { echo -e "\033[1;34m[v1.3.0]\033[0m $*"; }
ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
fail() { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

if docker compose version >/dev/null 2>&1; then
  COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE=(docker-compose)
else
  fail "Не найден docker compose / docker-compose."
fi

log "Применение патча кода v1.3.0 (Backend + Frontend)..."
python3 - << 'EOF_PY'
from __future__ import annotations

import pathlib


def replace_exact(path_str: str, old: str, new: str, expected: int = 1) -> None:
    p = pathlib.Path(path_str)
    if not p.is_file():
        raise SystemExit(f"Файл не найден: {p}")
    text = p.read_text(encoding="utf-8")
    count = text.count(old)
    if count != expected:
        raise RuntimeError(
            f"Ошибка в {path_str}: ожидалось вхождений {expected}, найдено {count}\nФрагмент: {old[:100]!r}"
        )
    p.write_text(text.replace(old, new), encoding="utf-8")


def write_file(path_str: str, content: str) -> None:
    p = pathlib.Path(path_str)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content, encoding="utf-8")


# =============================================================================
# 1. Новые файлы Backend
# =============================================================================
write_file("backend/alembic/versions/0006_add_kb_contacts_simplify_recurring.py", '''"""Simplify recurring tasks (days only, drop run_time) and add Knowledge Base & Contacts modules.

Revision ID: 0006_add_kb_contacts_simplify_recurring
Revises: 0005_add_recurring_tasks
Create Date: 2026-12-03 18:00:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0006_add_kb_contacts_simplify_recurring"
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
''')

write_file("backend/app/services/app_settings_service.py", '''"""Сервис глобальных настроек и feature-флагов приложения (app_settings)."""
from __future__ import annotations

from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import AppSetting

DUTY_MODULE_ENABLED_KEY = "duty_module_enabled"
KB_MODULE_ENABLED_KEY = "kb_module_enabled"
CONTACTS_MODULE_ENABLED_KEY = "contacts_module_enabled"


async def _get_bool_setting(db: AsyncSession, key: str, default: bool = True) -> bool:
    row = await db.get(AppSetting, key)
    if row is None:
        return default
    return row.value.strip().lower() != "false"


async def _set_bool_setting(db: AsyncSession, key: str, enabled: bool) -> bool:
    val = "true" if enabled else "false"
    row = await db.get(AppSetting, key)
    if row is None:
        db.add(AppSetting(key=key, value=val))
    else:
        row.value = val
    return enabled


async def is_duty_module_enabled(db: AsyncSession) -> bool:
    return await _get_bool_setting(db, DUTY_MODULE_ENABLED_KEY, default=True)


async def is_kb_module_enabled(db: AsyncSession) -> bool:
    return await _get_bool_setting(db, KB_MODULE_ENABLED_KEY, default=True)


async def is_contacts_module_enabled(db: AsyncSession) -> bool:
    return await _get_bool_setting(db, CONTACTS_MODULE_ENABLED_KEY, default=True)


async def get_all_module_flags(db: AsyncSession) -> dict[str, bool]:
    return {
        "duty_module_enabled": await is_duty_module_enabled(db),
        "kb_module_enabled": await is_kb_module_enabled(db),
        "contacts_module_enabled": await is_contacts_module_enabled(db),
    }


async def set_module_flags(
    db: AsyncSession,
    *,
    duty_module_enabled: bool | None = None,
    kb_module_enabled: bool | None = None,
    contacts_module_enabled: bool | None = None,
) -> dict[str, bool]:
    if duty_module_enabled is not None:
        await _set_bool_setting(db, DUTY_MODULE_ENABLED_KEY, duty_module_enabled)
    if kb_module_enabled is not None:
        await _set_bool_setting(db, KB_MODULE_ENABLED_KEY, kb_module_enabled)
    if contacts_module_enabled is not None:
        await _set_bool_setting(db, CONTACTS_MODULE_ENABLED_KEY, contacts_module_enabled)
    await db.commit()
    return await get_all_module_flags(db)
''')

write_file("backend/app/schemas/kb.py", '''"""Pydantic v2 DTO-схемы для модуля «База знаний» (Wiki)."""
from __future__ import annotations

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field

from app.schemas.auth import UserShortOut

KbEditPolicyLiteral = Literal["all", "privileged", "specific"]


class KbTreeItemOut(BaseModel):
    id: int
    parent_id: Optional[int] = None
    title: str
    position: int
    edit_policy: KbEditPolicyLiteral
    children_count: int = 0


class KbSearchResultOut(BaseModel):
    id: int
    parent_id: Optional[int] = None
    title: str
    snippet: str
    updated_at: datetime


class KbRevisionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    edited_by: UserShortOut
    edited_at: datetime


class KbPageDetailOut(BaseModel):
    id: int
    parent_id: Optional[int] = None
    title: str
    content: str
    position: int
    edit_policy: KbEditPolicyLiteral
    allowed_editors: list[UserShortOut] = Field(default_factory=list)
    can_edit: bool
    can_delete: bool
    children_count: int
    created_by: UserShortOut
    updated_by: UserShortOut
    created_at: datetime
    updated_at: datetime


class KbPageCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    content: str = Field(default="")
    parent_id: Optional[int] = None


class KbPageUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    content: Optional[str] = None
    parent_id: Optional[int] = None


class KbPageAccessUpdateIn(BaseModel):
    edit_policy: KbEditPolicyLiteral
    allowed_editor_ids: list[int] = Field(default_factory=list, max_length=200)
''')

write_file("backend/app/schemas/contact.py", '''"""Pydantic v2 DTO-схемы для модуля «Контакты»."""
from __future__ import annotations

from datetime import datetime
from typing import Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator


class ContactCreateIn(BaseModel):
    full_name: str = Field(..., min_length=2, max_length=150)
    phones: list[str] = Field(..., min_length=1, max_length=20)
    organization: Optional[str] = Field(default=None, max_length=200)
    department: Optional[str] = Field(default=None, max_length=200)

    @field_validator("phones")
    @classmethod
    def clean_phones(cls, v: list[str]) -> list[str]:
        cleaned = [p.strip() for p in v if p and p.strip()]
        if not cleaned:
            raise ValueError("Укажите хотя бы один контактный номер.")
        return cleaned


class ContactUpdateIn(BaseModel):
    full_name: Optional[str] = Field(default=None, min_length=2, max_length=150)
    phones: Optional[list[str]] = Field(default=None, min_length=1, max_length=20)
    organization: Optional[str] = Field(default=None, max_length=200)
    department: Optional[str] = Field(default=None, max_length=200)

    @field_validator("phones")
    @classmethod
    def clean_phones(cls, v: Optional[list[str]]) -> Optional[list[str]]:
        if v is None:
            return None
        cleaned = [p.strip() for p in v if p and p.strip()]
        if not cleaned:
            raise ValueError("Укажите хотя бы один контактный номер.")
        return cleaned


class ContactOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    full_name: str
    phones: list[str]
    organization: Optional[str] = None
    department: Optional[str] = None
    created_at: datetime
    updated_at: datetime
''')

write_file("backend/app/services/kb_service.py", '''"""Бизнес-логика модуля «База знаний» (Wiki)."""
from __future__ import annotations

from typing import Optional

from fastapi import HTTPException, status
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.sanitize import sanitize_rich_html, strip_html_to_text
from app.core.security import utc_now_naive
from app.db.models import KbEditPolicy, KbPage, KbPageRevision, RoleCode, User
from app.schemas.auth import UserShortOut
from app.schemas.kb import (
    KbPageAccessUpdateIn,
    KbPageCreateIn,
    KbPageDetailOut,
    KbPageUpdateIn,
    KbRevisionOut,
    KbSearchResultOut,
    KbTreeItemOut,
)

MAX_KB_DEPTH = 5


def _is_privileged(user: User) -> bool:
    return user.is_admin or (user.role is not None and user.role.code == RoleCode.MANAGER)


def _can_user_edit_page(page: KbPage, user: User) -> bool:
    if _is_privileged(user):
        return True
    policy = page.edit_policy.value if hasattr(page.edit_policy, "value") else str(page.edit_policy)
    if policy == KbEditPolicy.ALL.value:
        return True
    if policy == KbEditPolicy.PRIVILEGED.value:
        return False
    return any(u.id == user.id for u in (page.allowed_editors or []))


async def _validate_parent_and_depth(
    db: AsyncSession,
    parent_id: Optional[int],
    *,
    moving_page_id: Optional[int] = None,
) -> None:
    if parent_id is None:
        return
    if moving_page_id is not None and parent_id == moving_page_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя сделать страницу родителем самой себя.",
        )
    depth = 1
    curr_id: Optional[int] = parent_id
    visited: set[int] = set()
    while curr_id is not None:
        if curr_id in visited:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Обнаружен цикл в иерархии страниц.")
        if moving_page_id is not None and curr_id == moving_page_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя переместить страницу внутрь её собственной подстраницы.",
            )
        visited.add(curr_id)
        row = (await db.execute(select(KbPage.id, KbPage.parent_id).where(KbPage.id == curr_id))).first()
        if row is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Родительская страница не найдена.")
        depth += 1
        if depth > MAX_KB_DEPTH:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Превышена максимальная глубина вложенности ({MAX_KB_DEPTH} уровней).",
            )
        curr_id = row.parent_id


async def list_tree(db: AsyncSession) -> list[KbTreeItemOut]:
    rows = (
        await db.execute(
            select(KbPage.id, KbPage.parent_id, KbPage.title, KbPage.position, KbPage.edit_policy)
            .order_by(KbPage.position.asc(), KbPage.title.asc(), KbPage.id.asc())
        )
    ).all()
    children_counts: dict[int, int] = {}
    for r in rows:
        if r.parent_id is not None:
            children_counts[r.parent_id] = children_counts.get(r.parent_id, 0) + 1
    return [
        KbTreeItemOut(
            id=r.id,
            parent_id=r.parent_id,
            title=r.title,
            position=r.position,
            edit_policy=r.edit_policy.value if hasattr(r.edit_policy, "value") else str(r.edit_policy),  # type: ignore[arg-type]
            children_count=children_counts.get(r.id, 0),
        )
        for r in rows
    ]


async def search_pages(db: AsyncSession, q: str) -> list[KbSearchResultOut]:
    cleaned = q.strip()
    if not cleaned:
        return []
    pattern = f"%{cleaned}%"
    stmt = (
        select(KbPage)
        .where(or_(KbPage.title.ilike(pattern), KbPage.content.ilike(pattern)))
        .order_by(KbPage.updated_at.desc())
        .limit(30)
    )
    pages = list((await db.execute(stmt)).scalars().all())
    results: list[KbSearchResultOut] = []
    for p in pages:
        plain = " ".join(strip_html_to_text(p.content).split())
        snippet = plain[:160] + ("..." if len(plain) > 160 else "")
        results.append(
            KbSearchResultOut(
                id=p.id,
                parent_id=p.parent_id,
                title=p.title,
                snippet=snippet,
                updated_at=p.updated_at,
            )
        )
    return results


async def get_page_detail(db: AsyncSession, page_id: int, actor: User) -> KbPageDetailOut:
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(
            selectinload(KbPage.created_by),
            selectinload(KbPage.updated_by),
            selectinload(KbPage.allowed_editors),
        )
        .execution_options(populate_existing=True)
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")

    children_count = (
        await db.execute(select(func.count(KbPage.id)).where(KbPage.parent_id == page.id))
    ).scalar_one()
    can_edit = _can_user_edit_page(page, actor)
    can_delete = can_edit and children_count == 0
    policy = page.edit_policy.value if hasattr(page.edit_policy, "value") else str(page.edit_policy)

    return KbPageDetailOut(
        id=page.id,
        parent_id=page.parent_id,
        title=page.title,
        content=page.content,
        position=page.position,
        edit_policy=policy,  # type: ignore[arg-type]
        allowed_editors=[UserShortOut.model_validate(u) for u in page.allowed_editors],
        can_edit=can_edit,
        can_delete=can_delete,
        children_count=children_count,
        created_by=UserShortOut.model_validate(page.created_by),
        updated_by=UserShortOut.model_validate(page.updated_by),
        created_at=page.created_at,
        updated_at=page.updated_at,
    )


async def create_page(db: AsyncSession, payload: KbPageCreateIn, actor: User) -> KbPageDetailOut:
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Заголовок страницы не может быть пустым.")
    await _validate_parent_and_depth(db, payload.parent_id)
    clean_content = sanitize_rich_html(payload.content or "")

    max_pos = (
        await db.execute(
            select(func.max(KbPage.position)).where(
                KbPage.parent_id == payload.parent_id if payload.parent_id is not None else KbPage.parent_id.is_(None)
            )
        )
    ).scalar_one()

    page = KbPage(
        parent_id=payload.parent_id,
        title=clean_title,
        content=clean_content,
        position=(max_pos or 0) + 10,
        edit_policy=KbEditPolicy.ALL,
        created_by_id=actor.id,
        updated_by_id=actor.id,
    )
    db.add(page)
    await db.flush()
    db.add(KbPageRevision(page_id=page.id, edited_by_id=actor.id, edited_at=utc_now_naive()))
    await db.commit()
    return await get_page_detail(db, page.id, actor)


async def update_page(
    db: AsyncSession,
    page_id: int,
    payload: KbPageUpdateIn,
    actor: User,
) -> KbPageDetailOut:
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(selectinload(KbPage.allowed_editors))
        .with_for_update()
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")
    if not _can_user_edit_page(page, actor):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Редактирование этой страницы ограничено руководителем или администратором.",
        )

    fields_set = payload.model_fields_set
    if "title" in fields_set and payload.title is not None:
        clean_title = payload.title.strip()
        if not clean_title:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Заголовок не может быть пустым.")
        page.title = clean_title
    if "content" in fields_set and payload.content is not None:
        page.content = sanitize_rich_html(payload.content)
    if "parent_id" in fields_set and payload.parent_id != page.parent_id:
        await _validate_parent_and_depth(db, payload.parent_id, moving_page_id=page.id)
        page.parent_id = payload.parent_id

    page.updated_by_id = actor.id
    db.add(KbPageRevision(page_id=page.id, edited_by_id=actor.id, edited_at=utc_now_naive()))
    await db.commit()
    return await get_page_detail(db, page.id, actor)


async def update_page_access(
    db: AsyncSession,
    page_id: int,
    payload: KbPageAccessUpdateIn,
    actor: User,
) -> KbPageDetailOut:
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(selectinload(KbPage.allowed_editors))
        .with_for_update()
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")

    page.edit_policy = KbEditPolicy(payload.edit_policy)
    if page.edit_policy == KbEditPolicy.SPECIFIC:
        unique_ids = list(dict.fromkeys(payload.allowed_editor_ids))
        if unique_ids:
            editors = list(
                (await db.execute(select(User).where(User.id.in_(unique_ids), User.is_active.is_(True)))).scalars().all()
            )
            page.allowed_editors = editors
        else:
            page.allowed_editors = []
    else:
        page.allowed_editors = []

    await db.commit()
    return await get_page_detail(db, page.id, actor)


async def delete_page(db: AsyncSession, page_id: int, actor: User) -> None:
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(selectinload(KbPage.allowed_editors))
        .with_for_update()
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")
    if not _can_user_edit_page(page, actor):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Недостаточно прав для удаления этой страницы.",
        )
    children_count = (
        await db.execute(select(func.count(KbPage.id)).where(KbPage.parent_id == page.id))
    ).scalar_one()
    if children_count > 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Нельзя удалить страницу, пока у неё есть подстраницы ({children_count}). Сначала удалите или перенесите их.",
        )
    await db.delete(page)
    await db.commit()


async def list_page_history(db: AsyncSession, page_id: int) -> list[KbRevisionOut]:
    exists = await db.get(KbPage, page_id)
    if exists is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")
    stmt = (
        select(KbPageRevision)
        .where(KbPageRevision.page_id == page_id)
        .options(selectinload(KbPageRevision.edited_by))
        .order_by(KbPageRevision.edited_at.desc(), KbPageRevision.id.desc())
        .limit(100)
    )
    rows = list((await db.execute(stmt)).scalars().all())
    return [
        KbRevisionOut(
            id=r.id,
            edited_by=UserShortOut.model_validate(r.edited_by),
            edited_at=r.edited_at,
        )
        for r in rows
    ]
''')

write_file("backend/app/services/contact_service.py", '''"""Бизнес-логика модуля «Контакты»."""
from __future__ import annotations

from typing import Optional

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import Contact, User
from app.schemas.contact import ContactCreateIn, ContactOut, ContactUpdateIn


async def list_contacts(db: AsyncSession, *, q: Optional[str] = None) -> list[ContactOut]:
    stmt = select(Contact).order_by(Contact.full_name.asc(), Contact.id.asc())
    rows = list((await db.execute(stmt)).scalars().all())
    if q and q.strip():
        needle = q.strip().lower()
        filtered: list[Contact] = []
        for c in rows:
            haystack = " ".join(
                [
                    c.full_name or "",
                    c.organization or "",
                    c.department or "",
                    " ".join(str(p) for p in (c.phones or [])),
                ]
            ).lower()
            if needle in haystack:
                filtered.append(c)
        rows = filtered
    return [ContactOut.model_validate(c) for c in rows]


async def create_contact(db: AsyncSession, payload: ContactCreateIn, actor: User) -> ContactOut:
    clean_name = payload.full_name.strip()
    if not clean_name:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Укажите фамилию и инициалы.")
    contact = Contact(
        full_name=clean_name,
        phones=payload.phones,
        organization=(payload.organization or "").strip() or None,
        department=(payload.department or "").strip() or None,
        created_by_id=actor.id,
    )
    db.add(contact)
    await db.commit()
    await db.refresh(contact)
    return ContactOut.model_validate(contact)


async def update_contact(db: AsyncSession, contact_id: int, payload: ContactUpdateIn) -> ContactOut:
    contact = await db.get(Contact, contact_id)
    if contact is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Контакт не найден.")
    fields_set = payload.model_fields_set
    if "full_name" in fields_set and payload.full_name is not None:
        clean_name = payload.full_name.strip()
        if not clean_name:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Укажите фамилию и инициалы.")
        contact.full_name = clean_name
    if "phones" in fields_set and payload.phones is not None:
        contact.phones = payload.phones
    if "organization" in fields_set:
        contact.organization = (payload.organization or "").strip() or None
    if "department" in fields_set:
        contact.department = (payload.department or "").strip() or None
    await db.commit()
    await db.refresh(contact)
    return ContactOut.model_validate(contact)


async def delete_contact(db: AsyncSession, contact_id: int) -> None:
    contact = await db.get(Contact, contact_id)
    if contact is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Контакт не найден.")
    await db.delete(contact)
    await db.commit()
''')

write_file("backend/app/api/v1/kb.py", '''"""Эндпоинты модуля «База знаний» (/api/v1/kb)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_kb_module_enabled, require_manager_or_admin
from app.db.models import User
from app.db.session import get_db
from app.schemas.kb import (
    KbPageAccessUpdateIn,
    KbPageCreateIn,
    KbPageDetailOut,
    KbPageUpdateIn,
    KbRevisionOut,
    KbSearchResultOut,
    KbTreeItemOut,
)
from app.services import kb_service

router = APIRouter(
    prefix="/kb",
    tags=["База знаний"],
    dependencies=[Depends(require_kb_module_enabled)],
)


@router.get("/tree", response_model=list[KbTreeItemOut], summary="Дерево страниц базы знаний")
async def get_kb_tree(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KbTreeItemOut]:
    return await kb_service.list_tree(db)


@router.get("/search", response_model=list[KbSearchResultOut], summary="Поиск по базе знаний")
async def search_kb(
    q: str = Query(default="", max_length=120),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KbSearchResultOut]:
    return await kb_service.search_pages(db, q)


@router.get("/pages/{page_id}", response_model=KbPageDetailOut, summary="Получить страницу базы знаний")
async def get_kb_page(
    page_id: int,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.get_page_detail(db, page_id, actor)


@router.post("/pages", response_model=KbPageDetailOut, status_code=status.HTTP_201_CREATED, summary="Создать страницу")
async def create_kb_page(
    payload: KbPageCreateIn,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.create_page(db, payload, actor)


@router.patch("/pages/{page_id}", response_model=KbPageDetailOut, summary="Редактировать / перенести страницу")
async def update_kb_page(
    page_id: int,
    payload: KbPageUpdateIn,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.update_page(db, page_id, payload, actor)


@router.put("/pages/{page_id}/access", response_model=KbPageDetailOut, summary="[Рук/Админ] Настроить права на правку")
async def update_kb_page_access(
    page_id: int,
    payload: KbPageAccessUpdateIn,
    actor: User = Depends(require_manager_or_admin),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.update_page_access(db, page_id, payload, actor)


@router.delete("/pages/{page_id}", status_code=status.HTTP_204_NO_CONTENT, summary="Удалить страницу (если нет подстраниц)")
async def delete_kb_page(
    page_id: int,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kb_service.delete_page(db, page_id, actor)


@router.get("/pages/{page_id}/history", response_model=list[KbRevisionOut], summary="История правок (кто и когда)")
async def get_kb_page_history(
    page_id: int,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KbRevisionOut]:
    return await kb_service.list_page_history(db, page_id)
''')

write_file("backend/app/api/v1/contacts.py", '''"""Эндпоинты модуля «Контакты» (/api/v1/contacts)."""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_contacts_module_enabled
from app.db.models import User
from app.db.session import get_db
from app.schemas.contact import ContactCreateIn, ContactOut, ContactUpdateIn
from app.services import contact_service

router = APIRouter(
    prefix="/contacts",
    tags=["Контакты"],
    dependencies=[Depends(require_contacts_module_enabled)],
)


@router.get("", response_model=list[ContactOut], summary="Список и поиск контактов")
async def list_contacts(
    q: Optional[str] = Query(default=None, max_length=120),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[ContactOut]:
    return await contact_service.list_contacts(db, q=q)


@router.post("", response_model=ContactOut, status_code=status.HTTP_201_CREATED, summary="Добавить контакт")
async def create_contact(
    payload: ContactCreateIn,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ContactOut:
    return await contact_service.create_contact(db, payload, actor)


@router.patch("/{contact_id}", response_model=ContactOut, summary="Редактировать контакт")
async def update_contact(
    contact_id: int,
    payload: ContactUpdateIn,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ContactOut:
    return await contact_service.update_contact(db, contact_id, payload)


@router.delete("/{contact_id}", status_code=status.HTTP_204_NO_CONTENT, summary="Удалить контакт")
async def delete_contact(
    contact_id: int,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await contact_service.delete_contact(db, contact_id)
''')

# =============================================================================
# 2. Обновление существующих файлов Backend
# =============================================================================
replace_exact(
    "backend/app/db/models.py",
    '''class RecurringScheduleType(enum.StrEnum):
    DAILY = "daily"
    WEEKLY = "weekly"
    MONTHLY = "monthly"
    INTERVAL_DAYS = "interval_days"''',
    '''class RecurringScheduleType(enum.StrEnum):
    DAILY = "daily"
    WEEKLY = "weekly"
    MONTHLY = "monthly"
    INTERVAL_DAYS = "interval_days"


class KbEditPolicy(enum.StrEnum):
    ALL = "all"
    PRIVILEGED = "privileged"
    SPECIFIC = "specific"''',
)
replace_exact(
    "backend/app/db/models.py",
    '''    run_time: Mapped[str] = mapped_column(String(5), nullable=False, default="09:00", server_default="09:00")
    deadline_offset_hours: Mapped[int] = mapped_column(Integer, nullable=False, default=24, server_default="24")''',
    '''    deadline_offset_days: Mapped[int] = mapped_column(Integer, nullable=False, default=1, server_default="1")''',
)
replace_exact(
    "backend/app/db/models.py",
    '''    task_type: Mapped[TaskType] = relationship("TaskType")
    assignee: Mapped[Optional[User]] = relationship("User", foreign_keys=[assignee_id])
    column: Mapped[Optional[TaskStatus]] = relationship("TaskStatus")
    created_by: Mapped[User] = relationship("User", foreign_keys=[created_by_id])''',
    '''    task_type: Mapped[TaskType] = relationship("TaskType")
    assignee: Mapped[Optional[User]] = relationship("User", foreign_keys=[assignee_id])
    column: Mapped[Optional[TaskStatus]] = relationship("TaskStatus")
    created_by: Mapped[User] = relationship("User", foreign_keys=[created_by_id])


kb_page_editors = Table(
    "kb_page_editors",
    Base.metadata,
    Column("page_id", Integer, ForeignKey("kb_pages.id", ondelete="CASCADE"), primary_key=True),
    Column("user_id", Integer, ForeignKey("users.id", ondelete="CASCADE"), primary_key=True),
    **MYSQL_TABLE_KWARGS,
)


class KbPage(Base, TimestampMixin):
    """Страница базы знаний (иерархическая Wiki без комментариев и вложений)."""
    __tablename__ = "kb_pages"
    __table_args__ = (
        Index("ix_kb_pages_parent_id", "parent_id"),
        Index("ix_kb_pages_position", "position"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    parent_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("kb_pages.id", ondelete="RESTRICT"), nullable=True
    )
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    content: Mapped[str] = mapped_column(Text, nullable=False, default="")
    position: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    edit_policy: Mapped[KbEditPolicy] = mapped_column(
        SAEnum(KbEditPolicy, native_enum=False, length=32, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=KbEditPolicy.ALL,
        server_default=KbEditPolicy.ALL.value,
    )
    created_by_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False)
    updated_by_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False)

    created_by: Mapped[User] = relationship("User", foreign_keys=[created_by_id])
    updated_by: Mapped[User] = relationship("User", foreign_keys=[updated_by_id])
    allowed_editors: Mapped[list[User]] = relationship("User", secondary=kb_page_editors)


class KbPageRevision(Base):
    """Факт правки страницы базы знаний (только кто и когда)."""
    __tablename__ = "kb_page_revisions"
    __table_args__ = (
        Index("ix_kb_page_revisions_page_id_edited_at", "page_id", "edited_at"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    page_id: Mapped[int] = mapped_column(Integer, ForeignKey("kb_pages.id", ondelete="CASCADE"), nullable=False)
    edited_by_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False)
    edited_at: Mapped[datetime] = mapped_column(DateTime, nullable=False, server_default=func.now())

    edited_by: Mapped[User] = relationship("User")


class Contact(Base, TimestampMixin):
    """Запись справочника контактов."""
    __tablename__ = "contacts"
    __table_args__ = (
        Index("ix_contacts_full_name", "full_name"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    full_name: Mapped[str] = mapped_column(String(150), nullable=False)
    phones: Mapped[list[str]] = mapped_column(JSON, nullable=False)
    organization: Mapped[Optional[str]] = mapped_column(String(200), nullable=True)
    department: Mapped[Optional[str]] = mapped_column(String(200), nullable=True)
    created_by_id: Mapped[Optional[int]] = mapped_column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)''',
)

# seed.py: добавить дефолты kb_module_enabled и contacts_module_enabled
replace_exact(
    "backend/app/db/seed.py",
    '''    duty_flag = await session.get(AppSetting, "duty_module_enabled")
    if duty_flag is None:
        session.add(AppSetting(key="duty_module_enabled", value="true"))
        logger.info("Создана настройка по умолчанию: duty_module_enabled='true'")''',
    '''    for flag_key in ("duty_module_enabled", "kb_module_enabled", "contacts_module_enabled"):
        if await session.get(AppSetting, flag_key) is None:
            session.add(AppSetting(key=flag_key, value="true"))
            logger.info("Создана настройка по умолчанию: %s='true'", flag_key)''',
)

# rbac.py: добавить guards для kb и contacts
replace_exact(
    "backend/app/core/rbac.py",
    "from app.services.app_settings_service import is_duty_module_enabled",
    "from app.services.app_settings_service import (\n    is_contacts_module_enabled,\n    is_duty_module_enabled,\n    is_kb_module_enabled,\n)",
)
replace_exact(
    "backend/app/core/rbac.py",
    '''async def require_duty_module_enabled(db: AsyncSession = Depends(get_db)) -> None:
    """Guard: блокирует доступ к API модуля «Дежурства», если модуль отключён администратором."""
    if not await is_duty_module_enabled(db):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Модуль «Дежурства» отключён администратором в настройках системы.",
        )''',
    '''async def require_duty_module_enabled(db: AsyncSession = Depends(get_db)) -> None:
    if not await is_duty_module_enabled(db):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Модуль «Дежурства» отключён администратором в настройках системы.",
        )


async def require_kb_module_enabled(db: AsyncSession = Depends(get_db)) -> None:
    if not await is_kb_module_enabled(db):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Модуль «База знаний» отключён администратором в настройках системы.",
        )


async def require_contacts_module_enabled(db: AsyncSession = Depends(get_db)) -> None:
    if not await is_contacts_module_enabled(db):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Модуль «Контакты» отключён администратором в настройках системы.",
        )''',
)

# app_settings.py: поддержка всех 3 флагов
write_file("backend/app/api/v1/app_settings.py", '''"""Эндпоинты общих настроек интерфейса и подключаемых модулей."""
from __future__ import annotations

import re
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import require_admin
from app.db.models import AppSetting, User
from app.db.session import get_db
from app.services.app_settings_service import get_all_module_flags, set_module_flags

router = APIRouter(prefix="/settings", tags=["Настройки"])

DEFAULT_APP_TITLE = "Таск-менеджер"
_CTRL_CHARS_RE = re.compile(r"[\\x00-\\x1f\\x7f]")


class BrandingOut(BaseModel):
    app_title: str
    duty_module_enabled: bool = True
    kb_module_enabled: bool = True
    contacts_module_enabled: bool = True


class BrandingUpdateIn(BaseModel):
    app_title: str = Field(..., min_length=1, max_length=80)


class ModulesSettingsOut(BaseModel):
    duty_module_enabled: bool
    kb_module_enabled: bool
    contacts_module_enabled: bool


class ModulesSettingsUpdateIn(BaseModel):
    duty_module_enabled: Optional[bool] = None
    kb_module_enabled: Optional[bool] = None
    contacts_module_enabled: Optional[bool] = None


@router.get("/branding", response_model=BrandingOut, summary="Получить название приложения и активные модули")
async def get_branding(db: AsyncSession = Depends(get_db)) -> BrandingOut:
    row = await db.get(AppSetting, "app_title")
    title = row.value.strip() if row and row.value.strip() else DEFAULT_APP_TITLE
    flags = await get_all_module_flags(db)
    return BrandingOut(app_title=title, **flags)


@router.put("/branding", response_model=BrandingOut, summary="[Админ] Изменить название приложения")
async def update_branding(
    payload: BrandingUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> BrandingOut:
    clean_title = _CTRL_CHARS_RE.sub("", payload.app_title).strip()
    if not clean_title:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Название приложения не может быть пустым.",
        )
    row = await db.get(AppSetting, "app_title")
    if row is None:
        db.add(AppSetting(key="app_title", value=clean_title))
    else:
        row.value = clean_title
    await db.commit()
    flags = await get_all_module_flags(db)
    return BrandingOut(app_title=clean_title, **flags)


@router.get("/modules", response_model=ModulesSettingsOut, summary="Получить состояние подключаемых модулей")
async def get_modules_settings(db: AsyncSession = Depends(get_db)) -> ModulesSettingsOut:
    return ModulesSettingsOut(**(await get_all_module_flags(db)))


@router.put("/modules", response_model=ModulesSettingsOut, summary="[Админ] Включить или отключить модули системы")
async def update_modules_settings(
    payload: ModulesSettingsUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> ModulesSettingsOut:
    flags = await set_module_flags(
        db,
        duty_module_enabled=payload.duty_module_enabled,
        kb_module_enabled=payload.kb_module_enabled,
        contacts_module_enabled=payload.contacts_module_enabled,
    )
    return ModulesSettingsOut(**flags)
''')

# Упрощение recurring: schemas/recurring.py и services/recurring_service.py (только дни, без run_time)
write_file("backend/app/schemas/recurring.py", '''"""Pydantic v2 DTO-схемы для автоматических повторяющихся задач (только дни, без времени запуска)."""
from __future__ import annotations

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.db.models import TaskPriority
from app.schemas.auth import UserShortOut
from app.schemas.task import KanbanColumnOut, TaskTypeOut

RecurringScheduleTypeLiteral = Literal["daily", "weekly", "monthly", "interval_days"]


class RecurringRuleCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: str = Field(..., min_length=1)
    task_type_id: int
    priority: TaskPriority = TaskPriority.MEDIUM
    assignee_id: Optional[int] = None
    assign_to_current_duty: bool = False
    column_id: Optional[int] = None
    tags: list[int] = Field(default_factory=list, max_length=30)
    checklist_template: list[str] = Field(default_factory=list, max_length=50)
    schedule_type: RecurringScheduleTypeLiteral = "daily"
    interval_value: int = Field(default=1, ge=1, le=365)
    days_of_week: Optional[list[int]] = None
    day_of_month: Optional[int] = Field(default=None, ge=1, le=31)
    deadline_offset_days: int = Field(default=1, ge=1, le=365)
    is_active: bool = True

    @model_validator(mode="after")
    def validate_schedule(self) -> "RecurringRuleCreateIn":
        if self.schedule_type == "weekly":
            days = sorted({d for d in (self.days_of_week or []) if 0 <= d <= 6})
            if not days:
                raise ValueError("Для еженедельного расписания выберите хотя бы один день недели.")
            self.days_of_week = days
        elif self.schedule_type == "monthly":
            if self.day_of_month is None:
                self.day_of_month = 1
        return self


class RecurringRuleUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    description: Optional[str] = Field(default=None, min_length=1)
    task_type_id: Optional[int] = None
    priority: Optional[TaskPriority] = None
    assignee_id: Optional[int] = None
    assign_to_current_duty: Optional[bool] = None
    column_id: Optional[int] = None
    tags: Optional[list[int]] = Field(default=None, max_length=30)
    checklist_template: Optional[list[str]] = Field(default=None, max_length=50)
    schedule_type: Optional[RecurringScheduleTypeLiteral] = None
    interval_value: Optional[int] = Field(default=None, ge=1, le=365)
    days_of_week: Optional[list[int]] = None
    day_of_month: Optional[int] = Field(default=None, ge=1, le=31)
    deadline_offset_days: Optional[int] = Field(default=None, ge=1, le=365)
    is_active: Optional[bool] = None


class RecurringRuleOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    title: str
    description: str
    task_type: TaskTypeOut
    priority: TaskPriority
    assignee: Optional[UserShortOut] = None
    assign_to_current_duty: bool
    column: Optional[KanbanColumnOut] = None
    tags: list[int]
    checklist_template: list[str]
    schedule_type: RecurringScheduleTypeLiteral
    interval_value: int
    days_of_week: Optional[list[int]] = None
    day_of_month: Optional[int] = None
    deadline_offset_days: int
    is_active: bool
    next_run_at: Optional[datetime] = None
    last_run_at: Optional[datetime] = None
    created_by: UserShortOut
    created_at: datetime
    updated_at: datetime
''')

write_file("backend/app/services/recurring_service.py", '''"""Сервис автоматических повторяющихся задач (только дни, без времени запуска)."""
from __future__ import annotations

import calendar
import logging
from datetime import datetime, time, timedelta
from typing import Optional

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.sanitize import sanitize_rich_html, strip_html_to_text
from app.core.security import utc_now_naive
from app.db.models import (
    RecurringScheduleType,
    RecurringTaskRule,
    SystemStatusCode,
    Tag,
    Task,
    TaskChecklistItem,
    TaskStatus,
    TaskType,
    User,
)
from app.schemas.auth import UserShortOut
from app.schemas.recurring import RecurringRuleCreateIn, RecurringRuleOut, RecurringRuleUpdateIn
from app.schemas.task import KanbanColumnOut, TaskDetailOut, TaskTypeOut
from app.services import duty_service, task_service
from app.services.app_settings_service import is_duty_module_enabled

logger = logging.getLogger("app.recurring")


def calculate_next_run_at(
    *,
    schedule_type: RecurringScheduleType | str,
    interval_value: int = 1,
    days_of_week: Optional[list[int]] = None,
    day_of_month: Optional[int] = None,
    after_dt: Optional[datetime] = None,
    from_last_run: bool = False,
) -> datetime:
    """Рассчитывает следующую календарную дату запуска (00:00:00 UTC)."""
    base_date = (after_dt or utc_now_naive()).date()
    stype = schedule_type.value if hasattr(schedule_type, "value") else str(schedule_type)

    if stype == RecurringScheduleType.DAILY.value:
        next_d = base_date + timedelta(days=1)
        return datetime.combine(next_d, time.min)

    if stype == RecurringScheduleType.INTERVAL_DAYS.value:
        step = max(1, int(interval_value or 1))
        next_d = base_date + timedelta(days=step)
        return datetime.combine(next_d, time.min)

    if stype == RecurringScheduleType.WEEKLY.value:
        valid_days = sorted({int(d) for d in (days_of_week or []) if 0 <= int(d) <= 6})
        if not valid_days:
            valid_days = [0]
        for offset in range(1, 8):
            d = base_date + timedelta(days=offset)
            if d.weekday() in valid_days:
                return datetime.combine(d, time.min)
        return datetime.combine(base_date + timedelta(days=7), time.min)

    if stype == RecurringScheduleType.MONTHLY.value:
        target_day = max(1, min(31, int(day_of_month or 1)))
        year, month = base_date.year, base_date.month
        for _ in range(0, 14):
            last_dom = calendar.monthrange(year, month)[1]
            day = min(target_day, last_dom)
            cand = datetime(year, month, day, 0, 0)
            if cand.date() > base_date:
                return cand
            month += 1
            if month > 12:
                month = 1
                year += 1
        return datetime.combine(base_date + timedelta(days=30), time.min)

    return datetime.combine(base_date + timedelta(days=1), time.min)


def _rule_options():
    return (
        selectinload(RecurringTaskRule.task_type),
        selectinload(RecurringTaskRule.assignee),
        selectinload(RecurringTaskRule.column),
        selectinload(RecurringTaskRule.created_by),
    )


def _map_rule_out(rule: RecurringTaskRule) -> RecurringRuleOut:
    stype = rule.schedule_type.value if hasattr(rule.schedule_type, "value") else str(rule.schedule_type)
    return RecurringRuleOut(
        id=rule.id,
        title=rule.title,
        description=rule.description,
        task_type=TaskTypeOut.model_validate(rule.task_type),
        priority=rule.priority,
        assignee=UserShortOut.model_validate(rule.assignee) if rule.assignee else None,
        assign_to_current_duty=rule.assign_to_current_duty,
        column=KanbanColumnOut.model_validate(rule.column) if rule.column else None,
        tags=[int(t) for t in (rule.tags or [])],
        checklist_template=[str(c) for c in (rule.checklist_template or [])],
        schedule_type=stype,  # type: ignore[arg-type]
        interval_value=rule.interval_value,
        days_of_week=[int(d) for d in rule.days_of_week] if rule.days_of_week is not None else None,
        day_of_month=rule.day_of_month,
        deadline_offset_days=rule.deadline_offset_days,
        is_active=rule.is_active,
        next_run_at=rule.next_run_at,
        last_run_at=rule.last_run_at,
        created_by=UserShortOut.model_validate(rule.created_by),
        created_at=rule.created_at,
        updated_at=rule.updated_at,
    )


async def list_rules(db: AsyncSession) -> list[RecurringRuleOut]:
    stmt = (
        select(RecurringTaskRule)
        .options(*_rule_options())
        .order_by(RecurringTaskRule.is_active.desc(), RecurringTaskRule.next_run_at.asc(), RecurringTaskRule.id.desc())
    )
    rows = list((await db.execute(stmt)).scalars().all())
    return [_map_rule_out(r) for r in rows]


async def get_rule_out(db: AsyncSession, rule_id: int) -> RecurringRuleOut:
    stmt = (
        select(RecurringTaskRule)
        .where(RecurringTaskRule.id == rule_id)
        .options(*_rule_options())
        .execution_options(populate_existing=True)
    )
    rule = (await db.execute(stmt)).scalar_one_or_none()
    if rule is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Правило повторения не найдено.")
    return _map_rule_out(rule)


async def create_rule(db: AsyncSession, payload: RecurringRuleCreateIn, actor: User) -> RecurringRuleOut:
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Название правила не может быть пустым.")
    clean_desc = sanitize_rich_html(payload.description)
    if not strip_html_to_text(clean_desc).strip():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Описание задачи не может быть пустым.")

    task_type = await db.get(TaskType, payload.task_type_id)
    if task_type is None or not task_type.is_active:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Тип задачи не найден или неактивен.")
    if payload.assignee_id is not None:
        assignee = await db.get(User, payload.assignee_id)
        if assignee is None or not assignee.is_active:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Исполнитель не найден или деактивирован.")
    if payload.column_id is not None:
        if await db.get(TaskStatus, payload.column_id) is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Указанная колонка не найдена.")

    clean_checklist = [item.strip()[:255] for item in payload.checklist_template if item.strip()]
    clean_tags = list(dict.fromkeys(int(t) for t in payload.tags))
    next_run = (
        calculate_next_run_at(
            schedule_type=payload.schedule_type,
            interval_value=payload.interval_value,
            days_of_week=payload.days_of_week,
            day_of_month=payload.day_of_month,
            after_dt=utc_now_naive(),
        )
        if payload.is_active
        else None
    )

    rule = RecurringTaskRule(
        title=clean_title,
        description=clean_desc,
        task_type_id=task_type.id,
        priority=payload.priority,
        assignee_id=payload.assignee_id,
        assign_to_current_duty=payload.assign_to_current_duty,
        column_id=payload.column_id,
        tags=clean_tags,
        checklist_template=clean_checklist,
        schedule_type=RecurringScheduleType(payload.schedule_type),
        interval_value=payload.interval_value,
        days_of_week=payload.days_of_week,
        day_of_month=payload.day_of_month,
        deadline_offset_days=payload.deadline_offset_days,
        is_active=payload.is_active,
        next_run_at=next_run,
        created_by_id=actor.id,
    )
    db.add(rule)
    await db.commit()
    return await get_rule_out(db, rule.id)


async def update_rule(db: AsyncSession, rule_id: int, payload: RecurringRuleUpdateIn) -> RecurringRuleOut:
    rule = (
        await db.execute(select(RecurringTaskRule).where(RecurringTaskRule.id == rule_id).with_for_update())
    ).scalar_one_or_none()
    if rule is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Правило повторения не найдено.")

    fields_set = payload.model_fields_set
    if "title" in fields_set and payload.title is not None:
        clean_title = payload.title.strip()
        if not clean_title:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Название не может быть пустым.")
        rule.title = clean_title
    if "description" in fields_set and payload.description is not None:
        clean_desc = sanitize_rich_html(payload.description)
        if not strip_html_to_text(clean_desc).strip():
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Описание не может быть пустым.")
        rule.description = clean_desc
    if "task_type_id" in fields_set and payload.task_type_id is not None:
        tt = await db.get(TaskType, payload.task_type_id)
        if tt is None or not tt.is_active:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Тип задачи не найден или неактивен.")
        rule.task_type_id = tt.id
    if "priority" in fields_set and payload.priority is not None:
        rule.priority = payload.priority
    if "assignee_id" in fields_set:
        if payload.assignee_id is not None:
            assignee = await db.get(User, payload.assignee_id)
            if assignee is None or not assignee.is_active:
                raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Исполнитель не найден или деактивирован.")
        rule.assignee_id = payload.assignee_id
    if "assign_to_current_duty" in fields_set and payload.assign_to_current_duty is not None:
        rule.assign_to_current_duty = payload.assign_to_current_duty
    if "column_id" in fields_set:
        if payload.column_id is not None and await db.get(TaskStatus, payload.column_id) is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Колонка не найдена.")
        rule.column_id = payload.column_id
    if "tags" in fields_set and payload.tags is not None:
        rule.tags = list(dict.fromkeys(int(t) for t in payload.tags))
    if "checklist_template" in fields_set and payload.checklist_template is not None:
        rule.checklist_template = [item.strip()[:255] for item in payload.checklist_template if item.strip()]
    if "schedule_type" in fields_set and payload.schedule_type is not None:
        rule.schedule_type = RecurringScheduleType(payload.schedule_type)
    if "interval_value" in fields_set and payload.interval_value is not None:
        rule.interval_value = payload.interval_value
    if "days_of_week" in fields_set:
        rule.days_of_week = sorted({int(d) for d in (payload.days_of_week or []) if 0 <= int(d) <= 6}) or None
    if "day_of_month" in fields_set:
        rule.day_of_month = payload.day_of_month
    if "deadline_offset_days" in fields_set and payload.deadline_offset_days is not None:
        rule.deadline_offset_days = payload.deadline_offset_days
    if "is_active" in fields_set and payload.is_active is not None:
        rule.is_active = payload.is_active

    if rule.schedule_type == RecurringScheduleType.WEEKLY and not rule.days_of_week:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Для еженедельного расписания выберите хотя бы один день недели.",
        )

    schedule_changed = bool(
        fields_set & {"schedule_type", "interval_value", "days_of_week", "day_of_month", "is_active"}
    )
    if not rule.is_active:
        rule.next_run_at = None
    elif schedule_changed or rule.next_run_at is None:
        rule.next_run_at = calculate_next_run_at(
            schedule_type=rule.schedule_type,
            interval_value=rule.interval_value,
            days_of_week=rule.days_of_week,
            day_of_month=rule.day_of_month,
            after_dt=utc_now_naive(),
        )

    await db.commit()
    return await get_rule_out(db, rule.id)


async def delete_rule(db: AsyncSession, rule_id: int) -> None:
    rule = await db.get(RecurringTaskRule, rule_id)
    if rule is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Правило повторения не найдено.")
    await db.delete(rule)
    await db.commit()


async def _create_task_from_rule(db: AsyncSession, rule: RecurringTaskRule, now: datetime) -> Task:
    resolved_assignee_id: Optional[int] = None
    is_duty_task = False

    if rule.assign_to_current_duty and await is_duty_module_enabled(db):
        current_duty_id = await duty_service.get_current_duty_user_id(db)
        if current_duty_id is not None:
            duty_user = await db.get(User, current_duty_id)
            if duty_user is not None and duty_user.is_active:
                resolved_assignee_id = duty_user.id
                is_duty_task = True

    if resolved_assignee_id is None and rule.assignee_id is not None:
        fallback = await db.get(User, rule.assignee_id)
        if fallback is not None and fallback.is_active:
            resolved_assignee_id = fallback.id

    target_status: Optional[TaskStatus] = None
    if rule.column_id is not None:
        target_status = await db.get(TaskStatus, rule.column_id)
    if target_status is None:
        target_status = (
            await db.execute(select(TaskStatus).where(TaskStatus.code == SystemStatusCode.NEW.value))
        ).scalar_one_or_none()
    if target_status is None:
        target_status = (
            await db.execute(select(TaskStatus).order_by(TaskStatus.position.asc()).limit(1))
        ).scalar_one_or_none()
    if target_status is None:
        raise RuntimeError("Не найден целевой статус (колонка) для создания повторяющейся задачи.")

    tag_ids = [int(t) for t in (rule.tags or [])]
    tags = list((await db.execute(select(Tag).where(Tag.id.in_(tag_ids)))).scalars().all()) if tag_ids else []
    max_order = (
        await db.execute(select(func.max(Task.board_order)).where(Task.status_id == target_status.id))
    ).scalar_one()

    deadline_date = (now + timedelta(days=max(1, int(rule.deadline_offset_days or 1)))).date()
    task = Task(
        title=rule.title,
        description=rule.description,
        author_id=rule.created_by_id,
        assignee_id=resolved_assignee_id,
        is_duty_task=is_duty_task,
        recurring_rule_id=rule.id,
        priority=rule.priority,
        task_type_id=rule.task_type_id,
        status_id=target_status.id,
        deadline=deadline_date,
        board_order=(max_order or 0) + 10,
        closed_at=now if target_status.is_closed else None,
        closed_by_id=rule.created_by_id if target_status.is_closed else None,
        tags=tags,
    )
    db.add(task)
    await db.flush()

    for idx, item_title in enumerate(rule.checklist_template or [], start=1):
        clean_item = str(item_title).strip()
        if clean_item:
            db.add(
                TaskChecklistItem(
                    task_id=task.id,
                    title=clean_item[:255],
                    is_completed=False,
                    position=idx * 10,
                )
            )
    return task


async def run_rule_now(db: AsyncSession, rule_id: int) -> TaskDetailOut:
    rule = (
        await db.execute(select(RecurringTaskRule).where(RecurringTaskRule.id == rule_id).with_for_update())
    ).scalar_one_or_none()
    if rule is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Правило повторения не найдено.")

    now = utc_now_naive()
    task = await _create_task_from_rule(db, rule, now)
    rule.last_run_at = now
    if rule.is_active and rule.next_run_at is None:
        rule.next_run_at = calculate_next_run_at(
            schedule_type=rule.schedule_type,
            interval_value=rule.interval_value,
            days_of_week=rule.days_of_week,
            day_of_month=rule.day_of_month,
            after_dt=now,
            from_last_run=True,
        )
    await db.commit()
    return await task_service.get_task_detail(db, task.id)


async def process_due_rules(db: AsyncSession) -> int:
    now = utc_now_naive()
    due_ids = list(
        (
            await db.execute(
                select(RecurringTaskRule.id).where(
                    RecurringTaskRule.is_active.is_(True),
                    RecurringTaskRule.next_run_at.is_not(None),
                    RecurringTaskRule.next_run_at <= now,
                )
            )
        ).scalars().all()
    )
    created_count = 0
    for rid in due_ids:
        try:
            rule = (
                await db.execute(
                    select(RecurringTaskRule).where(RecurringTaskRule.id == rid).with_for_update(skip_locked=True)
                )
            ).scalar_one_or_none()
            if rule is None or not rule.is_active or rule.next_run_at is None or rule.next_run_at > now:
                continue

            await _create_task_from_rule(db, rule, now)
            rule.last_run_at = now
            rule.next_run_at = calculate_next_run_at(
                schedule_type=rule.schedule_type,
                interval_value=rule.interval_value,
                days_of_week=rule.days_of_week,
                day_of_month=rule.day_of_month,
                after_dt=now,
                from_last_run=True,
            )
            await db.commit()
            created_count += 1
        except Exception:
            await db.rollback()
            logger.exception("Ошибка при генерации повторяющейся задачи по правилу id=%s", rid)
    return created_count
''')

# router.py: подключить kb и contacts
replace_exact(
    "backend/app/api/v1/router.py",
    "from app.api.v1 import analytics, app_settings, auth, calendar, duty, kanban, recurring, task_types, tasks, users",
    "from app.api.v1 import analytics, app_settings, auth, calendar, contacts, duty, kanban, kb, recurring, task_types, tasks, users",
)
replace_exact(
    "backend/app/api/v1/router.py",
    "api_router.include_router(recurring.router)",
    "api_router.include_router(recurring.router)\napi_router.include_router(kb.router)\napi_router.include_router(contacts.router)",
)

# =============================================================================
# 3. Frontend: типы, API, BrandingContext, SettingsPage, Sidebar, App, Recurring
# =============================================================================
replace_exact(
    "frontend/src/types/index.ts",
    """  run_time: string;
  deadline_offset_hours: number;
  is_active: boolean;""",
    """  deadline_offset_days: number;
  is_active: boolean;""",
)
replace_exact(
    "frontend/src/types/index.ts",
    """  run_time: string;
  deadline_offset_hours: number;
  is_active?: boolean;
}

export type RecurringTaskRuleUpdateRequest = Partial<RecurringTaskRuleCreateRequest>;""",
    """  deadline_offset_days: number;
  is_active?: boolean;
}

export type RecurringTaskRuleUpdateRequest = Partial<RecurringTaskRuleCreateRequest>;

// =============================================================================
// База знаний (Wiki) и Контакты
// =============================================================================
export type KbEditPolicy = 'all' | 'privileged' | 'specific';

export interface KbTreeItem {
  id: number;
  parent_id: number | null;
  title: string;
  position: number;
  edit_policy: KbEditPolicy;
  children_count: number;
}

export interface KbSearchResult {
  id: number;
  parent_id: number | null;
  title: string;
  snippet: string;
  updated_at: string;
}

export interface KbRevision {
  id: number;
  edited_by: UserShort;
  edited_at: string;
}

export interface KbPageDetail {
  id: number;
  parent_id: number | null;
  title: string;
  content: string;
  position: number;
  edit_policy: KbEditPolicy;
  allowed_editors: UserShort[];
  can_edit: boolean;
  can_delete: boolean;
  children_count: number;
  created_by: UserShort;
  updated_by: UserShort;
  created_at: string;
  updated_at: string;
}

export interface Contact {
  id: number;
  full_name: string;
  phones: string[];
  organization: string | null;
  department: string | null;
  created_at: string;
  updated_at: string;
}

export interface ContactCreateRequest {
  full_name: string;
  phones: string[];
  organization?: string | null;
  department?: string | null;
}

export type ContactUpdateRequest = Partial<ContactCreateRequest>;""",
)

replace_exact(
    "frontend/src/api/endpoints.ts",
    """  ColumnUpdateRequest,
  Comment,""",
    """  ColumnUpdateRequest,
  Comment,
  Contact,
  ContactCreateRequest,
  ContactUpdateRequest,""",
)
replace_exact(
    "frontend/src/api/endpoints.ts",
    """  EmployeeAnalyticsResponse,
  KanbanBoard,""",
    """  EmployeeAnalyticsResponse,
  KanbanBoard,
  KbEditPolicy,
  KbPageDetail,
  KbRevision,
  KbSearchResult,
  KbTreeItem,""",
)
replace_exact(
    "frontend/src/api/endpoints.ts",
    """export const settingsApi = {
  async getBranding(): Promise<{ app_title: string; duty_module_enabled: boolean }> {
    const { data } = await apiClient.get<{ app_title: string; duty_module_enabled: boolean }>(
      '/settings/branding'
    );
    return data;
  },
  async updateBranding(appTitle: string): Promise<{ app_title: string; duty_module_enabled: boolean }> {
    const { data } = await apiClient.put<{ app_title: string; duty_module_enabled: boolean }>(
      '/settings/branding',
      { app_title: appTitle }
    );
    return data;
  },
  async updateModules(dutyModuleEnabled: boolean): Promise<{ duty_module_enabled: boolean }> {
    const { data } = await apiClient.put<{ duty_module_enabled: boolean }>('/settings/modules', {
      duty_module_enabled: dutyModuleEnabled,
    });
    return data;
  },
};""",
    """export interface AppModulesFlags {
  duty_module_enabled: boolean;
  kb_module_enabled: boolean;
  contacts_module_enabled: boolean;
}

export const settingsApi = {
  async getBranding(): Promise<{ app_title: string } & AppModulesFlags> {
    const { data } = await apiClient.get<{ app_title: string } & AppModulesFlags>(
      '/settings/branding'
    );
    return data;
  },
  async updateBranding(appTitle: string): Promise<{ app_title: string } & AppModulesFlags> {
    const { data } = await apiClient.put<{ app_title: string } & AppModulesFlags>(
      '/settings/branding',
      { app_title: appTitle }
    );
    return data;
  },
  async updateModules(payload: Partial<AppModulesFlags>): Promise<AppModulesFlags> {
    const { data } = await apiClient.put<AppModulesFlags>('/settings/modules', payload);
    return data;
  },
};""",
)
replace_exact(
    "frontend/src/api/endpoints.ts",
    """  async runNow(ruleId: number): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>(`/recurring/${ruleId}/run-now`);
    return data;
  },
};""",
    """  async runNow(ruleId: number): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>(`/recurring/${ruleId}/run-now`);
    return data;
  },
};

// =============================================================================
// 9. База знаний (Wiki) и Контакты
// =============================================================================
export const kbApi = {
  async getTree(): Promise<KbTreeItem[]> {
    const { data } = await apiClient.get<KbTreeItem[]>('/kb/tree');
    return data;
  },
  async search(q: string): Promise<KbSearchResult[]> {
    const { data } = await apiClient.get<KbSearchResult[]>('/kb/search', { params: { q } });
    return data;
  },
  async getPage(pageId: number): Promise<KbPageDetail> {
    const { data } = await apiClient.get<KbPageDetail>(`/kb/pages/${pageId}`);
    return data;
  },
  async createPage(payload: { title: string; content: string; parent_id?: number | null }): Promise<KbPageDetail> {
    const { data } = await apiClient.post<KbPageDetail>('/kb/pages', payload);
    return data;
  },
  async updatePage(
    pageId: number,
    payload: { title?: string; content?: string; parent_id?: number | null }
  ): Promise<KbPageDetail> {
    const { data } = await apiClient.patch<KbPageDetail>(`/kb/pages/${pageId}`, payload);
    return data;
  },
  async updateAccess(
    pageId: number,
    payload: { edit_policy: KbEditPolicy; allowed_editor_ids: number[] }
  ): Promise<KbPageDetail> {
    const { data } = await apiClient.put<KbPageDetail>(`/kb/pages/${pageId}/access`, payload);
    return data;
  },
  async deletePage(pageId: number): Promise<void> {
    await apiClient.delete(`/kb/pages/${pageId}`);
  },
  async getHistory(pageId: number): Promise<KbRevision[]> {
    const { data } = await apiClient.get<KbRevision[]>(`/kb/pages/${pageId}/history`);
    return data;
  },
};

export const contactsApi = {
  async list(q?: string): Promise<Contact[]> {
    const { data } = await apiClient.get<Contact[]>('/contacts', {
      params: q ? { q } : undefined,
    });
    return data;
  },
  async create(payload: ContactCreateRequest): Promise<Contact> {
    const { data } = await apiClient.post<Contact>('/contacts', payload);
    return data;
  },
  async update(contactId: number, payload: ContactUpdateRequest): Promise<Contact> {
    const { data } = await apiClient.patch<Contact>(`/contacts/${contactId}`, payload);
    return data;
  },
  async delete(contactId: number): Promise<void> {
    await apiClient.delete(`/contacts/${contactId}`);
  },
};""",
)

# BrandingContext.tsx: пробрасываем все 3 флага модулей
write_file("frontend/src/context/BrandingContext.tsx", """import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { settingsApi, type AppModulesFlags } from '../api/endpoints';

const DEFAULT_TITLE = 'Таск-менеджер';

interface BrandingContextValue {
  appTitle: string;
  dutyModuleEnabled: boolean;
  kbModuleEnabled: boolean;
  contactsModuleEnabled: boolean;
  refreshBranding: () => Promise<void>;
  updateAppTitle: (nextTitle: string) => Promise<string>;
  updateModules: (payload: Partial<AppModulesFlags>) => Promise<AppModulesFlags>;
}

const BrandingContext = createContext<BrandingContextValue | undefined>(undefined);

export const BrandingProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [appTitle, setAppTitle] = useState<string>(DEFAULT_TITLE);
  const [dutyModuleEnabled, setDutyModuleEnabled] = useState<boolean>(true);
  const [kbModuleEnabled, setKbModuleEnabled] = useState<boolean>(true);
  const [contactsModuleEnabled, setContactsModuleEnabled] = useState<boolean>(true);

  const applyFlags = (data: Partial<AppModulesFlags>) => {
    if (typeof data.duty_module_enabled === 'boolean') setDutyModuleEnabled(data.duty_module_enabled);
    if (typeof data.kb_module_enabled === 'boolean') setKbModuleEnabled(data.kb_module_enabled);
    if (typeof data.contacts_module_enabled === 'boolean') setContactsModuleEnabled(data.contacts_module_enabled);
  };

  const refreshBranding = useCallback(async () => {
    try {
      const data = await settingsApi.getBranding();
      if (data.app_title && data.app_title.trim()) setAppTitle(data.app_title.trim());
      applyFlags(data);
    } catch {
      // Оставляем значения по умолчанию при недоступности API
    }
  }, []);

  useEffect(() => {
    refreshBranding();
  }, [refreshBranding]);

  useEffect(() => {
    document.title = appTitle;
  }, [appTitle]);

  const updateAppTitle = useCallback(async (nextTitle: string): Promise<string> => {
    const data = await settingsApi.updateBranding(nextTitle);
    setAppTitle(data.app_title);
    applyFlags(data);
    return data.app_title;
  }, []);

  const updateModules = useCallback(async (payload: Partial<AppModulesFlags>): Promise<AppModulesFlags> => {
    const data = await settingsApi.updateModules(payload);
    applyFlags(data);
    return data;
  }, []);

  const value = useMemo(
    () => ({
      appTitle,
      dutyModuleEnabled,
      kbModuleEnabled,
      contactsModuleEnabled,
      refreshBranding,
      updateAppTitle,
      updateModules,
    }),
    [appTitle, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled, refreshBranding, updateAppTitle, updateModules]
  );

  return <BrandingContext.Provider value={value}>{children}</BrandingContext.Provider>;
};

export function useBranding(): BrandingContextValue {
  const ctx = useContext(BrandingContext);
  if (!ctx) {
    throw new Error('useBranding должен использоваться внутри BrandingProvider');
  }
  return ctx;
}
""")

# SettingsPage.tsx: 3 переключателя в «Модули системы»
replace_exact(
    "frontend/src/pages/SettingsPage.tsx",
    "  const { appTitle, dutyModuleEnabled, updateAppTitle, updateDutyModuleEnabled } = useBranding();",
    "  const { appTitle, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled, updateAppTitle, updateModules } = useBranding();",
)
replace_exact(
    "frontend/src/pages/SettingsPage.tsx",
    """  const handleToggleDutyModule = async () => {
    setModuleError(null);
    setModuleNotice(null);
    setModuleBusy(true);
    try {
      const next = await updateDutyModuleEnabled(!dutyModuleEnabled);
      setModuleNotice(
        next
          ? 'Модуль «Дежурства» включён.'
          : 'Модуль «Дежурства» отключён (скрыт в интерфейсе и заблокирован в API).'
      );
    } catch (err) {
      setModuleError(extractApiErrorMessage(err, 'Не удалось обновить состояние модуля.'));
    } finally {
      setModuleBusy(false);
    }
  };""",
    """  const handleToggleModule = async (
    key: 'duty_module_enabled' | 'kb_module_enabled' | 'contacts_module_enabled',
    currentValue: boolean,
    label: string
  ) => {
    setModuleError(null);
    setModuleNotice(null);
    setModuleBusy(true);
    try {
      await updateModules({ [key]: !currentValue });
      setModuleNotice(!currentValue ? `Модуль «${label}» включён.` : `Модуль «${label}» отключён.`);
    } catch (err) {
      setModuleError(extractApiErrorMessage(err, 'Не удалось обновить состояние модуля.'));
    } finally {
      setModuleBusy(false);
    }
  };""",
)
replace_exact(
    "frontend/src/pages/SettingsPage.tsx",
    """          <div className="flex items-center justify-between gap-4 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-4 py-3.5 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
            <div>
              <div className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
                <Shield className="h-4 w-4 text-indigo-600 dark:text-indigo-400" />
                <span>Модуль дежурств</span>
                <span
                  className={[
                    'rounded-md px-2 py-0.5 text-[11px] font-semibold',
                    dutyModuleEnabled
                      ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300'
                      : 'bg-neutral-200 text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400',
                  ].join(' ')}
                >
                  {dutyModuleEnabled ? 'Вкл' : 'Выкл'}
                </span>
              </div>
              <p className="mt-1 text-xs text-neutral-500 dark:text-neutral-400">
                Раздел «Дежурства», передача смен, слой в календаре и назначение задач на текущего дежурного.
              </p>
            </div>
            <button
              type="button"
              role="switch"
              aria-checked={dutyModuleEnabled}
              disabled={moduleBusy}
              onClick={handleToggleDutyModule}
              className={[
                'relative inline-flex h-7 w-12 shrink-0 cursor-pointer items-center rounded-full transition-colors disabled:opacity-50',
                dutyModuleEnabled ? 'bg-accent dark:bg-accent-dark' : 'bg-neutral-300 dark:bg-neutral-700',
              ].join(' ')}
            >
              <span
                className={[
                  'inline-block h-5 w-5 transform rounded-full bg-white shadow transition-transform',
                  dutyModuleEnabled ? 'translate-x-6' : 'translate-x-1',
                ].join(' ')}
              />
            </button>
          </div>""",
    """          {[
            {
              key: 'duty_module_enabled' as const,
              label: 'Модуль дежурств',
              desc: 'Раздел «Дежурства», передача смен, слой в календаре и назначение задач на текущего дежурного.',
              enabled: dutyModuleEnabled,
            },
            {
              key: 'kb_module_enabled' as const,
              label: 'База знаний',
              desc: 'Иерархическая Wiki с историей правок и гибким ограничением редактирования страниц.',
              enabled: kbModuleEnabled,
            },
            {
              key: 'contacts_module_enabled' as const,
              label: 'Контакты',
              desc: 'Общий телефонный справочник сотрудников и контрагентов с поиском.',
              enabled: contactsModuleEnabled,
            },
          ].map((mod) => (
            <div
              key={mod.key}
              className="flex items-center justify-between gap-4 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-4 py-3.5 dark:border-neutral-800 dark:bg-surface-darkSubtle/60"
            >
              <div>
                <div className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
                  <Shield className="h-4 w-4 text-indigo-600 dark:text-indigo-400" />
                  <span>{mod.label}</span>
                  <span
                    className={[
                      'rounded-md px-2 py-0.5 text-[11px] font-semibold',
                      mod.enabled
                        ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300'
                        : 'bg-neutral-200 text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400',
                    ].join(' ')}
                  >
                    {mod.enabled ? 'Вкл' : 'Выкл'}
                  </span>
                </div>
                <p className="mt-1 text-xs text-neutral-500 dark:text-neutral-400">{mod.desc}</p>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={mod.enabled}
                disabled={moduleBusy}
                onClick={() => handleToggleModule(mod.key, mod.enabled, mod.label)}
                className={[
                  'relative inline-flex h-7 w-12 shrink-0 cursor-pointer items-center rounded-full transition-colors disabled:opacity-50',
                  mod.enabled ? 'bg-accent dark:bg-accent-dark' : 'bg-neutral-300 dark:bg-neutral-700',
                ].join(' ')}
              >
                <span
                  className={[
                    'inline-block h-5 w-5 transform rounded-full bg-white shadow transition-transform',
                    mod.enabled ? 'translate-x-6' : 'translate-x-1',
                  ].join(' ')}
                />
              </button>
            </div>
          ))}""",
)

# Sidebar.tsx & App.tsx
replace_exact(
    "frontend/src/components/layout/Sidebar.tsx",
    """  BarChart3,
  CalendarDays,""",
    """  BarChart3,
  BookOpen,
  CalendarDays,
  Phone,""",
)
replace_exact(
    "frontend/src/components/layout/Sidebar.tsx",
    "  const { appTitle, dutyModuleEnabled } = useBranding();",
    "  const { appTitle, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled } = useBranding();",
)
replace_exact(
    "frontend/src/components/layout/Sidebar.tsx",
    """      { to: '/duty', label: 'Дежурства', icon: Shield, visible: dutyModuleEnabled && canAccessDuty },
      { to: '/analytics', label: 'Аналитика', icon: BarChart3, visible: true },
      {
        to: '/settings',
        label: 'Настройки',
        icon: Settings,
        visible: canAccessSettings,
      },
    ],
    [canAccessSettings, canAccessDuty, canAccessRecurring, dutyModuleEnabled]""",
    """      { to: '/duty', label: 'Дежурства', icon: Shield, visible: dutyModuleEnabled && canAccessDuty },
      { to: '/knowledge', label: 'База знаний', icon: BookOpen, visible: kbModuleEnabled },
      { to: '/contacts', label: 'Контакты', icon: Phone, visible: contactsModuleEnabled },
      { to: '/analytics', label: 'Аналитика', icon: BarChart3, visible: true },
      {
        to: '/settings',
        label: 'Настройки',
        icon: Settings,
        visible: canAccessSettings,
      },
    ],
    [canAccessSettings, canAccessDuty, canAccessRecurring, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled]""",
)

replace_exact(
    "frontend/src/App.tsx",
    "import { DutyPage } from './pages/DutyPage';",
    "import { ContactsPage } from './pages/ContactsPage';\nimport { DutyPage } from './pages/DutyPage';\nimport { KnowledgeBasePage } from './pages/KnowledgeBasePage';",
)
replace_exact(
    "frontend/src/App.tsx",
    """const RequireRecurringAccess: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { canAccessRecurring } = useAuth();
  if (!canAccessRecurring) {
    return <Navigate to="/my-tasks" replace />;
  }
  return children;
};""",
    """const RequireRecurringAccess: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { canAccessRecurring } = useAuth();
  if (!canAccessRecurring) {
    return <Navigate to="/my-tasks" replace />;
  }
  return children;
};

const RequireKbEnabled: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { kbModuleEnabled } = useBranding();
  if (!kbModuleEnabled) return <Navigate to="/my-tasks" replace />;
  return children;
};

const RequireContactsEnabled: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { contactsModuleEnabled } = useBranding();
  if (!contactsModuleEnabled) return <Navigate to="/my-tasks" replace />;
  return children;
};""",
)
replace_exact(
    "frontend/src/App.tsx",
    """          <Route path="analytics" element={<AnalyticsPage />} />""",
    """          <Route
            path="knowledge"
            element={
              <RequireKbEnabled>
                <KnowledgeBasePage />
              </RequireKbEnabled>
            }
          />
          <Route
            path="knowledge/:pageId"
            element={
              <RequireKbEnabled>
                <KnowledgeBasePage />
              </RequireKbEnabled>
            }
          />
          <Route
            path="contacts"
            element={
              <RequireContactsEnabled>
                <ContactsPage />
              </RequireContactsEnabled>
            }
          />
          <Route path="analytics" element={<AnalyticsPage />} />""",
)

# Упрощение RecurringRuleModal.tsx и RecurringTasksPage.tsx (только дни, без run_time)
replace_exact(
    "frontend/src/components/recurring/RecurringRuleModal.tsx",
    """  const [dayOfMonth, setDayOfMonth] = useState<number>(1);
  const [runTime, setRunTime] = useState<string>('09:00');
  const [deadlineUnit, setDeadlineUnit] = useState<'hours' | 'days'>('hours');
  const [deadlineValue, setDeadlineValue] = useState<number>(24);""",
    """  const [dayOfMonth, setDayOfMonth] = useState<number>(1);
  const [deadlineDays, setDeadlineDays] = useState<number>(1);""",
)
replace_exact(
    "frontend/src/components/recurring/RecurringRuleModal.tsx",
    """      setDayOfMonth(rule.day_of_month || 1);
      setRunTime(rule.run_time || '09:00');
      if (rule.deadline_offset_hours >= 24 && rule.deadline_offset_hours % 24 === 0) {
        setDeadlineUnit('days');
        setDeadlineValue(rule.deadline_offset_hours / 24);
      } else {
        setDeadlineUnit('hours');
        setDeadlineValue(rule.deadline_offset_hours || 24);
      }
      setIsActive(rule.is_active);""",
    """      setDayOfMonth(rule.day_of_month || 1);
      setDeadlineDays(rule.deadline_offset_days || 1);
      setIsActive(rule.is_active);""",
)
replace_exact(
    "frontend/src/components/recurring/RecurringRuleModal.tsx",
    """      setDayOfMonth(1);
      setRunTime('09:00');
      setDeadlineUnit('hours');
      setDeadlineValue(24);
      setIsActive(true);""",
    """      setDayOfMonth(1);
      setDeadlineDays(1);
      setIsActive(true);""",
)
replace_exact(
    "frontend/src/components/recurring/RecurringRuleModal.tsx",
    """    const deadlineOffsetHours = Math.max(
      1,
      deadlineUnit === 'days' ? Math.round(deadlineValue * 24) : Math.round(deadlineValue)
    );
    const payload = {
      title: title.trim(),
      description: description.trim(),
      task_type_id: taskTypeId,
      priority,
      assignee_id: assigneeId === '' ? null : assigneeId,
      assign_to_current_duty: dutyModuleEnabled ? assignToCurrentDuty : false,
      column_id: columnId === '' ? null : columnId,
      tags: selectedTags,
      checklist_template: checklist,
      schedule_type: scheduleType,
      interval_value: scheduleType === 'interval_days' ? Math.max(1, intervalValue) : 1,
      days_of_week: scheduleType === 'weekly' ? daysOfWeek : null,
      day_of_month: scheduleType === 'monthly' ? Math.max(1, Math.min(31, dayOfMonth)) : null,
      run_time: runTime,
      deadline_offset_hours: deadlineOffsetHours,
      is_active: isActive,
    };""",
    """    const payload = {
      title: title.trim(),
      description: description.trim(),
      task_type_id: taskTypeId,
      priority,
      assignee_id: assigneeId === '' ? null : assigneeId,
      assign_to_current_duty: dutyModuleEnabled ? assignToCurrentDuty : false,
      column_id: columnId === '' ? null : columnId,
      tags: selectedTags,
      checklist_template: checklist,
      schedule_type: scheduleType,
      interval_value: scheduleType === 'interval_days' ? Math.max(1, intervalValue) : 1,
      days_of_week: scheduleType === 'weekly' ? daysOfWeek : null,
      day_of_month: scheduleType === 'monthly' ? Math.max(1, Math.min(31, dayOfMonth)) : null,
      deadline_offset_days: Math.max(1, Math.min(365, Math.round(deadlineDays))),
      is_active: isActive,
    };""",
)
replace_exact(
    "frontend/src/components/recurring/RecurringRuleModal.tsx",
    """            <p className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
              Задачи будут автоматически создаваться планировщиком по заданному расписанию (время UTC).
            </p>""",
    """            <p className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
              Задачи автоматически создаются в нужный календарный день со сроком выполнения в днях.
            </p>""",
)
replace_exact(
    "frontend/src/components/recurring/RecurringRuleModal.tsx",
    """            <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Периодичность
                </label>
                <select
                  value={scheduleType}
                  onChange={(e) => setScheduleType(e.target.value as RecurringScheduleType)}
                  disabled={busy}
                  className="input-base"
                >
                  <option value="daily">Ежедневно</option>
                  <option value="weekly">Еженедельно</option>
                  <option value="monthly">Ежемесячно</option>
                  <option value="interval_days">Каждые N дней</option>
                </select>
              </div>
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Время запуска (UTC)
                </label>
                <input
                  type="time"
                  required
                  value={runTime}
                  onChange={(e) => setRunTime(e.target.value)}
                  disabled={busy}
                  className="input-base"
                />
              </div>
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Срок выполнения (дедлайн)
                </label>
                <div className="flex gap-2">
                  <input
                    type="number"
                    min={1}
                    max={deadlineUnit === 'days' ? 365 : 8760}
                    value={deadlineValue}
                    onChange={(e) => setDeadlineValue(Math.max(1, Number(e.target.value) || 1))}
                    disabled={busy}
                    className="input-base w-24"
                  />
                  <select
                    value={deadlineUnit}
                    onChange={(e) => setDeadlineUnit(e.target.value as 'hours' | 'days')}
                    disabled={busy}
                    className="input-base flex-1"
                  >
                    <option value="hours">часов</option>
                    <option value="days">дней</option>
                  </select>
                </div>
              </div>
            </div>""",
    """            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Периодичность
                </label>
                <select
                  value={scheduleType}
                  onChange={(e) => setScheduleType(e.target.value as RecurringScheduleType)}
                  disabled={busy}
                  className="input-base"
                >
                  <option value="daily">Ежедневно</option>
                  <option value="weekly">Еженедельно</option>
                  <option value="monthly">Ежемесячно</option>
                  <option value="interval_days">Каждые N дней</option>
                </select>
              </div>
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Срок выполнения (в днях)
                </label>
                <input
                  type="number"
                  min={1}
                  max={365}
                  value={deadlineDays}
                  onChange={(e) => setDeadlineDays(Math.max(1, Math.min(365, Number(e.target.value) || 1)))}
                  disabled={busy}
                  className="input-base"
                />
              </div>
            </div>""",
)

replace_exact(
    "frontend/src/pages/RecurringTasksPage.tsx",
    """function formatScheduleText(rule: RecurringTaskRule): string {
  const timeStr = rule.run_time || '09:00';
  switch (rule.schedule_type) {
    case 'daily':
      return `Ежедневно в ${timeStr}`;
    case 'interval_days':
      return rule.interval_value === 1
        ? `Ежедневно в ${timeStr}`
        : `Каждые ${rule.interval_value} дн. в ${timeStr}`;
    case 'weekly': {
      const days = rule.days_of_week ?? [];
      if (days.length === 1) {
        const d = days[0];
        const prefix = d === 2 || d === 4 || d === 5 ? 'Каждую' : d === 6 ? 'Каждое' : 'Каждый';
        return `${prefix} ${WEEKDAY_NAMES_ACC[d] ?? 'день'} в ${timeStr}`;
      }
      const list = days.map((d) => WEEKDAY_SHORT[d] ?? String(d)).join(', ');
      return `По ${list} в ${timeStr}`;
    }
    case 'monthly':
      return `${rule.day_of_month ?? 1}-го числа каждого месяца в ${timeStr}`;
    default:
      return `По расписанию в ${timeStr}`;
  }
}""",
    """function formatScheduleText(rule: RecurringTaskRule): string {
  switch (rule.schedule_type) {
    case 'daily':
      return 'Ежедневно';
    case 'interval_days':
      return rule.interval_value === 1 ? 'Ежедневно' : `Каждые ${rule.interval_value} дн.`;
    case 'weekly': {
      const days = rule.days_of_week ?? [];
      if (days.length === 1) {
        const d = days[0];
        const prefix = d === 2 || d === 4 || d === 5 ? 'Каждую' : d === 6 ? 'Каждое' : 'Каждый';
        return `${prefix} ${WEEKDAY_NAMES_ACC[d] ?? 'день'}`;
      }
      const list = days.map((d) => WEEKDAY_SHORT[d] ?? String(d)).join(', ');
      return `По ${list}`;
    }
    case 'monthly':
      return `${rule.day_of_month ?? 1}-го числа каждого месяца`;
    default:
      return 'По расписанию';
  }
}""",
)
replace_exact(
    "frontend/src/pages/RecurringTasksPage.tsx",
    "Дедлайн: +{rule.deadline_offset_hours} ч.",
    "Дедлайн: +{rule.deadline_offset_days} дн.",
)

# =============================================================================
# 4. Новые страницы Frontend: KnowledgeBasePage.tsx и ContactsPage.tsx
# =============================================================================
write_file("frontend/src/pages/KnowledgeBasePage.tsx", """import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import {
  AlertCircle,
  BookOpen,
  Check,
  ChevronDown,
  ChevronRight,
  Clock,
  FileText,
  Folder,
  FolderOpen,
  History,
  Link2,
  Lock,
  Pencil,
  Plus,
  Save,
  Search,
  Shield,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kbApi, usersApi } from '../api/endpoints';
import { MarkdownEditor } from '../components/task/MarkdownEditor';
import { useAuth } from '../context/AuthContext';
import type { KbEditPolicy, KbPageDetail, KbRevision, KbSearchResult, KbTreeItem, UserShort } from '../types';

function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return '—';
  const normalized = iso.endsWith('Z') || iso.includes('+') ? iso : `${iso}Z`;
  const d = new Date(normalized);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export const KnowledgeBasePage: React.FC = () => {
  const { pageId } = useParams<{ pageId?: string }>();
  const navigate = useNavigate();
  const { isAdmin, isManager } = useAuth();
  const isPrivileged = isAdmin || isManager;

  const [tree, setTree] = useState<KbTreeItem[]>([]);
  const [expandedIds, setExpandedIds] = useState<Record<number, boolean>>({});
  const [selectedId, setSelectedId] = useState<number | null>(pageId ? Number(pageId) : null);
  const [page, setPage] = useState<KbPageDetail | null>(null);
  const [users, setUsers] = useState<UserShort[]>([]);

  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState<KbSearchResult[]>([]);

  // Режим редактирования / создания
  const [isEditing, setIsEditing] = useState(false);
  const [isCreating, setIsCreating] = useState(false);
  const [editTitle, setEditTitle] = useState('');
  const [editContent, setEditContent] = useState('');
  const [editParentId, setEditParentId] = useState<number | null>(null);

  // История правок и настройка доступа
  const [historyOpen, setHistoryOpen] = useState(false);
  const [historyItems, setHistoryItems] = useState<KbRevision[]>([]);
  const [accessOpen, setAccessOpen] = useState(false);
  const [accessPolicy, setAccessPolicy] = useState<KbEditPolicy>('all');
  const [accessUsers, setAccessUsers] = useState<number[]>([]);

  const [isLoadingTree, setIsLoadingTree] = useState(true);
  const [isLoadingPage, setIsLoadingPage] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [copiedLink, setCopiedLink] = useState(false);

  const loadTree = useCallback(async () => {
    setIsLoadingTree(true);
    try {
      const data = await kbApi.getTree();
      setTree(data);
      if (data.length > 0 && !selectedId && !pageId) {
        setSelectedId(data[0].id);
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить дерево базы знаний.'));
    } finally {
      setIsLoadingTree(false);
    }
  }, [pageId, selectedId]);

  useEffect(() => {
    loadTree();
  }, [loadTree]);

  useEffect(() => {
    if (isPrivileged) {
      usersApi.getDirectory().then(setUsers).catch(() => {});
    }
  }, [isPrivileged]);

  useEffect(() => {
    if (pageId) {
      const num = Number(pageId);
      if (Number.isInteger(num) && num > 0) setSelectedId(num);
    }
  }, [pageId]);

  const loadPage = useCallback(async (id: number) => {
    setIsLoadingPage(true);
    setError(null);
    setHistoryOpen(false);
    setIsEditing(false);
    setIsCreating(false);
    try {
      const data = await kbApi.getPage(id);
      setPage(data);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить страницу.'));
      setPage(null);
    } finally {
      setIsLoadingPage(false);
    }
  }, []);

  useEffect(() => {
    if (selectedId) {
      loadPage(selectedId);
    } else {
      setPage(null);
    }
  }, [selectedId, loadPage]);

  // Поиск с дебаунсом
  useEffect(() => {
    const q = searchQuery.trim();
    if (!q) {
      setSearchResults([]);
      return;
    }
    const t = window.setTimeout(async () => {
      try {
        const res = await kbApi.search(q);
        setSearchResults(res);
      } catch {
        setSearchResults([]);
      }
    }, 220);
    return () => window.clearTimeout(t);
  }, [searchQuery]);

  const byId = useMemo(() => new Map(tree.map((n) => [n.id, n])), [tree]);

  const breadcrumbs = useMemo(() => {
    if (!page) return [];
    const chain: KbTreeItem[] = [];
    let curr: number | null = page.parent_id;
    const guard = new Set<number>();
    while (curr !== null && !guard.has(curr)) {
      guard.add(curr);
      const item = byId.get(curr);
      if (!item) break;
      chain.unshift(item);
      curr = item.parent_id;
    }
    return chain;
  }, [page, byId]);

  const childPages = useMemo(
    () => (page ? tree.filter((item) => item.parent_id === page.id) : []),
    [tree, page]
  );

  const selectPage = (id: number) => {
    setSelectedId(id);
    navigate(`/knowledge/${id}`, { replace: true });
  };

  const startCreate = (parentId: number | null) => {
    setError(null);
    setIsCreating(true);
    setIsEditing(true);
    setEditTitle('');
    setEditContent('');
    setEditParentId(parentId);
    setHistoryOpen(false);
  };

  const startEdit = () => {
    if (!page || !page.can_edit) return;
    setError(null);
    setIsCreating(false);
    setIsEditing(true);
    setEditTitle(page.title);
    setEditContent(page.content);
    setEditParentId(page.parent_id);
    setHistoryOpen(false);
  };

  const handleSave = async () => {
    if (!editTitle.trim()) {
      setError('Введите заголовок страницы.');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      if (isCreating) {
        const created = await kbApi.createPage({
          title: editTitle.trim(),
          content: editContent,
          parent_id: editParentId,
        });
        if (editParentId) {
          setExpandedIds((prev) => ({ ...prev, [editParentId]: true }));
        }
        await loadTree();
        setIsEditing(false);
        setIsCreating(false);
        selectPage(created.id);
        setPage(created);
      } else if (page) {
        const updated = await kbApi.updatePage(page.id, {
          title: editTitle.trim(),
          content: editContent,
          parent_id: editParentId,
        });
        await loadTree();
        setPage(updated);
        setIsEditing(false);
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить страницу.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async () => {
    if (!page || !page.can_delete) return;
    if (!window.confirm(`Удалить страницу «${page.title}» безвозвратно?`)) return;
    setBusy(true);
    setError(null);
    try {
      const parentToSelect = page.parent_id;
      await kbApi.deletePage(page.id);
      const nextTree = await kbApi.getTree();
      setTree(nextTree);
      const nextId = parentToSelect ?? nextTree[0]?.id ?? null;
      setSelectedId(nextId);
      navigate(nextId ? `/knowledge/${nextId}` : '/knowledge', { replace: true });
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить страницу.'));
    } finally {
      setBusy(false);
    }
  };

  const openHistory = async () => {
    if (!page) return;
    setHistoryOpen((prev) => !prev);
    try {
      const items = await kbApi.getHistory(page.id);
      setHistoryItems(items);
    } catch {
      setHistoryItems([]);
    }
  };

  const openAccessModal = () => {
    if (!page) return;
    setAccessPolicy(page.edit_policy);
    setAccessUsers(page.allowed_editors.map((u) => u.id));
    setAccessOpen(true);
  };

  const handleSaveAccess = async () => {
    if (!page) return;
    setBusy(true);
    setError(null);
    try {
      const updated = await kbApi.updateAccess(page.id, {
        edit_policy: accessPolicy,
        allowed_editor_ids: accessPolicy === 'specific' ? accessUsers : [],
      });
      setPage(updated);
      await loadTree();
      setAccessOpen(false);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить права доступа.'));
    } finally {
      setBusy(false);
    }
  };

  const handleCopyLink = () => {
    if (!page) return;
    const url = `${window.location.origin}/knowledge/${page.id}`;
    navigator.clipboard?.writeText(url).catch(() => {});
    setCopiedLink(true);
    window.setTimeout(() => setCopiedLink(false), 1500);
  };

  // Рекурсивный рендер дерева
  const renderTree = (parentId: number | null, depth = 0): React.ReactNode => {
    const nodes = tree.filter((n) => n.parent_id === parentId);
    return nodes.map((node) => {
      const hasChildren = node.children_count > 0;
      const isExpanded = Boolean(expandedIds[node.id]);
      const isSelected = selectedId === node.id && !isCreating;
      return (
        <div key={node.id}>
          <div
            style={{ paddingLeft: `${depth * 14 + 8}px` }}
            onClick={() => selectPage(node.id)}
            className={[
              'group flex cursor-pointer items-center justify-between gap-1 rounded-xl py-2 pr-2 text-sm transition-colors',
              isSelected
                ? 'bg-accent/10 font-semibold text-accent dark:bg-accent-dark/20 dark:text-accent-dark'
                : 'text-neutral-700 hover:bg-neutral-100 dark:text-neutral-300 dark:hover:bg-neutral-800/70',
            ].join(' ')}
          >
            <div className="flex min-w-0 items-center gap-1.5">
              {hasChildren ? (
                <button
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    setExpandedIds((prev) => ({ ...prev, [node.id]: !prev[node.id] }));
                  }}
                  className="flex h-5 w-5 shrink-0 items-center justify-center rounded hover:bg-neutral-200/70 dark:hover:bg-neutral-700"
                >
                  {isExpanded ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronRight className="h-3.5 w-3.5" />}
                </button>
              ) : (
                <span className="w-5 shrink-0" />
              )}
              {hasChildren ? (
                isExpanded ? (
                  <FolderOpen className="h-4 w-4 shrink-0 text-amber-500" />
                ) : (
                  <Folder className="h-4 w-4 shrink-0 text-amber-500" />
                )
              ) : (
                <FileText className="h-4 w-4 shrink-0 text-neutral-400" />
              )}
              <span className="truncate">{node.title}</span>
              {node.edit_policy !== 'all' && (
                <Lock className="h-3 w-3 shrink-0 text-amber-500" />
              )}
            </div>
            <button
              type="button"
              onClick={(e) => {
                e.stopPropagation();
                startCreate(node.id);
              }}
              title="Создать подстраницу"
              className="hidden h-6 w-6 shrink-0 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-200/80 hover:text-neutral-800 group-hover:flex dark:hover:bg-neutral-700 dark:hover:text-white"
            >
              <Plus className="h-3.5 w-3.5" />
            </button>
          </div>
          {hasChildren && isExpanded && renderTree(node.id, depth + 1)}
        </div>
      );
    });
  };

  return (
    <div className="flex h-[calc(100vh-110px)] min-h-[560px] gap-5">
      {/* Левая панель: поиск + дерево */}
      <aside className="card-surface flex w-[290px] shrink-0 flex-col overflow-hidden">
        <div className="space-y-2.5 border-b border-neutral-200/80 p-3.5 dark:border-neutral-800">
          <div className="relative">
            <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
            <input
              type="text"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder="Поиск по базе знаний..."
              className="input-base h-10 pl-9 pr-8 text-xs"
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => setSearchQuery('')}
                className="absolute right-2 top-1/2 -translate-y-1/2 text-neutral-400 hover:text-neutral-700"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            )}
          </div>
          <button
            type="button"
            onClick={() => startCreate(null)}
            className="btn-primary h-10 w-full text-xs"
          >
            <Plus className="h-4 w-4" />
            <span>Новая страница</span>
          </button>
        </div>

        <div className="flex-1 overflow-y-auto p-2.5">
          {searchQuery.trim() ? (
            searchResults.length === 0 ? (
              <div className="py-10 text-center text-xs text-neutral-400">Ничего не найдено</div>
            ) : (
              <div className="space-y-1.5">
                {searchResults.map((res) => (
                  <button
                    key={res.id}
                    type="button"
                    onClick={() => {
                      selectPage(res.id);
                      setSearchQuery('');
                    }}
                    className="w-full rounded-xl border border-neutral-200/70 bg-neutral-50/70 p-2.5 text-left transition-colors hover:border-accent/50 dark:border-neutral-800 dark:bg-surface-darkSubtle"
                  >
                    <div className="truncate text-xs font-semibold text-neutral-900 dark:text-white">
                      {res.title}
                    </div>
                    {res.snippet && (
                      <div className="mt-1 line-clamp-2 text-[11px] text-neutral-500 dark:text-neutral-400">
                        {res.snippet}
                      </div>
                    )}
                  </button>
                ))}
              </div>
            )
          ) : isLoadingTree ? (
            <div className="py-10 text-center text-xs text-neutral-400">Загрузка дерева...</div>
          ) : tree.length === 0 ? (
            <div className="py-10 text-center text-xs text-neutral-400">
              Страниц пока нет. Создайте первую!
            </div>
          ) : (
            <div className="space-y-0.5">{renderTree(null)}</div>
          )}
        </div>
      </aside>

      {/* Правая панель: чтение / редактирование */}
      <section className="card-surface relative flex min-w-0 flex-1 flex-col overflow-hidden">
        {error && (
          <div className="mx-6 mt-4 flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
            <AlertCircle className="h-4 w-4 shrink-0" />
            <span>{error}</span>
          </div>
        )}

        {isEditing ? (
          <div className="flex flex-1 flex-col overflow-hidden p-6">
            <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
              <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
                {isCreating ? 'Новая страница базы знаний' : 'Редактирование страницы'}
              </h2>
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => {
                    setIsEditing(false);
                    setIsCreating(false);
                  }}
                  className="btn-secondary h-10"
                >
                  Отмена
                </button>
                <button
                  type="button"
                  disabled={busy}
                  onClick={handleSave}
                  className="btn-primary h-10 px-5"
                >
                  <Save className="h-4 w-4" />
                  <span>{busy ? 'Сохранение...' : 'Сохранить'}</span>
                </button>
              </div>
            </div>

            <div className="flex-1 space-y-4 overflow-y-auto pr-1">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-[1fr_280px]">
                <div>
                  <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                    Заголовок страницы *
                  </label>
                  <input
                    type="text"
                    value={editTitle}
                    onChange={(e) => setEditTitle(e.target.value)}
                    disabled={busy}
                    placeholder="Название статьи или раздела..."
                    className="input-base font-semibold"
                  />
                </div>
                <div>
                  <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                    Родительский раздел (перенос)
                  </label>
                  <select
                    value={editParentId ?? ''}
                    onChange={(e) => setEditParentId(e.target.value ? Number(e.target.value) : null)}
                    disabled={busy}
                    className="input-base"
                  >
                    <option value="">Корневой уровень</option>
                    {tree
                      .filter((n) => isCreating || n.id !== page?.id)
                      .map((n) => (
                        <option key={n.id} value={n.id}>
                          {n.title}
                        </option>
                      ))}
                  </select>
                </div>
              </div>

              <MarkdownEditor value={editContent} onChange={setEditContent} readOnly={busy} />
            </div>
          </div>
        ) : isLoadingPage ? (
          <div className="flex flex-1 items-center justify-center text-sm text-neutral-400">
            Загрузка страницы...
          </div>
        ) : !page ? (
          <div className="flex flex-1 flex-col items-center justify-center p-10 text-center">
            <BookOpen className="mb-3 h-12 w-12 text-neutral-300 dark:text-neutral-600" />
            <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
              Выберите страницу слева или создайте новую
            </p>
          </div>
        ) : (
          <div className="flex flex-1 flex-col overflow-y-auto p-7">
            {/* Хлебные крошки */}
            {breadcrumbs.length > 0 && (
              <div className="mb-2 flex flex-wrap items-center gap-1.5 text-xs text-neutral-500 dark:text-neutral-400">
                {breadcrumbs.map((bc) => (
                  <React.Fragment key={bc.id}>
                    <button
                      type="button"
                      onClick={() => selectPage(bc.id)}
                      className="hover:text-accent dark:hover:text-accent-dark"
                    >
                      {bc.title}
                    </button>
                    <span>/</span>
                  </React.Fragment>
                ))}
                <span className="font-medium text-neutral-800 dark:text-neutral-200">{page.title}</span>
              </div>
            )}

            {/* Шапка страницы */}
            <div className="flex flex-wrap items-start justify-between gap-4 border-b border-neutral-200/80 pb-4 dark:border-neutral-800">
              <div>
                <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
                  {page.title}
                </h1>
                <div className="mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-neutral-500 dark:text-neutral-400">
                  <span className="inline-flex items-center gap-1">
                    <Clock className="h-3.5 w-3.5" />
                    Обновлено: {page.updated_by.full_name}, {formatDateTime(page.updated_at)}
                  </span>
                  {page.edit_policy !== 'all' && (
                    <span className="inline-flex items-center gap-1 rounded-md bg-amber-50 px-2 py-0.5 font-medium text-amber-700 dark:bg-amber-950/60 dark:text-amber-300">
                      <Lock className="h-3 w-3" />
                      {page.edit_policy === 'privileged'
                        ? 'Правки: только Рук/Админ'
                        : 'Правки: ограниченный список'}
                    </span>
                  )}
                </div>
              </div>

              <div className="flex flex-wrap items-center gap-2">
                <button
                  type="button"
                  onClick={handleCopyLink}
                  title="Скопировать ссылку"
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  {copiedLink ? <Check className="h-3.5 w-3.5 text-emerald-500" /> : <Link2 className="h-3.5 w-3.5" />}
                  <span>{copiedLink ? 'Скопировано' : 'Ссылка'}</span>
                </button>
                <button
                  type="button"
                  onClick={openHistory}
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  <History className="h-3.5 w-3.5" />
                  <span>История</span>
                </button>
                {isPrivileged && (
                  <button
                    type="button"
                    onClick={openAccessModal}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <Shield className="h-3.5 w-3.5" />
                    <span>Доступ</span>
                  </button>
                )}
                <button
                  type="button"
                  onClick={() => startCreate(page.id)}
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  <Plus className="h-3.5 w-3.5" />
                  <span>Подстраница</span>
                </button>
                {page.can_edit && (
                  <button
                    type="button"
                    onClick={startEdit}
                    className="btn-primary h-9 px-4 text-xs"
                  >
                    <Pencil className="h-3.5 w-3.5" />
                    <span>Редактировать</span>
                  </button>
                )}
                {page.can_edit && (
                  <button
                    type="button"
                    disabled={!page.can_delete || busy}
                    onClick={handleDelete}
                    title={
                      page.children_count > 0
                        ? 'Удаление невозможно: у страницы есть подстраницы'
                        : 'Удалить страницу'
                    }
                    className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 disabled:cursor-not-allowed disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-400"
                  >
                    <Trash2 className="h-4 w-4" />
                  </button>
                )}
              </div>
            </div>

            {/* Панель истории правок (фактологическая: кто и когда) */}
            {historyOpen && (
              <div className="mt-4 rounded-xl border border-neutral-200/80 bg-neutral-50/80 p-4 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
                <div className="mb-2 flex items-center justify-between">
                  <span className="text-xs font-semibold uppercase tracking-wide text-neutral-500">
                    История правок (кто и когда)
                  </span>
                  <button type="button" onClick={() => setHistoryOpen(false)} className="text-neutral-400 hover:text-neutral-700">
                    <X className="h-4 w-4" />
                  </button>
                </div>
                {historyItems.length === 0 ? (
                  <p className="text-xs text-neutral-400">Записей нет.</p>
                ) : (
                  <ul className="max-h-40 space-y-1.5 overflow-y-auto text-xs text-neutral-700 dark:text-neutral-300">
                    {historyItems.map((rev) => (
                      <li key={rev.id} className="flex items-center justify-between gap-4">
                        <span className="font-medium">{rev.edited_by.full_name}</span>
                        <span className="tabular-nums text-neutral-400">{formatDateTime(rev.edited_at)}</span>
                      </li>
                    ))}
                  </ul>
                )}
              </div>
            )}

            {/* Тело статьи */}
            <div className="mt-5 flex-1">
              {page.content ? (
                <div
                  className="rich-editor-content text-sm leading-relaxed text-neutral-800 dark:text-neutral-200"
                  dangerouslySetInnerHTML={{ __html: page.content }}
                />
              ) : (
                <p className="text-sm italic text-neutral-400">Содержимое страницы пока пусто.</p>
              )}
            </div>

            {/* Дочерние подстраницы */}
            {childPages.length > 0 && (
              <div className="mt-8 border-t border-neutral-200/80 pt-5 dark:border-neutral-800">
                <div className="mb-3 text-xs font-semibold uppercase tracking-wide text-neutral-400">
                  Вложенные страницы ({childPages.length})
                </div>
                <div className="grid grid-cols-1 gap-2.5 sm:grid-cols-2">
                  {childPages.map((ch) => (
                    <button
                      key={ch.id}
                      type="button"
                      onClick={() => selectPage(ch.id)}
                      className="flex items-center justify-between gap-2 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-4 py-3 text-left text-sm font-medium text-neutral-800 transition-colors hover:border-accent/50 hover:text-accent dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200"
                    >
                      <span className="flex min-w-0 items-center gap-2">
                        <FileText className="h-4 w-4 shrink-0 text-neutral-400" />
                        <span className="truncate">{ch.title}</span>
                      </span>
                      <ChevronRight className="h-4 w-4 shrink-0 text-neutral-400" />
                    </button>
                  ))}
                </div>
              </div>
            )}
          </div>
        )}
      </section>

      {/* Модалка настройки доступа к правкам (Рук/Админ) */}
      {accessOpen && page && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setAccessOpen(false)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-6 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-4 flex items-center justify-between">
              <h3 className="text-base font-semibold text-neutral-900 dark:text-white">
                Права на редактирование страницы
              </h3>
              <button type="button" onClick={() => setAccessOpen(false)} className="text-neutral-400 hover:text-neutral-700">
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-2.5 text-sm">
              {(
                [
                  { val: 'all', label: 'Все сотрудники (по умолчанию)' },
                  { val: 'privileged', label: 'Только руководители и администраторы' },
                  { val: 'specific', label: 'Только конкретные сотрудники (+ Рук/Админ)' },
                ] as const
              ).map((opt) => (
                <label
                  key={opt.val}
                  className="flex cursor-pointer items-center gap-2.5 rounded-xl border border-neutral-200/80 px-3.5 py-2.5 dark:border-neutral-800"
                >
                  <input
                    type="radio"
                    name="kb_policy"
                    checked={accessPolicy === opt.val}
                    onChange={() => setAccessPolicy(opt.val)}
                    className="h-4 w-4 text-accent focus:ring-accent"
                  />
                  <span className="text-neutral-800 dark:text-neutral-200">{opt.label}</span>
                </label>
              ))}
            </div>

            {accessPolicy === 'specific' && (
              <div className="mt-4 max-h-48 space-y-1.5 overflow-y-auto rounded-xl border border-neutral-200/80 p-3 dark:border-neutral-800">
                {users.map((u) => {
                  const checked = accessUsers.includes(u.id);
                  return (
                    <label key={u.id} className="flex cursor-pointer items-center gap-2.5 text-xs text-neutral-700 dark:text-neutral-300">
                      <input
                        type="checkbox"
                        checked={checked}
                        onChange={() =>
                          setAccessUsers((prev) =>
                            prev.includes(u.id) ? prev.filter((id) => id !== u.id) : [...prev, u.id]
                          )
                        }
                        className="h-4 w-4 rounded border-neutral-300 text-accent"
                      />
                      <span>{u.full_name} (@{u.username})</span>
                    </label>
                  );
                })}
              </div>
            )}

            <div className="mt-5 flex justify-end gap-2.5">
              <button type="button" onClick={() => setAccessOpen(false)} disabled={busy} className="btn-secondary">
                Отмена
              </button>
              <button type="button" onClick={handleSaveAccess} disabled={busy} className="btn-primary">
                {busy ? 'Сохранение...' : 'Сохранить'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
""")

write_file("frontend/src/pages/ContactsPage.tsx", """import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  AlertTriangle,
  Building2,
  Check,
  Pencil,
  Phone,
  Plus,
  Save,
  Search,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { contactsApi } from '../api/endpoints';
import type { Contact } from '../types';

export const ContactsPage: React.FC = () => {
  const [contacts, setContacts] = useState<Contact[]>([]);
  const [search, setSearch] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [copiedKey, setCopiedKey] = useState<string | null>(null);

  // Модалка создания / редактирования
  const [formOpen, setFormOpen] = useState(false);
  const [editTarget, setEditTarget] = useState<Contact | null>(null);
  const [fullName, setFullName] = useState('');
  const [phones, setPhones] = useState<string[]>(['']);
  const [organization, setOrganization] = useState('');
  const [department, setDepartment] = useState('');

  // Модалка подтверждения удаления
  const [deleteTarget, setDeleteTarget] = useState<Contact | null>(null);

  const loadContacts = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const data = await contactsApi.list(search.trim() || undefined);
      setContacts(data);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить контакты.'));
    } finally {
      setIsLoading(false);
    }
  }, [search]);

  useEffect(() => {
    const t = window.setTimeout(loadContacts, 200);
    return () => window.clearTimeout(t);
  }, [loadContacts]);

  const openCreate = () => {
    setEditTarget(null);
    setFullName('');
    setPhones(['']);
    setOrganization('');
    setDepartment('');
    setError(null);
    setFormOpen(true);
  };

  const openEdit = (c: Contact) => {
    setEditTarget(c);
    setFullName(c.full_name);
    setPhones(c.phones.length > 0 ? [...c.phones] : ['']);
    setOrganization(c.organization ?? '');
    setDepartment(c.department ?? '');
    setError(null);
    setFormOpen(true);
  };

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    const cleanPhones = phones.map((p) => p.trim()).filter(Boolean);
    if (!fullName.trim()) {
      setError('Укажите фамилию и инициалы.');
      return;
    }
    if (cleanPhones.length === 0) {
      setError('Укажите хотя бы один контактный номер.');
      return;
    }
    setBusy(true);
    try {
      const payload = {
        full_name: fullName.trim(),
        phones: cleanPhones,
        organization: organization.trim() || null,
        department: department.trim() || null,
      };
      if (editTarget) {
        await contactsApi.update(editTarget.id, payload);
      } else {
        await contactsApi.create(payload);
      }
      setFormOpen(false);
      await loadContacts();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить контакт.'));
    } finally {
      setBusy(false);
    }
  };

  const handleConfirmDelete = async () => {
    if (!deleteTarget) return;
    setBusy(true);
    setError(null);
    try {
      await contactsApi.delete(deleteTarget.id);
      setDeleteTarget(null);
      await loadContacts();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить контакт.'));
    } finally {
      setBusy(false);
    }
  };

  const copyPhone = (key: string, value: string) => {
    navigator.clipboard?.writeText(value).catch(() => {});
    setCopiedKey(key);
    window.setTimeout(() => setCopiedKey(null), 1300);
  };

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Контакты
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Общий телефонный справочник — нажмите на номер, чтобы скопировать
          </p>
        </div>
        <button type="button" onClick={openCreate} className="btn-primary px-5">
          <Plus className="h-5 w-5" />
          <span>Добавить контакт</span>
        </button>
      </div>

      <div className="card-surface flex items-center justify-between gap-4 p-3.5">
        <div className="relative max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск по ФИО, номеру, организации или подразделению..."
            className="input-base pl-10 pr-9"
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch('')}
              className="absolute right-2.5 top-1/2 -translate-y-1/2 text-neutral-400 hover:text-neutral-700"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
        <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
          Контактов: {contacts.length}
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      <div className="card-surface overflow-hidden">
        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка контактов...</div>
        ) : contacts.length === 0 ? (
          <div className="flex flex-col items-center justify-center py-16 text-center">
            <Phone className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
            <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
              Контакты не найдены
            </p>
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full border-collapse text-left">
              <thead>
                <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                  <th className="px-6 py-3.5">Фамилия и инициалы</th>
                  <th className="px-6 py-3.5">Контактные номера</th>
                  <th className="px-6 py-3.5">Организация</th>
                  <th className="px-6 py-3.5">Подразделение</th>
                  <th className="px-6 py-3.5 text-right">Действия</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
                {contacts.map((c) => (
                  <tr key={c.id} className="transition-colors hover:bg-neutral-50/70 dark:hover:bg-neutral-800/40">
                    <td className="px-6 py-4 text-sm font-semibold text-neutral-900 dark:text-white">
                      {c.full_name}
                    </td>
                    <td className="px-6 py-4">
                      <div className="flex flex-wrap gap-1.5">
                        {c.phones.map((phone, idx) => {
                          const key = `${c.id}-${idx}`;
                          const copied = copiedKey === key;
                          return (
                            <button
                              key={key}
                              type="button"
                              onClick={() => copyPhone(key, phone)}
                              title="Нажмите, чтобы скопировать"
                              className="inline-flex items-center gap-1.5 rounded-lg border border-neutral-200/90 bg-white px-2.5 py-1 text-xs font-medium tabular-nums text-neutral-800 transition-colors hover:border-accent/50 hover:text-accent dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200"
                            >
                              {copied ? (
                                <Check className="h-3 w-3 text-emerald-500" />
                              ) : (
                                <Phone className="h-3 w-3 text-neutral-400" />
                              )}
                              <span>{phone}</span>
                            </button>
                          );
                        })}
                      </div>
                    </td>
                    <td className="px-6 py-4 text-xs text-neutral-700 dark:text-neutral-300">
                      {c.organization ? (
                        <span className="inline-flex items-center gap-1.5">
                          <Building2 className="h-3.5 w-3.5 text-neutral-400" />
                          {c.organization}
                        </span>
                      ) : (
                        <span className="text-neutral-400">—</span>
                      )}
                    </td>
                    <td className="px-6 py-4 text-xs text-neutral-600 dark:text-neutral-300">
                      {c.department || <span className="text-neutral-400">—</span>}
                    </td>
                    <td className="px-6 py-4">
                      <div className="flex items-center justify-end gap-1.5">
                        <button
                          type="button"
                          onClick={() => openEdit(c)}
                          title="Редактировать"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300"
                        >
                          <Pencil className="h-4 w-4" />
                        </button>
                        <button
                          type="button"
                          onClick={() => setDeleteTarget(c)}
                          title="Удалить"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-400 dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                        >
                          <Trash2 className="h-4 w-4" />
                        </button>
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* Модалка создания / редактирования контакта */}
      {formOpen && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setFormOpen(false)}
        >
          <form
            onSubmit={handleSave}
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-5 flex items-center justify-between">
              <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
                {editTarget ? 'Редактировать контакт' : 'Новый контакт'}
              </h2>
              <button type="button" onClick={() => setFormOpen(false)} disabled={busy} className="text-neutral-400 hover:text-neutral-700">
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-4">
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Фамилия и инициалы *
                </label>
                <input
                  type="text"
                  required
                  value={fullName}
                  onChange={(e) => setFullName(e.target.value)}
                  disabled={busy}
                  placeholder="Иванов И.И."
                  className="input-base"
                />
              </div>

              <div className="space-y-2">
                <div className="flex items-center justify-between">
                  <label className="text-sm font-medium text-neutral-700 dark:text-neutral-300">
                    Контактные номера *
                  </label>
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => setPhones((prev) => [...prev, ''])}
                    className="inline-flex items-center gap-1 text-xs font-medium text-accent hover:underline dark:text-accent-dark"
                  >
                    <Plus className="h-3.5 w-3.5" />
                    Добавить номер
                  </button>
                </div>
                {phones.map((ph, idx) => (
                  <div key={idx} className="flex items-center gap-2">
                    <input
                      type="text"
                      required={idx === 0}
                      value={ph}
                      onChange={(e) =>
                        setPhones((prev) => prev.map((v, i) => (i === idx ? e.target.value : v)))
                      }
                      disabled={busy}
                      placeholder="+7 (999) 123-45-67 или доб. 101"
                      className="input-base h-10 flex-1"
                    />
                    {phones.length > 1 && (
                      <button
                        type="button"
                        disabled={busy}
                        onClick={() => setPhones((prev) => prev.filter((_, i) => i !== idx))}
                        className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-neutral-200 text-neutral-400 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700"
                      >
                        <Trash2 className="h-4 w-4" />
                      </button>
                    )}
                  </div>
                ))}
              </div>

              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Наименование организации
                </label>
                <input
                  type="text"
                  value={organization}
                  onChange={(e) => setOrganization(e.target.value)}
                  disabled={busy}
                  placeholder="Опционально"
                  className="input-base"
                />
              </div>

              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Наименование подразделения
                </label>
                <input
                  type="text"
                  value={department}
                  onChange={(e) => setDepartment(e.target.value)}
                  disabled={busy}
                  placeholder="Опционально"
                  className="input-base"
                />
              </div>
            </div>

            <div className="mt-6 flex justify-end gap-3">
              <button type="button" onClick={() => setFormOpen(false)} disabled={busy} className="btn-secondary">
                Отмена
              </button>
              <button type="submit" disabled={busy} className="btn-primary min-w-[140px]">
                <Save className="h-4 w-4" />
                <span>{busy ? 'Сохранение...' : 'Сохранить'}</span>
              </button>
            </div>
          </form>
        </div>
      )}

      {/* Окно подтверждения удаления контакта */}
      {deleteTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setDeleteTarget(null)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-6 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-3 flex items-center gap-3">
              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-red-50 text-red-600 dark:bg-red-950/60 dark:text-red-400">
                <AlertTriangle className="h-5 w-5" />
              </div>
              <h3 className="text-base font-semibold text-neutral-900 dark:text-white">
                Удалить контакт?
              </h3>
            </div>
            <p className="text-sm text-neutral-600 dark:text-neutral-300">
              Контакт <strong>{deleteTarget.full_name}</strong> будет удалён безвозвратно.
            </p>
            <div className="mt-5 flex justify-end gap-2.5">
              <button type="button" disabled={busy} onClick={() => setDeleteTarget(null)} className="btn-secondary">
                Отмена
              </button>
              <button type="button" disabled={busy} onClick={handleConfirmDelete} className="btn-danger">
                {busy ? 'Удаление...' : 'Удалить'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
""")

print("OK: все правки v1.3.0 применены!")
EOF_PY

log "Пересборка и перезапуск контейнеров..."
"${COMPOSE[@]}" up -d --build

wait_healthy() {
  local name="$1" timeout="$2" elapsed=0
  log "Ожидание готовности ${name}..."
  while (( elapsed < timeout )); do
    local st
    st="$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$name" 2>/dev/null || echo missing)"
    if [[ "$st" == "healthy" ]]; then
      ok "${name} готов (healthy)."
      return 0
    elif [[ "$st" == "unhealthy" || "$st" == "exited" || "$st" == "dead" ]]; then
      docker logs --tail 50 "$name" || true
      fail "Контейнер ${name} упал (${st})."
    fi
    sleep 3
    elapsed=$((elapsed + 3))
  done
  fail "Таймаут ожидания ${name}."
}

wait_healthy "tm_mysql" 120
wait_healthy "tm_backend" 90
wait_healthy "tm_frontend" 60

log "Применение миграции Alembic 0006..."
"${COMPOSE[@]}" exec -T backend alembic upgrade head
ok "Миграция 0006 применена."

log "Обновление настроек БД (seed)..."
"${COMPOSE[@]}" exec -T backend python -m app.db.seed
ok "Seed завершён."

rm -f /opt/taskm/apply_v1_3_0.sh
ok "Готово! Обновление v1.3.0 установлено, пересобрано и запущено."
