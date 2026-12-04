"""Сервис внутренних уведомлений пользователей."""
from __future__ import annotations

import logging
from typing import Iterable, Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import Notification, Role, RoleCode, User

logger = logging.getLogger(__name__)


async def notify_users(
    db: AsyncSession,
    user_ids: Iterable[int],
    *,
    event_type: str,
    title: str,
    message: str = "",
    entity_type: Optional[str] = None,
    entity_id: Optional[int] = None,
    exclude_user_id: Optional[int] = None,
) -> None:
    """Создаёт внутренние уведомления указанным пользователям в текущей транзакции."""
    try:
        unique_ids = {uid for uid in user_ids if uid and uid != exclude_user_id}
        for uid in unique_ids:
            db.add(
                Notification(
                    user_id=uid,
                    event_type=event_type[:64],
                    title=title[:200],
                    message=message[:500],
                    entity_type=entity_type[:32] if entity_type else None,
                    entity_id=entity_id,
                )
            )
    except Exception:
        logger.exception("Не удалось создать уведомления для события %s", event_type)


async def get_manager_and_admin_ids(db: AsyncSession) -> list[int]:
    """Возвращает ID активных Администраторов и Руководителей."""
    stmt = (
        select(User.id)
        .join(Role, User.role_id == Role.id)
        .where(User.is_active.is_(True), Role.code.in_([RoleCode.ADMIN, RoleCode.MANAGER]))
    )
    return list((await db.execute(stmt)).scalars().all())
