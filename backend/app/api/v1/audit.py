"""Эндпоинты единого журнала аудита (/api/v1/audit) с русификацией."""
from __future__ import annotations

from datetime import date, datetime, time
from typing import Any, Optional

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import require_manager_or_admin
from app.db.models import AuditLog, User
from app.db.session import get_db
from app.services.audit_service import (
    AUDIT_ACTION_LABELS,
    format_details_ru,
    get_action_label,
    get_entity_label,
)

router = APIRouter(prefix="/audit", tags=["Журнал аудита"])


class AuditActionOptionOut(BaseModel):
    code: str
    label: str


class AuditLogItemOut(BaseModel):
    id: int
    actor_id: Optional[int] = None
    actor_username: str
    action: str
    action_label: str
    entity_type: Optional[str] = None
    entity_id: Optional[int] = None
    entity_label: Optional[str] = None
    ip_address: Optional[str] = None
    details: Optional[dict[str, Any]] = None
    details_text: Optional[str] = None
    created_at: datetime


class AuditLogListOut(BaseModel):
    items: list[AuditLogItemOut]
    total: int
    limit: int
    offset: int
    action_options: list[AuditActionOptionOut]


@router.get("", response_model=AuditLogListOut, summary="[Рук/Админ] Просмотр журнала аудита")
async def list_audit_logs(
    action: Optional[str] = Query(default=None),
    actor_username: Optional[str] = Query(default=None),
    date_from: Optional[date] = Query(default=None),
    date_to: Optional[date] = Query(default=None),
    limit: int = Query(default=25, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    _: User = Depends(require_manager_or_admin),
    db: AsyncSession = Depends(get_db),
) -> AuditLogListOut:
    filters = []
    if action and action.strip():
        needle = action.strip()
        low = needle.lower()
        matched = [c for c, lbl in AUDIT_ACTION_LABELS.items() if low in c.lower() or low in lbl.lower()]
        filters.append(or_(AuditLog.action.in_(matched), AuditLog.action.ilike(f"%{needle}%")) if matched else AuditLog.action.ilike(f"%{needle}%"))
    if actor_username and actor_username.strip():
        filters.append(AuditLog.actor_username.ilike(f"%{actor_username.strip()}%"))
    if date_from:
        filters.append(AuditLog.created_at >= datetime.combine(date_from, time.min))
    if date_to:
        filters.append(AuditLog.created_at <= datetime.combine(date_to, time.max))

    total = (await db.execute(select(func.count(AuditLog.id)).where(*filters))).scalar_one()
    rows = list(
        (await db.execute(select(AuditLog).where(*filters).order_by(AuditLog.created_at.desc(), AuditLog.id.desc()).limit(limit).offset(offset)))
        .scalars()
        .all()
    )
    items = [
        AuditLogItemOut(
            id=r.id, actor_id=r.actor_id, actor_username=r.actor_username,
            action=r.action, action_label=get_action_label(r.action),
            entity_type=r.entity_type, entity_id=r.entity_id,
            entity_label=get_entity_label(r.entity_type, r.entity_id),
            ip_address=r.ip_address, details=r.details,
            details_text=format_details_ru(r.details), created_at=r.created_at,
        )
        for r in rows
    ]
    options = [AuditActionOptionOut(code=k, label=v) for k, v in AUDIT_ACTION_LABELS.items()]
    return AuditLogListOut(items=items, total=int(total or 0), limit=limit, offset=offset, action_options=options)
