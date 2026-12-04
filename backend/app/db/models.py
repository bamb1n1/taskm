"""
Модели базы данных корпоративного таск-менеджера.
Стек: Python 3.11+, SQLAlchemy 2.0 (ORM), MySQL 8.0 (InnoDB, utf8mb4).
Все временные метки хранятся в UTC (DATETIME без смещения часового пояса).
"""
from __future__ import annotations

import enum
from datetime import date, datetime
from typing import Optional

from sqlalchemy import (
    BigInteger,
    Boolean,
    CheckConstraint,
    Column,
    Date,
    DateTime,
    Enum as SAEnum,
    ForeignKey,
    Index,
    Integer,
    JSON,
    MetaData,
    String,
    Table,
    Text,
    UniqueConstraint,
    func,
)
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship

# Единое соглашение об именовании ограничений и индексов.
# Критично для корректной генерации и отката миграций Alembic в MySQL 8.
NAMING_CONVENTION: dict[str, str] = {
    "ix": "ix_%(column_0_label)s",
    "uq": "uq_%(table_name)s_%(column_0_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
    "fk": "fk_%(table_name)s_%(column_0_name)s_%(referred_table_name)s",
    "pk": "pk_%(table_name)s",
}

# Общие параметры таблиц MySQL 8
MYSQL_TABLE_KWARGS: dict[str, str] = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def _enum_values(enum_cls: type[enum.Enum]) -> list[str]:
    """Хранить в БД значения (.value), а не имена (.name) перечислений."""
    return [member.value for member in enum_cls]


class Base(DeclarativeBase):
    """Базовый класс для всех ORM-моделей."""
    metadata = MetaData(naming_convention=NAMING_CONVENTION)


class TimestampMixin:
    """Миксин аудита времени создания и последнего обновления записи (UTC)."""
    created_at: Mapped[datetime] = mapped_column(
        DateTime,
        nullable=False,
        server_default=func.now(),
        comment="Дата и время создания записи (UTC)",
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime,
        nullable=False,
        server_default=func.now(),
        onupdate=func.now(),
        comment="Дата и время последнего обновления записи (UTC)",
    )


# =============================================================================
# Перечисления (Enums)
# =============================================================================
class RoleCode(enum.StrEnum):
    """Системные коды ролей пользователей."""
    ADMIN = "admin"        # Администратор (полный доступ, может быть несколько)
    MANAGER = "manager"    # Руководитель
    USER = "user"          # Пользователь


class PermissionCode(enum.StrEnum):
    """
    Коды настраиваемых прав доступа (RBAC).
    Настраиваются как на уровне роли, так и индивидуально для пользователя.
    """
    TASK_CREATE = "task:create"                    # Создание задач
    TASK_EDIT = "task:edit"                        # Редактирование описания и параметров задач
    TASK_CLOSE = "task:close"                      # Перевод задачи в закрытые статусы
    TASK_REOPEN = "task:reopen"                    # Возврат задачи из закрытого статуса в работу
    TASK_DELETE = "task:delete"                    # Удаление задач
    KANBAN_MANAGE_COLUMNS = "kanban:manage_columns"  # Управление колонками канбана и WIP-лимитами
    RECURRING_MANAGE = "recurring:manage"            # Управление повторяющимися задачами


class TaskPriority(enum.StrEnum):
    """Уровни приоритета задачи."""
    LOW = "low"            # Низкий
    MEDIUM = "medium"      # Средний
    HIGH = "high"          # Высокий
    CRITICAL = "critical"  # Критический


class SystemStatusCode(enum.StrEnum):
    """Коды базовых системных статусов канбана."""
    NEW = "new"                    # Новая
    IN_PROGRESS = "in_progress"    # На исполнении
    IN_REVIEW = "in_review"        # Исполнена, на подтверждении
    CLOSED = "closed"              # Закрыта (успешно)
    FAILED = "failed"              # Задача невыполнена (завалена)


class DutyHandoverType(enum.StrEnum):
    REGULAR = "regular"
    EMERGENCY = "emergency"
    INITIAL_ASSIGN = "initial_assign"


class DutyHandoverStatus(enum.StrEnum):
    SUBMITTED = "submitted"
    ACCEPTED = "accepted"
    APPROVED = "approved"
    CANCELLED = "cancelled"


class RecurringScheduleType(enum.StrEnum):
    DAILY = "daily"
    WEEKLY = "weekly"
    MONTHLY = "monthly"
    INTERVAL_DAYS = "interval_days"


class KbEditPolicy(enum.StrEnum):
    ALL = "all"
    PRIVILEGED = "privileged"
    SPECIFIC = "specific"


# =============================================================================
# 1. Пользователи, роли и гибкий RBAC
# =============================================================================
class Role(Base, TimestampMixin):
    """Роли пользователей в системе (Администратор, Руководитель, Пользователь)."""
    __tablename__ = "roles"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    code: Mapped[RoleCode] = mapped_column(
        SAEnum(RoleCode, native_enum=False, length=32, validate_strings=True, values_callable=_enum_values),
        unique=True,
        nullable=False,
        comment="Системный код роли",
    )
    name: Mapped[str] = mapped_column(
        String(64), unique=True, nullable=False, comment="Отображаемое название роли"
    )
    description: Mapped[Optional[str]] = mapped_column(
        String(255), nullable=True, comment="Описание назначения роли"
    )

    users: Mapped[list[User]] = relationship("User", back_populates="role")
    role_permissions: Mapped[list[RolePermission]] = relationship(
        "RolePermission",
        back_populates="role",
        cascade="all, delete-orphan",
    )

    def __repr__(self) -> str:
        return f"<Role id={self.id} code={self.code!r}>"


class Permission(Base):
    """Справочник атомарных прав доступа для гибкой матрицы RBAC."""
    __tablename__ = "permissions"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    code: Mapped[PermissionCode] = mapped_column(
        SAEnum(PermissionCode, native_enum=False, length=64, validate_strings=True, values_callable=_enum_values),
        unique=True,
        nullable=False,
        comment="Уникальный код права доступа",
    )
    name: Mapped[str] = mapped_column(
        String(128), nullable=False, comment="Человекочитаемое название права"
    )
    description: Mapped[Optional[str]] = mapped_column(
        String(255), nullable=True, comment="Подробное описание действия, разрешаемого правом"
    )

    role_permissions: Mapped[list[RolePermission]] = relationship(
        "RolePermission",
        back_populates="permission",
        cascade="all, delete-orphan",
    )
    user_overrides: Mapped[list[UserPermissionOverride]] = relationship(
        "UserPermissionOverride",
        back_populates="permission",
        cascade="all, delete-orphan",
    )

    def __repr__(self) -> str:
        return f"<Permission id={self.id} code={self.code!r}>"


class RolePermission(Base, TimestampMixin):
    """
    Матрица прав доступа на уровне группы (роли).
    Хранит явный флаг is_granted для удобного переключения в интерфейсе администратора.
    """
    __tablename__ = "role_permissions"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    role_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("roles.id", ondelete="CASCADE"), primary_key=True
    )
    permission_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("permissions.id", ondelete="CASCADE"), primary_key=True
    )
    is_granted: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Разрешено ли право для роли по умолчанию",
    )

    role: Mapped[Role] = relationship("Role", back_populates="role_permissions")
    permission: Mapped[Permission] = relationship("Permission", back_populates="role_permissions")

    def __repr__(self) -> str:
        return (
            f"<RolePermission role_id={self.role_id} "
            f"permission_id={self.permission_id} is_granted={self.is_granted}>"
        )


class User(Base, TimestampMixin):
    """
    Учетная запись сотрудника.
    Аутентификация строго по username + password (без email и телефона).
    Создание и сброс паролей выполняет только Администратор.
    """
    __tablename__ = "users"
    __table_args__ = (
        Index("ix_users_role_id", "role_id"),
        Index("ix_users_is_active", "is_active"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    username: Mapped[str] = mapped_column(
        String(64), unique=True, nullable=False, index=True, comment="Уникальный логин для входа"
    )
    full_name: Mapped[str] = mapped_column(
        String(150), nullable=False, comment="ФИО / отображаемое имя сотрудника"
    )
    password_hash: Mapped[str] = mapped_column(
        String(255), nullable=False, comment="Хеш пароля (Argon2id)"
    )
    role_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("roles.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Назначенная роль пользователя",
    )
    is_active: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=True,
        server_default="1",
        comment="Флаг активности аккаунта (вместо физического удаления)",
    )
    is_duty_eligible: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Признак допуска сотрудника к дежурству",
    )
    must_change_password: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Требуется смена временного пароля при следующем входе",
    )
    password_changed_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime,
        nullable=True,
        comment="Время последней смены/сброса пароля (для отзыва старых JWT)",
    )

    role: Mapped[Role] = relationship("Role", back_populates="users")
    permission_overrides: Mapped[list[UserPermissionOverride]] = relationship(
        "UserPermissionOverride",
        back_populates="user",
        cascade="all, delete-orphan",
    )
    authored_tasks: Mapped[list[Task]] = relationship(
        "Task", foreign_keys="Task.author_id", back_populates="author"
    )
    assigned_tasks: Mapped[list[Task]] = relationship(
        "Task", foreign_keys="Task.assignee_id", back_populates="assignee"
    )
    closed_tasks: Mapped[list[Task]] = relationship(
        "Task", foreign_keys="Task.closed_by_id", back_populates="closed_by"
    )
    comments: Mapped[list[TaskComment]] = relationship("TaskComment", back_populates="author")
    uploaded_attachments: Mapped[list[TaskAttachment]] = relationship(
        "TaskAttachment", back_populates="uploaded_by"
    )

    @property
    def is_admin(self) -> bool:
        """Проверка, обладает ли пользователь ролью Администратора."""
        return self.role is not None and self.role.code == RoleCode.ADMIN

    def resolve_effective_permissions(self) -> set[PermissionCode]:
        """
        Вычисляет итоговый набор прав пользователя с учетом приоритета:
        1. Неактивный пользователь -> пустой набор.
        2. Администратор -> все права системы.
        3. Индивидуальные переопределения (user_permission_overrides) перекрывают права роли.
        4. Базовые права роли (role_permissions).

        Примечание: перед вызовом должны быть подгружены связи
        `role.role_permissions -> permission` и `permission_overrides -> permission`.
        """
        if not self.is_active:
            return set()
        if self.is_admin:
            return set(PermissionCode)

        effective: dict[PermissionCode, bool] = {}
        if self.role is not None:
            for rp in self.role.role_permissions:
                effective[rp.permission.code] = rp.is_granted
        for override in self.permission_overrides:
            effective[override.permission.code] = override.is_granted
        return {code for code, granted in effective.items() if granted}

    def __repr__(self) -> str:
        return f"<User id={self.id} username={self.username!r} active={self.is_active}>"


class UserPermissionOverride(Base, TimestampMixin):
    """
    Индивидуальное переопределение конкретного права для пользователя.
    Отсутствие записи означает наследование права от роли пользователя.
    Наличие записи с is_granted=True/False принудительно разрешает или запрещает право.
    """
    __tablename__ = "user_permission_overrides"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    user_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    permission_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("permissions.id", ondelete="CASCADE"), primary_key=True
    )
    is_granted: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        comment="True — индивидуально разрешить, False — индивидуально запретить",
    )

    user: Mapped[User] = relationship("User", back_populates="permission_overrides")
    permission: Mapped[Permission] = relationship("Permission", back_populates="user_overrides")

    def __repr__(self) -> str:
        return (
            f"<UserPermissionOverride user_id={self.user_id} "
            f"permission_id={self.permission_id} is_granted={self.is_granted}>"
        )


# =============================================================================
# 2. Справочники: Типы задач и Статусы (колонки канбана)
# =============================================================================
class TaskType(Base, TimestampMixin):
    """
    Типы задач (управляются Администратором: CRUD).
    По умолчанию: «Технические задачи» и «Организационные задачи».
    """
    __tablename__ = "task_types"
    __table_args__ = (
        CheckConstraint("color_hex REGEXP '^#[0-9A-Fa-f]{6}$'", name="color_hex_format"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(
        String(100), unique=True, nullable=False, comment="Название типа задачи"
    )
    color_hex: Mapped[str] = mapped_column(
        String(7),
        nullable=False,
        default="#2563EB",
        comment="Цвет метки типа задачи в формате HEX (#RRGGBB)",
    )
    is_active: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=True,
        server_default="1",
        comment="Доступен ли тип для выбора при создании новых задач",
    )

    tasks: Mapped[list[Task]] = relationship("Task", back_populates="task_type")

    def __repr__(self) -> str:
        return f"<TaskType id={self.id} name={self.name!r} color={self.color_hex!r}>"


class TaskStatus(Base, TimestampMixin):
    """
    Статусы задач, одновременно являющиеся колонками единой командной канбан-доски.
    Поддерживают сортировку, опциональный WIP-лимит и флаги закрытых статусов.
    """
    __tablename__ = "task_statuses"
    __table_args__ = (
        CheckConstraint("wip_limit IS NULL OR wip_limit > 0", name="wip_limit_positive"),
        CheckConstraint(
            "color_hex IS NULL OR color_hex REGEXP '^#[0-9A-Fa-f]{6}$'",
            name="status_color_hex_format",
        ),
        Index("ix_task_statuses_position", "position"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    code: Mapped[Optional[str]] = mapped_column(
        String(64),
        unique=True,
        nullable=True,
        comment="Системный код (заполнен для базовых статусов, может быть NULL у пользовательских)",
    )
    name: Mapped[str] = mapped_column(
        String(100), unique=True, nullable=False, comment="Название статуса / колонки канбана"
    )
    color_hex: Mapped[Optional[str]] = mapped_column(
        String(7), nullable=True, comment="Акцентный цвет заголовка колонки (#RRGGBB)"
    )
    position: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=0,
        comment="Порядок отображения колонки на канбан-доске (по возрастанию)",
    )
    wip_limit: Mapped[Optional[int]] = mapped_column(
        Integer,
        nullable=True,
        comment="Опциональный WIP-лимит (максимум задач в колонке; NULL — без лимита)",
    )
    is_closed: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Является ли статус финальным закрытым (требует права task:close)",
    )
    requires_completed_checklist: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Жесткая блокировка перевода, пока не выполнены все пункты чек-листа (True для «Закрыта»)",
    )
    is_system: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Защита базовых системных колонок от случайного удаления",
    )

    tasks: Mapped[list[Task]] = relationship("Task", back_populates="status")

    def __repr__(self) -> str:
        return (
            f"<TaskStatus id={self.id} name={self.name!r} "
            f"pos={self.position} closed={self.is_closed}>"
        )


# Таблица связи многие-ко-многим между задачами и тегами
task_tags = Table(
    "task_tags",
    Base.metadata,
    Column("task_id", Integer, ForeignKey("tasks.id", ondelete="CASCADE"), primary_key=True),
    Column("tag_id", Integer, ForeignKey("tags.id", ondelete="CASCADE"), primary_key=True),
    **MYSQL_TABLE_KWARGS,
)


class Tag(Base, TimestampMixin):
    """Теги для категоризации и быстрой фильтрации задач."""
    __tablename__ = "tags"
    __table_args__ = (
        CheckConstraint("color_hex REGEXP '^#[0-9A-Fa-f]{6}$'", name="tag_color_hex_format"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(
        String(64), unique=True, nullable=False, comment="Уникальное название тега"
    )
    color_hex: Mapped[str] = mapped_column(
        String(7),
        nullable=False,
        default="#475569",
        server_default="#475569",
        comment="Цвет тега в формате HEX (#RRGGBB)",
    )

    tasks: Mapped[list[Task]] = relationship(
        "Task", secondary=task_tags, back_populates="tags"
    )

    def __repr__(self) -> str:
        return f"<Tag id={self.id} name={self.name!r}>"


# =============================================================================
# 3. Задачи, чек-листы, вложения и комментарии
# =============================================================================
class Task(Base, TimestampMixin):
    """Основная сущность задачи на общей канбан-доске."""
    __tablename__ = "tasks"
    __table_args__ = (
        Index("ix_tasks_status_board_order", "status_id", "board_order"),
        Index("ix_tasks_assignee_id", "assignee_id"),
        Index("ix_tasks_author_id", "author_id"),
        Index("ix_tasks_task_type_id", "task_type_id"),
        Index("ix_tasks_deadline", "deadline"),
        Index("ix_tasks_priority", "priority"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    title: Mapped[str] = mapped_column(String(255), nullable=False, comment="Заголовок задачи")
    description: Mapped[str] = mapped_column(
        Text, nullable=False, comment="Подробное описание задачи в формате Markdown"
    )
    author_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        comment="От кого задача (автор / постановщик)",
    )
    assignee_id: Mapped[Optional[int]] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=True,
        comment="Ответственный исполнитель задачи (может быть NULL для автозадач без дежурного)",
    )
    is_duty_task: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Является ли задача дежурной (переходит на нового дежурного при смене)",
    )
    recurring_rule_id: Mapped[Optional[int]] = mapped_column(
        Integer,
        ForeignKey("recurring_task_rules.id", ondelete="SET NULL"),
        nullable=True,
        comment="Правило повторяющейся задачи, создавшее эту задачу",
    )
    priority: Mapped[TaskPriority] = mapped_column(
        SAEnum(TaskPriority, native_enum=False, length=16, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=TaskPriority.MEDIUM,
        server_default=TaskPriority.MEDIUM.value,
        comment="Приоритет задачи",
    )
    task_type_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("task_types.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Тип задачи",
    )
    status_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("task_statuses.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Текущий статус (колонка на канбан-доске)",
    )
    deadline: Mapped[date] = mapped_column(
        Date, nullable=False, comment="Срок выполнения задачи (дата дедлайна)"
    )
    board_order: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=0,
        server_default="0",
        comment="Порядок сортировки карточки внутри колонки канбана",
    )
    closed_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime,
        nullable=True,
        comment="Дата и время перевода в финальный закрытый статус (UTC)",
    )
    closed_by_id: Mapped[Optional[int]] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="SET NULL"),
        nullable=True,
        comment="Пользователь, закрывший задачу",
    )

    author: Mapped[User] = relationship(
        "User", foreign_keys=[author_id], back_populates="authored_tasks"
    )
    assignee: Mapped[Optional[User]] = relationship(
        "User", foreign_keys=[assignee_id], back_populates="assigned_tasks"
    )
    closed_by: Mapped[Optional[User]] = relationship(
        "User", foreign_keys=[closed_by_id], back_populates="closed_tasks"
    )
    task_type: Mapped[TaskType] = relationship("TaskType", back_populates="tasks")
    status: Mapped[TaskStatus] = relationship("TaskStatus", back_populates="tasks")
    checklist_items: Mapped[list[TaskChecklistItem]] = relationship(
        "TaskChecklistItem",
        back_populates="task",
        cascade="all, delete-orphan",
        order_by="TaskChecklistItem.position.asc(), TaskChecklistItem.id.asc()",
    )
    attachments: Mapped[list[TaskAttachment]] = relationship(
        "TaskAttachment",
        back_populates="task",
        cascade="all, delete-orphan",
        order_by="TaskAttachment.created_at.desc()",
    )
    comments: Mapped[list[TaskComment]] = relationship(
        "TaskComment",
        back_populates="task",
        cascade="all, delete-orphan",
        order_by="TaskComment.created_at.asc()",
    )
    tags: Mapped[list[Tag]] = relationship(
        "Tag",
        secondary=task_tags,
        back_populates="tasks",
        order_by="Tag.name.asc()",
    )

    @property
    def incomplete_checklist_count(self) -> int:
        """Количество невыполненных пунктов чек-листа (при подгруженных checklist_items)."""
        return sum(1 for item in self.checklist_items if not item.is_completed)

    def can_transition_to(self, target_status: TaskStatus) -> tuple[bool, Optional[str]]:
        """
        Доменная проверка возможности перевода задачи в целевой статус.
        Жестко блокирует перевод в статус «Закрыта» при наличии невыполненных пунктов чек-листа.
        """
        if target_status.requires_completed_checklist and self.incomplete_checklist_count > 0:
            return (
                False,
                (
                    f"Невозможно перевести задачу в статус «{target_status.name}»: "
                    f"осталось невыполненных пунктов чек-листа: {self.incomplete_checklist_count}."
                ),
            )
        return True, None

    def __repr__(self) -> str:
        return f"<Task id={self.id} title={self.title!r} status_id={self.status_id}>"


class TaskChecklistItem(Base, TimestampMixin):
    """
    Пункт чек-листа / подзадача.
    Невыполненные пункты жестко блокируют перевод основной задачи в статус «Закрыта».
    """
    __tablename__ = "task_checklist_items"
    __table_args__ = (
        Index("ix_task_checklist_items_task_pos", "task_id", "position"),
        Index("ix_task_checklist_items_task_completed", "task_id", "is_completed"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    task_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("tasks.id", ondelete="CASCADE"), nullable=False
    )
    title: Mapped[str] = mapped_column(
        String(255), nullable=False, comment="Текст пункта чек-листа"
    )
    is_completed: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Отметка о выполнении пункта",
    )
    position: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=0,
        server_default="0",
        comment="Порядок сортировки пункта в чек-листе",
    )
    completed_by_id: Mapped[Optional[int]] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="SET NULL"),
        nullable=True,
        comment="Кто отметил пункт выполненным",
    )
    completed_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime, nullable=True, comment="Когда пункт был отмечен выполненным (UTC)"
    )

    task: Mapped[Task] = relationship("Task", back_populates="checklist_items")
    completed_by: Mapped[Optional[User]] = relationship("User")

    def __repr__(self) -> str:
        return (
            f"<TaskChecklistItem id={self.id} task_id={self.task_id} "
            f"completed={self.is_completed}>"
        )


class TaskAttachment(Base):
    """
    Метаданные вложения к задаче.
    Сам файл хранится на диске в примонтированном Docker volume.
    """
    __tablename__ = "task_attachments"
    __table_args__ = (
        CheckConstraint("file_size_bytes > 0", name="attachment_size_positive"),
        Index("ix_task_attachments_task_id", "task_id"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    task_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("tasks.id", ondelete="CASCADE"), nullable=False
    )
    uploaded_by_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Кто загрузил файл",
    )
    original_filename: Mapped[str] = mapped_column(
        String(255), nullable=False, comment="Исходное имя файла для отображения и скачивания"
    )
    stored_filename: Mapped[str] = mapped_column(
        String(255), unique=True, nullable=False, comment="Уникальное UUID-имя файла на диске"
    )
    storage_path: Mapped[str] = mapped_column(
        String(512), nullable=False, comment="Относительный путь к файлу внутри volume вложений"
    )
    mime_type: Mapped[str] = mapped_column(
        String(127),
        nullable=False,
        default="application/octet-stream",
        comment="MIME-тип файла",
    )
    file_size_bytes: Mapped[int] = mapped_column(
        BigInteger, nullable=False, comment="Размер файла в байтах"
    )
    sha256_hash: Mapped[Optional[str]] = mapped_column(
        String(64),
        nullable=True,
        comment="Контрольная сумма SHA-256 для проверки целостности файла",
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime, nullable=False, server_default=func.now(), comment="Дата и время загрузки (UTC)"
    )

    task: Mapped[Task] = relationship("Task", back_populates="attachments")
    uploaded_by: Mapped[User] = relationship("User", back_populates="uploaded_attachments")

    def __repr__(self) -> str:
        return (
            f"<TaskAttachment id={self.id} task_id={self.task_id} "
            f"file={self.original_filename!r}>"
        )


class TaskComment(Base, TimestampMixin):
    """Комментарии к задаче (могут оставлять все активные пользователи)."""
    __tablename__ = "task_comments"
    __table_args__ = (
        Index("ix_task_comments_task_created", "task_id", "created_at"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    task_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("tasks.id", ondelete="CASCADE"), nullable=False
    )
    author_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Автор комментария",
    )
    body: Mapped[str] = mapped_column(Text, nullable=False, comment="Текст комментария")
    is_edited: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Признак того, что комментарий редактировался",
    )

    task: Mapped[Task] = relationship("Task", back_populates="comments")
    author: Mapped[User] = relationship("User", back_populates="comments")

    def __repr__(self) -> str:
        return f"<TaskComment id={self.id} task_id={self.task_id} author_id={self.author_id}>"


class AppSetting(Base, TimestampMixin):
    """Системные настройки приложения (ключ-значение, например название приложения)."""
    __tablename__ = "app_settings"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    value: Mapped[str] = mapped_column(String(255), nullable=False)

    def __repr__(self) -> str:
        return f"<AppSetting key={self.key!r}>"


class DutyTemplate(Base, TimestampMixin):
    """Актуальный шаблон карточки передачи дежурства."""
    __tablename__ = "duty_templates"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(150), nullable=False)
    checklist_schema: Mapped[list[dict]] = mapped_column(JSON, nullable=False)
    fields_schema: Mapped[list[dict]] = mapped_column(JSON, nullable=False)
    updated_by_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )

    updated_by: Mapped[Optional[User]] = relationship("User")


class DutyState(Base):
    """Текущее состояние дежурства (синглтон id=1)."""
    __tablename__ = "duty_state"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    current_user_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=True
    )
    shift_started_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    updated_by_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime, nullable=False, server_default=func.now(), onupdate=func.now()
    )

    current_user: Mapped[Optional[User]] = relationship("User", foreign_keys=[current_user_id])
    updated_by: Mapped[Optional[User]] = relationship("User", foreign_keys=[updated_by_id])


class DutyHandover(Base, TimestampMixin):
    """Журнал передач и переключений дежурства с неизменяемым JSON-снимком."""
    __tablename__ = "duty_handovers"
    __table_args__ = (
        Index("ix_duty_handovers_status", "status"),
        Index("ix_duty_handovers_shift_range", "shift_started_at", "shift_ended_at"),
        Index("ix_duty_handovers_from_user_id", "from_user_id"),
        Index("ix_duty_handovers_to_user_id", "to_user_id"),
        Index("ix_duty_handovers_created_at", "created_at"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    handover_type: Mapped[DutyHandoverType] = mapped_column(
        SAEnum(DutyHandoverType, native_enum=False, length=32, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=DutyHandoverType.REGULAR,
        server_default=DutyHandoverType.REGULAR.value,
    )
    status: Mapped[DutyHandoverStatus] = mapped_column(
        SAEnum(DutyHandoverStatus, native_enum=False, length=32, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=DutyHandoverStatus.SUBMITTED,
        server_default=DutyHandoverStatus.SUBMITTED.value,
    )
    shift_started_at: Mapped[datetime] = mapped_column(DateTime, nullable=False)
    shift_ended_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    from_user_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=True
    )
    to_user_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=True
    )
    approved_by_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    approved_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    submitted_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    accepted_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    receiver_notes: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    emergency_reason: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    snapshot_payload: Mapped[dict] = mapped_column(JSON, nullable=False)

    from_user: Mapped[Optional[User]] = relationship("User", foreign_keys=[from_user_id])
    to_user: Mapped[Optional[User]] = relationship("User", foreign_keys=[to_user_id])
    approved_by: Mapped[Optional[User]] = relationship("User", foreign_keys=[approved_by_id])


class RecurringTaskRule(Base, TimestampMixin):
    """Правило автоматической генерации повторяющихся задач."""
    __tablename__ = "recurring_task_rules"
    __table_args__ = (
        Index("ix_recurring_rules_active_next_run", "is_active", "next_run_at"),
        Index("ix_recurring_rules_created_by_id", "created_by_id"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    description: Mapped[str] = mapped_column(Text, nullable=False)
    task_type_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("task_types.id", ondelete="RESTRICT"), nullable=False
    )
    priority: Mapped[TaskPriority] = mapped_column(
        SAEnum(TaskPriority, native_enum=False, length=16, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=TaskPriority.MEDIUM,
        server_default=TaskPriority.MEDIUM.value,
    )
    assignee_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    assign_to_current_duty: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default="0"
    )
    column_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("task_statuses.id", ondelete="SET NULL"), nullable=True
    )
    tags: Mapped[list[int]] = mapped_column(JSON, nullable=False)
    checklist_template: Mapped[list[str]] = mapped_column(JSON, nullable=False)
    schedule_type: Mapped[RecurringScheduleType] = mapped_column(
        SAEnum(RecurringScheduleType, native_enum=False, length=24, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=RecurringScheduleType.DAILY,
        server_default=RecurringScheduleType.DAILY.value,
    )
    interval_value: Mapped[int] = mapped_column(Integer, nullable=False, default=1, server_default="1")
    days_of_week: Mapped[Optional[list[int]]] = mapped_column(JSON, nullable=True)
    day_of_month: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    deadline_offset_days: Mapped[int] = mapped_column(Integer, nullable=False, default=1, server_default="1")
    is_active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True, server_default="1")
    next_run_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    last_run_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    created_by_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False
    )

    task_type: Mapped[TaskType] = relationship("TaskType")
    assignee: Mapped[Optional[User]] = relationship("User", foreign_keys=[assignee_id])
    column: Mapped[Optional[TaskStatus]] = relationship("TaskStatus")
    created_by: Mapped[User] = relationship("User", foreign_keys=[created_by_id])


kb_page_editors = Table(
    "kb_page_editors",
    Base.metadata,
    Column("page_id", Integer, ForeignKey("kb_pages.id", ondelete="CASCADE"), primary_key=True),
    Column("user_id", Integer, ForeignKey("users.id", ondelete="CASCADE"), primary_key=True),
    **MYSQL_TABLE_KWARGS,
)


class KbPage(Base, TimestampMixin):
    """Страница базы знаний (иерархическая Wiki без комментариев и вложений)."""
    __tablename__ = "kb_pages"
    __table_args__ = (
        Index("ix_kb_pages_parent_id", "parent_id"),
        Index("ix_kb_pages_position", "position"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    parent_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("kb_pages.id", ondelete="RESTRICT"), nullable=True
    )
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    color_hex: Mapped[Optional[str]] = mapped_column(String(7), nullable=True)
    content: Mapped[str] = mapped_column(Text, nullable=False, default="")
    position: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    edit_policy: Mapped[KbEditPolicy] = mapped_column(
        SAEnum(KbEditPolicy, native_enum=False, length=32, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=KbEditPolicy.ALL,
        server_default=KbEditPolicy.ALL.value,
    )
    created_by_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False)
    updated_by_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False)

    created_by: Mapped[User] = relationship("User", foreign_keys=[created_by_id])
    updated_by: Mapped[User] = relationship("User", foreign_keys=[updated_by_id])
    allowed_editors: Mapped[list[User]] = relationship("User", secondary=kb_page_editors)


class KbPageRevision(Base):
    """Факт правки страницы базы знаний (только кто и когда)."""
    __tablename__ = "kb_page_revisions"
    __table_args__ = (
        Index("ix_kb_page_revisions_page_id_edited_at", "page_id", "edited_at"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    page_id: Mapped[int] = mapped_column(Integer, ForeignKey("kb_pages.id", ondelete="CASCADE"), nullable=False)
    edited_by_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False)
    edited_at: Mapped[datetime] = mapped_column(DateTime, nullable=False, server_default=func.now())

    edited_by: Mapped[User] = relationship("User")


class Contact(Base, TimestampMixin):
    """Запись справочника контактов."""
    __tablename__ = "contacts"
    __table_args__ = (
        Index("ix_contacts_full_name", "full_name"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    full_name: Mapped[str] = mapped_column(String(150), nullable=False)
    phones: Mapped[list[str]] = mapped_column(JSON, nullable=False)
    organization: Mapped[Optional[str]] = mapped_column(String(200), nullable=True)
    department: Mapped[Optional[str]] = mapped_column(String(200), nullable=True)
    created_by_id: Mapped[Optional[int]] = mapped_column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)


class Notification(Base):
    """Внутреннее уведомление пользователя."""
    __tablename__ = "notifications"
    __table_args__ = (
        Index("ix_notifications_user_read_created", "user_id", "is_read", "created_at"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    event_type: Mapped[str] = mapped_column(String(64), nullable=False)
    title: Mapped[str] = mapped_column(String(200), nullable=False)
    message: Mapped[str] = mapped_column(String(500), nullable=False, default="")
    entity_type: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
    entity_id: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    is_read: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False, server_default="0")
    created_at: Mapped[datetime] = mapped_column(DateTime, nullable=False, server_default=func.now())


class AuditLog(Base):
    """Единый журнал аудита критичных действий пользователей и администраторов."""
    __tablename__ = "audit_logs"
    __table_args__ = (
        Index("ix_audit_logs_created_at", "created_at"),
        Index("ix_audit_logs_action", "action"),
        Index("ix_audit_logs_actor_username", "actor_username"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    actor_id: Mapped[Optional[int]] = mapped_column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    actor_username: Mapped[str] = mapped_column(String(64), nullable=False)
    action: Mapped[str] = mapped_column(String(64), nullable=False)
    entity_type: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
    entity_id: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    ip_address: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
    details: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, nullable=False, server_default=func.now())
