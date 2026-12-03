"""Сервис глобальных настроек и feature-флагов приложения (app_settings)."""
from __future__ import annotations

from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import AppSetting

DUTY_MODULE_ENABLED_KEY = "duty_module_enabled"
KB_MODULE_ENABLED_KEY = "kb_module_enabled"
CONTACTS_MODULE_ENABLED_KEY = "contacts_module_enabled"


async def _get_bool_setting(db: AsyncSession, key: str, default: bool = True) -> bool:
    row = await db.get(AppSetting, key)
    if row is None:
        return default
    return row.value.strip().lower() != "false"


async def _set_bool_setting(db: AsyncSession, key: str, enabled: bool) -> bool:
    val = "true" if enabled else "false"
    row = await db.get(AppSetting, key)
    if row is None:
        db.add(AppSetting(key=key, value=val))
    else:
        row.value = val
    return enabled


async def is_duty_module_enabled(db: AsyncSession) -> bool:
    return await _get_bool_setting(db, DUTY_MODULE_ENABLED_KEY, default=True)


async def is_kb_module_enabled(db: AsyncSession) -> bool:
    return await _get_bool_setting(db, KB_MODULE_ENABLED_KEY, default=True)


async def is_contacts_module_enabled(db: AsyncSession) -> bool:
    return await _get_bool_setting(db, CONTACTS_MODULE_ENABLED_KEY, default=True)


async def get_all_module_flags(db: AsyncSession) -> dict[str, bool]:
    return {
        "duty_module_enabled": await is_duty_module_enabled(db),
        "kb_module_enabled": await is_kb_module_enabled(db),
        "contacts_module_enabled": await is_contacts_module_enabled(db),
    }


async def set_module_flags(
    db: AsyncSession,
    *,
    duty_module_enabled: bool | None = None,
    kb_module_enabled: bool | None = None,
    contacts_module_enabled: bool | None = None,
) -> dict[str, bool]:
    if duty_module_enabled is not None:
        await _set_bool_setting(db, DUTY_MODULE_ENABLED_KEY, duty_module_enabled)
    if kb_module_enabled is not None:
        await _set_bool_setting(db, KB_MODULE_ENABLED_KEY, kb_module_enabled)
    if contacts_module_enabled is not None:
        await _set_bool_setting(db, CONTACTS_MODULE_ENABLED_KEY, contacts_module_enabled)
    await db.commit()
    return await get_all_module_flags(db)
