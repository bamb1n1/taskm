"""Pydantic v2 DTO-схемы для модуля «Дежурства»."""
from __future__ import annotations

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.schemas.auth import UserShortOut

DutyHandoverTypeLiteral = Literal["regular", "emergency", "initial_assign"]
DutyHandoverStatusLiteral = Literal["submitted", "accepted", "approved", "cancelled"]


class DutyTemplateChecklistItem(BaseModel):
    key: str = Field(..., min_length=1, max_length=64)
    title: str = Field(..., min_length=1, max_length=255)


class DutyTemplateFieldItem(BaseModel):
    key: str = Field(..., min_length=1, max_length=64)
    label: str = Field(..., min_length=1, max_length=150)
    default_value: str = Field(default="Изменений нет", max_length=500)


class DutyTemplateOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str
    checklist_schema: list[DutyTemplateChecklistItem]
    fields_schema: list[DutyTemplateFieldItem]
    updated_by: Optional[UserShortOut] = None
    created_at: datetime
    updated_at: datetime


class DutyTemplateUpdateIn(BaseModel):
    name: str = Field(default="Карточка передачи дежурства", min_length=2, max_length=150)
    checklist_schema: list[DutyTemplateChecklistItem] = Field(default_factory=list, max_length=50)
    fields_schema: list[DutyTemplateFieldItem] = Field(default_factory=list, max_length=50)


class DutySnapshotChecklistAnswer(BaseModel):
    key: str = Field(..., min_length=1, max_length=64)
    title: str = Field(..., min_length=1, max_length=255)
    is_checked: bool = False
    note: str = Field(default="", max_length=2000)


class DutySnapshotFieldAnswer(BaseModel):
    key: str = Field(..., min_length=1, max_length=64)
    label: str = Field(..., min_length=1, max_length=150)
    value: str = Field(..., min_length=1, max_length=4000)


class DutyHandoverSnapshotOut(BaseModel):
    template_name: str
    checklist: list[DutySnapshotChecklistAnswer] = Field(default_factory=list)
    fields: list[DutySnapshotFieldAnswer] = Field(default_factory=list)


class DutyChecklistAnswerIn(BaseModel):
    key: str = Field(..., min_length=1, max_length=64)
    is_checked: bool = False
    note: str = Field(default="", max_length=2000)


class DutyFieldAnswerIn(BaseModel):
    key: str = Field(..., min_length=1, max_length=64)
    value: str = Field(..., min_length=1, max_length=4000)


class DutyHandoverSubmitIn(BaseModel):
    checklist: list[DutyChecklistAnswerIn] = Field(default_factory=list, max_length=50)
    fields: list[DutyFieldAnswerIn] = Field(default_factory=list, max_length=50)


class DutyHandoverAcceptIn(BaseModel):
    receiver_notes: str = Field(default="", max_length=4000)


class DutyAssignInitialIn(BaseModel):
    user_id: int


class DutyEmergencySwitchIn(BaseModel):
    to_user_id: int
    reason: str = Field(..., min_length=3, max_length=2000)

    @field_validator("reason")
    @classmethod
    def clean_reason(cls, v: str) -> str:
        cleaned = v.strip()
        if len(cleaned) < 3:
            raise ValueError("Укажите причину аварийного переключения (не менее 3 символов).")
        return cleaned


class DutyHandoverListItemOut(BaseModel):
    id: int
    handover_type: DutyHandoverTypeLiteral
    status: DutyHandoverStatusLiteral
    shift_started_at: datetime
    shift_ended_at: Optional[datetime] = None
    from_user: Optional[UserShortOut] = None
    to_user: Optional[UserShortOut] = None
    approved_by: Optional[UserShortOut] = None
    approved_at: Optional[datetime] = None
    submitted_at: Optional[datetime] = None
    accepted_at: Optional[datetime] = None
    receiver_notes: Optional[str] = None
    emergency_reason: Optional[str] = None
    created_at: datetime
    updated_at: datetime


class DutyHandoverDetailOut(DutyHandoverListItemOut):
    snapshot_payload: DutyHandoverSnapshotOut


class DutyHandoverListResponseOut(BaseModel):
    total: int
    limit: int
    offset: int
    items: list[DutyHandoverListItemOut]


class DutyStateOut(BaseModel):
    current_user: Optional[UserShortOut] = None
    shift_started_at: Optional[datetime] = None
    pending_handover: Optional[DutyHandoverListItemOut] = None
    eligible_users: list[UserShortOut] = Field(default_factory=list)


class DutyCalendarEntryOut(BaseModel):
    id: Optional[int] = None
    user: UserShortOut
    shift_started_at: datetime
    shift_ended_at: Optional[datetime] = None
    status: Literal["active", "submitted", "accepted", "approved"]
    handover_type: Literal["active", "regular", "emergency"]
