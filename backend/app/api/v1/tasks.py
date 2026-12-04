"""
Эндпоинты задач:
- CRUD задач + поиск по заголовку/описанию + фильтрация по исполнителю, типу, тегам, приоритету.
- Чек-листы (подзадачи), блокирующие перевод в «Закрыта».
- Загрузка, скачивание и удаление вложений.
- Комментарии к задачам.
"""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, File, Query, UploadFile, status
from fastapi.responses import FileResponse, Response
from pydantic import BaseModel, Field
from app.services.csv_export import build_csv_response
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.db.models import TaskPriority, User
from app.db.session import get_db
from app.schemas.task import (
    AttachmentOut,
    ChecklistItemCreateIn,
    ChecklistItemOut,
    ChecklistItemUpdateIn,
    CommentCreateIn,
    CommentOut,
    CommentUpdateIn,
    TaskCreateIn,
    TaskDetailOut,
    TaskListResponseOut,
    TaskUpdateIn,
)
from app.services import task_service
from app.services.file_storage import file_storage

router = APIRouter(prefix="/tasks", tags=["Задачи"])


# =============================================================================
# CRUD задач + поиск и фильтрация
# =============================================================================
@router.get(
    "",
    response_model=TaskListResponseOut,
    summary="Список задач с поиском по заголовку/описанию и фильтрацией",
)
async def list_tasks(
    q: Optional[str] = Query(default=None, description="Поиск по заголовку и описанию"),
    assignee_id: Optional[int] = Query(default=None, description="Фильтр по исполнителю"),
    author_id: Optional[int] = Query(default=None, description="Фильтр по автору"),
    task_type_id: Optional[int] = Query(default=None, description="Фильтр по типу задачи"),
    status_id: Optional[int] = Query(default=None, description="Фильтр по статусу"),
    priority: Optional[TaskPriority] = Query(default=None, description="Фильтр по приоритету"),
    tag_ids: Optional[list[int]] = Query(default=None, description="Фильтр по ID тегов"),
    is_closed: Optional[bool] = Query(default=None, description="Только открытые или закрытые"),
    include_old_closed: bool = Query(default=False, description="Включать закрытые задачи старше 2 недель"),
    deadline_from: Optional[date] = Query(default=None),
    deadline_to: Optional[date] = Query(default=None),
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskListResponseOut:
    return await task_service.list_tasks(
        db,
        q=q,
        assignee_id=assignee_id,
        author_id=author_id,
        task_type_id=task_type_id,
        status_id=status_id,
        priority=priority,
        tag_ids=tag_ids,
        is_closed=is_closed,
        include_old_closed=include_old_closed,
        deadline_from=deadline_from,
        deadline_to=deadline_to,
        limit=limit,
        offset=offset,
    )


@router.post("", response_model=TaskDetailOut, status_code=status.HTTP_201_CREATED, summary="Создать задачу")
async def create_task(
    payload: TaskCreateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await task_service.create_task(db, payload, actor=current_user)


class ReturnFromReviewIn(BaseModel):
    reason: str = Field(..., min_length=2, max_length=1000)


@router.get("/export", summary="Экспорт задач в CSV (Excel)")
async def export_tasks_csv(
    q: Optional[str] = Query(default=None),
    assignee_id: Optional[int] = Query(default=None),
    task_type_id: Optional[int] = Query(default=None),
    priority: Optional[TaskPriority] = Query(default=None),
    only_overdue: bool = Query(default=False),
    only_duty: bool = Query(default=False),
    status_slug: Optional[str] = Query(default=None),
    include_old_closed: bool = Query(default=True),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> Response:
    res = await task_service.list_tasks(
        db, q=q, assignee_id=assignee_id, task_type_id=task_type_id,
        priority=priority, include_old_closed=include_old_closed, limit=5000, offset=0,
    )
    items = res.items
    if only_overdue:
        today = date.today()
        items = [t for t in items if t.deadline and t.deadline < today and not t.status.is_closed]
    if only_duty:
        items = [t for t in items if t.is_duty_task]
    if status_slug:
        items = [t for t in items if t.status.code == status_slug]
    rows = [
        [
            t.id, t.title, t.status.name, t.priority.value,
            t.author.full_name if t.author else "",
            t.assignee.full_name if t.assignee else "",
            t.deadline.isoformat() if t.deadline else "",
            t.created_at.strftime("%Y-%m-%d %H:%M"),
            t.closed_at.strftime("%Y-%m-%d %H:%M") if t.closed_at else "",
        ]
        for t in items
    ]
    return build_csv_response(
        "tasks_export.csv",
        ["ID", "Название", "Статус", "Приоритет", "Автор", "Исполнитель", "Дедлайн", "Создана", "Закрыта"],
        rows,
    )


@router.post("/{task_id}/return-from-review", response_model=TaskDetailOut, summary="[Рук/Админ] Вернуть задачу с проверки в работу")
async def return_from_review(
    task_id: int,
    payload: ReturnFromReviewIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await task_service.return_task_from_review(db, task_id, payload.reason, actor=current_user)


@router.get("/{task_id}", response_model=TaskDetailOut, summary="Получить детальную карточку задачи")
async def get_task(
    task_id: int,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await task_service.get_task_detail(db, task_id)


@router.patch(
    "/{task_id}",
    response_model=TaskDetailOut,
    summary="Редактировать задачу или сменить статус (с проверкой RBAC, чек-листа и WIP)",
)
async def update_task(
    task_id: int,
    payload: TaskUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await task_service.update_task(db, task_id, payload, actor=current_user)


@router.delete("/{task_id}", status_code=status.HTTP_204_NO_CONTENT, summary="Удалить задачу")
async def delete_task(
    task_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_task(db, task_id, actor=current_user)


# =============================================================================
# Подзадачи / чек-листы
# =============================================================================
@router.post(
    "/{task_id}/checklist",
    response_model=ChecklistItemOut,
    status_code=status.HTTP_201_CREATED,
    summary="Добавить пункт чек-листа",
)
async def add_checklist_item(
    task_id: int,
    payload: ChecklistItemCreateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ChecklistItemOut:
    return await task_service.add_checklist_item(db, task_id, payload, actor=current_user)


@router.patch(
    "/{task_id}/checklist/{item_id}",
    response_model=ChecklistItemOut,
    summary="Обновить пункт чек-листа или отметить его выполненным",
)
async def update_checklist_item(
    task_id: int,
    item_id: int,
    payload: ChecklistItemUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ChecklistItemOut:
    return await task_service.update_checklist_item(
        db, task_id, item_id, payload, actor=current_user
    )


@router.delete(
    "/{task_id}/checklist/{item_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить пункт чек-листа",
)
async def delete_checklist_item(
    task_id: int,
    item_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_checklist_item(db, task_id, item_id, actor=current_user)


# =============================================================================
# Вложения (файлы в Docker volume)
# =============================================================================
@router.post(
    "/{task_id}/attachments",
    response_model=AttachmentOut,
    status_code=status.HTTP_201_CREATED,
    summary="Загрузить файл вложения к задаче",
)
async def upload_attachment(
    task_id: int,
    file: UploadFile = File(...),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> AttachmentOut:
    return await task_service.upload_task_attachment(db, task_id, file, actor=current_user)


@router.get("/{task_id}/attachments/{attachment_id}/download", summary="Скачать прикрепленный файл")
async def download_attachment(
    task_id: int,
    attachment_id: int,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FileResponse:
    attachment, abs_path = await task_service.get_attachment_for_download(
        db, task_id, attachment_id
    )
    headers = {
        "Content-Disposition": file_storage.build_content_disposition(attachment.original_filename),
        "X-Content-Type-Options": "nosniff",
    }
    return FileResponse(
        path=abs_path,
        media_type="application/octet-stream",
        headers=headers,
    )


@router.delete(
    "/{task_id}/attachments/{attachment_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить вложение задачи",
)
async def delete_attachment(
    task_id: int,
    attachment_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_task_attachment(db, task_id, attachment_id, actor=current_user)


# =============================================================================
# Комментарии к задачам
# =============================================================================
@router.post(
    "/{task_id}/comments",
    response_model=CommentOut,
    status_code=status.HTTP_201_CREATED,
    summary="Оставить комментарий к задаче (доступно всем пользователям)",
)
async def create_comment(
    task_id: int,
    payload: CommentCreateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CommentOut:
    return await task_service.create_comment(db, task_id, payload, actor=current_user)


@router.patch(
    "/{task_id}/comments/{comment_id}",
    response_model=CommentOut,
    summary="Редактировать комментарий (автор или Администратор)",
)
async def update_comment(
    task_id: int,
    comment_id: int,
    payload: CommentUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CommentOut:
    return await task_service.update_comment(db, task_id, comment_id, payload, actor=current_user)


@router.delete(
    "/{task_id}/comments/{comment_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить комментарий (автор или Администратор)",
)
async def delete_comment(
    task_id: int,
    comment_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_comment(db, task_id, comment_id, actor=current_user)
