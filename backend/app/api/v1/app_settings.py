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

router = APIRouter(prefix="/settings", tags=["Настройки"])

DEFAULT_APP_TITLE = "Таск-менеджер"
_CTRL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")


class BrandingOut(BaseModel):
    app_title: str


class BrandingUpdateIn(BaseModel):
    app_title: str = Field(..., min_length=1, max_length=80)


@router.get("/branding", response_model=BrandingOut, summary="Получить название приложения")
async def get_branding(db: AsyncSession = Depends(get_db)) -> BrandingOut:
    row = await db.get(AppSetting, "app_title")
    title = row.value.strip() if row and row.value.strip() else DEFAULT_APP_TITLE
    return BrandingOut(app_title=title)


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
    return BrandingOut(app_title=clean_title)
