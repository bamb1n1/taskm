"""Эндпоинты модуля «Контакты» (/api/v1/contacts)."""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_contacts_module_enabled
from app.db.models import User
from app.db.session import get_db
from app.schemas.contact import ContactCreateIn, ContactOut, ContactUpdateIn
from app.services import contact_service
from app.services.audit_service import log_audit

router = APIRouter(
    prefix="/contacts",
    tags=["Контакты"],
    dependencies=[Depends(require_contacts_module_enabled)],
)


@router.get("", response_model=list[ContactOut], summary="Список и поиск контактов")
async def list_contacts(
    q: Optional[str] = Query(default=None, max_length=120),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[ContactOut]:
    return await contact_service.list_contacts(db, q=q)


@router.post("", response_model=ContactOut, status_code=status.HTTP_201_CREATED, summary="Добавить контакт")
async def create_contact(
    payload: ContactCreateIn,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ContactOut:
    return await contact_service.create_contact(db, payload, actor)


@router.patch("/{contact_id}", response_model=ContactOut, summary="Редактировать контакт")
async def update_contact(
    contact_id: int,
    payload: ContactUpdateIn,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ContactOut:
    return await contact_service.update_contact(db, contact_id, payload)


@router.delete("/{contact_id}", status_code=status.HTTP_204_NO_CONTENT, summary="Удалить контакт")
async def delete_contact(
    contact_id: int,
    actor: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await contact_service.delete_contact(db, contact_id)
    await log_audit(db, action="contact.delete", actor=actor, entity_type="contact", entity_id=contact_id, commit=True)
