"""Сервис единого журнала аудита."""
from __future__ import annotations

import logging
from typing import Any, Optional

from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import AuditLog, User

logger = logging.getLogger(__name__)


async def log_audit(
    db: AsyncSession,
    *,
    action: str,
    actor: Optional[User] = None,
    actor_username: Optional[str] = None,
    entity_type: Optional[str] = None,
    entity_id: Optional[int] = None,
    ip_address: Optional[str] = None,
    details: Optional[dict[str, Any]] = None,
    commit: bool = False,
) -> None:
    """Добавляет запись в audit_logs (не прерывает основную операцию при ошибке)."""
    try:
        uname = (actor.username if actor else actor_username) or "system"
        entry = AuditLog(
            actor_id=actor.id if actor else None,
            actor_username=uname[:64],
            action=action[:64],
            entity_type=entity_type[:64] if entity_type else None,
            entity_id=entity_id,
            ip_address=ip_address[:64] if ip_address else None,
            details=details,
        )
        db.add(entry)
        if commit:
            await db.commit()
    except Exception:
        logger.exception("Не удалось записать событие аудита: %s", action)
