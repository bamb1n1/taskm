"""Эндпоинты общих настроек интерфейса и подключаемых модулей."""
from __future__ import annotations

import re
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import require_admin
from app.db.models import AppSetting, User
from app.db.session import get_db
from app.services.app_settings_service import get_all_module_flags, set_module_flags
from app.services.maintenance_service import reset_workspace_data

router = APIRouter(prefix="/settings", tags=["Настройки"])

DEFAULT_APP_TITLE = "Таск-менеджер"
_CTRL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")


class BrandingOut(BaseModel):
    app_title: str
    duty_module_enabled: bool = True
    kb_module_enabled: bool = True
    contacts_module_enabled: bool = True


class BrandingUpdateIn(BaseModel):
    app_title: str = Field(..., min_length=1, max_length=80)


class ModulesSettingsOut(BaseModel):
    duty_module_enabled: bool
    kb_module_enabled: bool
    contacts_module_enabled: bool


class ModulesSettingsUpdateIn(BaseModel):
    duty_module_enabled: Optional[bool] = None
    kb_module_enabled: Optional[bool] = None
    contacts_module_enabled: Optional[bool] = None


class ResetDatabaseIn(BaseModel):
    confirm_text: str = Field(..., min_length=1, max_length=32)


class ResetDatabaseOut(BaseModel):
    message: str
    deleted: dict[str, int]


@router.get("/branding", response_model=BrandingOut, summary="Получить название приложения и активные модули")
async def get_branding(db: AsyncSession = Depends(get_db)) -> BrandingOut:
    row = await db.get(AppSetting, "app_title")
    title = row.value.strip() if row and row.value.strip() else DEFAULT_APP_TITLE
    flags = await get_all_module_flags(db)
    return BrandingOut(app_title=title, **flags)


@router.put("/branding", response_model=BrandingOut, summary="[Админ] Изменить название приложения")
async def update_branding(
    payload: BrandingUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> BrandingOut:
    clean_title = _CTRL_CHARS_RE.sub("", payload.app_title).strip()
    if not clean_title:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Название приложения не может быть пустым.",
        )
    row = await db.get(AppSetting, "app_title")
    if row is None:
        db.add(AppSetting(key="app_title", value=clean_title))
    else:
        row.value = clean_title
    await db.commit()
    flags = await get_all_module_flags(db)
    return BrandingOut(app_title=clean_title, **flags)


@router.get("/modules", response_model=ModulesSettingsOut, summary="Получить состояние подключаемых модулей")
async def get_modules_settings(db: AsyncSession = Depends(get_db)) -> ModulesSettingsOut:
    return ModulesSettingsOut(**(await get_all_module_flags(db)))


@router.put("/modules", response_model=ModulesSettingsOut, summary="[Админ] Включить или отключить модули системы")
async def update_modules_settings(
    payload: ModulesSettingsUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> ModulesSettingsOut:
    flags = await set_module_flags(
        db,
        duty_module_enabled=payload.duty_module_enabled,
        kb_module_enabled=payload.kb_module_enabled,
        contacts_module_enabled=payload.contacts_module_enabled,
    )
    return ModulesSettingsOut(**flags)


@router.post(
    "/reset-database",
    response_model=ResetDatabaseOut,
    summary="[Админ] Очистить рабочие данные БД (сохраняя пользователей и настройки)",
)
async def reset_database(
    payload: ResetDatabaseIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> ResetDatabaseOut:
    if payload.confirm_text.strip().upper() != "ОЧИСТИТЬ":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Для подтверждения введите слово «ОЧИСТИТЬ».",
        )
    deleted = await reset_workspace_data(db)
    return ResetDatabaseOut(
        message="База данных успешно очищена. Учётные записи пользователей, права и настройки сохранены.",
        deleted=deleted,
    )
