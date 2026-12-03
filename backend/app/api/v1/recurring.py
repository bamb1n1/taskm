"""Эндпоинты управления автоматическими повторяющимися задачами (/api/v1/recurring)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import require_permission
from app.db.models import PermissionCode, User
from app.db.session import get_db
from app.schemas.recurring import RecurringRuleCreateIn, RecurringRuleOut, RecurringRuleUpdateIn
from app.schemas.task import TaskDetailOut
from app.services import recurring_service

router = APIRouter(
    prefix="/recurring",
    tags=["Повторяющиеся задачи"],
    dependencies=[Depends(require_permission(PermissionCode.RECURRING_MANAGE))],
)


@router.get("", response_model=list[RecurringRuleOut], summary="Список правил повторяющихся задач")
async def list_recurring_rules(
    db: AsyncSession = Depends(get_db),
) -> list[RecurringRuleOut]:
    return await recurring_service.list_rules(db)


@router.post(
    "",
    response_model=RecurringRuleOut,
    status_code=status.HTTP_201_CREATED,
    summary="Создать правило повторяющейся задачи",
)
async def create_recurring_rule(
    payload: RecurringRuleCreateIn,
    actor: User = Depends(require_permission(PermissionCode.RECURRING_MANAGE)),
    db: AsyncSession = Depends(get_db),
) -> RecurringRuleOut:
    return await recurring_service.create_rule(db, payload, actor=actor)


@router.patch("/{rule_id}", response_model=RecurringRuleOut, summary="Редактировать / поставить на паузу правило")
async def update_recurring_rule(
    rule_id: int,
    payload: RecurringRuleUpdateIn,
    db: AsyncSession = Depends(get_db),
) -> RecurringRuleOut:
    return await recurring_service.update_rule(db, rule_id, payload)


@router.delete("/{rule_id}", status_code=status.HTTP_204_NO_CONTENT, summary="Удалить правило")
async def delete_recurring_rule(
    rule_id: int,
    db: AsyncSession = Depends(get_db),
) -> None:
    await recurring_service.delete_rule(db, rule_id)


@router.post("/{rule_id}/run-now", response_model=TaskDetailOut, summary="Внеочередной ручной запуск правила")
async def run_recurring_rule_now(
    rule_id: int,
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await recurring_service.run_rule_now(db, rule_id)
