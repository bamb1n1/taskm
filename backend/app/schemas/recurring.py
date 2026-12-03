"""Pydantic v2 DTO-схемы для автоматических повторяющихся задач (Recurring Tasks)."""
from __future__ import annotations

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.db.models import TaskPriority
from app.schemas.auth import UserShortOut
from app.schemas.task import KanbanColumnOut, TaskTypeOut

RecurringScheduleTypeLiteral = Literal["daily", "weekly", "monthly", "interval_days"]


def _validate_run_time(v: str) -> str:
    cleaned = v.strip()
    parts = cleaned.split(":")
    if len(parts) != 2 or not (parts[0].isdigit() and parts[1].isdigit()):
        raise ValueError("Время запуска должно быть в формате HH:MM (например, 09:00).")
    hh, mm = int(parts[0]), int(parts[1])
    if not (0 <= hh <= 23 and 0 <= mm <= 59):
        raise ValueError("Некорректное время запуска (часы 00–23, минуты 00–59).")
    return f"{hh:02d}:{mm:02d}"


class RecurringRuleCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: str = Field(..., min_length=1)
    task_type_id: int
    priority: TaskPriority = TaskPriority.MEDIUM
    assignee_id: Optional[int] = None
    assign_to_current_duty: bool = False
    column_id: Optional[int] = None
    tags: list[int] = Field(default_factory=list, max_length=30)
    checklist_template: list[str] = Field(default_factory=list, max_length=50)
    schedule_type: RecurringScheduleTypeLiteral = "daily"
    interval_value: int = Field(default=1, ge=1, le=365)
    days_of_week: Optional[list[int]] = None
    day_of_month: Optional[int] = Field(default=None, ge=1, le=31)
    run_time: str = Field(default="09:00", min_length=4, max_length=5)
    deadline_offset_hours: int = Field(default=24, ge=1, le=8760)
    is_active: bool = True

    @field_validator("run_time")
    @classmethod
    def check_run_time(cls, v: str) -> str:
        return _validate_run_time(v)

    @model_validator(mode="after")
    def validate_schedule(self) -> "RecurringRuleCreateIn":
        if self.schedule_type == "weekly":
            days = sorted({d for d in (self.days_of_week or []) if 0 <= d <= 6})
            if not days:
                raise ValueError("Для еженедельного расписания выберите хотя бы один день недели.")
            self.days_of_week = days
        elif self.schedule_type == "monthly":
            if self.day_of_month is None:
                self.day_of_month = 1
        return self


class RecurringRuleUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    description: Optional[str] = Field(default=None, min_length=1)
    task_type_id: Optional[int] = None
    priority: Optional[TaskPriority] = None
    assignee_id: Optional[int] = None
    assign_to_current_duty: Optional[bool] = None
    column_id: Optional[int] = None
    tags: Optional[list[int]] = Field(default=None, max_length=30)
    checklist_template: Optional[list[str]] = Field(default=None, max_length=50)
    schedule_type: Optional[RecurringScheduleTypeLiteral] = None
    interval_value: Optional[int] = Field(default=None, ge=1, le=365)
    days_of_week: Optional[list[int]] = None
    day_of_month: Optional[int] = Field(default=None, ge=1, le=31)
    run_time: Optional[str] = Field(default=None, min_length=4, max_length=5)
    deadline_offset_hours: Optional[int] = Field(default=None, ge=1, le=8760)
    is_active: Optional[bool] = None

    @field_validator("run_time")
    @classmethod
    def check_run_time(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        return _validate_run_time(v)


class RecurringRuleOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    title: str
    description: str
    task_type: TaskTypeOut
    priority: TaskPriority
    assignee: Optional[UserShortOut] = None
    assign_to_current_duty: bool
    column: Optional[KanbanColumnOut] = None
    tags: list[int]
    checklist_template: list[str]
    schedule_type: RecurringScheduleTypeLiteral
    interval_value: int
    days_of_week: Optional[list[int]] = None
    day_of_month: Optional[int] = None
    run_time: str
    deadline_offset_hours: int
    is_active: bool
    next_run_at: Optional[datetime] = None
    last_run_at: Optional[datetime] = None
    created_by: UserShortOut
    created_at: datetime
    updated_at: datetime
