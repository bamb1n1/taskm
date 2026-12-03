"""Бизнес-логика модуля «Контакты»."""
from __future__ import annotations

from typing import Optional

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import Contact, User
from app.schemas.contact import ContactCreateIn, ContactOut, ContactUpdateIn


async def list_contacts(db: AsyncSession, *, q: Optional[str] = None) -> list[ContactOut]:
    stmt = select(Contact).order_by(Contact.full_name.asc(), Contact.id.asc())
    rows = list((await db.execute(stmt)).scalars().all())
    if q and q.strip():
        needle = q.strip().lower()
        filtered: list[Contact] = []
        for c in rows:
            haystack = " ".join(
                [
                    c.full_name or "",
                    c.organization or "",
                    c.department or "",
                    " ".join(str(p) for p in (c.phones or [])),
                ]
            ).lower()
            if needle in haystack:
                filtered.append(c)
        rows = filtered
    return [ContactOut.model_validate(c) for c in rows]


async def create_contact(db: AsyncSession, payload: ContactCreateIn, actor: User) -> ContactOut:
    clean_name = payload.full_name.strip()
    if not clean_name:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Укажите фамилию и инициалы.")
    contact = Contact(
        full_name=clean_name,
        phones=payload.phones,
        organization=(payload.organization or "").strip() or None,
        department=(payload.department or "").strip() or None,
        created_by_id=actor.id,
    )
    db.add(contact)
    await db.commit()
    await db.refresh(contact)
    return ContactOut.model_validate(contact)


async def update_contact(db: AsyncSession, contact_id: int, payload: ContactUpdateIn) -> ContactOut:
    contact = await db.get(Contact, contact_id)
    if contact is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Контакт не найден.")
    fields_set = payload.model_fields_set
    if "full_name" in fields_set and payload.full_name is not None:
        clean_name = payload.full_name.strip()
        if not clean_name:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Укажите фамилию и инициалы.")
        contact.full_name = clean_name
    if "phones" in fields_set and payload.phones is not None:
        contact.phones = payload.phones
    if "organization" in fields_set:
        contact.organization = (payload.organization or "").strip() or None
    if "department" in fields_set:
        contact.department = (payload.department or "").strip() or None
    await db.commit()
    await db.refresh(contact)
    return ContactOut.model_validate(contact)


async def delete_contact(db: AsyncSession, contact_id: int) -> None:
    contact = await db.get(Contact, contact_id)
    if contact is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Контакт не найден.")
    await db.delete(contact)
    await db.commit()
