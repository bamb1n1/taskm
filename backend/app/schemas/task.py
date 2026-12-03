"""
Pydantic v2 DTO-схемы для типов задач, тегов, колонок канбана,
задач, чек-листов, вложений, комментариев, календаря и аналитики.
"""
from __future__ import annotations

from datetime import date, datetime
from typing import Optional

from pydantic import BaseModel, ConfigDict, Field

from app.db.models import TaskPriority
from app.schemas.auth import UserShortOut

HEX_COLOR_PATTERN = r"^#[0-9A-Fa-f]{6}$"


# =============================================================================
# Типы задач и теги
# =============================================================================
class TaskTypeCreateIn(BaseModel):
    name: str = Field(..., min_length=2, max_length=100)
    color_hex: str = Field(default="#2563EB", pattern=HEX_COLOR_PATTERN)
    is_active: bool = True


class TaskTypeUpdateIn(BaseModel):
    name: Optional[str] = Field(default=None, min_length=2, max_length=100)
    color_hex: Optional[str] = Field(default=None, pattern=HEX_COLOR_PATTERN)
    is_active: Optional[bool] = None


class TaskTypeOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str
    color_hex: str
    is_active: bool
    created_at: datetime
    updated_at: datetime


class TagCreateIn(BaseModel):
    name: str = Field(..., min_length=1, max_length=64)
    color_hex: str = Field(default="#475569", pattern=HEX_COLOR_PATTERN)


class TagUpdateIn(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=64)
    color_hex: Optional[str] = Field(default=None, pattern=HEX_COLOR_PATTERN)


class TagOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str
    color_hex: str


# =============================================================================
# Статусы (колонки канбана)
# =============================================================================
class KanbanColumnCreateIn(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    color_hex: Optional[str] = Field(default="#64748B", pattern=HEX_COLOR_PATTERN)
    position: Optional[int] = Field(default=None, ge=0)
    wip_limit: Optional[int] = Field(default=None, ge=1)
    is_closed: bool = False
    requires_completed_checklist: bool = False


class KanbanColumnUpdateIn(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=100)
    color_hex: Optional[str] = Field(default=None, pattern=HEX_COLOR_PATTERN)
    position: Optional[int] = Field(default=None, ge=0)
    wip_limit: Optional[int] = Field(default=None, ge=1)
    clear_wip_limit: bool = Field(
        default=False,
        description="Установить True, чтобы снять WIP-лимит (wip_limit = NULL)",
    )
    is_closed: Optional[bool] = None
    requires_completed_checklist: Optional[bool] = None


class KanbanColumnsReorderIn(BaseModel):
    """Упорядоченный список ID всех колонок (или переставляемой группы)."""
    column_ids: list[int] = Field(..., min_length=1)


class KanbanColumnOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    code: Optional[str] = None
    name: str
    color_hex: Optional[str] = None
    position: int
    wip_limit: Optional[int] = None
    is_closed: bool
    requires_completed_checklist: bool
    is_system: bool


# =============================================================================
# Чек-листы, вложения и комментарии
# =============================================================================
class ChecklistItemCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    position: Optional[int] = Field(default=None, ge=0)


class ChecklistItemUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    is_completed: Optional[bool] = None
    position: Optional[int] = Field(default=None, ge=0)


class ChecklistItemOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    task_id: int
    title: str
    is_completed: bool
    position: int
    completed_by: Optional[UserShortOut] = None
    completed_at: Optional[datetime] = None
    created_at: datetime
    updated_at: datetime


class AttachmentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    task_id: int
    uploaded_by: UserShortOut
    original_filename: str
    mime_type: str
    file_size_bytes: int
    sha256_hash: Optional[str] = None
    created_at: datetime


class CommentCreateIn(BaseModel):
    body: str = Field(..., min_length=1, max_length=10000)


class CommentUpdateIn(BaseModel):
    body: str = Field(..., min_length=1, max_length=10000)


class CommentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    task_id: int
    author: UserShortOut
    body: str
    is_edited: bool
    created_at: datetime
    updated_at: datetime


# =============================================================================
# Задачи
# =============================================================================
class TaskCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: str = Field(..., min_length=1, description="Описание задачи в формате Markdown")
    author_id: Optional[int] = Field(
        default=None,
        description="От кого задача (по умолчанию — текущий пользователь)",
    )
    assignee_id: Optional[int] = None
    is_duty_task: bool = False
    priority: TaskPriority = TaskPriority.MEDIUM
    task_type_id: int
    status_id: Optional[int] = Field(
        default=None,
        description="Начальный статус (по умолчанию системный статус «Новая»)",
    )
    deadline: date
    tag_ids: list[int] = Field(default_factory=list)
    checklist_items: list[str] = Field(
        default_factory=list,
        description="Опциональный начальный список пунктов чек-листа",
    )


class TaskUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    description: Optional[str] = Field(default=None, min_length=1)
    author_id: Optional[int] = None
    assignee_id: Optional[int] = None
    is_duty_task: Optional[bool] = None
    priority: Optional[TaskPriority] = None
    task_type_id: Optional[int] = None
    status_id: Optional[int] = None
    deadline: Optional[date] = None
    tag_ids: Optional[list[int]] = None


class TaskCardOut(BaseModel):
    """Карточка задачи для списка и канбан-доски."""
    id: int
    title: str
    priority: TaskPriority
    deadline: date
    board_order: int
    author: UserShortOut
    assignee: Optional[UserShortOut] = None
    is_duty_task: bool = False
    recurring_rule_id: Optional[int] = None
    task_type: TaskTypeOut
    status: KanbanColumnOut
    tags: list[TagOut]
    checklist_total: int
    checklist_completed: int
    attachments_count: int
    comments_count: int
    closed_at: Optional[datetime] = None
    created_at: datetime
    updated_at: datetime


class TaskDetailOut(TaskCardOut):
    """Полная карточка задачи с Markdown-описанием, чек-листом, вложениями и комментариями."""
    description: str
    closed_by: Optional[UserShortOut] = None
    checklist_items: list[ChecklistItemOut]
    attachments: list[AttachmentOut]
    comments: list[CommentOut]


class TaskListResponseOut(BaseModel):
    total: int
    limit: int
    offset: int
    items: list[TaskCardOut]


# =============================================================================
# Канбан-доска (перемещение карточек и представление доски)
# =============================================================================
class MoveTaskIn(BaseModel):
    target_status_id: int
    target_position: int = Field(
        default=0,
        ge=0,
        description="Новая позиция (0-based индекс) внутри целевой колонки",
    )


class KanbanBoardColumnOut(KanbanColumnOut):
    tasks_count: int
    wip_exceeded: bool
    tasks: list[TaskCardOut]


class KanbanBoardOut(BaseModel):
    columns: list[KanbanBoardColumnOut]
    total_tasks: int


# =============================================================================
# Календарь
# =============================================================================
class CalendarTaskOut(BaseModel):
    id: int
    title: str
    deadline: date
    priority: TaskPriority
    task_type: TaskTypeOut
    status: KanbanColumnOut
    assignee: Optional[UserShortOut] = None
    is_duty_task: bool = False
    recurring_rule_id: Optional[int] = None
    tags: list[TagOut]
    is_overdue: bool


class QuickDeadlineUpdateIn(BaseModel):
    deadline: date


# =============================================================================
# Краткая аналитика по сотрудникам
# =============================================================================
class EmployeeAnalyticsItemOut(BaseModel):
    user_id: int
    username: str
    full_name: str
    role_name: str
    is_active: bool
    completed_count: int = Field(..., description="Количество задач в статусе «Закрыта»")
    failed_count: int = Field(..., description="Количество задач в статусе «Задача невыполнена»")
    total_finalized: int = Field(..., description="Сумма закрытых и заваленных задач")
    in_progress_count: int = Field(..., description="Текущие открытые (незавершенные) задачи")
    completed_percent: float = Field(..., description="Доля успешно выполненных задач (%)")
    failed_percent: float = Field(..., description="Доля заваленных задач (%)")


class TeamAnalyticsSummaryOut(BaseModel):
    total_completed: int
    total_failed: int
    total_finalized: int
    total_in_progress: int
    completed_percent: float
    failed_percent: float


class EmployeeAnalyticsResponseOut(BaseModel):
    date_from: Optional[date] = None
    date_to: Optional[date] = None
    summary: TeamAnalyticsSummaryOut
    employees: list[EmployeeAnalyticsItemOut]
