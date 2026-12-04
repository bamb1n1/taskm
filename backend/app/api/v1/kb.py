"""Эндпоинты модуля «База знаний» (/api/v1/kb)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_kb_module_enabled, require_manager_or_admin
from app.db.models import User
from app.db.session import get_db
from app.schemas.kb import (
    KbPageAccessUpdateIn,
    KbPageCreateIn,
    KbPageDetailOut,
    KbPageUpdateIn,
    KbRevisionOut,
    KbSearchResultOut,
    KbTreeItemOut,
)
from app.services import kb_service
from app.services.audit_service import log_audit

router = APIRouter(
    prefix="/kb",
    tags=["База знаний"],
    dependencies=[Depends(require_kb_module_enabled)],
)


@router.get("/tree", response_model=list[KbTreeItemOut], summary="Дерево страниц базы знаний")
async def get_kb_tree(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KbTreeItemOut]:
    return await kb_service.list_tree(db)


@router.get("/search", response_model=list[KbSearchResultOut], summary="Поиск по базе знаний")
async def search_kb(
    q: str = Query(default="", max_length=120),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KbSearchResultOut]:
    return await kb_service.search_pages(db, q)


@router.get("/pages/{page_id}", response_model=KbPageDetailOut, summary="Получить страницу базы знаний")
async def get_kb_page(
    page_id: int,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.get_page_detail(db, page_id, actor)


@router.post("/pages", response_model=KbPageDetailOut, status_code=status.HTTP_201_CREATED, summary="Создать страницу")
async def create_kb_page(
    payload: KbPageCreateIn,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.create_page(db, payload, actor)


@router.patch("/pages/{page_id}", response_model=KbPageDetailOut, summary="Редактировать / перенести страницу")
async def update_kb_page(
    page_id: int,
    payload: KbPageUpdateIn,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.update_page(db, page_id, payload, actor)


@router.put("/pages/{page_id}/access", response_model=KbPageDetailOut, summary="[Рук/Админ] Настроить права на правку")
async def update_kb_page_access(
    page_id: int,
    payload: KbPageAccessUpdateIn,
    actor: User = Depends(require_manager_or_admin),
    db: AsyncSession = Depends(get_db),
) -> KbPageDetailOut:
    return await kb_service.update_page_access(db, page_id, payload, actor)


@router.delete("/pages/{page_id}", status_code=status.HTTP_204_NO_CONTENT, summary="Удалить страницу (если нет подстраниц)")
async def delete_kb_page(
    page_id: int,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kb_service.delete_page(db, page_id, actor)
    await log_audit(db, action="kb.delete_page", actor=actor, entity_type="kb_page", entity_id=page_id, commit=True)


@router.get("/pages/{page_id}/history", response_model=list[KbRevisionOut], summary="История правок (кто и когда)")
async def get_kb_page_history(
    page_id: int,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KbRevisionOut]:
    return await kb_service.list_page_history(db, page_id)
