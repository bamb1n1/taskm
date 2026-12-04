"""
Эндпоинты управления пользователями и гибкой матрицей прав (RBAC):
- GET /users/directory — список активных сотрудников для выбора исполнителя/фильтрации (доступен всем)
- Админ-панель (строго require_admin):
  CRUD пользователей
  Сброс пароля любому пользователю
  Матрица прав групп (Руководитель / Пользователь)
  Индивидуальные переопределения прав конкретного пользователя
"""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_admin
from app.db.models import RoleCode, User
from app.db.session import get_db
from app.schemas.auth import (
    AdminCreateUserIn,
    AdminResetPasswordIn,
    AdminUpdateUserIn,
    RolePermissionsMatrixOut,
    RolePermissionsUpdateIn,
    UserDeleteResultOut,
    UserDirectoryOut,
    UserOut,
    UserPermissionOverridesUpdateIn,
    UserPermissionsOut,
)
from app.services import auth_user_service
from app.services.audit_service import log_audit

router = APIRouter(tags=["Пользователи и RBAC"])


# =============================================================================
# Справочник сотрудников (доступен всем авторизованным для селекторов задач)
# =============================================================================
@router.get(
    "/users/directory",
    response_model=list[UserDirectoryOut],
    summary="Список активных сотрудников для выбора исполнителя",
)
async def get_users_directory(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[UserDirectoryOut]:
    users = await auth_user_service.list_users(db, include_inactive=False)
    return [
        UserDirectoryOut(
            id=u.id,
            username=u.username,
            full_name=u.full_name,
            is_active=u.is_active,
            role_code=u.role.code,
            role_name=u.role.name,
            is_duty_eligible=u.is_duty_eligible,
        )
        for u in users
    ]


# =============================================================================
# Администрирование пользователей (только Администратор)
# =============================================================================
@router.get("/users", response_model=list[UserOut], summary="[Админ] Список всех пользователей")
async def admin_list_users(
    include_inactive: bool = Query(default=True),
    role_code: Optional[RoleCode] = Query(default=None),
    q: Optional[str] = Query(default=None, description="Поиск по логину или ФИО"),
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> list[UserOut]:
    users = await auth_user_service.list_users(
        db,
        include_inactive=include_inactive,
        role_code=role_code,
        q=q,
    )
    return [UserOut.model_validate(u) for u in users]


@router.post(
    "/users",
    response_model=UserOut,
    status_code=status.HTTP_201_CREATED,
    summary="[Админ] Создание нового пользователя",
)
async def admin_create_user(
    payload: AdminCreateUserIn,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserOut:
    user = await auth_user_service.create_user_by_admin(db, payload)
    await log_audit(db, action="user.create", actor=admin, entity_type="user", entity_id=user.id, details={"username": user.username, "role": user.role.code.value}, commit=True)
    return UserOut.model_validate(user)


@router.patch(
    "/users/{user_id}",
    response_model=UserOut,
    summary="[Админ] Обновление профиля, роли или статуса активности пользователя",
)
async def admin_update_user(
    user_id: int,
    payload: AdminUpdateUserIn,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserOut:
    user = await auth_user_service.update_user_by_admin(db, user_id, payload, actor=admin)
    await log_audit(db, action="user.update", actor=admin, entity_type="user", entity_id=user.id, details=payload.model_dump(exclude_unset=True, mode="json"), commit=True)
    return UserOut.model_validate(user)


@router.delete(
    "/users/{user_id}",
    response_model=UserDeleteResultOut,
    summary="[Админ] Удаление (или деактивация при наличии истории) пользователя",
)
async def admin_delete_user(
    user_id: int,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserDeleteResultOut:
    res = await auth_user_service.delete_user_by_admin(db, user_id, actor=admin)
    await log_audit(db, action="user.delete", actor=admin, entity_type="user", entity_id=user_id, details={"result": res.action}, commit=True)
    return res


@router.post(
    "/users/{user_id}/reset-password",
    response_model=UserOut,
    summary="[Админ] Принудительный сброс пароля пользователя",
)
async def admin_reset_password(
    user_id: int,
    payload: AdminResetPasswordIn,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserOut:
    user = await auth_user_service.reset_user_password_by_admin(db, user_id, payload)
    await log_audit(db, action="user.reset_password", actor=admin, entity_type="user", entity_id=user.id, details={"username": user.username}, commit=True)
    return UserOut.model_validate(user)


# =============================================================================
# Гибкий RBAC: права групп и индивидуальные переопределения (только Администратор)
# =============================================================================
@router.get(
    "/rbac/matrix",
    response_model=list[RolePermissionsMatrixOut],
    summary="[Админ] Получить матрицу прав для всех ролей",
)
async def admin_get_rbac_matrix(
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> list[RolePermissionsMatrixOut]:
    return await auth_user_service.get_rbac_matrix(db)


@router.put(
    "/rbac/roles/{role_code}/permissions",
    response_model=RolePermissionsMatrixOut,
    summary="[Админ] Настроить права доступа для группы (Руководитель / Пользователь)",
)
async def admin_update_role_permissions(
    role_code: RoleCode,
    payload: RolePermissionsUpdateIn,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> RolePermissionsMatrixOut:
    res = await auth_user_service.update_role_permissions(db, role_code, payload)
    await log_audit(db, action="rbac.update_role", actor=admin, entity_type="role", details={"role": role_code.value}, commit=True)
    return res


@router.get(
    "/rbac/users/{user_id}/permissions",
    response_model=UserPermissionsOut,
    summary="[Админ] Получить права и индивидуальные переопределения пользователя",
)
async def admin_get_user_permissions(
    user_id: int,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserPermissionsOut:
    return await auth_user_service.get_user_permissions_detail(db, user_id)


@router.put(
    "/rbac/users/{user_id}/permissions",
    response_model=UserPermissionsOut,
    summary="[Админ] Задать или сбросить индивидуальные права конкретного пользователя",
)
async def admin_update_user_permissions(
    user_id: int,
    payload: UserPermissionOverridesUpdateIn,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserPermissionsOut:
    res = await auth_user_service.update_user_permission_overrides(db, user_id, payload)
    await log_audit(db, action="rbac.update_user_overrides", actor=admin, entity_type="user", entity_id=user_id, commit=True)
    return res
