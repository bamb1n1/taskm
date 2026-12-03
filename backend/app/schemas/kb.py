"""Pydantic v2 DTO-схемы для модуля «База знаний» (Wiki)."""
from __future__ import annotations

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field

from app.schemas.auth import UserShortOut

KbEditPolicyLiteral = Literal["all", "privileged", "specific"]


class KbTreeItemOut(BaseModel):
    id: int
    parent_id: Optional[int] = None
    title: str
    color_hex: Optional[str] = None
    position: int
    edit_policy: KbEditPolicyLiteral
    children_count: int = 0


class KbSearchResultOut(BaseModel):
    id: int
    parent_id: Optional[int] = None
    title: str
    snippet: str
    updated_at: datetime


class KbRevisionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    edited_by: UserShortOut
    edited_at: datetime


class KbPageDetailOut(BaseModel):
    id: int
    parent_id: Optional[int] = None
    title: str
    color_hex: Optional[str] = None
    content: str
    position: int
    edit_policy: KbEditPolicyLiteral
    allowed_editors: list[UserShortOut] = Field(default_factory=list)
    can_edit: bool
    can_delete: bool
    children_count: int
    created_by: UserShortOut
    updated_by: UserShortOut
    created_at: datetime
    updated_at: datetime


class KbPageCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    color_hex: Optional[str] = Field(default=None, max_length=7)
    content: str = Field(default="")
    parent_id: Optional[int] = None


class KbPageUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    color_hex: Optional[str] = Field(default=None, max_length=7)
    content: Optional[str] = None
    parent_id: Optional[int] = None


class KbPageAccessUpdateIn(BaseModel):
    edit_policy: KbEditPolicyLiteral
    allowed_editor_ids: list[int] = Field(default_factory=list, max_length=200)
