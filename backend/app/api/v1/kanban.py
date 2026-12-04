"""
Эндпоинты единой командной канбан-доски:
- Получение доски с колонками и карточками (+ фильтрация).
- Перемещение карточек между колонками и изменение порядка (drag-and-drop)
  с проверкой WIP-лимита и чек-листа.
- Управление колонками (создание, переименование, порядок, WIP-лимит, удаление)
  по праву `kanban:manage_columns`.
"""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_permission
from app.db.models import PermissionCode, TaskPriority, User
from app.db.session import get_db
from app.schemas.task import (
    KanbanBoardOut,
    KanbanColumnCreateIn,
    KanbanColumnOut,
    KanbanColumnsReorderIn,
    KanbanColumnUpdateIn,
    MoveTaskIn,
    TaskDetailOut,
)
from app.services import kanban_service, task_service

router = APIRouter(prefix="/kanban", tags=["Канбан-доска"])


@router.get(
    "/board",
    response_model=KanbanBoardOut,
    summary="Получить общую канбан-доску с колонками и карточками",
)
async def get_board(
    q: Optional[str] = Query(default=None, description="Поиск по заголовку и описанию"),
    assignee_id: Optional[int] = Query(default=None),
    task_type_id: Optional[int] = Query(default=None),
    priority: Optional[TaskPriority] = Query(default=None),
    tag_ids: Optional[list[int]] = Query(default=None),
    only_overdue: bool = Query(default=False),
    only_duty: bool = Query(default=False),
    status_slug: Optional[str] = Query(default=None),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KanbanBoardOut:
    return await task_service.get_kanban_board(
        db,
        q=q,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
        only_overdue=only_overdue,
        only_duty=only_duty,
        status_slug=status_slug,
    )


@router.post(
    "/tasks/{task_id}/move",
    response_model=TaskDetailOut,
    summary="Переместить карточку задачи (drag-and-drop) с проверкой прав, чек-листа и WIP-лимита",
)
async def move_task(
    task_id: int,
    payload: MoveTaskIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    await kanban_service.move_task_on_board(db, task_id, payload, actor=current_user)
    return await task_service.get_task_detail(db, task_id)


# =============================================================================
# Управление колонками канбана (по умолчанию Администратор и Руководитель)
# =============================================================================
@router.get(
    "/columns",
    response_model=list[KanbanColumnOut],
    summary="Список колонок (статусов) канбан-доски",
)
async def get_columns(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KanbanColumnOut]:
    columns = await kanban_service.list_columns(db)
    return [KanbanColumnOut.model_validate(c) for c in columns]


@router.post(
    "/columns",
    response_model=KanbanColumnOut,
    status_code=status.HTTP_201_CREATED,
    summary="Создать новую колонку канбана",
)
async def create_column(
    payload: KanbanColumnCreateIn,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> KanbanColumnOut:
    col = await kanban_service.create_column(db, payload)
    return KanbanColumnOut.model_validate(col)


@router.put(
    "/columns/reorder",
    response_model=list[KanbanColumnOut],
    summary="Изменить порядок колонок канбана",
)
async def reorder_columns(
    payload: KanbanColumnsReorderIn,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> list[KanbanColumnOut]:
    columns = await kanban_service.reorder_columns(db, payload)
    return [KanbanColumnOut.model_validate(c) for c in columns]


@router.patch(
    "/columns/{column_id}",
    response_model=KanbanColumnOut,
    summary="Переименовать колонку, изменить цвет, порядок или WIP-лимит",
)
async def update_column(
    column_id: int,
    payload: KanbanColumnUpdateIn,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> KanbanColumnOut:
    col = await kanban_service.update_column(db, column_id, payload)
    return KanbanColumnOut.model_validate(col)


@router.delete(
    "/columns/{column_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить несистемную пустую колонку канбана",
)
async def delete_column(
    column_id: int,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kanban_service.delete_column(db, column_id)
