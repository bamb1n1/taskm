"""Сервис глобальных настроек и feature-флагов приложения (app_settings)."""
from __future__ import annotations

from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import AppSetting

DUTY_MODULE_ENABLED_KEY = "duty_module_enabled"


async def is_duty_module_enabled(db: AsyncSession) -> bool:
    """Возвращает True, если модуль «Дежурства» включён (по умолчанию True)."""
    row = await db.get(AppSetting, DUTY_MODULE_ENABLED_KEY)
    if row is None:
        return True
    return row.value.strip().lower() != "false"


async def set_duty_module_enabled(db: AsyncSession, enabled: bool) -> bool:
    """Сохраняет состояние глобального переключателя модуля «Дежурства»."""
    val = "true" if enabled else "false"
    row = await db.get(AppSetting, DUTY_MODULE_ENABLED_KEY)
    if row is None:
        db.add(AppSetting(key=DUTY_MODULE_ENABLED_KEY, value=val))
    else:
        row.value = val
    await db.commit()
    return enabled
