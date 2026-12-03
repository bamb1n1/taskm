"""Pydantic v2 DTO-схемы для модуля «Контакты»."""
from __future__ import annotations

from datetime import datetime
from typing import Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator


class ContactCreateIn(BaseModel):
    full_name: str = Field(..., min_length=2, max_length=150)
    phones: list[str] = Field(..., min_length=1, max_length=20)
    organization: Optional[str] = Field(default=None, max_length=200)
    department: Optional[str] = Field(default=None, max_length=200)

    @field_validator("phones")
    @classmethod
    def clean_phones(cls, v: list[str]) -> list[str]:
        cleaned = [p.strip() for p in v if p and p.strip()]
        if not cleaned:
            raise ValueError("Укажите хотя бы один контактный номер.")
        return cleaned


class ContactUpdateIn(BaseModel):
    full_name: Optional[str] = Field(default=None, min_length=2, max_length=150)
    phones: Optional[list[str]] = Field(default=None, min_length=1, max_length=20)
    organization: Optional[str] = Field(default=None, max_length=200)
    department: Optional[str] = Field(default=None, max_length=200)

    @field_validator("phones")
    @classmethod
    def clean_phones(cls, v: Optional[list[str]]) -> Optional[list[str]]:
        if v is None:
            return None
        cleaned = [p.strip() for p in v if p and p.strip()]
        if not cleaned:
            raise ValueError("Укажите хотя бы один контактный номер.")
        return cleaned


class ContactOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    full_name: str
    phones: list[str]
    organization: Optional[str] = None
    department: Optional[str] = None
    created_at: datetime
    updated_at: datetime
