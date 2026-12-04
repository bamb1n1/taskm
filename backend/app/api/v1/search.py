"""Глобальный поиск по задачам (включая старые закрытые и комментарии), БЗ и контактам."""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.rbac import get_current_user
from app.db.models import Contact, KbPage, Task, TaskComment, User
from app.db.session import get_db
from app.services.app_settings_service import get_all_module_flags

router = APIRouter(prefix="/search", tags=["Поиск"])


class GlobalSearchTaskHit(BaseModel):
    id: int
    title: str
    status_name: str
    status_color: str
    is_closed: bool
    assignee_name: Optional[str] = None
    deadline: Optional[date] = None


class GlobalSearchKbHit(BaseModel):
    id: int
    title: str
    snippet: str


class GlobalSearchContactHit(BaseModel):
    id: int
    full_name: str
    phones: list[str]
    organization: Optional[str] = None
    department: Optional[str] = None


class GlobalSearchOut(BaseModel):
    tasks: list[GlobalSearchTaskHit]
    kb_pages: list[GlobalSearchKbHit]
    contacts: list[GlobalSearchContactHit]


@router.get("", response_model=GlobalSearchOut, summary="Глобальный поиск по системе")
async def global_search(
    q: str = Query(..., min_length=2, max_length=120),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> GlobalSearchOut:
    needle = q.strip()
    pattern = f"%{needle}%"
    flags = await get_all_module_flags(db)

    # 1. Задачи (включая архивные/закрытые и совпадения в комментариях)
    comment_task_ids = select(TaskComment.task_id).where(TaskComment.body.ilike(pattern))
    task_rows = list(
        (
            await db.execute(
                select(Task)
                .options(selectinload(Task.status), selectinload(Task.assignee))
                .where(
                    or_(
                        Task.title.ilike(pattern),
                        Task.description.ilike(pattern),
                        Task.id.in_(comment_task_ids),
                    )
                )
                .order_by(Task.updated_at.desc())
                .limit(15)
            )
        )
        .scalars()
        .all()
    )
    tasks_out = [
        GlobalSearchTaskHit(
            id=t.id,
            title=t.title,
            status_name=t.status.name if t.status else "",
            status_color=(t.status.color_hex or "#64748B") if t.status else "#64748B",
            is_closed=bool(t.status.is_closed) if t.status else False,
            assignee_name=t.assignee.full_name if t.assignee else None,
            deadline=t.deadline,
        )
        for t in task_rows
    ]

    # 2. База знаний
    kb_out: list[GlobalSearchKbHit] = []
    if flags.get("kb_module_enabled", True):
        kb_rows = list(
            (
                await db.execute(
                    select(KbPage)
                    .where(or_(KbPage.title.ilike(pattern), KbPage.content.ilike(pattern)))
                    .order_by(KbPage.updated_at.desc())
                    .limit(10)
                )
            )
            .scalars()
            .all()
        )
        for p in kb_rows:
            plain = (p.content or "").replace("\n", " ").strip()
            kb_out.append(GlobalSearchKbHit(id=p.id, title=p.title, snippet=plain[:140]))

    # 3. Контакты
    contacts_out: list[GlobalSearchContactHit] = []
    if flags.get("contacts_module_enabled", True):
        c_rows = list(
            (
                await db.execute(
                    select(Contact)
                    .order_by(Contact.full_name.asc())
                    .limit(200)
                )
            )
            .scalars()
            .all()
        )
        low = needle.lower()
        for c in c_rows:
            hay = " ".join(
                [c.full_name or "", c.organization or "", c.department or "", " ".join(c.phones or [])]
            ).lower()
            if low in hay:
                contacts_out.append(
                    GlobalSearchContactHit(
                        id=c.id,
                        full_name=c.full_name,
                        phones=c.phones or [],
                        organization=c.organization,
                        department=c.department,
                    )
                )
                if len(contacts_out) >= 10:
                    break

    return GlobalSearchOut(tasks=tasks_out, kb_pages=kb_out, contacts=contacts_out)
