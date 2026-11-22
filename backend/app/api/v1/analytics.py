"""
Эндпоинт краткой аналитики по сотрудникам:
количество выполненных задач («Закрыта»), заваленных («Задача невыполнена»)
и их процентное соотношение.
"""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.db.models import User
from app.db.session import get_db
from app.schemas.task import EmployeeAnalyticsResponseOut
from app.services import task_service

router = APIRouter(prefix="/analytics", tags=["Аналитика"])


@router.get(
    "/employees",
    response_model=EmployeeAnalyticsResponseOut,
    summary="Статистика выполненных и заваленных задач по каждому сотруднику",
)
async def get_employees_analytics(
    date_from: Optional[date] = Query(default=None, description="Фильтр по дедлайну с даты"),
    date_to: Optional[date] = Query(default=None, description="Фильтр по дедлайну по дату"),
    include_inactive: bool = Query(
        default=False,
        description="Включать ли деактивированных сотрудников в отчет",
    ),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> EmployeeAnalyticsResponseOut:
    return await task_service.get_employees_analytics(
        db,
        date_from=date_from,
        date_to=date_to,
        include_inactive=include_inactive,
    )
