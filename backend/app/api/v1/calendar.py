"""
Эндпоинты календаря дедлайнов:
- Получение задач по диапазону дат дедлайна (с опциональными фильтрами).
- Быстрое обновление даты дедлайна при перетаскивании карточки в календаре.
"""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.db.models import TaskPriority, User
from app.db.session import get_db
from app.schemas.task import CalendarTaskOut, QuickDeadlineUpdateIn
from app.services import task_service

router = APIRouter(prefix="/calendar", tags=["Календарь"])


@router.get(
    "/tasks",
    response_model=list[CalendarTaskOut],
    summary="Получить задачи по диапазону дат дедлайна",
)
async def get_calendar_tasks(
    date_from: date = Query(..., description="Начало диапазона (включительно), YYYY-MM-DD"),
    date_to: date = Query(..., description="Конец диапазона (включительно), YYYY-MM-DD"),
    assignee_id: Optional[int] = Query(default=None),
    task_type_id: Optional[int] = Query(default=None),
    priority: Optional[TaskPriority] = Query(default=None),
    tag_ids: Optional[list[int]] = Query(default=None),
    include_closed: bool = Query(default=True),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[CalendarTaskOut]:
    return await task_service.get_calendar_tasks(
        db,
        date_from=date_from,
        date_to=date_to,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
        include_closed=include_closed,
    )


@router.patch(
    "/tasks/{task_id}/deadline",
    response_model=CalendarTaskOut,
    summary="Быстро обновить дату дедлайна задачи (drag-and-drop в календаре)",
)
async def quick_update_deadline(
    task_id: int,
    payload: QuickDeadlineUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CalendarTaskOut:
    return await task_service.quick_update_task_deadline(db, task_id, payload, actor=current_user)
