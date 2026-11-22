"""
Эндпоинты управления типами задач (CRUD строго для Администратора) и тегами задач.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_admin, require_permission
from app.db.models import PermissionCode, User
from app.db.session import get_db
from app.schemas.task import (
    TagCreateIn,
    TagOut,
    TagUpdateIn,
    TaskTypeCreateIn,
    TaskTypeOut,
    TaskTypeUpdateIn,
)
from app.services import kanban_service

router = APIRouter(tags=["Типы задач и теги"])


# =============================================================================
# Типы задач
# =============================================================================
@router.get("/task-types", response_model=list[TaskTypeOut], summary="Список типов задач")
async def get_task_types(
    only_active: bool = Query(default=False),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[TaskTypeOut]:
    items = await kanban_service.list_task_types(db, only_active=only_active)
    return [TaskTypeOut.model_validate(i) for i in items]


@router.post(
    "/task-types",
    response_model=TaskTypeOut,
    status_code=status.HTTP_201_CREATED,
    summary="[Админ] Создать тип задач",
)
async def create_task_type(
    payload: TaskTypeCreateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> TaskTypeOut:
    created = await kanban_service.create_task_type(db, payload)
    return TaskTypeOut.model_validate(created)


@router.patch(
    "/task-types/{task_type_id}",
    response_model=TaskTypeOut,
    summary="[Админ] Изменить тип задач и его HEX-цвет",
)
async def update_task_type(
    task_type_id: int,
    payload: TaskTypeUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> TaskTypeOut:
    updated = await kanban_service.update_task_type(db, task_type_id, payload)
    return TaskTypeOut.model_validate(updated)


@router.delete(
    "/task-types/{task_type_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="[Админ] Удалить тип задач",
)
async def delete_task_type(
    task_type_id: int,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kanban_service.delete_task_type(db, task_type_id)


# =============================================================================
# Теги задач
# =============================================================================
@router.get("/tags", response_model=list[TagOut], summary="Список всех тегов")
async def get_tags(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[TagOut]:
    tags = await kanban_service.list_tags(db)
    return [TagOut.model_validate(t) for t in tags]


@router.post("/tags", response_model=TagOut, status_code=status.HTTP_201_CREATED, summary="Создать тег")
async def create_tag(
    payload: TagCreateIn,
    _: User = Depends(require_permission(PermissionCode.TASK_CREATE)),
    db: AsyncSession = Depends(get_db),
) -> TagOut:
    tag = await kanban_service.create_tag(db, payload)
    return TagOut.model_validate(tag)


@router.patch("/tags/{tag_id}", response_model=TagOut, summary="Редактировать тег")
async def update_tag(
    tag_id: int,
    payload: TagUpdateIn,
    _: User = Depends(require_permission(PermissionCode.TASK_EDIT)),
    db: AsyncSession = Depends(get_db),
) -> TagOut:
    tag = await kanban_service.update_tag(db, tag_id, payload)
    return TagOut.model_validate(tag)


@router.delete(
    "/tags/{tag_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="[Админ] Удалить тег",
)
async def delete_tag(
    tag_id: int,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kanban_service.delete_tag(db, tag_id)
