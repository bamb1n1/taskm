"""
Эндпоинт краткой аналитики по сотрудникам:
количество выполненных задач («Закрыта»), заваленных («Задача невыполнена»)
и их процентное соотношение.
"""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from fastapi.responses import Response
from app.services.csv_export import build_csv_response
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


@router.get("/employees/export", summary="Экспорт сводки аналитики по сотрудникам в CSV")
async def export_employees_analytics_csv(
    date_from: Optional[date] = Query(default=None),
    date_to: Optional[date] = Query(default=None),
    include_inactive: bool = Query(default=False),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Response:
    data = await task_service.get_employees_analytics(
        db, date_from=date_from, date_to=date_to, include_inactive=include_inactive
    )
    rows = [
        [
            item.full_name,
            item.username,
            item.completed_count,
            item.failed_count,
            item.total_finalized,
            f"{item.completed_percent:.1f}%",
            item.in_progress_count,
        ]
        for item in data.employees
    ]
    return build_csv_response(
        "analytics_employees.csv",
        ["Сотрудник", "Логин", "Выполнено", "Невыполнено", "Всего закрыто", "% успешности", "В работе"],
        rows,
    )
