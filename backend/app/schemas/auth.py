"""
Pydantic v2 DTO-схемы для аутентификации, управления пользователями и настройки RBAC.
"""
from __future__ import annotations

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.core.config import settings
from app.db.models import PermissionCode, RoleCode


# =============================================================================
# Роли и права (RBAC)
# =============================================================================
class RoleOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    code: RoleCode
    name: str
    description: Optional[str] = None


class PermissionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    code: PermissionCode
    name: str
    description: Optional[str] = None


class RolePermissionItem(BaseModel):
    permission_code: PermissionCode
    permission_name: str
    description: Optional[str] = None
    is_granted: bool


class RolePermissionsMatrixOut(BaseModel):
    role: RoleOut
    permissions: list[RolePermissionItem]


class RolePermissionsUpdateIn(BaseModel):
    """Обновление матрицы прав для конкретной роли (Руководитель / Пользователь)."""
    permissions: dict[PermissionCode, bool] = Field(
        ..., description="Словарь {код_права: True/False}"
    )


class UserPermissionDetailOut(BaseModel):
    """Детализация права пользователя с указанием источника (роль или переопределение)."""
    permission_code: PermissionCode
    permission_name: str
    description: Optional[str] = None
    role_granted: bool
    override_granted: Optional[bool] = Field(
        default=None,
        description="None — наследуется от роли, True/False — индивидуальное переопределение",
    )
    effective_granted: bool
    source: Literal["admin", "override", "role"]


class UserPermissionsOut(BaseModel):
    user_id: int
    username: str
    full_name: str
    role: RoleOut
    permissions: list[UserPermissionDetailOut]


class UserPermissionOverridesUpdateIn(BaseModel):
    """
    Обновление индивидуальных прав пользователя.
    Передача значения `None` удаляет переопределение (возврат к наследованию от роли).
    """
    overrides: dict[PermissionCode, Optional[bool]] = Field(
        ..., description="Словарь {код_права: True | False | None}"
    )


# =============================================================================
# Пользователи и аутентификация
# =============================================================================
class UserShortOut(BaseModel):
    """Компактное представление пользователя для карточек задач и комментариев."""
    model_config = ConfigDict(from_attributes=True)
    id: int
    username: str
    full_name: str
    is_active: bool


class UserDirectoryOut(UserShortOut):
    """Элемент справочника сотрудников с ролью и допуском к дежурству."""
    role_code: RoleCode
    role_name: str
    is_duty_eligible: bool = False


class UserOut(BaseModel):
    """Полный профиль пользователя."""
    model_config = ConfigDict(from_attributes=True)
    id: int
    username: str
    full_name: str
    role: RoleOut
    is_active: bool
    is_duty_eligible: bool = False
    must_change_password: bool
    password_changed_at: Optional[datetime] = None
    created_at: datetime
    updated_at: datetime


class CurrentUserOut(UserOut):
    """Профиль текущего пользователя с вычисленными эффективными правами."""
    effective_permissions: list[PermissionCode]
    is_current_duty: bool = False


class LoginIn(BaseModel):
    username: str = Field(..., min_length=2, max_length=64)
    password: str = Field(..., min_length=1, max_length=128)

    @field_validator("username")
    @classmethod
    def normalize_username(cls, v: str) -> str:
        return v.strip()


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    user: CurrentUserOut


class ChangeOwnPasswordIn(BaseModel):
    current_password: str = Field(..., min_length=1, max_length=128)
    new_password: str = Field(..., min_length=settings.min_password_length, max_length=128)


class AdminCreateUserIn(BaseModel):
    username: str = Field(
        ...,
        min_length=3,
        max_length=64,
        pattern=r"^[a-zA-Z0-9_.-]+$",
        description="Латинские буквы, цифры, символы _ . -",
    )
    full_name: str = Field(..., min_length=2, max_length=150)
    password: str = Field(..., min_length=settings.min_password_length, max_length=128)
    role_code: RoleCode = RoleCode.USER
    is_duty_eligible: bool = False
    must_change_password: bool = True


class AdminUpdateUserIn(BaseModel):
    full_name: Optional[str] = Field(default=None, min_length=2, max_length=150)
    role_code: Optional[RoleCode] = None
    is_active: Optional[bool] = None
    is_duty_eligible: Optional[bool] = None


class AdminResetPasswordIn(BaseModel):
    new_password: str = Field(..., min_length=settings.min_password_length, max_length=128)
    must_change_password: bool = True


class UserDeleteResultOut(BaseModel):
    user_id: int
    action: Literal["deleted", "deactivated"]
    message: str
