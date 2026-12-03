"""Бизнес-логика модуля «База знаний» (Wiki)."""
from __future__ import annotations

from typing import Optional

from fastapi import HTTPException, status
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.sanitize import sanitize_rich_html, strip_html_to_text
from app.core.security import utc_now_naive
from app.db.models import KbEditPolicy, KbPage, KbPageRevision, RoleCode, User
from app.schemas.auth import UserShortOut
from app.schemas.kb import (
    KbPageAccessUpdateIn,
    KbPageCreateIn,
    KbPageDetailOut,
    KbPageUpdateIn,
    KbRevisionOut,
    KbSearchResultOut,
    KbTreeItemOut,
)

import re

MAX_KB_DEPTH = 5
KB_ALLOWED_COLORS = frozenset({
    "#2563EB",
    "#7C3AED",
    "#059669",
    "#D97706",
    "#DC2626",
    "#DB2777",
    "#0891B2",
})
_HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")


def _normalize_color(val: Optional[str]) -> Optional[str]:
    if val is None:
        return None
    cleaned = val.strip().upper()
    if not cleaned:
        return None
    if not _HEX_RE.match(cleaned) or cleaned not in KB_ALLOWED_COLORS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Выберите цвет из 7 доступных вариантов палитры.",
        )
    return cleaned


def _is_privileged(user: User) -> bool:
    return user.is_admin or (user.role is not None and user.role.code == RoleCode.MANAGER)


def _can_user_edit_page(page: KbPage, user: User) -> bool:
    if _is_privileged(user):
        return True
    policy = page.edit_policy.value if hasattr(page.edit_policy, "value") else str(page.edit_policy)
    if policy == KbEditPolicy.ALL.value:
        return True
    if policy == KbEditPolicy.PRIVILEGED.value:
        return False
    return any(u.id == user.id for u in (page.allowed_editors or []))


async def _validate_parent_and_depth(
    db: AsyncSession,
    parent_id: Optional[int],
    *,
    moving_page_id: Optional[int] = None,
) -> None:
    if parent_id is None:
        return
    if moving_page_id is not None and parent_id == moving_page_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя сделать страницу родителем самой себя.",
        )
    depth = 1
    curr_id: Optional[int] = parent_id
    visited: set[int] = set()
    while curr_id is not None:
        if curr_id in visited:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Обнаружен цикл в иерархии страниц.")
        if moving_page_id is not None and curr_id == moving_page_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя переместить страницу внутрь её собственной подстраницы.",
            )
        visited.add(curr_id)
        row = (await db.execute(select(KbPage.id, KbPage.parent_id).where(KbPage.id == curr_id))).first()
        if row is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Родительская страница не найдена.")
        depth += 1
        if depth > MAX_KB_DEPTH:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Превышена максимальная глубина вложенности ({MAX_KB_DEPTH} уровней).",
            )
        curr_id = row.parent_id

    if moving_page_id is not None:
        all_edges = (await db.execute(select(KbPage.id, KbPage.parent_id))).all()
        children_map: dict[int, list[int]] = {}
        for row_id, row_pid in all_edges:
            if row_pid is not None:
                children_map.setdefault(row_pid, []).append(row_id)

        def _subtree_height(node_id: int) -> int:
            kids = children_map.get(node_id, [])
            if not kids:
                return 0
            return 1 + max(_subtree_height(k) for k in kids)

        if depth + _subtree_height(moving_page_id) > MAX_KB_DEPTH:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Перенос невозможен: с учётом вложенных подстраниц будет превышен лимит глубины ({MAX_KB_DEPTH} уровней).",
            )


async def list_tree(db: AsyncSession) -> list[KbTreeItemOut]:
    rows = (
        await db.execute(
            select(KbPage.id, KbPage.parent_id, KbPage.title, KbPage.color_hex, KbPage.position, KbPage.edit_policy)
            .order_by(KbPage.position.asc(), KbPage.title.asc(), KbPage.id.asc())
        )
    ).all()
    children_counts: dict[int, int] = {}
    for r in rows:
        if r.parent_id is not None:
            children_counts[r.parent_id] = children_counts.get(r.parent_id, 0) + 1
    return [
        KbTreeItemOut(
            id=r.id,
            parent_id=r.parent_id,
            title=r.title,
            color_hex=r.color_hex,
            position=r.position,
            edit_policy=r.edit_policy.value if hasattr(r.edit_policy, "value") else str(r.edit_policy),  # type: ignore[arg-type]
            children_count=children_counts.get(r.id, 0),
        )
        for r in rows
    ]


async def search_pages(db: AsyncSession, q: str) -> list[KbSearchResultOut]:
    cleaned = q.strip()
    if not cleaned:
        return []
    pattern = f"%{cleaned}%"
    stmt = (
        select(KbPage)
        .where(or_(KbPage.title.ilike(pattern), KbPage.content.ilike(pattern)))
        .order_by(KbPage.updated_at.desc())
        .limit(30)
    )
    pages = list((await db.execute(stmt)).scalars().all())
    results: list[KbSearchResultOut] = []
    for p in pages:
        plain = " ".join(strip_html_to_text(p.content).split())
        snippet = plain[:160] + ("..." if len(plain) > 160 else "")
        results.append(
            KbSearchResultOut(
                id=p.id,
                parent_id=p.parent_id,
                title=p.title,
                snippet=snippet,
                updated_at=p.updated_at,
            )
        )
    return results


async def get_page_detail(db: AsyncSession, page_id: int, actor: User) -> KbPageDetailOut:
    actor_privileged = _is_privileged(actor)
    actor_id = actor.id
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(
            selectinload(KbPage.created_by).selectinload(User.role),
            selectinload(KbPage.updated_by).selectinload(User.role),
            selectinload(KbPage.allowed_editors).selectinload(User.role),
        )
        .execution_options(populate_existing=True)
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")

    children_count = (
        await db.execute(select(func.count(KbPage.id)).where(KbPage.parent_id == page.id))
    ).scalar_one()
    policy = page.edit_policy.value if hasattr(page.edit_policy, "value") else str(page.edit_policy)
    can_edit = (
        True
        if actor_privileged or policy == KbEditPolicy.ALL.value
        else False
        if policy == KbEditPolicy.PRIVILEGED.value
        else any(u.id == actor_id for u in (page.allowed_editors or []))
    )
    can_delete = can_edit and children_count == 0

    return KbPageDetailOut(
        id=page.id,
        parent_id=page.parent_id,
        title=page.title,
        color_hex=page.color_hex,
        content=page.content,
        position=page.position,
        edit_policy=policy,  # type: ignore[arg-type]
        allowed_editors=[UserShortOut.model_validate(u) for u in page.allowed_editors],
        can_edit=can_edit,
        can_delete=can_delete,
        children_count=children_count,
        created_by=UserShortOut.model_validate(page.created_by),
        updated_by=UserShortOut.model_validate(page.updated_by),
        created_at=page.created_at,
        updated_at=page.updated_at,
    )


async def create_page(db: AsyncSession, payload: KbPageCreateIn, actor: User) -> KbPageDetailOut:
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Заголовок страницы не может быть пустым.")
    await _validate_parent_and_depth(db, payload.parent_id)
    clean_content = sanitize_rich_html(payload.content or "")

    max_pos = (
        await db.execute(
            select(func.max(KbPage.position)).where(
                KbPage.parent_id == payload.parent_id if payload.parent_id is not None else KbPage.parent_id.is_(None)
            )
        )
    ).scalar_one()

    page = KbPage(
        parent_id=payload.parent_id,
        title=clean_title,
        color_hex=_normalize_color(payload.color_hex),
        content=clean_content,
        position=(max_pos or 0) + 10,
        edit_policy=KbEditPolicy.ALL,
        created_by_id=actor.id,
        updated_by_id=actor.id,
    )
    db.add(page)
    await db.flush()
    db.add(KbPageRevision(page_id=page.id, edited_by_id=actor.id, edited_at=utc_now_naive()))
    await db.commit()
    return await get_page_detail(db, page.id, actor)


async def update_page(
    db: AsyncSession,
    page_id: int,
    payload: KbPageUpdateIn,
    actor: User,
) -> KbPageDetailOut:
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(selectinload(KbPage.allowed_editors))
        .with_for_update()
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")
    if not _can_user_edit_page(page, actor):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Редактирование этой страницы ограничено руководителем или администратором.",
        )

    fields_set = payload.model_fields_set
    if "title" in fields_set and payload.title is not None:
        clean_title = payload.title.strip()
        if not clean_title:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Заголовок не может быть пустым.")
        page.title = clean_title
    if "color_hex" in fields_set:
        page.color_hex = _normalize_color(payload.color_hex)
    if "content" in fields_set and payload.content is not None:
        page.content = sanitize_rich_html(payload.content)
    if "parent_id" in fields_set and payload.parent_id != page.parent_id:
        await _validate_parent_and_depth(db, payload.parent_id, moving_page_id=page.id)
        page.parent_id = payload.parent_id

    page.updated_by_id = actor.id
    db.add(KbPageRevision(page_id=page.id, edited_by_id=actor.id, edited_at=utc_now_naive()))
    await db.commit()
    return await get_page_detail(db, page.id, actor)


async def update_page_access(
    db: AsyncSession,
    page_id: int,
    payload: KbPageAccessUpdateIn,
    actor: User,
) -> KbPageDetailOut:
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(selectinload(KbPage.allowed_editors))
        .with_for_update()
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")

    page.edit_policy = KbEditPolicy(payload.edit_policy)
    if page.edit_policy == KbEditPolicy.SPECIFIC:
        unique_ids = list(dict.fromkeys(payload.allowed_editor_ids))
        if unique_ids:
            editors = list(
                (await db.execute(select(User).where(User.id.in_(unique_ids), User.is_active.is_(True)))).scalars().all()
            )
            page.allowed_editors = editors
        else:
            page.allowed_editors = []
    else:
        page.allowed_editors = []

    await db.commit()
    return await get_page_detail(db, page.id, actor)


async def delete_page(db: AsyncSession, page_id: int, actor: User) -> None:
    stmt = (
        select(KbPage)
        .where(KbPage.id == page_id)
        .options(selectinload(KbPage.allowed_editors))
        .with_for_update()
    )
    page = (await db.execute(stmt)).scalar_one_or_none()
    if page is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")
    if not _can_user_edit_page(page, actor):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Недостаточно прав для удаления этой страницы.",
        )
    children_count = (
        await db.execute(select(func.count(KbPage.id)).where(KbPage.parent_id == page.id))
    ).scalar_one()
    if children_count > 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Нельзя удалить страницу, пока у неё есть подстраницы ({children_count}). Сначала удалите или перенесите их.",
        )
    await db.delete(page)
    await db.commit()


async def list_page_history(db: AsyncSession, page_id: int) -> list[KbRevisionOut]:
    exists = await db.get(KbPage, page_id)
    if exists is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Страница базы знаний не найдена.")
    stmt = (
        select(KbPageRevision)
        .where(KbPageRevision.page_id == page_id)
        .options(selectinload(KbPageRevision.edited_by))
        .order_by(KbPageRevision.edited_at.desc(), KbPageRevision.id.desc())
        .limit(100)
    )
    rows = list((await db.execute(stmt)).scalars().all())
    return [
        KbRevisionOut(
            id=r.id,
            edited_by=UserShortOut.model_validate(r.edited_by),
            edited_at=r.edited_at,
        )
        for r in rows
    ]
