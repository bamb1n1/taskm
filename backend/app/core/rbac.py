"""
Зависимости FastAPI для аутентификации и гибкой проверки прав (RBAC).

Поддерживает:
- Извлечение JWT из HTTP-only cookie ИЛИ из заголовка Authorization: Bearer.
- Автоматический отзыв токенов после смены/сброса пароля (проверка iat >= password_changed_at).
- Проверку роли Администратора и гранулярных прав (с приоритетом индивидуальных переопределений).
"""
from __future__ import annotations

from collections.abc import Callable
from datetime import timezone

from fastapi import Depends, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.security import decode_access_token
from app.db.models import (
    PermissionCode,
    Role,
    RoleCode,
    RolePermission,
    User,
    UserPermissionOverride,
)
from app.db.session import get_db
from app.services.app_settings_service import (
    is_contacts_module_enabled,
    is_duty_module_enabled,
    is_kb_module_enabled,
)

# auto_error=False позволяет прозрачно перейти к чтению cookie, если Bearer не передан
_bearer_scheme = HTTPBearer(auto_error=False)


def _extract_token(
    request: Request,
    bearer: HTTPAuthorizationCredentials | None,
) -> str | None:
    """Извлекает JWT сначала из Authorization: Bearer, затем из HTTP-only cookie."""
    if bearer is not None and bearer.credentials:
        return bearer.credentials
    return request.cookies.get(settings.auth_cookie_name)


async def load_user_with_rbac(db: AsyncSession, user_id: int) -> User | None:
    """Загружает пользователя вместе с его ролью, правами роли и индивидуальными переопределениями."""
    stmt = (
        select(User)
        .where(User.id == user_id)
        .options(
            selectinload(User.role)
            .selectinload(Role.role_permissions)
            .selectinload(RolePermission.permission),
            selectinload(User.permission_overrides).selectinload(
                UserPermissionOverride.permission
            ),
        )
        .execution_options(populate_existing=True)
    )
    return (await db.execute(stmt)).scalar_one_or_none()


async def get_current_user(
    request: Request,
    bearer: HTTPAuthorizationCredentials | None = Depends(_bearer_scheme),
    db: AsyncSession = Depends(get_db),
) -> User:
    """
    Возвращает текущего аутентифицированного активного пользователя
    с предзагруженной RBAC-матрицей.
    """
    unauthorized_exc = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Требуется авторизация. Предоставьте действительный токен доступа.",
        headers={"WWW-Authenticate": "Bearer"},
    )
    token = _extract_token(request, bearer)
    if not token:
        raise unauthorized_exc
    try:
        payload = decode_access_token(token)
        user_id = int(payload["sub"])
        token_iat = int(payload["iat"])
    except (InvalidTokenError, KeyError, ValueError):
        raise unauthorized_exc

    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise unauthorized_exc
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Учетная запись отключена. Обратитесь к Администратору.",
        )

    # Проверка отзыва токена после смены или сброса пароля
    if user.password_changed_at is not None:
        pwd_changed_ts = int(
            user.password_changed_at.replace(tzinfo=timezone.utc).timestamp()
        )
        if token_iat < pwd_changed_ts:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Сессия устарела после смены пароля. Войдите в систему заново.",
                headers={"WWW-Authenticate": "Bearer"},
            )

    # Принудительная смена временного пароля на уровне API (невозможно обойти через прямой запрос)
    if user.must_change_password:
        allowed_paths = {
            f"{settings.api_v1_prefix}/auth/me",
            f"{settings.api_v1_prefix}/auth/change-password",
            f"{settings.api_v1_prefix}/auth/logout",
            f"{settings.api_v1_prefix}/settings/branding",
        }
        if request.url.path not in allowed_paths:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Требуется обязательная смена временного пароля.",
            )
    return user


def user_has_permission(user: User, permission: PermissionCode) -> bool:
    """Проверяет наличие указанного права у пользователя с учетом индивидуального приоритета."""
    return permission in user.resolve_effective_permissions()


def ensure_permission(user: User, permission: PermissionCode, custom_detail: str | None = None) -> None:
    """Императивная проверка права внутри сервисного слоя (выбрасывает HTTP 403)."""
    if not user_has_permission(user, permission):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=custom_detail
            or f"Недостаточно прав для выполнения действия (требуется право '{permission.value}').",
        )


async def require_admin(current_user: User = Depends(get_current_user)) -> User:
    """Зависимость для эндпоинтов, доступных строго Администраторам."""
    if not current_user.is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Доступ разрешен только пользователям с ролью «Администратор».",
        )
    return current_user


async def require_manager_or_admin(current_user: User = Depends(get_current_user)) -> User:
    """Зависимость для эндпоинтов, доступных Администратору или Руководителю."""
    is_manager = current_user.role is not None and current_user.role.code == RoleCode.MANAGER
    if not (current_user.is_admin or is_manager):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Доступ разрешен только Руководителю или Администратору.",
        )
    return current_user


async def require_duty_module_enabled(db: AsyncSession = Depends(get_db)) -> None:
    if not await is_duty_module_enabled(db):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Модуль «Дежурства» отключён администратором в настройках системы.",
        )


async def require_kb_module_enabled(db: AsyncSession = Depends(get_db)) -> None:
    if not await is_kb_module_enabled(db):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Модуль «База знаний» отключён администратором в настройках системы.",
        )


async def require_contacts_module_enabled(db: AsyncSession = Depends(get_db)) -> None:
    if not await is_contacts_module_enabled(db):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Модуль «Контакты» отключён администратором в настройках системы.",
        )


async def require_duty_access(current_user: User = Depends(get_current_user)) -> User:
    """Доступ к модулю «Дежурства»: Администратор, Руководитель или сотрудник с is_duty_eligible=True."""
    is_manager = current_user.role is not None and current_user.role.code == RoleCode.MANAGER
    if not (current_user.is_admin or is_manager or current_user.is_duty_eligible):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Доступ к разделу «Дежурства» разрешен только допущенным сотрудникам, руководителям и администраторам.",
        )
    return current_user


def require_permission(permission: PermissionCode) -> Callable[..., User]:
    """Фабрика FastAPI-зависимостей для проверки конкретного права доступа (RBAC)."""
    async def _checker(current_user: User = Depends(get_current_user)) -> User:
        ensure_permission(current_user, permission)
        return current_user
    return _checker
