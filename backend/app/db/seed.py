"""
Идемпотентный скрипт начального заполнения базы данных (seed).

Выполняет создание:
- Трех системных ролей («Администратор», «Руководитель», «Пользователь»).
- Справочника настраиваемых прав доступа (RBAC).
- Дефолтных матриц прав для ролей (без перезаписи ручных правок при повторном запуске).
- Базовых типов задач («Технические задачи», «Организационные задачи») с HEX-цветами.
- Базовых статусов / колонок канбана («Новая», «На исполнении»,
  «Исполнена, на подтверждении», «Закрыта», «Задача невыполнена»).
- Первого Администратора (если в системе еще нет ни одного администратора).

Запуск:
    DATABASE_URL="mysql+aiomysql://user:pass@localhost:3306/taskmanager"
    SEED_ADMIN_USERNAME="admin"
    SEED_ADMIN_PASSWORD="StrongPassword123!"
    python -m app.db.seed
"""
from __future__ import annotations

import asyncio
import logging
import os
import sys
from datetime import datetime, timezone

from argon2 import PasswordHasher
from argon2.profiles import RFC_9106_LOW_MEMORY
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.db.models import (
    AppSetting,
    DutyState,
    DutyTemplate,
    Permission,
    PermissionCode,
    Role,
    RoleCode,
    RolePermission,
    SystemStatusCode,
    TaskStatus,
    TaskType,
    User,
)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger("db.seed")

# Безопасное хеширование паролей Argon2id (современный стандарт OWASP)
password_hasher = PasswordHasher.from_parameters(RFC_9106_LOW_MEMORY)

# =============================================================================
# Конфигурация базовых справочников
# =============================================================================
DEFAULT_ROLES: list[dict[str, object]] = [
    {
        "code": RoleCode.ADMIN,
        "name": "Администратор",
        "description": "Полный доступ к системе, управлению пользователями, типами задач и матрицей прав.",
    },
    {
        "code": RoleCode.MANAGER,
        "name": "Руководитель",
        "description": "Управление задачами, закрытие задач и настройка колонок канбана (настраивается через RBAC).",
    },
    {
        "code": RoleCode.USER,
        "name": "Пользователь",
        "description": "Работа с назначенными задачами, чек-листами, вложениями и комментариями.",
    },
]

DEFAULT_PERMISSIONS: list[dict[str, object]] = [
    {
        "code": PermissionCode.TASK_CREATE,
        "name": "Создание задач",
        "description": "Разрешает создавать новые задачи на канбан-доске.",
    },
    {
        "code": PermissionCode.TASK_EDIT,
        "name": "Редактирование задач",
        "description": "Разрешает изменять заголовок, Markdown-описание, приоритет, тип, исполнителя и дедлайн.",
    },
    {
        "code": PermissionCode.TASK_CLOSE,
        "name": "Перевод в закрытые статусы",
        "description": "Разрешает переводить задачи в финальные статусы «Закрыта» и «Задача невыполнена».",
    },
    {
        "code": PermissionCode.TASK_REOPEN,
        "name": "Возврат из закрытых статусов",
        "description": "Разрешает возвращать закрытые задачи обратно в работу.",
    },
    {
        "code": PermissionCode.TASK_DELETE,
        "name": "Удаление задач",
        "description": "Разрешает безвозвратно удалять задачи.",
    },
    {
        "code": PermissionCode.KANBAN_MANAGE_COLUMNS,
        "name": "Управление колонками канбана",
        "description": "Разрешает создавать, переименовывать, сортировать колонки канбана и задавать WIP-лимиты.",
    },
    {
        "code": PermissionCode.RECURRING_MANAGE,
        "name": "Управление повторяющимися задачами",
        "description": "Разрешает создавать, редактировать, запускать и удалять правила автосоздания задач.",
    },
]

# Дефолтная матрица прав для каждой роли
DEFAULT_ROLE_PERMISSION_MATRIX: dict[RoleCode, dict[PermissionCode, bool]] = {
    RoleCode.ADMIN: {code: True for code in PermissionCode},
    RoleCode.MANAGER: {
        PermissionCode.TASK_CREATE: True,
        PermissionCode.TASK_EDIT: True,
        PermissionCode.TASK_CLOSE: True,
        PermissionCode.TASK_REOPEN: True,
        PermissionCode.TASK_DELETE: False,
        PermissionCode.KANBAN_MANAGE_COLUMNS: True,
        PermissionCode.RECURRING_MANAGE: True,
    },
    RoleCode.USER: {
        PermissionCode.TASK_CREATE: True,
        PermissionCode.TASK_EDIT: False,
        PermissionCode.TASK_CLOSE: False,
        PermissionCode.TASK_REOPEN: False,
        PermissionCode.TASK_DELETE: False,
        PermissionCode.KANBAN_MANAGE_COLUMNS: False,
        PermissionCode.RECURRING_MANAGE: False,
    },
}

DEFAULT_TASK_TYPES: list[dict[str, str]] = [
    {"name": "Технические задачи", "color_hex": "#2563EB"},   # Синий
    {"name": "Организационные задачи", "color_hex": "#7C3AED"},  # Фиолетовый
]

DEFAULT_TASK_STATUSES: list[dict[str, object]] = [
    {
        "code": SystemStatusCode.NEW.value,
        "name": "Новая",
        "color_hex": "#64748B",
        "position": 10,
        "wip_limit": None,
        "is_closed": False,
        "requires_completed_checklist": False,
        "is_system": True,
    },
    {
        "code": SystemStatusCode.IN_PROGRESS.value,
        "name": "На исполнении",
        "color_hex": "#3B82F6",
        "position": 20,
        "wip_limit": None,
        "is_closed": False,
        "requires_completed_checklist": False,
        "is_system": False,
    },
    {
        "code": SystemStatusCode.IN_REVIEW.value,
        "name": "Исполнена, на подтверждении",
        "color_hex": "#F59E0B",
        "position": 30,
        "wip_limit": None,
        "is_closed": False,
        "requires_completed_checklist": False,
        "is_system": False,
    },
    {
        "code": SystemStatusCode.CLOSED.value,
        "name": "Закрыта",
        "color_hex": "#10B981",
        "position": 40,
        "wip_limit": None,
        "is_closed": True,
        "requires_completed_checklist": True,  # Жесткая блокировка при невыполненном чек-листе
        "is_system": True,
    },
    {
        "code": SystemStatusCode.FAILED.value,
        "name": "Задача невыполнена",
        "color_hex": "#EF4444",
        "position": 50,
        "wip_limit": None,
        "is_closed": True,
        "requires_completed_checklist": False,  # Заваленную задачу можно закрыть без 100% чек-листа
        "is_system": True,
    },
]


# =============================================================================
# Функции идемпотентного заполнения
# =============================================================================
async def seed_roles(session: AsyncSession) -> dict[RoleCode, Role]:
    """Создает отсутствующие системные роли и возвращает словарь {code: Role}."""
    result = await session.execute(select(Role))
    existing = {role.code: role for role in result.scalars().all()}
    for item in DEFAULT_ROLES:
        code = item["code"]
        if code not in existing:
            role = Role(
                code=code,
                name=str(item["name"]),
                description=str(item["description"]),
            )
            session.add(role)
            existing[code] = role
            logger.info("Создана роль: %s (%s)", item["name"], code.value)
    await session.flush()
    return existing


async def seed_permissions(session: AsyncSession) -> dict[PermissionCode, Permission]:
    """Создает отсутствующие записи в справочнике прав и возвращает {code: Permission}."""
    result = await session.execute(select(Permission))
    existing = {perm.code: perm for perm in result.scalars().all()}
    for item in DEFAULT_PERMISSIONS:
        code = item["code"]
        if code not in existing:
            perm = Permission(
                code=code,
                name=str(item["name"]),
                description=str(item["description"]),
            )
            session.add(perm)
            existing[code] = perm
            logger.info("Создано право доступа: %s", code.value)
    await session.flush()
    return existing


async def seed_role_permissions(
    session: AsyncSession,
    roles: dict[RoleCode, Role],
    permissions: dict[PermissionCode, Permission],
) -> None:
    """
    Заполняет дефолтную матрицу прав для ролей.
    Уже существующие пары (role_id, permission_id) НЕ перезаписываются,
    чтобы сохранить ручные настройки Администратора при перезапусках.
    """
    result = await session.execute(select(RolePermission))
    existing_pairs = {(rp.role_id, rp.permission_id) for rp in result.scalars().all()}
    created_count = 0
    for role_code, perm_map in DEFAULT_ROLE_PERMISSION_MATRIX.items():
        role = roles[role_code]
        for perm_code, is_granted in perm_map.items():
            perm = permissions[perm_code]
            pair = (role.id, perm.id)
            if pair not in existing_pairs:
                session.add(
                    RolePermission(
                        role_id=role.id,
                        permission_id=perm.id,
                        is_granted=is_granted,
                    )
                )
                created_count += 1
    if created_count > 0:
        logger.info("Добавлено записей в матрицу прав ролей: %d", created_count)


async def seed_task_types(session: AsyncSession) -> None:
    """Создает базовые типы задач строго один раз (фиксируется флагом в app_settings)."""
    flag = await session.get(AppSetting, "default_task_types_seeded")
    if flag is not None and flag.value == "true":
        logger.info("Типы задач по умолчанию уже инициализировались ранее. Пропуск.")
        return
    result = await session.execute(select(TaskType.name))
    existing_names = set(result.scalars().all())
    for item in DEFAULT_TASK_TYPES:
        if item["name"] not in existing_names:
            session.add(
                TaskType(
                    name=item["name"],
                    color_hex=item["color_hex"],
                    is_active=True,
                )
            )
            logger.info("Создан тип задач: %s (%s)", item["name"], item["color_hex"])
    session.add(AppSetting(key="default_task_types_seeded", value="true"))


async def seed_task_statuses(session: AsyncSession) -> None:
    """Создает базовые колонки канбана / статусы задач."""
    result = await session.execute(select(TaskStatus))
    existing_statuses = result.scalars().all()
    existing_codes = {s.code for s in existing_statuses if s.code is not None}
    existing_names = {s.name for s in existing_statuses}
    for item in DEFAULT_TASK_STATUSES:
        if item["code"] not in existing_codes and item["name"] not in existing_names:
            session.add(
                TaskStatus(
                    code=str(item["code"]),
                    name=str(item["name"]),
                    color_hex=str(item["color_hex"]),
                    position=int(item["position"]),
                    wip_limit=item["wip_limit"],  # type: ignore[arg-type]
                    is_closed=bool(item["is_closed"]),
                    requires_completed_checklist=bool(item["requires_completed_checklist"]),
                    is_system=bool(item["is_system"]),
                )
            )
            logger.info("Создан статус канбана: %s", item["name"])


async def seed_initial_admin(session: AsyncSession, admin_role: Role) -> None:
    """
    Создает первого Администратора, если в БД еще нет ни одного пользователя с ролью admin.
    Учетные данные берутся из переменных окружения SEED_ADMIN_*.
    """
    admin_count_stmt = select(func.count(User.id)).where(User.role_id == admin_role.id)
    admin_count = (await session.execute(admin_count_stmt)).scalar_one()
    if admin_count > 0:
        logger.info("Администратор уже существует (кол-во: %d). Пропуск создания.", admin_count)
        return

    username = os.getenv("SEED_ADMIN_USERNAME", "admin").strip()
    full_name = os.getenv("SEED_ADMIN_FULL_NAME", "Администратор").strip()
    raw_password = os.getenv("SEED_ADMIN_PASSWORD", "")
    used_fallback_password = False
    if not raw_password:
        raw_password = "ChangeMe_Admin123!"
        used_fallback_password = True
        logger.warning(
            "Переменная SEED_ADMIN_PASSWORD не задана! Использован временный пароль "
            "с обязательной сменой при первом входе."
        )

    # Проверка, не занят ли логин обычным пользователем
    existing_user = (
        await session.execute(select(User).where(User.username == username))
    ).scalar_one_or_none()
    if existing_user is not None:
        logger.error(
            "Невозможно создать администратора: логин '%s' уже занят другим пользователем.",
            username,
        )
        return

    now_utc = datetime.now(timezone.utc).replace(tzinfo=None)
    admin_user = User(
        username=username,
        full_name=full_name,
        password_hash=password_hasher.hash(raw_password),
        role_id=admin_role.id,
        is_active=True,
        must_change_password=used_fallback_password,
        password_changed_at=now_utc,
    )
    session.add(admin_user)
    logger.info("Создан первый Администратор: логин='%s', ФИО='%s'", username, full_name)


async def seed_app_settings(session: AsyncSession) -> None:
    """Создает базовые системные настройки, если их еще нет."""
    existing = await session.get(AppSetting, "app_title")
    if existing is None:
        session.add(AppSetting(key="app_title", value="Таск-менеджер"))
        logger.info("Создана настройка по умолчанию: app_title='Таск-менеджер'")
    for flag_key in ("duty_module_enabled", "kb_module_enabled", "contacts_module_enabled"):
        if await session.get(AppSetting, flag_key) is None:
            session.add(AppSetting(key=flag_key, value="true"))
            logger.info("Создана настройка по умолчанию: %s='true'", flag_key)


async def seed_duty_defaults(session: AsyncSession) -> None:
    """Инициализирует синглтон duty_state и базовый шаблон карточки передачи дежурства."""
    state = await session.get(DutyState, 1)
    if state is None:
        session.add(DutyState(id=1, current_user_id=None, shift_started_at=None))
    tpl_cnt = (await session.execute(select(func.count(DutyTemplate.id)))).scalar_one()
    if tpl_cnt == 0:
        session.add(
            DutyTemplate(
                name="Карточка передачи дежурства",
                checklist_schema=[
                    {"key": "monitoring_check", "title": "Проверка систем мониторинга и критических алертов"},
                    {"key": "backups_check", "title": "Проверка статуса резервного копирования"},
                    {"key": "incidents_review", "title": "Разбор инцидентов и журналов безопасности"},
                ],
                fields_schema=[
                    {"key": "fw_changes", "label": "Изменения в МЭ", "default_value": "Изменений нет"},
                    {"key": "acl_changes", "label": "Изменения в ACL", "default_value": "Изменений нет"},
                    {"key": "incidents_summary", "label": "Инциденты и примечания за смену", "default_value": "Без происшествий"},
                ],
            )
        )
        logger.info("Создан базовый шаблон карточки передачи дежурства.")


async def run_seed(database_url: str) -> None:
    """Запускает полный цикл инициализации БД в рамках одной транзакции."""
    engine = create_async_engine(database_url, echo=False, pool_pre_ping=True)
    session_factory = async_sessionmaker(engine, expire_on_commit=False)
    try:
        async with session_factory() as session:
            async with session.begin():
                roles = await seed_roles(session)
                permissions = await seed_permissions(session)
                await seed_role_permissions(session, roles, permissions)
                await seed_task_types(session)
                await seed_task_statuses(session)
                await seed_initial_admin(session, roles[RoleCode.ADMIN])
                await seed_app_settings(session)
                await seed_duty_defaults(session)
        logger.info("Инициализация базы данных (seed) успешно завершена.")
    except Exception:
        logger.exception("Ошибка при выполнении начального заполнения БД.")
        raise
    finally:
        await engine.dispose()


def main() -> None:
    """Точка входа CLI-скрипта."""
    database_url = os.getenv(
        "DATABASE_URL",
        "mysql+aiomysql://taskuser:taskpass@localhost:3306/taskmanager?charset=utf8mb4",
    )
    try:
        asyncio.run(run_seed(database_url))
    except Exception:
        sys.exit(1)


if __name__ == "__main__":
    main()
