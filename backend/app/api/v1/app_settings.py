"""
Эндпоинты общих настроек интерфейса (название приложения в шапке/сайдбаре).
"""
from __future__ import annotations

import re

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import require_admin
from app.db.models import AppSetting, User
from app.db.session import get_db
from app.services.app_settings_service import is_duty_module_enabled, set_duty_module_enabled

router = APIRouter(prefix="/settings", tags=["Настройки"])

DEFAULT_APP_TITLE = "Таск-менеджер"
_CTRL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")


class BrandingOut(BaseModel):
    app_title: str
    duty_module_enabled: bool = True


class BrandingUpdateIn(BaseModel):
    app_title: str = Field(..., min_length=1, max_length=80)


class ModulesSettingsOut(BaseModel):
    duty_module_enabled: bool


class ModulesSettingsUpdateIn(BaseModel):
    duty_module_enabled: bool


@router.get("/branding", response_model=BrandingOut, summary="Получить название приложения и активные модули")
async def get_branding(db: AsyncSession = Depends(get_db)) -> BrandingOut:
    row = await db.get(AppSetting, "app_title")
    title = row.value.strip() if row and row.value.strip() else DEFAULT_APP_TITLE
    duty_enabled = await is_duty_module_enabled(db)
    return BrandingOut(app_title=title, duty_module_enabled=duty_enabled)


@router.put(
    "/branding",
    response_model=BrandingOut,
    summary="[Админ] Изменить название приложения",
)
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
    duty_enabled = await is_duty_module_enabled(db)
    return BrandingOut(app_title=clean_title, duty_module_enabled=duty_enabled)


@router.get("/modules", response_model=ModulesSettingsOut, summary="Получить состояние подключаемых модулей")
async def get_modules_settings(db: AsyncSession = Depends(get_db)) -> ModulesSettingsOut:
    return ModulesSettingsOut(duty_module_enabled=await is_duty_module_enabled(db))


@router.put(
    "/modules",
    response_model=ModulesSettingsOut,
    summary="[Админ] Включить или отключить модули системы",
)
async def update_modules_settings(
    payload: ModulesSettingsUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> ModulesSettingsOut:
    enabled = await set_duty_module_enabled(db, payload.duty_module_enabled)
    return ModulesSettingsOut(duty_module_enabled=enabled)
