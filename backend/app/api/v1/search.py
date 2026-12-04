"""Глобальный поиск по задачам, карточкам дежурств, базе знаний и контактам."""
from __future__ import annotations

from datetime import date, datetime
from typing import Any, Optional

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.rbac import get_current_user
from app.core.sanitize import strip_html_to_text
from app.db.models import (
    Contact,
    DutyHandover,
    DutyHandoverStatus,
    DutyHandoverType,
    KbPage,
    RoleCode,
    Task,
    TaskComment,
    User,
)
from app.db.session import get_db
from app.services.app_settings_service import get_all_module_flags

router = APIRouter(prefix="/search", tags=["Поиск"])

_DUTY_STATUS_RU = {
    DutyHandoverStatus.SUBMITTED: "Ожидает принятия",
    DutyHandoverStatus.ACCEPTED: "Передано, не разрешено",
    DutyHandoverStatus.APPROVED: "Разрешено",
    DutyHandoverStatus.CANCELLED: "Отозвано",
}


class GlobalSearchTaskHit(BaseModel):
    id: int
    title: str
    status_name: str
    status_color: str
    is_closed: bool
    assignee_name: Optional[str] = None
    deadline: Optional[date] = None


class GlobalSearchDutyHit(BaseModel):
    id: int
    title: str
    status_label: str
    shift_started_at: datetime
    snippet: str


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
    duty_handovers: list[GlobalSearchDutyHit]
    kb_pages: list[GlobalSearchKbHit]
    contacts: list[GlobalSearchContactHit]


def _extract_duty_snippet(h: DutyHandover, low: str) -> Optional[str]:
    candidates: list[str] = []
    if h.from_user:
        candidates.append(f"Сдал: {h.from_user.full_name} (@{h.from_user.username})")
    if h.to_user:
        candidates.append(f"Принял: {h.to_user.full_name} (@{h.to_user.username})")
    if h.approved_by:
        candidates.append(f"Разрешил: {h.approved_by.full_name}")
    if h.receiver_notes:
        candidates.append(f"Замечания: {h.receiver_notes}")
    if h.emergency_reason:
        candidates.append(f"Причина аварийной смены: {h.emergency_reason}")
    snap: Any = h.snapshot_payload or {}
    if isinstance(snap, dict):
        for item in snap.get("checklist") or []:
            if isinstance(item, dict):
                t, n = str(item.get("title") or "").strip(), str(item.get("note") or "").strip()
                if t or n:
                    candidates.append(f"{t}: {n}" if n else t)
        for fld in snap.get("fields") or []:
            if isinstance(fld, dict):
                lbl, val = str(fld.get("label") or "").strip(), str(fld.get("value") or "").strip()
                if lbl or val:
                    candidates.append(f"{lbl}: {val}" if lbl else val)
    for text in candidates:
        if low in text.lower():
            return " ".join(text.split())[:160]
    return None


@router.get("", response_model=GlobalSearchOut, summary="Глобальный поиск по системе")
async def global_search(
    q: str = Query(..., min_length=2, max_length=120),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> GlobalSearchOut:
    needle = q.strip()
    if len(needle) < 2:
        return GlobalSearchOut(tasks=[], duty_handovers=[], kb_pages=[], contacts=[])
    low = needle.lower()
    pattern = f"%{needle}%"
    flags = await get_all_module_flags(db)

    # 1. Задачи (включая архив и комментарии; исключаем ложные совпадения по HTML-тегам)
    comment_matched_ids = set(
        (await db.execute(select(TaskComment.task_id).where(TaskComment.body.ilike(pattern)))).scalars().all()
    )
    task_conds = [Task.title.ilike(pattern), Task.description.ilike(pattern)]
    if comment_matched_ids:
        task_conds.append(Task.id.in_(comment_matched_ids))
    task_rows = list(
        (
            await db.execute(
                select(Task)
                .options(selectinload(Task.status), selectinload(Task.assignee))
                .where(or_(*task_conds))
                .order_by(Task.updated_at.desc())
                .limit(60)
            )
        )
        .scalars()
        .all()
    )
    tasks_out: list[GlobalSearchTaskHit] = []
    for t in task_rows:
        plain_desc = strip_html_to_text(t.description or "").lower()
        if low in (t.title or "").lower() or low in plain_desc or t.id in comment_matched_ids:
            tasks_out.append(
                GlobalSearchTaskHit(
                    id=t.id, title=t.title,
                    status_name=t.status.name if t.status else "",
                    status_color=(t.status.color_hex or "#64748B") if t.status else "#64748B",
                    is_closed=bool(t.status.is_closed) if t.status else False,
                    assignee_name=t.assignee.full_name if t.assignee else None,
                    deadline=t.deadline,
                )
            )
            if len(tasks_out) >= 15:
                break

    # 2. Карточки передачи дежурства (строго для допущенных к разделу)
    duty_out: list[GlobalSearchDutyHit] = []
    can_duty = (
        current_user.is_admin
        or (current_user.role is not None and current_user.role.code == RoleCode.MANAGER)
        or current_user.is_duty_eligible
    )
    if flags.get("duty_module_enabled", True) and can_duty:
        duty_rows = list(
            (
                await db.execute(
                    select(DutyHandover)
                    .options(
                        selectinload(DutyHandover.from_user),
                        selectinload(DutyHandover.to_user),
                        selectinload(DutyHandover.approved_by),
                    )
                    .order_by(DutyHandover.created_at.desc(), DutyHandover.id.desc())
                    .limit(1000)
                )
            )
            .scalars()
            .all()
        )
        for h in duty_rows:
            snippet = _extract_duty_snippet(h, low)
            if snippet is None:
                continue
            if h.handover_type == DutyHandoverType.EMERGENCY:
                st_label = "Аварийная смена"
            elif h.handover_type == DutyHandoverType.INITIAL_ASSIGN:
                st_label = "Назначение"
            else:
                st_label = _DUTY_STATUS_RU.get(h.status, h.status.value)
            frm = h.from_user.full_name if h.from_user else "—"
            to = h.to_user.full_name if h.to_user else "Ожидает принятия"
            duty_out.append(
                GlobalSearchDutyHit(
                    id=h.id, title=f"Карточка #{h.id} • {frm} → {to}",
                    status_label=st_label, shift_started_at=h.shift_started_at, snippet=snippet,
                )
            )
            if len(duty_out) >= 10:
                break

    # 3. База знаний (исключаем совпадения только в HTML-тегах)
    kb_out: list[GlobalSearchKbHit] = []
    if flags.get("kb_module_enabled", True):
        kb_rows = list(
            (await db.execute(select(KbPage).where(or_(KbPage.title.ilike(pattern), KbPage.content.ilike(pattern))).order_by(KbPage.updated_at.desc()).limit(40)))
            .scalars()
            .all()
        )
        for p in kb_rows:
            plain = " ".join(strip_html_to_text(p.content or "").split())
            if low in (p.title or "").lower() or low in plain.lower():
                kb_out.append(GlobalSearchKbHit(id=p.id, title=p.title, snippet=plain[:140]))
                if len(kb_out) >= 10:
                    break

    # 4. Контакты
    contacts_out: list[GlobalSearchContactHit] = []
    if flags.get("contacts_module_enabled", True):
        c_rows = list((await db.execute(select(Contact).order_by(Contact.full_name.asc()).limit(2000))).scalars().all())
        for c in c_rows:
            hay = " ".join([c.full_name or "", c.organization or "", c.department or "", " ".join(c.phones or [])]).lower()
            if low in hay:
                contacts_out.append(GlobalSearchContactHit(id=c.id, full_name=c.full_name, phones=c.phones or [], organization=c.organization, department=c.department))
                if len(contacts_out) >= 10:
                    break

    return GlobalSearchOut(tasks=tasks_out, duty_handovers=duty_out, kb_pages=kb_out, contacts=contacts_out)
