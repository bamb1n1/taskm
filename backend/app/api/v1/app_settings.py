"""Эндпоинты общих настроек интерфейса и подключаемых модулей."""
from __future__ import annotations

import re
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Request, status
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.core.rbac import require_admin
from app.core.security import verify_password
from app.services.audit_service import log_audit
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


class MaintenanceFlagsOut(BaseModel):
    allow_db_reset: bool = False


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
    current_password: str = Field(..., min_length=1, max_length=128)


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
    admin: User = Depends(require_admin),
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
    await log_audit(db, action="settings.update_branding", actor=admin, details={"app_title": clean_title})
    await db.commit()
    flags = await get_all_module_flags(db)
    return BrandingOut(app_title=clean_title, **flags)


@router.get("/modules", response_model=ModulesSettingsOut, summary="Получить состояние подключаемых модулей")
async def get_modules_settings(db: AsyncSession = Depends(get_db)) -> ModulesSettingsOut:
    return ModulesSettingsOut(**(await get_all_module_flags(db)))


@router.put("/modules", response_model=ModulesSettingsOut, summary="[Админ] Включить или отключить модули системы")
async def update_modules_settings(
    payload: ModulesSettingsUpdateIn,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> ModulesSettingsOut:
    flags = await set_module_flags(
        db,
        duty_module_enabled=payload.duty_module_enabled,
        kb_module_enabled=payload.kb_module_enabled,
        contacts_module_enabled=payload.contacts_module_enabled,
    )
    await log_audit(db, action="settings.update_modules", actor=admin, details=flags, commit=True)
    return ModulesSettingsOut(**flags)


@router.get("/maintenance", response_model=MaintenanceFlagsOut, summary="[Админ] Политики обслуживания сервера")
async def get_maintenance_flags(_: User = Depends(require_admin)) -> MaintenanceFlagsOut:
    return MaintenanceFlagsOut(allow_db_reset=settings.allow_db_reset)


@router.post(
    "/reset-database",
    response_model=ResetDatabaseOut,
    summary="[Админ] Очистить рабочие данные БД (сохраняя пользователей и настройки)",
)
async def reset_database(
    payload: ResetDatabaseIn,
    request: Request,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> ResetDatabaseOut:
    ip = request.headers.get("x-real-ip") or (request.client.host if request.client else None)
    if not settings.allow_db_reset:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Очистка базы данных отключена политикой сервера (ALLOW_DB_RESET=false).",
        )
    if payload.confirm_text.strip().upper() != "ОЧИСТИТЬ":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Для подтверждения введите слово «ОЧИСТИТЬ».",
        )
    if not verify_password(payload.current_password, admin.password_hash):
        await log_audit(db, action="db.reset_failed_password", actor=admin, ip_address=ip, commit=True)
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Неверный текущий пароль администратора.",
        )
    deleted = await reset_workspace_data(db)
    await log_audit(db, action="db.reset", actor=admin, ip_address=ip, details=deleted, commit=True)
    return ResetDatabaseOut(
        message="База данных успешно очищена. Учётные записи пользователей, права и настройки сохранены.",
        deleted=deleted,
    )
