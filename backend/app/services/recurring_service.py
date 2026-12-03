"""Сервис автоматических повторяющихся задач (Recurring Tasks)."""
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


def _parse_hhmm(run_time: str) -> time:
    hh, mm = run_time.strip().split(":")
    return time(hour=int(hh), minute=int(mm))


def calculate_next_run_at(
    *,
    schedule_type: RecurringScheduleType | str,
    run_time: str,
    interval_value: int = 1,
    days_of_week: Optional[list[int]] = None,
    day_of_month: Optional[int] = None,
    after_dt: Optional[datetime] = None,
    from_last_run: bool = False,
) -> datetime:
    """Рассчитывает следующую дату/время запуска (UTC naive), строго большую after_dt."""
    base = (after_dt or utc_now_naive()).replace(second=0, microsecond=0)
    t = _parse_hhmm(run_time)
    stype = schedule_type.value if hasattr(schedule_type, "value") else str(schedule_type)

    if stype == RecurringScheduleType.DAILY.value:
        cand = datetime.combine(base.date(), t)
        if cand <= base:
            cand += timedelta(days=1)
        return cand

    if stype == RecurringScheduleType.INTERVAL_DAYS.value:
        step = max(1, int(interval_value or 1))
        if from_last_run:
            return datetime.combine(base.date() + timedelta(days=step), t)
        cand = datetime.combine(base.date(), t)
        if cand <= base:
            cand += timedelta(days=step)
        return cand

    if stype == RecurringScheduleType.WEEKLY.value:
        valid_days = sorted({int(d) for d in (days_of_week or []) if 0 <= int(d) <= 6})
        if not valid_days:
            valid_days = [0]
        for offset in range(0, 8):
            d = base.date() + timedelta(days=offset)
            if d.weekday() in valid_days:
                cand = datetime.combine(d, t)
                if cand > base:
                    return cand
        return datetime.combine(base.date() + timedelta(days=7), t)

    if stype == RecurringScheduleType.MONTHLY.value:
        target_day = max(1, min(31, int(day_of_month or 1)))
        year, month = base.year, base.month
        for _ in range(0, 14):
            last_dom = calendar.monthrange(year, month)[1]
            day = min(target_day, last_dom)
            cand = datetime(year, month, day, t.hour, t.minute)
            if cand > base:
                return cand
            month += 1
            if month > 12:
                month = 1
                year += 1
        return datetime.combine(base.date() + timedelta(days=30), t)

    cand = datetime.combine(base.date(), t)
    return cand if cand > base else cand + timedelta(days=1)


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
        run_time=rule.run_time,
        deadline_offset_hours=rule.deadline_offset_hours,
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


async def create_rule(
    db: AsyncSession,
    payload: RecurringRuleCreateIn,
    actor: User,
) -> RecurringRuleOut:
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
        col = await db.get(TaskStatus, payload.column_id)
        if col is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Указанная колонка не найдена.")

    clean_checklist = [item.strip()[:255] for item in payload.checklist_template if item.strip()]
    clean_tags = list(dict.fromkeys(int(t) for t in payload.tags))
    now = utc_now_naive()
    next_run = (
        calculate_next_run_at(
            schedule_type=payload.schedule_type,
            run_time=payload.run_time,
            interval_value=payload.interval_value,
            days_of_week=payload.days_of_week,
            day_of_month=payload.day_of_month,
            after_dt=now,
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
        run_time=payload.run_time,
        deadline_offset_hours=payload.deadline_offset_hours,
        is_active=payload.is_active,
        next_run_at=next_run,
        created_by_id=actor.id,
    )
    db.add(rule)
    await db.commit()
    return await get_rule_out(db, rule.id)


async def update_rule(
    db: AsyncSession,
    rule_id: int,
    payload: RecurringRuleUpdateIn,
) -> RecurringRuleOut:
    rule = (
        await db.execute(
            select(RecurringTaskRule).where(RecurringTaskRule.id == rule_id).with_for_update()
        )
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
        if payload.column_id is not None:
            col = await db.get(TaskStatus, payload.column_id)
            if col is None:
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
    if "run_time" in fields_set and payload.run_time is not None:
        rule.run_time = payload.run_time
    if "deadline_offset_hours" in fields_set and payload.deadline_offset_hours is not None:
        rule.deadline_offset_hours = payload.deadline_offset_hours
    if "is_active" in fields_set and payload.is_active is not None:
        rule.is_active = payload.is_active

    if rule.schedule_type == RecurringScheduleType.WEEKLY and not rule.days_of_week:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Для еженедельного расписания выберите хотя бы один день недели.",
        )

    schedule_changed = bool(
        fields_set & {"schedule_type", "interval_value", "days_of_week", "day_of_month", "run_time", "is_active"}
    )
    if not rule.is_active:
        rule.next_run_at = None
    elif schedule_changed or rule.next_run_at is None:
        rule.next_run_at = calculate_next_run_at(
            schedule_type=rule.schedule_type,
            run_time=rule.run_time,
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
    """Создает реальную задачу в БД из правила повторения с учетом модуля дежурств."""
    resolved_assignee_id: Optional[int] = None
    is_duty_task = False

    if rule.assign_to_current_duty:
        duty_enabled = await is_duty_module_enabled(db)
        if duty_enabled:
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
    tags: list[Tag] = []
    if tag_ids:
        tags = list((await db.execute(select(Tag).where(Tag.id.in_(tag_ids)))).scalars().all())

    max_order = (
        await db.execute(select(func.max(Task.board_order)).where(Task.status_id == target_status.id))
    ).scalar_one()

    deadline_dt = now + timedelta(hours=max(1, int(rule.deadline_offset_hours or 24)))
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
        deadline=deadline_dt.date(),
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
    """Ручной внеочередной запуск правила: создает задачу прямо сейчас."""
    rule = (
        await db.execute(
            select(RecurringTaskRule).where(RecurringTaskRule.id == rule_id).with_for_update()
        )
    ).scalar_one_or_none()
    if rule is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Правило повторения не найдено.")

    now = utc_now_naive()
    task = await _create_task_from_rule(db, rule, now)
    rule.last_run_at = now
    if rule.is_active and rule.next_run_at is None:
        rule.next_run_at = calculate_next_run_at(
            schedule_type=rule.schedule_type,
            run_time=rule.run_time,
            interval_value=rule.interval_value,
            days_of_week=rule.days_of_week,
            day_of_month=rule.day_of_month,
            after_dt=now,
            from_last_run=True,
        )
    await db.commit()
    return await task_service.get_task_detail(db, task.id)


async def process_due_rules(db: AsyncSession) -> int:
    """Обрабатывает все активные правила с наступившим сроком (next_run_at <= now)."""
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
                    select(RecurringTaskRule)
                    .where(RecurringTaskRule.id == rid)
                    .with_for_update(skip_locked=True)
                )
            ).scalar_one_or_none()
            if rule is None or not rule.is_active or rule.next_run_at is None or rule.next_run_at > now:
                continue

            await _create_task_from_rule(db, rule, now)
            rule.last_run_at = now
            rule.next_run_at = calculate_next_run_at(
                schedule_type=rule.schedule_type,
                run_time=rule.run_time,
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
