"""
Бизнес-логика для задач и связанных модулей:
- CRUD задач + поиск по заголовку/описанию + фильтрация (исполнитель, тип, теги, приоритет, статус).
- Подзадачи / чек-листы (с защитой инварианта уже закрытых задач).
- Вложения (загрузка/скачивание/удаление через FileStorageService).
- Комментарии.
- Канбан-представление доски.
- Календарь (диапазон дедлайнов и быстрое перетаскивание даты).
- Краткая аналитика эффективности по каждому сотруднику.
"""
from __future__ import annotations

from datetime import date, timedelta
from pathlib import Path
from typing import Optional

from fastapi import HTTPException, UploadFile, status
from sqlalchemy import and_, case, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.rbac import ensure_permission, user_has_permission
from app.services.app_settings_service import is_duty_module_enabled
from app.core.sanitize import sanitize_rich_html, strip_html_to_text
from app.core.security import utc_now_naive
from app.db.models import (
    DutyState,
    PermissionCode,
    RoleCode,
    SystemStatusCode,
    Tag,
    Task,
    TaskAttachment,
    TaskChecklistItem,
    TaskComment,
    TaskPriority,
    TaskStatus,
    TaskType,
    User,
)
from app.schemas.auth import UserShortOut
from app.schemas.task import (
    AttachmentOut,
    CalendarTaskOut,
    ChecklistItemCreateIn,
    ChecklistItemOut,
    ChecklistItemUpdateIn,
    CommentCreateIn,
    CommentOut,
    CommentUpdateIn,
    EmployeeAnalyticsItemOut,
    EmployeeAnalyticsResponseOut,
    KanbanBoardColumnOut,
    KanbanBoardOut,
    KanbanColumnOut,
    QuickDeadlineUpdateIn,
    TagOut,
    TaskCardOut,
    TaskCreateIn,
    TaskDetailOut,
    TaskListResponseOut,
    TaskTypeOut,
    TaskUpdateIn,
    TeamAnalyticsSummaryOut,
)
from app.services.audit_service import log_audit
from app.services.file_storage import file_storage
from app.services.notification_service import get_manager_and_admin_ids, notify_users
from app.services.kanban_service import (
    apply_closed_audit_fields,
    apply_duty_task_status_assignee,
    list_columns,
    validate_status_transition,
)


# =============================================================================
# Вспомогательные загрузчики и мапперы ORM -> Pydantic
# =============================================================================
def _task_card_options():
    """Оптимальные опции предзагрузки связей для списка карточек и канбана."""
    return (
        selectinload(Task.author),
        selectinload(Task.assignee),
        selectinload(Task.task_type),
        selectinload(Task.status),
        selectinload(Task.tags),
        selectinload(Task.checklist_items),
        selectinload(Task.attachments),
        selectinload(Task.comments),
    )


def _task_detail_options():
    """Полная предзагрузка связей для карточки задачи."""
    return (
        selectinload(Task.author),
        selectinload(Task.assignee),
        selectinload(Task.closed_by),
        selectinload(Task.task_type),
        selectinload(Task.status),
        selectinload(Task.tags),
        selectinload(Task.checklist_items).selectinload(TaskChecklistItem.completed_by),
        selectinload(Task.attachments).selectinload(TaskAttachment.uploaded_by),
        selectinload(Task.comments).selectinload(TaskComment.author),
    )


def map_task_to_card(task: Task) -> TaskCardOut:
    """Преобразует ORM-модель Task в компактную карточку TaskCardOut."""
    checklist_total = len(task.checklist_items)
    checklist_completed = sum(1 for item in task.checklist_items if item.is_completed)
    return TaskCardOut(
        id=task.id,
        title=task.title,
        priority=task.priority,
        deadline=task.deadline,
        board_order=task.board_order,
        author=UserShortOut.model_validate(task.author),
        assignee=UserShortOut.model_validate(task.assignee) if task.assignee else None,
        is_duty_task=task.is_duty_task,
        recurring_rule_id=task.recurring_rule_id,
        task_type=TaskTypeOut.model_validate(task.task_type),
        status=KanbanColumnOut.model_validate(task.status),
        tags=[TagOut.model_validate(t) for t in task.tags],
        checklist_total=checklist_total,
        checklist_completed=checklist_completed,
        attachments_count=len(task.attachments),
        comments_count=len(task.comments),
        closed_at=task.closed_at,
        created_at=task.created_at,
        updated_at=task.updated_at,
    )


def map_task_to_detail(task: Task) -> TaskDetailOut:
    """Преобразует ORM-модель Task в детальное представление TaskDetailOut."""
    card = map_task_to_card(task)
    return TaskDetailOut(
        **card.model_dump(),
        description=task.description,
        closed_by=UserShortOut.model_validate(task.closed_by) if task.closed_by else None,
        checklist_items=[ChecklistItemOut.model_validate(i) for i in task.checklist_items],
        attachments=[AttachmentOut.model_validate(a) for a in task.attachments],
        comments=[CommentOut.model_validate(c) for c in task.comments],
    )


def _apply_task_filters(
    stmt,
    *,
    q: Optional[str] = None,
    assignee_id: Optional[int] = None,
    author_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    status_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
    is_closed: Optional[bool] = None,
    include_old_closed: bool = False,
    deadline_from: Optional[date] = None,
    deadline_to: Optional[date] = None,
    only_overdue: bool = False,
    only_duty: bool = False,
    status_slug: Optional[str] = None,
):
    """Единая логика поиска и фильтрации задач для списка, канбана и календаря."""
    if q and q.strip():
        pattern = f"%{q.strip()}%"
        stmt = stmt.where(or_(Task.title.ilike(pattern), Task.description.ilike(pattern)))
    if assignee_id is not None:
        stmt = stmt.where(Task.assignee_id == assignee_id)
    if author_id is not None:
        stmt = stmt.where(Task.author_id == author_id)
    if task_type_id is not None:
        stmt = stmt.where(Task.task_type_id == task_type_id)
    if status_id is not None:
        stmt = stmt.where(Task.status_id == status_id)
    if priority is not None:
        stmt = stmt.where(Task.priority == priority)
    if deadline_from is not None:
        stmt = stmt.where(Task.deadline >= deadline_from)
    if deadline_to is not None:
        stmt = stmt.where(Task.deadline <= deadline_to)
    if is_closed is not None:
        stmt = stmt.join(TaskStatus, Task.status_id == TaskStatus.id).where(
            TaskStatus.is_closed.is_(is_closed)
        )
    if not include_old_closed:
        cutoff = utc_now_naive() - timedelta(days=14)
        stmt = stmt.where(
            ~and_(
                Task.status.has(TaskStatus.is_closed.is_(True)),
                func.coalesce(Task.closed_at, Task.updated_at) < cutoff,
            )
        )
    if tag_ids:
        stmt = stmt.where(Task.tags.any(Tag.id.in_(tag_ids)))
    if only_overdue:
        today = date.today()
        stmt = stmt.where(
            Task.deadline.is_not(None),
            Task.deadline < today,
            Task.status.has(TaskStatus.is_closed.is_(False)),
        )
    if only_duty:
        stmt = stmt.where(Task.is_duty_task.is_(True))
    if status_slug:
        stmt = stmt.where(Task.status.has(TaskStatus.code == status_slug))
    return stmt


async def _resolve_tags(db: AsyncSession, tag_ids: list[int]) -> list[Tag]:
    if not tag_ids:
        return []
    unique_ids = list(dict.fromkeys(tag_ids))
    tags = list((await db.execute(select(Tag).where(Tag.id.in_(unique_ids)))).scalars().all())
    if len(tags) != len(unique_ids):
        found_ids = {t.id for t in tags}
        missing = [tid for tid in unique_ids if tid not in found_ids]
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Не найдены теги с ID: {missing}",
        )
    return tags


async def _get_active_user_or_400(db: AsyncSession, user_id: int, field_label: str) -> User:
    user = (
        await db.execute(select(User).where(User.id == user_id).options(selectinload(User.role)))
    ).scalar_one_or_none()
    if user is None or not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"{field_label} (ID={user_id}) не найден или деактивирован.",
        )
    return user


def _ensure_valid_task_author(author_user: User, actor: User) -> None:
    """Постановщиком задачи («От кого») может быть выбран только руководитель или администратор."""
    if author_user.id == actor.id and not _is_privileged_actor(actor):
        return
    if author_user.role is None or author_user.role.code not in (RoleCode.ADMIN, RoleCode.MANAGER):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Постановщиком задачи («От кого») может быть только руководитель или администратор.",
        )


# =============================================================================
# CRUD задач
# =============================================================================
def _is_privileged_actor(actor: User) -> bool:
    return actor.is_admin or (actor.role is not None and actor.role.code == RoleCode.MANAGER)


async def _ensure_can_modify_checklist(db: AsyncSession, task: Task, actor: User) -> None:
    """Менять чек-лист могут Админ, Руководитель, пользователь с task:edit, активный дежурный (для дежурных) или исполнитель открытой задачи."""
    if _is_privileged_actor(actor) or user_has_permission(actor, PermissionCode.TASK_EDIT):
        return
    if task.status.is_closed:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Нельзя изменять чек-лист закрытой задачи.",
        )
    if task.is_duty_task and await is_duty_module_enabled(db):
        state = await db.get(DutyState, 1)
        if not (state and state.current_user_id == actor.id and task.assignee_id == actor.id):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Изменять чек-лист дежурной задачи может только текущий активный дежурный.",
            )
        return
    if task.assignee_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Изменять чек-лист можно только в своих задачах.",
        )


async def _ensure_can_upload_attachment(db: AsyncSession, task: Task, actor: User) -> None:
    """Загружать файлы могут Админ, Руководитель, пользователь с task:edit, активный дежурный или автор/исполнитель открытой задачи."""
    if _is_privileged_actor(actor) or user_has_permission(actor, PermissionCode.TASK_EDIT):
        return
    if task.status.is_closed:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Нельзя прикреплять файлы к закрытой задаче.",
        )
    if task.is_duty_task and await is_duty_module_enabled(db):
        state = await db.get(DutyState, 1)
        is_curr_duty = bool(state and state.current_user_id == actor.id and task.assignee_id == actor.id)
        if not is_curr_duty and task.author_id != actor.id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Прикреплять файлы к дежурной задаче может только текущий дежурный или автор задачи.",
            )
        return
    if task.assignee_id != actor.id and task.author_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Прикреплять файлы можно только к задачам, где вы автор или исполнитель.",
        )


async def get_task_detail(db: AsyncSession, task_id: int) -> TaskDetailOut:
    stmt = (
        select(Task)
        .where(Task.id == task_id)
        .options(*_task_detail_options())
        .execution_options(populate_existing=True)
    )
    task = (await db.execute(stmt)).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    return map_task_to_detail(task)


async def list_tasks(
    db: AsyncSession,
    *,
    q: Optional[str] = None,
    assignee_id: Optional[int] = None,
    author_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    status_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
    is_closed: Optional[bool] = None,
    include_old_closed: bool = False,
    deadline_from: Optional[date] = None,
    deadline_to: Optional[date] = None,
    only_overdue: bool = False,
    only_duty: bool = False,
    status_slug: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> TaskListResponseOut:
    """Поиск и фильтрация списка задач с пагинацией."""
    count_stmt = select(func.count(Task.id))
    count_stmt = _apply_task_filters(
        count_stmt,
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
        only_overdue=only_overdue,
        only_duty=only_duty,
        status_slug=status_slug,
    )
    total = (await db.execute(count_stmt)).scalar_one()

    stmt = (
        select(Task)
        .options(*_task_card_options())
        .order_by(Task.deadline.asc(), Task.id.desc())
        .limit(limit)
        .offset(offset)
    )
    stmt = _apply_task_filters(
        stmt,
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
        only_overdue=only_overdue,
        only_duty=only_duty,
        status_slug=status_slug,
    )
    tasks = list((await db.execute(stmt)).scalars().all())
    return TaskListResponseOut(
        total=total,
        limit=limit,
        offset=offset,
        items=[map_task_to_card(t) for t in tasks],
    )


async def create_task(db: AsyncSession, payload: TaskCreateIn, actor: User) -> TaskDetailOut:
    """Создает новую задачу с проверкой справочников, WIP-лимита и прав на закрытый статус."""
    ensure_permission(actor, PermissionCode.TASK_CREATE)
    if payload.is_duty_task:
        if not await is_duty_module_enabled(db):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Модуль «Дежурства» отключён администратором.",
            )
        duty_state = await db.get(DutyState, 1)
        if duty_state is None or duty_state.current_user_id is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Текущий дежурный не назначен. Сначала назначьте дежурного в разделе «Дежурства».",
            )
        resolved_assignee_id = duty_state.current_user_id
        if not _is_privileged_actor(actor) and resolved_assignee_id != actor.id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Назначать задачу на дежурного может руководитель, администратор или сам текущий дежурный.",
            )
    else:
        if payload.assignee_id is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Укажите исполнителя задачи.",
            )
        resolved_assignee_id = payload.assignee_id
        if not _is_privileged_actor(actor) and resolved_assignee_id != actor.id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Пользователь может назначать задачи только самому себе.",
            )
    if not _is_privileged_actor(actor) and payload.author_id is not None and payload.author_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Выбирать постановщика задачи может только руководитель или администратор.",
        )
    clean_description = sanitize_rich_html(payload.description)
    if not strip_html_to_text(clean_description).strip():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Описание задачи не может быть пустым.",
        )
    author_id = payload.author_id or actor.id
    author_user = await _get_active_user_or_400(db, author_id, "Автор задачи")
    _ensure_valid_task_author(author_user, actor)
    await _get_active_user_or_400(db, resolved_assignee_id, "Исполнитель задачи")

    task_type = await db.get(TaskType, payload.task_type_id)
    if task_type is None or not task_type.is_active:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Указанный тип задачи не найден или неактивен.",
        )

    # Определяем целевой статус (по умолчанию системный «Новая»)
    if payload.status_id is not None:
        target_status = (
            await db.execute(
                select(TaskStatus).where(TaskStatus.id == payload.status_id).with_for_update()
            )
        ).scalar_one_or_none()
    else:
        target_status = (
            await db.execute(
                select(TaskStatus)
                .where(TaskStatus.code == SystemStatusCode.NEW.value)
                .with_for_update()
            )
        ).scalar_one_or_none()
        if target_status is None:
            target_status = (
                await db.execute(select(TaskStatus).order_by(TaskStatus.position.asc()).limit(1))
            ).scalar_one_or_none()
    if target_status is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Не найден статус для создания задачи.",
        )

    if target_status.is_closed:
        ensure_permission(
            actor,
            PermissionCode.TASK_CLOSE,
            custom_detail="Недостаточно прав для создания задачи сразу в закрытом статусе.",
        )
    clean_checklist = [item.strip() for item in payload.checklist_items if item.strip()]
    if target_status.requires_completed_checklist and clean_checklist:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Нельзя создать задачу сразу в статусе «{target_status.name}» "
                "с невыполненными пунктами чек-листа."
            ),
        )
    if target_status.wip_limit is not None:
        current_count = (
            await db.execute(
                select(func.count(Task.id)).where(Task.status_id == target_status.id)
            )
        ).scalar_one()
        if current_count >= target_status.wip_limit:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Превышен WIP-лимит колонки «{target_status.name}» "
                    f"(максимум задач: {target_status.wip_limit})."
                ),
            )

    tags = await _resolve_tags(db, payload.tag_ids)
    max_order = (
        await db.execute(
            select(func.max(Task.board_order)).where(Task.status_id == target_status.id)
        )
    ).scalar_one()
    now = utc_now_naive()
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Заголовок задачи не может быть пустым.",
        )
    task = Task(
        title=clean_title,
        description=clean_description,
        author_id=author_id,
        assignee_id=resolved_assignee_id,
        is_duty_task=payload.is_duty_task,
        priority=payload.priority,
        task_type_id=task_type.id,
        status_id=target_status.id,
        deadline=payload.deadline,
        board_order=(max_order or 0) + 10,
        closed_at=now if target_status.is_closed else None,
        closed_by_id=actor.id if target_status.is_closed else None,
        tags=tags,
    )
    db.add(task)
    await db.flush()
    for idx, item_title in enumerate(clean_checklist, start=1):
        db.add(
            TaskChecklistItem(
                task_id=task.id,
                title=item_title[:255],
                is_completed=False,
                position=idx * 10,
            )
        )
    if resolved_assignee_id:
        await notify_users(
            db, [resolved_assignee_id], event_type="task.assigned",
            title=f"Новая задача: {task.title}", message=f"Постановщик: {actor.full_name}",
            entity_type="task", entity_id=task.id, exclude_user_id=actor.id,
        )
    if target_status.code == SystemStatusCode.IN_REVIEW.value:
        await notify_users(
            db, [author_id, *(await get_manager_and_admin_ids(db))], event_type="task.in_review",
            title=f"Задача на проверке: {task.title}", message=f"{actor.full_name} отправил(а) задачу на проверку.",
            entity_type="task", entity_id=task.id, exclude_user_id=actor.id,
        )
    await db.commit()
    return await get_task_detail(db, task.id)


async def update_task(
    db: AsyncSession,
    task_id: int,
    payload: TaskUpdateIn,
    actor: User,
) -> TaskDetailOut:
    """
    Редактирует задачу с раздельной проверкой прав:
    - Изменение описания/заголовка/исполнителя/приоритета/дедлайна/тегов требует `task:edit`.
    - Изменение статуса проверяет `task:close`/`task:reopen`, чек-лист и WIP-лимит.
    """
    task = (
        await db.execute(
            select(Task)
            .where(Task.id == task_id)
            .options(selectinload(Task.tags))
            .with_for_update()
        )
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")

    prev_assignee_id = task.assignee_id
    moved_to_review = False
    fields_set = payload.model_fields_set
    content_fields = fields_set - {"status_id"}
    if content_fields:
        ensure_permission(
            actor,
            PermissionCode.TASK_EDIT,
            custom_detail="Недостаточно прав для редактирования описания и параметров задачи.",
        )

    if "title" in fields_set and payload.title is not None:
        clean_title = payload.title.strip()
        if not clean_title:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Заголовок задачи не может быть пустым.",
            )
        task.title = clean_title
    if "description" in fields_set and payload.description is not None:
        clean_description = sanitize_rich_html(payload.description)
        if not strip_html_to_text(clean_description).strip():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Описание задачи не может быть пустым.",
            )
        task.description = clean_description
    if "author_id" in fields_set and payload.author_id is not None:
        if payload.author_id != task.author_id:
            author_user = await _get_active_user_or_400(db, payload.author_id, "Автор задачи")
            _ensure_valid_task_author(author_user, actor)
        task.author_id = payload.author_id
    if "is_duty_task" in fields_set and payload.is_duty_task is not None:
        if payload.is_duty_task and not await is_duty_module_enabled(db):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Модуль «Дежурства» отключён администратором.",
            )
        task.is_duty_task = payload.is_duty_task
        if payload.is_duty_task and ("assignee_id" not in fields_set or payload.assignee_id is None):
            duty_state = await db.get(DutyState, 1)
            if duty_state is None or duty_state.current_user_id is None:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Текущий дежурный не назначен. Сначала назначьте дежурного в разделе «Дежурства».",
                )
            task.assignee_id = duty_state.current_user_id
    if "assignee_id" in fields_set and payload.assignee_id is not None:
        if not _is_privileged_actor(actor) and payload.assignee_id != task.assignee_id and payload.assignee_id != actor.id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Пользователь может назначать задачи только самому себе.",
            )
        await _get_active_user_or_400(db, payload.assignee_id, "Исполнитель задачи")
        task.assignee_id = payload.assignee_id
    if "priority" in fields_set and payload.priority is not None:
        task.priority = payload.priority
    if "deadline" in fields_set and payload.deadline is not None:
        task.deadline = payload.deadline
    if "task_type_id" in fields_set and payload.task_type_id is not None:
        task_type = await db.get(TaskType, payload.task_type_id)
        if task_type is None or not task_type.is_active:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Указанный тип задачи не найден или неактивен.",
            )
        task.task_type_id = task_type.id
    if "tag_ids" in fields_set and payload.tag_ids is not None:
        task.tags = await _resolve_tags(db, payload.tag_ids)

    if "status_id" in fields_set and payload.status_id is not None and payload.status_id != task.status_id:
        current_status = await db.get(TaskStatus, task.status_id)
        target_status = (
            await db.execute(
                select(TaskStatus).where(TaskStatus.id == payload.status_id).with_for_update()
            )
        ).scalar_one_or_none()
        if target_status is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Целевой статус не найден.",
            )
        assert current_status is not None
        await validate_status_transition(db, task, current_status, target_status, actor)
        apply_closed_audit_fields(task, current_status, target_status, actor)
        await apply_duty_task_status_assignee(db, task, current_status, target_status, actor)
        max_order = (
            await db.execute(
                select(func.max(Task.board_order)).where(Task.status_id == target_status.id)
            )
        ).scalar_one()
        task.status_id = target_status.id
        task.board_order = (max_order or 0) + 10
        moved_to_review = target_status.code == SystemStatusCode.IN_REVIEW.value

    if task.assignee_id and task.assignee_id != prev_assignee_id:
        await notify_users(
            db, [task.assignee_id], event_type="task.reassigned",
            title=f"Вам назначена задача: {task.title}", message=f"Назначил(а): {actor.full_name}",
            entity_type="task", entity_id=task.id, exclude_user_id=actor.id,
        )
    if moved_to_review:
        await notify_users(
            db, [task.author_id, *(await get_manager_and_admin_ids(db))], event_type="task.in_review",
            title=f"Задача на проверке: {task.title}", message=f"{actor.full_name} перевёл(а) задачу на проверку.",
            entity_type="task", entity_id=task.id, exclude_user_id=actor.id,
        )
    await db.commit()
    return await get_task_detail(db, task.id)


async def delete_task(db: AsyncSession, task_id: int, actor: User) -> None:
    """Удаляет задачу (требуется task:delete) и очищает ее вложения с диска."""
    ensure_permission(actor, PermissionCode.TASK_DELETE)
    stmt = select(Task).where(Task.id == task_id).options(selectinload(Task.attachments))
    task = (await db.execute(stmt)).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    paths_to_delete = [att.storage_path for att in task.attachments]
    task_title = task.title
    await db.delete(task)
    await log_audit(db, action="task.delete", actor=actor, entity_type="task", entity_id=task_id, details={"title": task_title})
    await db.commit()
    for rel_path in paths_to_delete:
        file_storage.delete_file(rel_path)


# =============================================================================
# Чек-листы (подзадачи)
# =============================================================================
async def add_checklist_item(
    db: AsyncSession,
    task_id: int,
    payload: ChecklistItemCreateIn,
    actor: User,
) -> ChecklistItemOut:
    task = (
        await db.execute(select(Task).where(Task.id == task_id).options(selectinload(Task.status)))
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    await _ensure_can_modify_checklist(db, task, actor)
    if task.status.requires_completed_checklist:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Нельзя добавлять невыполненные подзадачи в уже закрытую задачу "
                f"(статус «{task.status.name}»). Сначала верните задачу в работу."
            ),
        )
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текст пункта чек-листа не может быть пустым.",
        )
    position = payload.position
    if position is None:
        max_pos = (
            await db.execute(
                select(func.max(TaskChecklistItem.position)).where(
                    TaskChecklistItem.task_id == task_id
                )
            )
        ).scalar_one()
        position = (max_pos or 0) + 10
    item = TaskChecklistItem(
        task_id=task_id,
        title=clean_title,
        is_completed=False,
        position=position,
    )
    db.add(item)
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskChecklistItem)
            .where(TaskChecklistItem.id == item.id)
            .options(selectinload(TaskChecklistItem.completed_by))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return ChecklistItemOut.model_validate(loaded)


async def update_checklist_item(
    db: AsyncSession,
    task_id: int,
    item_id: int,
    payload: ChecklistItemUpdateIn,
    actor: User,
) -> ChecklistItemOut:
    item = (
        await db.execute(
            select(TaskChecklistItem)
            .where(TaskChecklistItem.id == item_id, TaskChecklistItem.task_id == task_id)
            .options(
                selectinload(TaskChecklistItem.task).selectinload(Task.status),
                selectinload(TaskChecklistItem.completed_by),
            )
        )
    ).scalar_one_or_none()
    if item is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Пункт чек-листа не найден.",
        )
    await _ensure_can_modify_checklist(db, item.task, actor)
    if payload.title is not None:
        clean_title = payload.title.strip()
        if not clean_title:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Текст пункта чек-листа не может быть пустым.",
            )
        item.title = clean_title
    if payload.position is not None:
        item.position = payload.position
    if payload.is_completed is not None and payload.is_completed != item.is_completed:
        if not payload.is_completed and item.task.status.requires_completed_checklist:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Нельзя снять отметку выполнения у подзадачи, пока задача находится "
                    f"в статусе «{item.task.status.name}»."
                ),
            )
        item.is_completed = payload.is_completed
        if payload.is_completed:
            item.completed_by_id = actor.id
            item.completed_at = utc_now_naive()
        else:
            item.completed_by_id = None
            item.completed_at = None
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskChecklistItem)
            .where(TaskChecklistItem.id == item.id)
            .options(selectinload(TaskChecklistItem.completed_by))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return ChecklistItemOut.model_validate(loaded)


async def delete_checklist_item(db: AsyncSession, task_id: int, item_id: int, actor: User) -> None:
    item = (
        await db.execute(
            select(TaskChecklistItem)
            .where(
                TaskChecklistItem.id == item_id,
                TaskChecklistItem.task_id == task_id,
            )
            .options(selectinload(TaskChecklistItem.task).selectinload(Task.status))
        )
    ).scalar_one_or_none()
    if item is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Пункт чек-листа не найден.",
        )
    if not _is_privileged_actor(actor):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Удалять пункты чек-листа могут только руководитель или администратор.",
        )
    await db.delete(item)
    await db.commit()


# =============================================================================
# Вложения к задачам
# =============================================================================
async def upload_task_attachment(
    db: AsyncSession,
    task_id: int,
    upload: UploadFile,
    actor: User,
) -> AttachmentOut:
    task = (
        await db.execute(select(Task).where(Task.id == task_id).options(selectinload(Task.status)))
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    await _ensure_can_upload_attachment(db, task, actor)
    used_bytes = int(
        (await db.execute(select(func.coalesce(func.sum(TaskAttachment.file_size_bytes), 0)))).scalar_one()
        or 0
    )
    stored = await file_storage.save_upload(task_id, upload, current_used_bytes=used_bytes)
    attachment = TaskAttachment(
        task_id=task_id,
        uploaded_by_id=actor.id,
        original_filename=stored.original_filename,
        stored_filename=stored.stored_filename,
        storage_path=stored.storage_path,
        mime_type=stored.mime_type,
        file_size_bytes=stored.file_size_bytes,
        sha256_hash=stored.sha256_hash,
    )
    db.add(attachment)
    try:
        await db.commit()
    except Exception:
        await db.rollback()
        file_storage.delete_file(stored.storage_path)
        raise
    loaded = (
        await db.execute(
            select(TaskAttachment)
            .where(TaskAttachment.id == attachment.id)
            .options(selectinload(TaskAttachment.uploaded_by))
        )
    ).scalar_one()
    return AttachmentOut.model_validate(loaded)


async def get_attachment_for_download(
    db: AsyncSession,
    task_id: int,
    attachment_id: int,
) -> tuple[TaskAttachment, Path]:
    attachment = (
        await db.execute(
            select(TaskAttachment).where(
                TaskAttachment.id == attachment_id,
                TaskAttachment.task_id == task_id,
            )
        )
    ).scalar_one_or_none()
    if attachment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Вложение не найдено.")
    abs_path = file_storage.resolve_safe_path(attachment.storage_path)
    if not abs_path.exists() or not abs_path.is_file():
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Файл вложения отсутствует на сервере.",
        )
    return attachment, abs_path


async def delete_task_attachment(
    db: AsyncSession,
    task_id: int,
    attachment_id: int,
    actor: User,
) -> None:
    attachment = (
        await db.execute(
            select(TaskAttachment).where(
                TaskAttachment.id == attachment_id,
                TaskAttachment.task_id == task_id,
            )
        )
    ).scalar_one_or_none()
    if attachment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Вложение не найдено.")
    can_delete = (
        actor.is_admin
        or attachment.uploaded_by_id == actor.id
        or user_has_permission(actor, PermissionCode.TASK_EDIT)
    )
    if not can_delete:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Удалять вложение может его автор, Администратор или пользователь с правом редактирования задач.",
        )
    rel_path = attachment.storage_path
    orig_name = attachment.original_filename
    await db.delete(attachment)
    await log_audit(db, action="attachment.delete", actor=actor, entity_type="task", entity_id=task_id, details={"filename": orig_name})
    await db.commit()
    file_storage.delete_file(rel_path)


# =============================================================================
# Комментарии к задачам
# =============================================================================
async def create_comment(
    db: AsyncSession,
    task_id: int,
    payload: CommentCreateIn,
    actor: User,
) -> CommentOut:
    task = await db.get(Task, task_id)
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    clean_body = payload.body.strip()
    if not clean_body:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текст комментария не может быть пустым.",
        )
    comment = TaskComment(
        task_id=task_id,
        author_id=actor.id,
        body=clean_body,
        is_edited=False,
    )
    db.add(comment)
    await notify_users(
        db, [uid for uid in (task.author_id, task.assignee_id) if uid], event_type="task.comment",
        title=f"Комментарий к задаче: {task.title}", message=f"{actor.full_name}: {clean_body[:200]}",
        entity_type="task", entity_id=task.id, exclude_user_id=actor.id,
    )
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskComment)
            .where(TaskComment.id == comment.id)
            .options(selectinload(TaskComment.author))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return CommentOut.model_validate(loaded)


async def update_comment(
    db: AsyncSession,
    task_id: int,
    comment_id: int,
    payload: CommentUpdateIn,
    actor: User,
) -> CommentOut:
    comment = (
        await db.execute(
            select(TaskComment)
            .where(TaskComment.id == comment_id, TaskComment.task_id == task_id)
            .options(selectinload(TaskComment.author))
        )
    ).scalar_one_or_none()
    if comment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Комментарий не найден.")
    if comment.author_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Редактировать комментарий может только его автор.",
        )
    clean_body = payload.body.strip()
    if not clean_body:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текст комментария не может быть пустым.",
        )
    comment.body = clean_body
    comment.is_edited = True
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskComment)
            .where(TaskComment.id == comment.id)
            .options(selectinload(TaskComment.author))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return CommentOut.model_validate(loaded)


async def delete_comment(
    db: AsyncSession,
    task_id: int,
    comment_id: int,
    actor: User,
) -> None:
    comment = (
        await db.execute(
            select(TaskComment).where(
                TaskComment.id == comment_id,
                TaskComment.task_id == task_id,
            )
        )
    ).scalar_one_or_none()
    if comment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Комментарий не найден.")
    if not actor.is_admin and comment.author_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Удалять комментарий может только его автор или Администратор.",
        )
    await db.delete(comment)
    await log_audit(db, action="comment.delete", actor=actor, entity_type="task", entity_id=task_id, details={"comment_id": comment_id})
    await db.commit()


# =============================================================================
# Канбан-доска (агрегация колонок и карточек)
# =============================================================================
async def get_kanban_board(
    db: AsyncSession,
    *,
    q: Optional[str] = None,
    assignee_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
    only_overdue: bool = False,
    only_duty: bool = False,
    status_slug: Optional[str] = None,
) -> KanbanBoardOut:
    """Возвращает единую командную канбан-доску с колонками и карточками задач."""
    columns = await list_columns(db)
    stmt = (
        select(Task)
        .options(*_task_card_options())
        .order_by(Task.board_order.asc(), Task.id.asc())
    )
    stmt = _apply_task_filters(
        stmt,
        q=q,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
        only_overdue=only_overdue,
        only_duty=only_duty,
        status_slug=status_slug,
    )
    tasks = list((await db.execute(stmt)).scalars().all())

    # Точное количество задач в колонках (для открытых — все задачи под WIP-лимит, для закрытых — не старше 14 дней)
    cutoff_14d = utc_now_naive() - timedelta(days=14)
    counts_rows = (
        await db.execute(
            select(Task.status_id, func.count(Task.id))
            .where(
                ~and_(
                    Task.status.has(TaskStatus.is_closed.is_(True)),
                    func.coalesce(Task.closed_at, Task.updated_at) < cutoff_14d,
                )
            )
            .group_by(Task.status_id)
        )
    ).all()
    total_per_column = {status_id: cnt for status_id, cnt in counts_rows}

    tasks_by_col: dict[int, list[TaskCardOut]] = {c.id: [] for c in columns}
    for task in tasks:
        if task.status_id in tasks_by_col:
            tasks_by_col[task.status_id].append(map_task_to_card(task))

    board_columns: list[KanbanBoardColumnOut] = []
    for col in columns:
        col_total = total_per_column.get(col.id, 0)
        board_columns.append(
            KanbanBoardColumnOut(
                **KanbanColumnOut.model_validate(col).model_dump(),
                tasks_count=col_total,
                wip_exceeded=(col.wip_limit is not None and col_total >= col.wip_limit),
                tasks=tasks_by_col[col.id],
            )
        )
    return KanbanBoardOut(columns=board_columns, total_tasks=len(tasks))


# =============================================================================
# Календарь
# =============================================================================
async def get_calendar_tasks(
    db: AsyncSession,
    *,
    date_from: date,
    date_to: date,
    assignee_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
    include_closed: bool = True,
) -> list[CalendarTaskOut]:
    """Возвращает задачи, дедлайны которых попадают в заданный диапазон дат."""
    if date_from > date_to:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Дата начала периода (date_from) не может быть позже даты окончания (date_to).",
        )
    stmt = (
        select(Task)
        .options(
            selectinload(Task.task_type),
            selectinload(Task.status),
            selectinload(Task.assignee),
            selectinload(Task.tags),
        )
        .order_by(Task.deadline.asc(), Task.priority.desc(), Task.id.asc())
    )
    stmt = _apply_task_filters(
        stmt,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
        is_closed=False if not include_closed else None,
        deadline_from=date_from,
        deadline_to=date_to,
    )
    today = date.today()
    tasks = list((await db.execute(stmt)).scalars().all())
    return [
        CalendarTaskOut(
            id=t.id,
            title=t.title,
            deadline=t.deadline,
            priority=t.priority,
            task_type=TaskTypeOut.model_validate(t.task_type),
            status=KanbanColumnOut.model_validate(t.status),
            assignee=UserShortOut.model_validate(t.assignee) if t.assignee else None,
            is_duty_task=t.is_duty_task,
            recurring_rule_id=t.recurring_rule_id,
            tags=[TagOut.model_validate(tag) for tag in t.tags],
            is_overdue=(not t.status.is_closed and t.deadline < today),
        )
        for t in tasks
    ]


async def quick_update_task_deadline(
    db: AsyncSession,
    task_id: int,
    payload: QuickDeadlineUpdateIn,
    actor: User,
) -> CalendarTaskOut:
    """Быстрое изменение дедлайна задачи (для перетаскивания карточки в календаре)."""
    ensure_permission(
        actor,
        PermissionCode.TASK_EDIT,
        custom_detail="Недостаточно прав для изменения даты дедлайна задачи.",
    )
    stmt = (
        select(Task)
        .where(Task.id == task_id)
        .options(
            selectinload(Task.task_type),
            selectinload(Task.status),
            selectinload(Task.assignee),
            selectinload(Task.tags),
        )
    )
    task = (await db.execute(stmt)).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    task.deadline = payload.deadline
    await db.commit()
    task = (
        await db.execute(
            select(Task)
            .where(Task.id == task.id)
            .options(
                selectinload(Task.task_type),
                selectinload(Task.status),
                selectinload(Task.assignee),
                selectinload(Task.tags),
            )
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    today = date.today()
    return CalendarTaskOut(
        id=task.id,
        title=task.title,
        deadline=task.deadline,
        priority=task.priority,
        task_type=TaskTypeOut.model_validate(task.task_type),
        status=KanbanColumnOut.model_validate(task.status),
        assignee=UserShortOut.model_validate(task.assignee) if task.assignee else None,
        is_duty_task=task.is_duty_task,
        recurring_rule_id=task.recurring_rule_id,
        tags=[TagOut.model_validate(tag) for tag in task.tags],
        is_overdue=(not task.status.is_closed and task.deadline < today),
    )


# =============================================================================
# Краткая аналитика по сотрудникам
# =============================================================================
async def get_employees_analytics(
    db: AsyncSession,
    *,
    date_from: Optional[date] = None,
    date_to: Optional[date] = None,
    include_inactive: bool = False,
) -> EmployeeAnalyticsResponseOut:
    """
    Рассчитывает статистику по каждому сотруднику:
    - количество выполненных задач («Закрыта»),
    - количество заваленных задач («Задача невыполнена»),
    - процентное соотношение между ними,
    - количество текущих незавершенных задач.
    """
    if date_from and date_to and date_from > date_to:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Дата начала периода не может быть позже даты окончания.",
        )

    # 1. Получаем список сотрудников
    users_stmt = (
        select(User)
        .options(selectinload(User.role))
        .order_by(User.full_name.asc())
    )
    if not include_inactive:
        users_stmt = users_stmt.where(User.is_active.is_(True))
    users = list((await db.execute(users_stmt)).scalars().all())

    # 2. Агрегируем статистику задач по assignee_id одним SQL-запросом
    completed_expr = func.sum(
        case((TaskStatus.code == SystemStatusCode.CLOSED.value, 1), else_=0)
    )
    failed_expr = func.sum(
        case((TaskStatus.code == SystemStatusCode.FAILED.value, 1), else_=0)
    )
    in_progress_expr = func.sum(
        case((TaskStatus.is_closed.is_(False), 1), else_=0)
    )
    stats_stmt = (
        select(
            Task.assignee_id,
            completed_expr.label("completed_count"),
            failed_expr.label("failed_count"),
            in_progress_expr.label("in_progress_count"),
        )
        .join(TaskStatus, Task.status_id == TaskStatus.id)
        .where(Task.assignee_id.is_not(None))
        .group_by(Task.assignee_id)
    )
    if date_from is not None:
        stats_stmt = stats_stmt.where(Task.deadline >= date_from)
    if date_to is not None:
        stats_stmt = stats_stmt.where(Task.deadline <= date_to)
    stats_rows = (await db.execute(stats_stmt)).all()
    stats_map = {
        row.assignee_id: (
            int(row.completed_count or 0),
            int(row.failed_count or 0),
            int(row.in_progress_count or 0),
        )
        for row in stats_rows
    }

    items: list[EmployeeAnalyticsItemOut] = []
    sum_completed = 0
    sum_failed = 0
    sum_in_progress = 0
    for user in users:
        completed, failed, in_progress = stats_map.get(user.id, (0, 0, 0))
        finalized = completed + failed
        completed_pct = round((completed / finalized) * 100.0, 2) if finalized > 0 else 0.0
        failed_pct = round((failed / finalized) * 100.0, 2) if finalized > 0 else 0.0
        sum_completed += completed
        sum_failed += failed
        sum_in_progress += in_progress
        items.append(
            EmployeeAnalyticsItemOut(
                user_id=user.id,
                username=user.username,
                full_name=user.full_name,
                role_name=user.role.name,
                is_active=user.is_active,
                completed_count=completed,
                failed_count=failed,
                total_finalized=finalized,
                in_progress_count=in_progress,
                completed_percent=completed_pct,
                failed_percent=failed_pct,
            )
        )

    total_finalized = sum_completed + sum_failed
    summary = TeamAnalyticsSummaryOut(
        total_completed=sum_completed,
        total_failed=sum_failed,
        total_finalized=total_finalized,
        total_in_progress=sum_in_progress,
        completed_percent=round((sum_completed / total_finalized) * 100.0, 2)
        if total_finalized > 0
        else 0.0,
        failed_percent=round((sum_failed / total_finalized) * 100.0, 2)
        if total_finalized > 0
        else 0.0,
    )
    return EmployeeAnalyticsResponseOut(
        date_from=date_from,
        date_to=date_to,
        summary=summary,
        employees=items,
    )


async def return_task_from_review(
    db: AsyncSession,
    task_id: int,
    reason: str,
    actor: User,
) -> TaskDetailOut:
    """Возвращает задачу из статуса «На проверке» (in_review) обратно в «В работе» (in_progress)."""
    if not _is_privileged_actor(actor):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Возвращать задачу с проверки может только руководитель или администратор.",
        )
    clean_reason = reason.strip()
    if not clean_reason:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Укажите причину возврата задачи с проверки.",
        )
    task = (
        await db.execute(
            select(Task).where(Task.id == task_id).options(selectinload(Task.status)).with_for_update()
        )
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    if task.status.code != "in_review":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Вернуть с проверки можно только задачу в статусе «Исполнена, на подтверждении».",
        )
    in_progress = (
        await db.execute(select(TaskStatus).where(TaskStatus.code == "in_progress").with_for_update())
    ).scalar_one_or_none()
    if in_progress is None:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Не найден системный статус «В работе» (in_progress).",
        )
    if in_progress.wip_limit is not None:
        cnt = (await db.execute(select(func.count(Task.id)).where(Task.status_id == in_progress.id))).scalar_one()
        if cnt >= in_progress.wip_limit:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=f"Превышен WIP-лимит колонки «{in_progress.name}» ({in_progress.wip_limit}).")
    max_order = (await db.execute(select(func.max(Task.board_order)).where(Task.status_id == in_progress.id))).scalar_one()
    prev_assignee_id = task.assignee_id
    task.status_id = in_progress.id
    task.board_order = (max_order or 0) + 10
    if task.is_duty_task and await is_duty_module_enabled(db):
        state = await db.get(DutyState, 1)
        if state and state.current_user_id:
            task.assignee_id = state.current_user_id

    db.add(
        TaskComment(
            task_id=task.id,
            author_id=actor.id,
            body=f"↩ Возвращено с проверки: {clean_reason}",
        )
    )
    notify_targets = [uid for uid in {prev_assignee_id, task.assignee_id} if uid]
    await notify_users(
        db,
        notify_targets,
        event_type="task.returned_from_review",
        title=f"Задача возвращена с проверки: {task.title}",
        message=clean_reason,
        entity_type="task",
        entity_id=task.id,
        exclude_user_id=actor.id,
    )
    await log_audit(
        db,
        action="task.return_from_review",
        actor=actor,
        entity_type="task",
        entity_id=task.id,
        details={"reason": clean_reason},
    )
    await db.commit()
    return await get_task_detail(db, task.id)
