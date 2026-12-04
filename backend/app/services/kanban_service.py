"""
Бизнес-логика:
- CRUD типов задач и тегов.
- Управление колонками канбана (создание, переименование, порядок, WIP-лимит).
- Перевод задачи между статусами и drag-and-drop перемещение с проверками:
  RBAC (task:close / task:reopen),
  Блокирующих подзадач (чек-лист для статуса «Закрыта»),
  WIP-лимита целевой колонки.
"""
from __future__ import annotations

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import ensure_permission
from app.services.app_settings_service import is_duty_module_enabled
from app.services.notification_service import get_manager_and_admin_ids, notify_users
from app.core.security import utc_now_naive
from app.db.models import (
    DutyState,
    PermissionCode,
    RoleCode,
    SystemStatusCode,
    Tag,
    Task,
    TaskChecklistItem,
    TaskStatus,
    TaskType,
    User,
)
from app.schemas.task import (
    KanbanColumnCreateIn,
    KanbanColumnsReorderIn,
    KanbanColumnUpdateIn,
    MoveTaskIn,
    TagCreateIn,
    TagUpdateIn,
    TaskTypeCreateIn,
    TaskTypeUpdateIn,
)


# =============================================================================
# Типы задач (CRUD для Администратора)
# =============================================================================
async def list_task_types(db: AsyncSession, only_active: bool = False) -> list[TaskType]:
    stmt = select(TaskType).order_by(TaskType.id.asc())
    if only_active:
        stmt = stmt.where(TaskType.is_active.is_(True))
    return list((await db.execute(stmt)).scalars().all())


async def create_task_type(db: AsyncSession, payload: TaskTypeCreateIn) -> TaskType:
    name = payload.name.strip()
    exists = (
        await db.execute(select(TaskType).where(TaskType.name == name))
    ).scalar_one_or_none()
    if exists is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Тип задач «{name}» уже существует.",
        )
    task_type = TaskType(
        name=name,
        color_hex=payload.color_hex.upper(),
        is_active=payload.is_active,
    )
    db.add(task_type)
    await db.commit()
    await db.refresh(task_type)
    return task_type


async def update_task_type(
    db: AsyncSession,
    task_type_id: int,
    payload: TaskTypeUpdateIn,
) -> TaskType:
    task_type = await db.get(TaskType, task_type_id)
    if task_type is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тип задач не найден.")
    if payload.name is not None:
        new_name = payload.name.strip()
        conflict = (
            await db.execute(
                select(TaskType).where(TaskType.name == new_name, TaskType.id != task_type_id)
            )
        ).scalar_one_or_none()
        if conflict is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Тип задач «{new_name}» уже существует.",
            )
        task_type.name = new_name
    if payload.color_hex is not None:
        task_type.color_hex = payload.color_hex.upper()
    if payload.is_active is not None:
        task_type.is_active = payload.is_active
    await db.commit()
    await db.refresh(task_type)
    return task_type


async def delete_task_type(db: AsyncSession, task_type_id: int) -> None:
    task_type = await db.get(TaskType, task_type_id)
    if task_type is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тип задач не найден.")
    used_count = (
        await db.execute(select(func.count(Task.id)).where(Task.task_type_id == task_type_id))
    ).scalar_one()
    if used_count > 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Невозможно удалить тип задач «{task_type.name}»: "
                f"к нему привязано задач: {used_count}. Вы можете деактивировать его (is_active=false)."
            ),
        )
    await db.delete(task_type)
    await db.commit()


# =============================================================================
# Теги задач
# =============================================================================
async def list_tags(db: AsyncSession) -> list[Tag]:
    return list((await db.execute(select(Tag).order_by(Tag.name.asc()))).scalars().all())


async def create_tag(db: AsyncSession, payload: TagCreateIn) -> Tag:
    name = payload.name.strip()
    exists = (await db.execute(select(Tag).where(Tag.name == name))).scalar_one_or_none()
    if exists is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Тег «{name}» уже существует.",
        )
    tag = Tag(name=name, color_hex=payload.color_hex.upper())
    db.add(tag)
    await db.commit()
    await db.refresh(tag)
    return tag


async def update_tag(db: AsyncSession, tag_id: int, payload: TagUpdateIn) -> Tag:
    tag = await db.get(Tag, tag_id)
    if tag is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тег не найден.")
    if payload.name is not None:
        new_name = payload.name.strip()
        conflict = (
            await db.execute(select(Tag).where(Tag.name == new_name, Tag.id != tag_id))
        ).scalar_one_or_none()
        if conflict is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Тег «{new_name}» уже существует.",
            )
        tag.name = new_name
    if payload.color_hex is not None:
        tag.color_hex = payload.color_hex.upper()
    await db.commit()
    await db.refresh(tag)
    return tag


async def delete_tag(db: AsyncSession, tag_id: int) -> None:
    tag = await db.get(Tag, tag_id)
    if tag is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тег не найден.")
    await db.delete(tag)
    await db.commit()


# =============================================================================
# Колонки канбана / Статусы задач
# =============================================================================
async def list_columns(db: AsyncSession) -> list[TaskStatus]:
    stmt = select(TaskStatus).order_by(TaskStatus.position.asc(), TaskStatus.id.asc())
    return list((await db.execute(stmt)).scalars().all())


async def create_column(db: AsyncSession, payload: KanbanColumnCreateIn) -> TaskStatus:
    name = payload.name.strip()
    exists = (
        await db.execute(select(TaskStatus).where(TaskStatus.name == name))
    ).scalar_one_or_none()
    if exists is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Колонка (статус) «{name}» уже существует.",
        )
    position = payload.position
    if position is None:
        max_pos = (await db.execute(select(func.max(TaskStatus.position)))).scalar_one()
        position = (max_pos or 0) + 10
    column = TaskStatus(
        code=None,
        name=name,
        color_hex=payload.color_hex.upper() if payload.color_hex else None,
        position=position,
        wip_limit=payload.wip_limit,
        is_closed=payload.is_closed,
        requires_completed_checklist=payload.requires_completed_checklist,
        is_system=False,
    )
    db.add(column)
    await db.commit()
    await db.refresh(column)
    return column


async def update_column(
    db: AsyncSession,
    column_id: int,
    payload: KanbanColumnUpdateIn,
) -> TaskStatus:
    column = await db.get(TaskStatus, column_id)
    if column is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Колонка не найдена.")
    if payload.name is not None:
        new_name = payload.name.strip()
        conflict = (
            await db.execute(
                select(TaskStatus).where(TaskStatus.name == new_name, TaskStatus.id != column_id)
            )
        ).scalar_one_or_none()
        if conflict is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Колонка «{new_name}» уже существует.",
            )
        column.name = new_name
    if payload.color_hex is not None:
        column.color_hex = payload.color_hex.upper()
    if payload.position is not None:
        column.position = payload.position
    if payload.clear_wip_limit:
        column.wip_limit = None
    elif payload.wip_limit is not None:
        column.wip_limit = payload.wip_limit

    # Защита ключевых бизнес-флагов у системных статусов
    if payload.is_closed is not None and payload.is_closed != column.is_closed:
        if column.is_system:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя изменять признак закрытости (is_closed) у системной колонки.",
            )
        column.is_closed = payload.is_closed
    if (
        payload.requires_completed_checklist is not None
        and payload.requires_completed_checklist != column.requires_completed_checklist
    ):
        if column.is_system:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя отключать системную проверку чек-листа у базовой колонки.",
            )
        column.requires_completed_checklist = payload.requires_completed_checklist
    await db.commit()
    await db.refresh(column)
    return column


async def reorder_columns(
    db: AsyncSession,
    payload: KanbanColumnsReorderIn,
) -> list[TaskStatus]:
    """Обновляет порядок колонок канбана на основе переданного списка ID."""
    columns = await list_columns(db)
    columns_by_id = {c.id: c for c in columns}
    seen: set[int] = set()
    ordered_ids: list[int] = []
    for col_id in payload.column_ids:
        if col_id not in columns_by_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Колонка с ID={col_id} не существует.",
            )
        if col_id not in seen:
            seen.add(col_id)
            ordered_ids.append(col_id)
    # Неуказанные колонки сохраняют свой относительный порядок в конце
    for col in columns:
        if col.id not in seen:
            ordered_ids.append(col.id)
    for idx, col_id in enumerate(ordered_ids, start=1):
        columns_by_id[col_id].position = idx * 10
    await db.commit()
    return await list_columns(db)


async def delete_column(db: AsyncSession, column_id: int) -> None:
    column = await db.get(TaskStatus, column_id)
    if column is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Колонка не найдена.")
    if column.is_system:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Системную колонку «{column.name}» нельзя удалить.",
        )
    tasks_count = (
        await db.execute(select(func.count(Task.id)).where(Task.status_id == column_id))
    ).scalar_one()
    if tasks_count > 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Невозможно удалить колонку «{column.name}»: в ней находятся задачи ({tasks_count}). "
                "Перенесите задачи в другие колонки перед удалением."
            ),
        )
    await db.delete(column)
    await db.commit()


# =============================================================================
# Доменная проверка смены статуса и перетаскивание карточки на канбане
# =============================================================================
async def ensure_can_manage_task_status(
    db: AsyncSession,
    task: Task,
    current_status: TaskStatus,
    actor: User,
) -> None:
    """
    Правило доступа к изменению статуса задачи:
    - Администратор и Руководитель могут менять статус любых задач.
    - Для дежурной задачи (is_duty_task=True) права исполнителя есть только у текущего активного дежурного.
    - Для обычной задачи — только у её исполнителя (assignee_id == actor.id), пока задача не закрыта.
    """
    is_privileged = actor.is_admin or (
        actor.role is not None and actor.role.code == RoleCode.MANAGER
    )
    if is_privileged:
        return
    if current_status.is_closed:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Нельзя изменять статус закрытой задачи («{current_status.name}»).",
        )
    if task.is_duty_task and await is_duty_module_enabled(db):
        state = await db.get(DutyState, 1)
        current_duty_id = state.current_user_id if state else None
        if current_duty_id != actor.id or task.assignee_id != actor.id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Работать с дежурной задачей может только текущий активный дежурный.",
            )
        return
    if task.assignee_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Изменять статус можно только для задач, назначенных на вас.",
        )


async def apply_duty_task_status_assignee(
    db: AsyncSession,
    task: Task,
    current_status: TaskStatus,
    target_status: TaskStatus,
    actor: User,
) -> None:
    """
    Логика исполнителя для дежурной задачи при смене статуса:
    - При передаче на ревью (in_review) фиксируется реальный дежурный, отправивший задачу.
    - При возврате с ревью или из закрытых статусов обратно в активную работу задача
      снова переводится на текущего активного дежурного.
    """
    if not task.is_duty_task or not await is_duty_module_enabled(db):
        return
    is_privileged = actor.is_admin or (
        actor.role is not None and actor.role.code == RoleCode.MANAGER
    )
    if target_status.code == SystemStatusCode.IN_REVIEW.value:
        if not is_privileged:
            task.assignee_id = actor.id
        return
    was_fixed = current_status.is_closed or current_status.code == SystemStatusCode.IN_REVIEW.value
    is_working_target = not target_status.is_closed and target_status.code != SystemStatusCode.IN_REVIEW.value
    if was_fixed and is_working_target:
        state = await db.get(DutyState, 1)
        if state and state.current_user_id is not None:
            task.assignee_id = state.current_user_id


async def validate_status_transition(
    db: AsyncSession,
    task: Task,
    current_status: TaskStatus,
    target_status: TaskStatus,
    actor: User,
) -> None:
    """
    Централизованная проверка всех бизнес-правил при переходе задачи в другой статус:
    1. RBAC: перевод в закрытые статусы («Закрыта», «Задача невыполнена») требует `task:close`.
    2. RBAC: возврат из закрытого статуса в открытый требует `task:reopen`.
    3. Блокирующие подзадачи: запрет перевода в статус с `requires_completed_checklist=True`
       («Закрыта»), пока есть невыполненные пункты чек-листа (HTTP 400).
    4. WIP-лимит целевой колонки (HTTP 400 при превышении).
    """
    if current_status.id == target_status.id:
        return

    # 0. Проверка принадлежности задачи (руководитель/админ — все, пользователь — только свои открытые)
    await ensure_can_manage_task_status(db, task, current_status, actor)

    # 1. Права на перевод в закрытый статус
    if target_status.is_closed:
        ensure_permission(
            actor,
            PermissionCode.TASK_CLOSE,
            custom_detail=(
                f"Недостаточно прав для перевода задачи в закрытый статус «{target_status.name}»."
            ),
        )
    # 2. Права на возврат задачи из закрытого статуса в работу
    if current_status.is_closed and not target_status.is_closed:
        ensure_permission(
            actor,
            PermissionCode.TASK_REOPEN,
            custom_detail=(
                f"Недостаточно прав для возврата задачи из закрытого статуса «{current_status.name}»."
            ),
        )
    # 3. Жесткая валидация блокирующих подзадач (чек-листа)
    if target_status.requires_completed_checklist:
        incomplete_count = (
            await db.execute(
                select(func.count(TaskChecklistItem.id)).where(
                    TaskChecklistItem.task_id == task.id,
                    TaskChecklistItem.is_completed.is_(False),
                )
            )
        ).scalar_one()
        if incomplete_count > 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Невозможно перевести задачу в статус «{target_status.name}»: "
                    f"не выполнены все пункты чек-листа (осталось невыполненных: {incomplete_count})."
                ),
            )
    # 4. Проверка WIP-лимита целевой колонки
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
                    f"(максимум задач: {target_status.wip_limit}, текущее количество: {current_count})."
                ),
            )


def apply_closed_audit_fields(
    task: Task,
    current_status: TaskStatus,
    target_status: TaskStatus,
    actor: User,
) -> None:
    """Обновляет поля closed_at и closed_by_id при входе или выходе из закрытого статуса."""
    if target_status.is_closed and not current_status.is_closed:
        task.closed_at = utc_now_naive()
        task.closed_by_id = actor.id
    elif target_status.is_closed and current_status.is_closed and task.closed_at is None:
        task.closed_at = utc_now_naive()
        task.closed_by_id = actor.id
    elif not target_status.is_closed and current_status.is_closed:
        task.closed_at = None
        task.closed_by_id = None


async def move_task_on_board(
    db: AsyncSession,
    task_id: int,
    payload: MoveTaskIn,
    actor: User,
) -> Task:
    """
    Перемещает карточку задачи между колонками и/или меняет ее порядок (drag-and-drop).
    Использует пессимистическую блокировку FOR UPDATE для защиты от гонок по WIP-лимиту.
    """
    task = (
        await db.execute(select(Task).where(Task.id == task_id).with_for_update())
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    current_status = await db.get(TaskStatus, task.status_id)
    target_status = (
        await db.execute(
            select(TaskStatus).where(TaskStatus.id == payload.target_status_id).with_for_update()
        )
    ).scalar_one_or_none()
    if target_status is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Целевая колонка канбана не найдена.",
        )
    assert current_status is not None

    await ensure_can_manage_task_status(db, task, current_status, actor)
    is_cross_column = current_status.id != target_status.id
    if is_cross_column:
        await validate_status_transition(db, task, current_status, target_status, actor)
        apply_closed_audit_fields(task, current_status, target_status, actor)
        await apply_duty_task_status_assignee(db, task, current_status, target_status, actor)

    # Пересчет порядка карточек внутри целевой (и при необходимости исходной) колонки
    target_tasks = list(
        (
            await db.execute(
                select(Task)
                .where(Task.status_id == target_status.id, Task.id != task.id)
                .order_by(Task.board_order.asc(), Task.id.asc())
            )
        )
        .scalars()
        .all()
    )
    insert_idx = max(0, min(payload.target_position, len(target_tasks)))
    task.status_id = target_status.id
    target_tasks.insert(insert_idx, task)
    for idx, t in enumerate(target_tasks):
        t.board_order = (idx + 1) * 10

    if is_cross_column:
        source_tasks = list(
            (
                await db.execute(
                    select(Task)
                    .where(Task.status_id == current_status.id, Task.id != task.id)
                    .order_by(Task.board_order.asc(), Task.id.asc())
                )
            )
            .scalars()
            .all()
        )
        for idx, t in enumerate(source_tasks):
            t.board_order = (idx + 1) * 10

    if is_cross_column and target_status.code == SystemStatusCode.IN_REVIEW.value:
        await notify_users(
            db, [task.author_id, *(await get_manager_and_admin_ids(db))], event_type="task.in_review",
            title=f"Задача на проверке: {task.title}", message=f"{actor.full_name} перевёл(а) задачу на проверку.",
            entity_type="task", entity_id=task.id, exclude_user_id=actor.id,
        )
    await db.commit()
    return task
