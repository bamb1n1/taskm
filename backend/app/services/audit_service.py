"""Сервис единого журнала аудита с русификацией событий, объектов и деталей."""
from __future__ import annotations

import logging
from typing import Any, Optional

from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import AuditLog, User

logger = logging.getLogger(__name__)

AUDIT_ACTION_LABELS: dict[str, str] = {
    "auth.login_success": "Успешный вход в систему",
    "auth.login_failed": "Неудачная попытка входа",
    "auth.change_password": "Смена собственного пароля",
    "user.create": "Создание пользователя",
    "user.update": "Изменение пользователя",
    "user.delete": "Удаление / деактивация пользователя",
    "user.reset_password": "Сброс пароля администратором",
    "rbac.update_role": "Изменение прав роли (RBAC)",
    "rbac.update_user_overrides": "Изменение индивидуальных прав пользователя",
    "task.return_from_review": "Возврат задачи с проверки в работу",
    "task.delete": "Удаление задачи",
    "attachment.delete": "Удаление вложения задачи",
    "comment.delete": "Удаление комментария",
    "duty.accept": "Принятие смены дежурства",
    "duty.approve": "Разрешение передачи дежурства",
    "duty.emergency_switch": "Аварийная смена дежурного",
    "kb.delete_page": "Удаление страницы базы знаний",
    "contact.delete": "Удаление контакта",
    "settings.update_branding": "Изменение названия приложения",
    "settings.update_modules": "Переключение модулей системы",
    "db.reset": "Полная очистка рабочих данных БД",
    "db.reset_failed_password": "Неверный пароль при попытке очистки БД",
}

AUDIT_ENTITY_LABELS: dict[str, str] = {
    "task": "Задача",
    "user": "Пользователь",
    "role": "Роль",
    "duty_handover": "Карточка дежурства",
    "kb_page": "Страница БЗ",
    "contact": "Контакт",
}

_DETAIL_KEYS: dict[str, str] = {
    "reason": "Причина", "title": "Название", "filename": "Файл", "username": "Логин",
    "full_name": "ФИО", "role": "Роль", "role_code": "Роль", "is_active": "Активен",
    "is_duty_eligible": "Допуск к дежурству", "result": "Результат", "comment_id": "Комментарий",
    "to_user_id": "ID нового дежурного", "app_title": "Название",
    "duty_module_enabled": "Модуль «Дежурства»", "kb_module_enabled": "Модуль «База знаний»",
    "contacts_module_enabled": "Модуль «Контакты»", "tasks": "Задач", "attachments": "Вложений",
    "tags": "Тегов", "recurring_rules": "Правил", "duty_handovers": "Передач дежурства",
    "kb_pages": "Страниц БЗ", "contacts": "Контактов", "notifications": "Уведомлений",
}
_DETAIL_VALS: dict[str, str] = {
    "deleted": "удалён", "deactivated": "деактивирован",
    "admin": "Администратор", "manager": "Руководитель", "user": "Пользователь",
}


def get_action_label(action: str) -> str:
    return AUDIT_ACTION_LABELS.get(action, action)


def get_entity_label(entity_type: Optional[str], entity_id: Optional[int]) -> Optional[str]:
    if not entity_type:
        return None
    base = AUDIT_ENTITY_LABELS.get(entity_type, entity_type)
    return f"{base} #{entity_id}" if entity_id is not None else base


def format_details_ru(details: Optional[dict[str, Any]]) -> Optional[str]:
    if not details:
        return None
    parts: list[str] = []
    for k, v in details.items():
        if v is None:
            continue
        lbl = _DETAIL_KEYS.get(k, k)
        val = ("Да" if v else "Нет") if isinstance(v, bool) else _DETAIL_VALS.get(str(v), str(v))
        parts.append(f"{lbl}: {val}")
    return "; ".join(parts) if parts else None


async def log_audit(
    db: AsyncSession,
    *,
    action: str,
    actor: Optional[User] = None,
    actor_id: Optional[int] = None,
    actor_username: Optional[str] = None,
    entity_type: Optional[str] = None,
    entity_id: Optional[int] = None,
    ip_address: Optional[str] = None,
    details: Optional[dict[str, Any]] = None,
    commit: bool = False,
) -> None:
    try:
        uname = (actor.username if actor else actor_username) or "system"
        db.add(
            AuditLog(
                actor_id=actor.id if actor else actor_id,
                actor_username=uname[:64],
                action=action[:64],
                entity_type=entity_type[:64] if entity_type else None,
                entity_id=entity_id,
                ip_address=ip_address[:64] if ip_address else None,
                details=details,
            )
        )
        if commit:
            await db.commit()
    except Exception:
        logger.exception("Не удалось записать событие аудита: %s", action)
