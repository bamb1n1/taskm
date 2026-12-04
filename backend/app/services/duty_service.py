"""Бизнес-логика модуля «Дежурства»."""
from __future__ import annotations

import re
from datetime import date, datetime, time
from typing import Any, Optional

from fastapi import HTTPException, status
from sqlalchemy import func, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import defer, selectinload

from app.core.security import utc_now_naive
from app.services.audit_service import log_audit
from app.services.notification_service import get_manager_and_admin_ids, notify_users
from app.db.models import (
    DutyHandover,
    DutyHandoverStatus,
    DutyHandoverType,
    DutyState,
    DutyTemplate,
    SystemStatusCode,
    Task,
    TaskStatus,
    User,
)
from app.schemas.auth import UserShortOut
from app.schemas.duty import (
    DutyAssignInitialIn,
    DutyCalendarEntryOut,
    DutyEmergencySwitchIn,
    DutyHandoverAcceptIn,
    DutyHandoverDetailOut,
    DutyHandoverListItemOut,
    DutyHandoverListResponseOut,
    DutyHandoverSnapshotOut,
    DutyHandoverSubmitIn,
    DutySnapshotChecklistAnswer,
    DutySnapshotFieldAnswer,
    DutyStateOut,
    DutyTemplateChecklistItem,
    DutyTemplateFieldItem,
    DutyTemplateOut,
    DutyTemplateUpdateIn,
)

_CTRL_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")

DEFAULT_CHECKLIST_SCHEMA: list[dict[str, str]] = [
    {"key": "monitoring_check", "title": "Проверка систем мониторинга и критических алертов"},
    {"key": "backups_check", "title": "Проверка статуса резервного копирования"},
    {"key": "incidents_review", "title": "Разбор инцидентов и журналов безопасности"},
]

DEFAULT_FIELDS_SCHEMA: list[dict[str, str]] = [
    {"key": "fw_changes", "label": "Изменения в МЭ", "default_value": "Изменений нет"},
    {"key": "acl_changes", "label": "Изменения в ACL", "default_value": "Изменений нет"},
    {"key": "incidents_summary", "label": "Инциденты и примечания за смену", "default_value": "Без происшествий"},
]


def _clean_text(value: str) -> str:
    return _CTRL_RE.sub("", value).strip()


async def get_current_duty_user_id(db: AsyncSession) -> Optional[int]:
    state = await db.get(DutyState, 1)
    return state.current_user_id if state is not None else None


async def _get_or_create_duty_state(db: AsyncSession, *, for_update: bool = False) -> DutyState:
    stmt = select(DutyState).where(DutyState.id == 1)
    if for_update:
        stmt = stmt.with_for_update()
    state = (await db.execute(stmt)).scalar_one_or_none()
    if state is None:
        state = DutyState(id=1, current_user_id=None, shift_started_at=None)
        db.add(state)
        await db.flush()
    return state


async def _get_or_create_template(db: AsyncSession) -> DutyTemplate:
    stmt = (
        select(DutyTemplate)
        .options(selectinload(DutyTemplate.updated_by))
        .order_by(DutyTemplate.id.asc())
        .limit(1)
    )
    tpl = (await db.execute(stmt)).scalar_one_or_none()
    if tpl is None:
        tpl = DutyTemplate(
            name="Карточка передачи дежурства",
            checklist_schema=list(DEFAULT_CHECKLIST_SCHEMA),
            fields_schema=list(DEFAULT_FIELDS_SCHEMA),
        )
        db.add(tpl)
        await db.flush()
    return tpl


def _map_handover_list_item(h: DutyHandover) -> DutyHandoverListItemOut:
    return DutyHandoverListItemOut(
        id=h.id,
        handover_type=str(h.handover_type.value if hasattr(h.handover_type, "value") else h.handover_type),
        status=str(h.status.value if hasattr(h.status, "value") else h.status),
        shift_started_at=h.shift_started_at,
        shift_ended_at=h.shift_ended_at,
        from_user=UserShortOut.model_validate(h.from_user) if h.from_user else None,
        to_user=UserShortOut.model_validate(h.to_user) if h.to_user else None,
        approved_by=UserShortOut.model_validate(h.approved_by) if h.approved_by else None,
        approved_at=h.approved_at,
        submitted_at=h.submitted_at,
        accepted_at=h.accepted_at,
        receiver_notes=h.receiver_notes,
        emergency_reason=h.emergency_reason,
        created_at=h.created_at,
        updated_at=h.updated_at,
    )


def _map_handover_detail(h: DutyHandover) -> DutyHandoverDetailOut:
    base = _map_handover_list_item(h)
    raw = h.snapshot_payload if isinstance(h.snapshot_payload, dict) else {}
    snapshot = DutyHandoverSnapshotOut(
        template_name=str(raw.get("template_name") or "Карточка передачи дежурства"),
        checklist=[
            DutySnapshotChecklistAnswer(**item)
            for item in (raw.get("checklist") or [])
            if isinstance(item, dict)
        ],
        fields=[
            DutySnapshotFieldAnswer(**item)
            for item in (raw.get("fields") or [])
            if isinstance(item, dict)
        ],
    )
    return DutyHandoverDetailOut(**base.model_dump(), snapshot_payload=snapshot)


async def _transfer_open_duty_tasks(db: AsyncSession, new_duty_user_id: int) -> int:
    """
    Переводит все открытые рабочие дежурные задачи на нового дежурного.
    Задачи в статусе «Исполнена, на подтверждении» (in_review) и в закрытых статусах
    НЕ переназначаются — на них фиксируется дежурный, передавший задачу на ревью.
    """
    active_status_ids_stmt = select(TaskStatus.id).where(
        TaskStatus.is_closed.is_(False),
        or_(TaskStatus.code.is_(None), TaskStatus.code != SystemStatusCode.IN_REVIEW.value),
    )
    res = await db.execute(
        update(Task)
        .where(
            Task.is_duty_task.is_(True),
            Task.status_id.in_(active_status_ids_stmt),
        )
        .values(assignee_id=new_duty_user_id)
    )
    return int(res.rowcount or 0)


async def _get_eligible_user_or_400(db: AsyncSession, user_id: int) -> User:
    user = await db.get(User, user_id)
    if user is None or not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Выбранный сотрудник не найден или деактивирован.",
        )
    if not user.is_duty_eligible:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Сотрудник «{user.full_name}» не имеет допуска к дежурству.",
        )
    return user


async def get_duty_state(db: AsyncSession) -> DutyStateOut:
    state_stmt = (
        select(DutyState)
        .where(DutyState.id == 1)
        .options(selectinload(DutyState.current_user))
        .execution_options(populate_existing=True)
    )
    state = (await db.execute(state_stmt)).scalar_one_or_none()

    pending_stmt = (
        select(DutyHandover)
        .where(DutyHandover.status == DutyHandoverStatus.SUBMITTED)
        .options(
            defer(DutyHandover.snapshot_payload),
            selectinload(DutyHandover.from_user),
            selectinload(DutyHandover.to_user),
            selectinload(DutyHandover.approved_by),
        )
        .order_by(DutyHandover.id.desc())
        .limit(1)
    )
    pending = (await db.execute(pending_stmt)).scalar_one_or_none()

    eligible_stmt = (
        select(User)
        .where(User.is_active.is_(True), User.is_duty_eligible.is_(True))
        .order_by(User.full_name.asc())
    )
    eligible = list((await db.execute(eligible_stmt)).scalars().all())

    return DutyStateOut(
        current_user=UserShortOut.model_validate(state.current_user)
        if state and state.current_user
        else None,
        shift_started_at=state.shift_started_at if state else None,
        pending_handover=_map_handover_list_item(pending) if pending else None,
        eligible_users=[UserShortOut.model_validate(u) for u in eligible],
    )


async def get_duty_template(db: AsyncSession) -> DutyTemplateOut:
    tpl = await _get_or_create_template(db)
    await db.commit()
    loaded = (
        await db.execute(
            select(DutyTemplate)
            .where(DutyTemplate.id == tpl.id)
            .options(selectinload(DutyTemplate.updated_by))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return DutyTemplateOut(
        id=loaded.id,
        name=loaded.name,
        checklist_schema=[DutyTemplateChecklistItem(**i) for i in (loaded.checklist_schema or [])],
        fields_schema=[DutyTemplateFieldItem(**i) for i in (loaded.fields_schema or [])],
        updated_by=UserShortOut.model_validate(loaded.updated_by) if loaded.updated_by else None,
        created_at=loaded.created_at,
        updated_at=loaded.updated_at,
    )


async def update_duty_template(
    db: AsyncSession,
    payload: DutyTemplateUpdateIn,
    actor: User,
) -> DutyTemplateOut:
    tpl = await _get_or_create_template(db)
    seen_cl: set[str] = set()
    clean_cl: list[dict[str, str]] = []
    for item in payload.checklist_schema:
        key = _clean_text(item.key)
        title = _clean_text(item.title)
        if not key or not title:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Ключ и название пункта чек-листа не могут быть пустыми.",
            )
        if key in seen_cl:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Дублирующийся ключ пункта чек-листа: '{key}'.",
            )
        seen_cl.add(key)
        clean_cl.append({"key": key, "title": title})

    seen_f: set[str] = set()
    clean_fields: list[dict[str, str]] = []
    for item in payload.fields_schema:
        key = _clean_text(item.key)
        label = _clean_text(item.label)
        default_val = _clean_text(item.default_value) or "Изменений нет"
        if not key or not label:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Ключ и название текстового поля не могут быть пустыми.",
            )
        if key in seen_f:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Дублирующийся ключ текстового поля: '{key}'.",
            )
        seen_f.add(key)
        clean_fields.append({"key": key, "label": label, "default_value": default_val})

    tpl.name = _clean_text(payload.name) or "Карточка передачи дежурства"
    tpl.checklist_schema = clean_cl
    tpl.fields_schema = clean_fields
    tpl.updated_by_id = actor.id
    await db.commit()
    return await get_duty_template(db)


async def assign_initial_duty(
    db: AsyncSession,
    payload: DutyAssignInitialIn,
    actor: User,
) -> DutyStateOut:
    state = await _get_or_create_duty_state(db, for_update=True)
    if state.current_user_id is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Текущий дежурный уже назначен. Для принудительной смены используйте аварийное переключение.",
        )
    target_user = await _get_eligible_user_or_400(db, payload.user_id)
    now = utc_now_naive()
    state.current_user_id = target_user.id
    state.shift_started_at = now
    state.updated_by_id = actor.id

    record = DutyHandover(
        handover_type=DutyHandoverType.INITIAL_ASSIGN,
        status=DutyHandoverStatus.APPROVED,
        shift_started_at=now,
        shift_ended_at=now,
        from_user_id=None,
        to_user_id=target_user.id,
        approved_by_id=actor.id,
        approved_at=now,
        accepted_at=now,
        emergency_reason="Первичное назначение дежурного",
        snapshot_payload={
            "template_name": "Первичное назначение дежурного",
            "checklist": [],
            "fields": [],
        },
    )
    db.add(record)
    await _transfer_open_duty_tasks(db, target_user.id)
    await db.commit()
    return await get_duty_state(db)


async def emergency_switch_duty(
    db: AsyncSession,
    payload: DutyEmergencySwitchIn,
    actor: User,
) -> DutyHandoverDetailOut:
    state = await _get_or_create_duty_state(db, for_update=True)
    if state.current_user_id is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Дежурный еще не назначен. Используйте первичное назначение.",
        )
    target_user = await _get_eligible_user_or_400(db, payload.to_user_id)
    if target_user.id == state.current_user_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Выбранный сотрудник уже является текущим дежурным.",
        )

    now = utc_now_naive()
    old_user_id = state.current_user_id
    old_started_at = state.shift_started_at or now

    await db.execute(
        update(DutyHandover)
        .where(DutyHandover.status == DutyHandoverStatus.SUBMITTED)
        .values(status=DutyHandoverStatus.CANCELLED)
    )

    clean_reason = _clean_text(payload.reason)
    record = DutyHandover(
        handover_type=DutyHandoverType.EMERGENCY,
        status=DutyHandoverStatus.APPROVED,
        shift_started_at=old_started_at,
        shift_ended_at=now,
        from_user_id=old_user_id,
        to_user_id=target_user.id,
        approved_by_id=actor.id,
        approved_at=now,
        accepted_at=now,
        emergency_reason=clean_reason,
        snapshot_payload={
            "template_name": "Аварийное переключение дежурного",
            "checklist": [],
            "fields": [
                {
                    "key": "emergency_reason",
                    "label": "Причина аварийного переключения",
                    "value": clean_reason,
                }
            ],
        },
    )
    db.add(record)

    state.current_user_id = target_user.id
    state.shift_started_at = now
    state.updated_by_id = actor.id

    await db.flush()
    await _transfer_open_duty_tasks(db, target_user.id)
    await log_audit(db, action="duty.emergency_switch", actor=actor, entity_type="duty_handover", entity_id=record.id, details={"to_user_id": target_user.id, "reason": clean_reason})
    await db.commit()
    return await get_handover_detail(db, record.id)


def _build_snapshot_from_schema(
    template_name: str,
    checklist_schema: list[dict[str, Any]],
    fields_schema: list[dict[str, Any]],
    payload: DutyHandoverSubmitIn,
) -> dict[str, Any]:
    cl_answers = {item.key: item for item in payload.checklist}
    field_answers = {item.key: item for item in payload.fields}

    snapshot_checklist: list[dict[str, Any]] = []
    for item in checklist_schema:
        key = str(item["key"])
        ans = cl_answers.get(key)
        snapshot_checklist.append(
            {
                "key": key,
                "title": str(item["title"]),
                "is_checked": bool(ans.is_checked) if ans else False,
                "note": _clean_text(ans.note) if ans else "",
            }
        )

    snapshot_fields: list[dict[str, Any]] = []
    for item in fields_schema:
        key = str(item["key"])
        label = str(item["label"])
        ans = field_answers.get(key)
        val = _clean_text(ans.value) if ans else ""
        if not val:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Поле «{label}» обязательно для заполнения.",
            )
        snapshot_fields.append({"key": key, "label": label, "value": val})

    return {
        "template_name": template_name,
        "checklist": snapshot_checklist,
        "fields": snapshot_fields,
    }


async def submit_handover(
    db: AsyncSession,
    payload: DutyHandoverSubmitIn,
    actor: User,
) -> DutyHandoverDetailOut:
    state = await _get_or_create_duty_state(db, for_update=True)
    if state.current_user_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Сдать дежурство может только текущий активный дежурный.",
        )

    existing_submitted = (
        await db.execute(
            select(DutyHandover.id).where(DutyHandover.status == DutyHandoverStatus.SUBMITTED)
        )
    ).scalar_one_or_none()
    if existing_submitted is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Карточка передачи уже создана и ожидает принятия. Вы можете отредактировать или отозвать её.",
        )

    tpl = await _get_or_create_template(db)
    snapshot = _build_snapshot_from_schema(
        tpl.name,
        list(tpl.checklist_schema or []),
        list(tpl.fields_schema or []),
        payload,
    )
    now = utc_now_naive()
    handover = DutyHandover(
        handover_type=DutyHandoverType.REGULAR,
        status=DutyHandoverStatus.SUBMITTED,
        shift_started_at=state.shift_started_at or now,
        shift_ended_at=now,
        from_user_id=actor.id,
        to_user_id=None,
        submitted_at=now,
        snapshot_payload=snapshot,
    )
    db.add(handover)
    await db.commit()
    return await get_handover_detail(db, handover.id)


async def update_submitted_handover(
    db: AsyncSession,
    handover_id: int,
    payload: DutyHandoverSubmitIn,
    actor: User,
) -> DutyHandoverDetailOut:
    handover = (
        await db.execute(
            select(DutyHandover).where(DutyHandover.id == handover_id).with_for_update()
        )
    ).scalar_one_or_none()
    if handover is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Карточка передачи не найдена.")
    if handover.status != DutyHandoverStatus.SUBMITTED:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Редактировать можно только карточку в статусе «Ожидает принятия».",
        )
    if handover.from_user_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Редактировать карточку передачи может только сменяемый дежурный.",
        )

    raw = handover.snapshot_payload if isinstance(handover.snapshot_payload, dict) else {}
    template_name = str(raw.get("template_name") or "Карточка передачи дежурства")
    checklist_schema = [
        {"key": str(i["key"]), "title": str(i["title"])}
        for i in (raw.get("checklist") or [])
        if isinstance(i, dict)
    ]
    fields_schema = [
        {"key": str(i["key"]), "label": str(i["label"])}
        for i in (raw.get("fields") or [])
        if isinstance(i, dict)
    ]
    handover.snapshot_payload = _build_snapshot_from_schema(
        template_name, checklist_schema, fields_schema, payload
    )
    handover.shift_ended_at = utc_now_naive()
    await db.commit()
    return await get_handover_detail(db, handover.id)


async def cancel_submitted_handover(
    db: AsyncSession,
    handover_id: int,
    actor: User,
) -> DutyHandoverDetailOut:
    handover = (
        await db.execute(
            select(DutyHandover).where(DutyHandover.id == handover_id).with_for_update()
        )
    ).scalar_one_or_none()
    if handover is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Карточка передачи не найдена.")
    if handover.status != DutyHandoverStatus.SUBMITTED:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Отозвать можно только карточку, которая еще не принята.",
        )
    if handover.from_user_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Отозвать карточку передачи может только сменяемый дежурный.",
        )
    handover.status = DutyHandoverStatus.CANCELLED
    await db.commit()
    return await get_handover_detail(db, handover.id)


async def accept_handover(
    db: AsyncSession,
    handover_id: int,
    payload: DutyHandoverAcceptIn,
    actor: User,
) -> DutyHandoverDetailOut:
    if not actor.is_duty_eligible:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Принимать дежурство могут только сотрудники с допуском к дежурству.",
        )
    state = await _get_or_create_duty_state(db, for_update=True)
    handover = (
        await db.execute(
            select(DutyHandover).where(DutyHandover.id == handover_id).with_for_update()
        )
    ).scalar_one_or_none()
    if handover is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Карточка передачи не найдена.")
    if handover.status != DutyHandoverStatus.SUBMITTED:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Карточка уже обработана и недоступна для принятия.",
        )
    if handover.from_user_id == actor.id or state.current_user_id == actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Нельзя принять собственную карточку передачи дежурства.",
        )

    now = utc_now_naive()
    handover.to_user_id = actor.id
    handover.receiver_notes = _clean_text(payload.receiver_notes) or None
    handover.accepted_at = now
    handover.shift_ended_at = now
    handover.status = DutyHandoverStatus.ACCEPTED

    state.current_user_id = actor.id
    state.shift_started_at = now
    state.updated_by_id = actor.id

    await _transfer_open_duty_tasks(db, actor.id)
    mgr_ids = await get_manager_and_admin_ids(db)
    await notify_users(
        db, mgr_ids,
        event_type="duty.accepted",
        title="Дежурство принято — требуется разрешение",
        message=f"{actor.full_name} принял(а) смену (карточка #{handover.id}).",
        entity_type="duty",
        entity_id=handover.id,
        exclude_user_id=actor.id,
    )
    await log_audit(db, action="duty.accept", actor=actor, entity_type="duty_handover", entity_id=handover.id)
    await db.commit()
    return await get_handover_detail(db, handover.id)


async def approve_handover(
    db: AsyncSession,
    handover_id: int,
    actor: User,
) -> DutyHandoverDetailOut:
    handover = (
        await db.execute(
            select(DutyHandover).where(DutyHandover.id == handover_id).with_for_update()
        )
    ).scalar_one_or_none()
    if handover is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Карточка передачи не найдена.")
    if handover.status != DutyHandoverStatus.ACCEPTED:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Разрешить можно только принятую карточку передачи (статус «Передано, не разрешено»).",
        )
    handover.status = DutyHandoverStatus.APPROVED
    handover.approved_by_id = actor.id
    handover.approved_at = utc_now_naive()
    await log_audit(db, action="duty.approve", actor=actor, entity_type="duty_handover", entity_id=handover.id)
    await db.commit()
    return await get_handover_detail(db, handover.id)


async def list_handovers(
    db: AsyncSession,
    *,
    status_filter: Optional[DutyHandoverStatus] = None,
    from_user_id: Optional[int] = None,
    to_user_id: Optional[int] = None,
    date_from: Optional[date] = None,
    date_to: Optional[date] = None,
    limit: int = 10,
    offset: int = 0,
) -> DutyHandoverListResponseOut:
    if date_from and date_to and date_from > date_to:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Дата начала периода не может быть позже даты окончания.",
        )

    conditions = []
    if status_filter is not None:
        conditions.append(DutyHandover.status == status_filter)
    if from_user_id is not None:
        conditions.append(DutyHandover.from_user_id == from_user_id)
    if to_user_id is not None:
        conditions.append(DutyHandover.to_user_id == to_user_id)
    if date_from is not None:
        start_dt = datetime.combine(date_from, time.min)
        conditions.append(
            func.coalesce(DutyHandover.shift_ended_at, DutyHandover.shift_started_at) >= start_dt
        )
    if date_to is not None:
        end_dt = datetime.combine(date_to, time.max)
        conditions.append(DutyHandover.shift_started_at <= end_dt)

    count_stmt = select(func.count(DutyHandover.id))
    stmt = (
        select(DutyHandover)
        .options(
            defer(DutyHandover.snapshot_payload),
            selectinload(DutyHandover.from_user),
            selectinload(DutyHandover.to_user),
            selectinload(DutyHandover.approved_by),
        )
        .order_by(DutyHandover.created_at.desc(), DutyHandover.id.desc())
        .limit(limit)
        .offset(offset)
    )
    for cond in conditions:
        count_stmt = count_stmt.where(cond)
        stmt = stmt.where(cond)

    total = (await db.execute(count_stmt)).scalar_one()
    rows = list((await db.execute(stmt)).scalars().all())
    return DutyHandoverListResponseOut(
        total=total,
        limit=limit,
        offset=offset,
        items=[_map_handover_list_item(h) for h in rows],
    )


async def get_handover_detail(db: AsyncSession, handover_id: int) -> DutyHandoverDetailOut:
    stmt = (
        select(DutyHandover)
        .where(DutyHandover.id == handover_id)
        .options(
            selectinload(DutyHandover.from_user),
            selectinload(DutyHandover.to_user),
            selectinload(DutyHandover.approved_by),
        )
        .execution_options(populate_existing=True)
    )
    handover = (await db.execute(stmt)).scalar_one_or_none()
    if handover is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Карточка передачи не найдена.")
    return _map_handover_detail(handover)


async def get_duty_calendar(
    db: AsyncSession,
    *,
    date_from: date,
    date_to: date,
) -> list[DutyCalendarEntryOut]:
    if date_from > date_to:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Дата начала периода не может быть позже даты окончания.",
        )
    range_start = datetime.combine(date_from, time.min)
    range_end = datetime.combine(date_to, time.max)
    now = utc_now_naive()

    stmt = (
        select(DutyHandover)
        .where(
            DutyHandover.handover_type.in_(
                [DutyHandoverType.REGULAR, DutyHandoverType.EMERGENCY]
            ),
            DutyHandover.status.in_(
                [
                    DutyHandoverStatus.SUBMITTED,
                    DutyHandoverStatus.ACCEPTED,
                    DutyHandoverStatus.APPROVED,
                ]
            ),
            DutyHandover.from_user_id.is_not(None),
            DutyHandover.shift_started_at <= range_end,
            func.coalesce(DutyHandover.shift_ended_at, now) >= range_start,
        )
        .options(
            defer(DutyHandover.snapshot_payload),
            selectinload(DutyHandover.from_user),
        )
        .order_by(DutyHandover.shift_started_at.asc(), DutyHandover.id.asc())
    )
    rows = list((await db.execute(stmt)).scalars().all())

    entries: list[DutyCalendarEntryOut] = []
    has_pending_submitted = False
    for h in rows:
        if h.from_user is None:
            continue
        if h.status == DutyHandoverStatus.SUBMITTED:
            has_pending_submitted = True
        entries.append(
            DutyCalendarEntryOut(
                id=h.id,
                user=UserShortOut.model_validate(h.from_user),
                shift_started_at=h.shift_started_at,
                shift_ended_at=h.shift_ended_at,
                status=h.status.value,  # type: ignore[arg-type]
                handover_type=h.handover_type.value,  # type: ignore[arg-type]
            )
        )

    if not has_pending_submitted:
        state_stmt = (
            select(DutyState)
            .where(DutyState.id == 1)
            .options(selectinload(DutyState.current_user))
        )
        state = (await db.execute(state_stmt)).scalar_one_or_none()
        if state and state.current_user and state.shift_started_at:
            if state.shift_started_at <= range_end and now >= range_start:
                entries.append(
                    DutyCalendarEntryOut(
                        id=None,
                        user=UserShortOut.model_validate(state.current_user),
                        shift_started_at=state.shift_started_at,
                        shift_ended_at=None,
                        status="active",
                        handover_type="active",
                    )
                )

    return entries
