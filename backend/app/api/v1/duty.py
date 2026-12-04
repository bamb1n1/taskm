"""Эндпоинты модуля «Дежурства» (/api/v1/duty)."""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query, status
from fastapi.responses import Response
from app.services.csv_export import build_csv_response
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import require_admin, require_duty_access, require_duty_module_enabled, require_manager_or_admin
from app.db.models import DutyHandoverStatus, User
from app.db.session import get_db
from app.schemas.duty import (
    DutyAssignInitialIn,
    DutyCalendarEntryOut,
    DutyEmergencySwitchIn,
    DutyHandoverAcceptIn,
    DutyHandoverDetailOut,
    DutyHandoverListResponseOut,
    DutyHandoverSubmitIn,
    DutyStateOut,
    DutyTemplateOut,
    DutyTemplateUpdateIn,
)
from app.services import duty_service

_DUTY_STATUS_NAMES = {
    "submitted": "Ожидает принятия",
    "accepted": "Передано, не разрешено",
    "approved": "Разрешено",
    "cancelled": "Отозвано",
}

router = APIRouter(prefix="/duty", tags=["Дежурства"], dependencies=[Depends(require_duty_module_enabled)])


@router.get("/state", response_model=DutyStateOut, summary="Текущее состояние дежурства")
async def get_duty_state(
    _: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyStateOut:
    return await duty_service.get_duty_state(db)


@router.post("/assign-initial", response_model=DutyStateOut, summary="[Рук/Админ] Назначить первого дежурного")
async def assign_initial(
    payload: DutyAssignInitialIn,
    actor: User = Depends(require_manager_or_admin),
    db: AsyncSession = Depends(get_db),
) -> DutyStateOut:
    return await duty_service.assign_initial_duty(db, payload, actor=actor)


@router.post("/emergency-switch", response_model=DutyHandoverDetailOut, summary="[Рук/Админ] Аварийное переключение")
async def emergency_switch(
    payload: DutyEmergencySwitchIn,
    actor: User = Depends(require_manager_or_admin),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverDetailOut:
    return await duty_service.emergency_switch_duty(db, payload, actor=actor)


@router.get("/template", response_model=DutyTemplateOut, summary="Актуальный шаблон карточки передачи")
async def get_template(
    _: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyTemplateOut:
    return await duty_service.get_duty_template(db)


@router.put("/template", response_model=DutyTemplateOut, summary="[Админ] Обновить шаблон карточки передачи")
async def update_template(
    payload: DutyTemplateUpdateIn,
    actor: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> DutyTemplateOut:
    return await duty_service.update_duty_template(db, payload, actor=actor)


@router.get("/handovers", response_model=DutyHandoverListResponseOut, summary="Журнал передач (пагинация по 10)")
async def list_handovers(
    status_filter: Optional[DutyHandoverStatus] = Query(default=None, alias="status"),
    from_user_id: Optional[int] = Query(default=None, description="Кто сдал дежурство"),
    to_user_id: Optional[int] = Query(default=None, description="Кто принял дежурство"),
    date_from: Optional[date] = Query(default=None, description="Дата начала периода (YYYY-MM-DD)"),
    date_to: Optional[date] = Query(default=None, description="Дата окончания периода (YYYY-MM-DD)"),
    limit: int = Query(default=10, ge=1, le=50),
    offset: int = Query(default=0, ge=0),
    _: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverListResponseOut:
    return await duty_service.list_handovers(
        db,
        status_filter=status_filter,
        from_user_id=from_user_id,
        to_user_id=to_user_id,
        date_from=date_from,
        date_to=date_to,
        limit=limit,
        offset=offset,
    )


@router.post("/handovers", response_model=DutyHandoverDetailOut, status_code=status.HTTP_201_CREATED, summary="Сдать дежурство")
async def submit_handover(
    payload: DutyHandoverSubmitIn,
    actor: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverDetailOut:
    return await duty_service.submit_handover(db, payload, actor=actor)


@router.get("/handovers/export", summary="Экспорт журнала передач дежурств в CSV")
async def export_handovers_csv(
    status_filter: Optional[DutyHandoverStatus] = Query(default=None, alias="status"),
    from_user_id: Optional[int] = Query(default=None),
    to_user_id: Optional[int] = Query(default=None),
    date_from: Optional[date] = Query(default=None),
    date_to: Optional[date] = Query(default=None),
    _: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> Response:
    res = await duty_service.list_handovers(
        db, status_filter=status_filter, from_user_id=from_user_id,
        to_user_id=to_user_id, date_from=date_from, date_to=date_to, limit=2000, offset=0,
    )
    rows = [
        [
            h.id,
            h.shift_started_at.strftime("%Y-%m-%d %H:%M") if h.shift_started_at else "",
            h.shift_ended_at.strftime("%Y-%m-%d %H:%M") if h.shift_ended_at else "",
            h.from_user.full_name if h.from_user else "",
            h.to_user.full_name if h.to_user else "",
            h.approved_by.full_name if h.approved_by else "",
            _DUTY_STATUS_NAMES.get(str(h.status), str(h.status)),
            h.receiver_notes or h.emergency_reason or "",
        ]
        for h in res.items
    ]
    return build_csv_response(
        "duty_handovers.csv",
        ["ID", "Начало смены", "Конец смены", "Сдал", "Принял", "Разрешил", "Статус", "Замечания/Причина"],
        rows,
    )


@router.get("/handovers/{handover_id}", response_model=DutyHandoverDetailOut, summary="Полная карточка передачи")
async def get_handover_detail(
    handover_id: int,
    _: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverDetailOut:
    return await duty_service.get_handover_detail(db, handover_id)


@router.patch("/handovers/{handover_id}", response_model=DutyHandoverDetailOut, summary="Редактировать submitted карточку")
async def update_handover(
    handover_id: int,
    payload: DutyHandoverSubmitIn,
    actor: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverDetailOut:
    return await duty_service.update_submitted_handover(db, handover_id, payload, actor=actor)


@router.post("/handovers/{handover_id}/cancel", response_model=DutyHandoverDetailOut, summary="Отозвать submitted карточку")
async def cancel_handover(
    handover_id: int,
    actor: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverDetailOut:
    return await duty_service.cancel_submitted_handover(db, handover_id, actor=actor)


@router.post("/handovers/{handover_id}/accept", response_model=DutyHandoverDetailOut, summary="Принять дежурство")
async def accept_handover(
    handover_id: int,
    payload: DutyHandoverAcceptIn,
    actor: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverDetailOut:
    return await duty_service.accept_handover(db, handover_id, payload, actor=actor)


@router.post("/handovers/{handover_id}/approve", response_model=DutyHandoverDetailOut, summary="[Рук/Админ] Разрешить передачу")
async def approve_handover(
    handover_id: int,
    actor: User = Depends(require_manager_or_admin),
    db: AsyncSession = Depends(get_db),
) -> DutyHandoverDetailOut:
    return await duty_service.approve_handover(db, handover_id, actor=actor)


@router.get("/calendar", response_model=list[DutyCalendarEntryOut], summary="Слой суточных дежурств для календаря")
async def get_duty_calendar(
    date_from: date = Query(...),
    date_to: date = Query(...),
    _: User = Depends(require_duty_access),
    db: AsyncSession = Depends(get_db),
) -> list[DutyCalendarEntryOut]:
    return await duty_service.get_duty_calendar(db, date_from=date_from, date_to=date_to)
