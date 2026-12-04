"""Сервис обслуживания базы данных: безопасная очистка рабочих данных без удаления пользователей."""
from __future__ import annotations

import logging

from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import (
    Contact,
    DutyHandover,
    DutyState,
    KbPage,
    KbPageRevision,
    Notification,
    RecurringTaskRule,
    Tag,
    Task,
    TaskAttachment,
    TaskChecklistItem,
    TaskComment,
    kb_page_editors,
    task_tags,
)
from app.services.file_storage import file_storage

logger = logging.getLogger(__name__)


async def reset_workspace_data(db: AsyncSession) -> dict[str, int]:
    """
    Удаляет все рабочие данные (задачи, вложения, комментарии, теги, правила повторения,
    дежурства, базу знаний, контакты). НЕ затрагивает пользователей, роли, RBAC, колонки и настройки.
    """
    attachment_paths = list(
        (await db.execute(select(TaskAttachment.storage_path))).scalars().all()
    )

    stats: dict[str, int] = {}

    await db.execute(delete(task_tags))
    res_att = await db.execute(delete(TaskAttachment))
    stats["attachments"] = res_att.rowcount or 0
    await db.execute(delete(TaskComment))
    await db.execute(delete(TaskChecklistItem))
    res_tasks = await db.execute(delete(Task))
    stats["tasks"] = res_tasks.rowcount or 0
    res_tags = await db.execute(delete(Tag))
    stats["tags"] = res_tags.rowcount or 0

    res_rec = await db.execute(delete(RecurringTaskRule))
    stats["recurring_rules"] = res_rec.rowcount or 0

    res_duty = await db.execute(delete(DutyHandover))
    stats["duty_handovers"] = res_duty.rowcount or 0
    await db.execute(update(DutyState).values(current_user_id=None, shift_started_at=None))

    await db.execute(delete(KbPageRevision))
    await db.execute(delete(kb_page_editors))
    await db.execute(update(KbPage).values(parent_id=None))
    res_kb = await db.execute(delete(KbPage))
    stats["kb_pages"] = res_kb.rowcount or 0

    res_contacts = await db.execute(delete(Contact))
    stats["contacts"] = res_contacts.rowcount or 0

    res_notif = await db.execute(delete(Notification))
    stats["notifications"] = res_notif.rowcount or 0

    await db.commit()

    for rel_path in attachment_paths:
        try:
            file_storage.delete_file(rel_path)
        except Exception:
            logger.warning("Не удалось удалить файл вложения %s при очистке БД", rel_path)

    return stats
