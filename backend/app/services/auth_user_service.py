"""
Бизнес-логика аутентификации, управления пользователями и настройки RBAC
(матрицы прав ролей и индивидуальных переопределений).
"""
from __future__ import annotations

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.rbac import load_user_with_rbac
from app.services.app_settings_service import is_duty_module_enabled
from app.core.security import (
    create_access_token,
    hash_password,
    needs_password_rehash,
    utc_now_naive,
    verify_password,
)
from app.db.models import (
    DutyHandover,
    DutyState,
    KbPage,
    KbPageRevision,
    Permission,
    RecurringTaskRule,
    PermissionCode,
    Role,
    RoleCode,
    RolePermission,
    Task,
    TaskAttachment,
    TaskComment,
    User,
    UserPermissionOverride,
)
from app.schemas.auth import (
    AdminCreateUserIn,
    AdminResetPasswordIn,
    AdminUpdateUserIn,
    ChangeOwnPasswordIn,
    CurrentUserOut,
    LoginIn,
    RoleOut,
    RolePermissionItem,
    RolePermissionsMatrixOut,
    RolePermissionsUpdateIn,
    TokenOut,
    UserDeleteResultOut,
    UserPermissionDetailOut,
    UserPermissionOverridesUpdateIn,
    UserPermissionsOut,
)


def build_current_user_out(user: User, is_current_duty: bool = False) -> CurrentUserOut:
    """Собирает DTO текущего пользователя вместе с вычисленными эффективными правами."""
    effective = sorted(user.resolve_effective_permissions(), key=lambda p: p.value)
    return CurrentUserOut(
        id=user.id,
        username=user.username,
        full_name=user.full_name,
        role=RoleOut.model_validate(user.role),
        is_active=user.is_active,
        is_duty_eligible=user.is_duty_eligible,
        must_change_password=user.must_change_password,
        password_changed_at=user.password_changed_at,
        created_at=user.created_at,
        updated_at=user.updated_at,
        effective_permissions=effective,
        is_current_duty=is_current_duty,
    )


async def is_user_current_duty(db: AsyncSession, user_id: int) -> bool:
    if not await is_duty_module_enabled(db):
        return False
    state = await db.get(DutyState, 1)
    return bool(state is not None and state.current_user_id == user_id)


async def authenticate_user(db: AsyncSession, payload: LoginIn) -> TokenOut:
    """Проверяет логин и пароль (Argon2id) и выпускает JWT-токен."""
    stmt = (
        select(User)
        .where(User.username == payload.username)
        .options(
            selectinload(User.role)
            .selectinload(Role.role_permissions)
            .selectinload(RolePermission.permission),
            selectinload(User.permission_overrides).selectinload(
                UserPermissionOverride.permission
            ),
        )
    )
    user = (await db.execute(stmt)).scalar_one_or_none()
    if user is None or not verify_password(payload.password, user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Неверный логин или пароль.",
        )
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Учетная запись отключена. Обратитесь к Администратору.",
        )

    # Плавное обновление параметров Argon2id при необходимости
    if needs_password_rehash(user.password_hash):
        user.password_hash = hash_password(payload.password)
        await db.commit()

    token, expires_in = create_access_token(
        user_id=user.id,
        username=user.username,
        role_code=user.role.code.value,
    )
    is_duty = await is_user_current_duty(db, user.id)
    return TokenOut(
        access_token=token,
        expires_in=expires_in,
        user=build_current_user_out(user, is_current_duty=is_duty),
    )


async def change_own_password(
    db: AsyncSession,
    current_user: User,
    payload: ChangeOwnPasswordIn,
) -> TokenOut:
    """
    Смена собственного пароля пользователем.
    Отзывает старые сессии через password_changed_at и сразу выдает свежий токен.
    """
    if not verify_password(payload.current_password, current_user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текущий пароль указан неверно.",
        )
    if payload.current_password == payload.new_password:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Новый пароль должен отличаться от текущего.",
        )
    current_user.password_hash = hash_password(payload.new_password)
    current_user.must_change_password = False
    current_user.password_changed_at = utc_now_naive()
    await db.commit()

    refreshed = await load_user_with_rbac(db, current_user.id)
    assert refreshed is not None
    token, expires_in = create_access_token(
        user_id=refreshed.id,
        username=refreshed.username,
        role_code=refreshed.role.code.value,
    )
    is_duty = await is_user_current_duty(db, refreshed.id)
    return TokenOut(
        access_token=token,
        expires_in=expires_in,
        user=build_current_user_out(refreshed, is_current_duty=is_duty),
    )


# =============================================================================
# Управление пользователями (Администратор)
# =============================================================================
async def _count_other_active_admins(db: AsyncSession, exclude_user_id: int) -> int:
    """Подсчитывает активных администраторов, кроме указанного пользователя."""
    stmt = (
        select(func.count(User.id))
        .join(Role, User.role_id == Role.id)
        .where(
            Role.code == RoleCode.ADMIN,
            User.is_active.is_(True),
            User.id != exclude_user_id,
        )
    )
    return (await db.execute(stmt)).scalar_one()


async def list_users(
    db: AsyncSession,
    include_inactive: bool = True,
    role_code: RoleCode | None = None,
    q: str | None = None,
) -> list[User]:
    """Возвращает список пользователей с предзагруженной ролью."""
    stmt = select(User).options(selectinload(User.role)).order_by(User.full_name.asc())
    if not include_inactive:
        stmt = stmt.where(User.is_active.is_(True))
    if role_code is not None:
        stmt = stmt.join(Role, User.role_id == Role.id).where(Role.code == role_code)
    if q:
        pattern = f"%{q.strip()}%"
        stmt = stmt.where(User.username.ilike(pattern) | User.full_name.ilike(pattern))
    return list((await db.execute(stmt)).scalars().all())


async def create_user_by_admin(db: AsyncSession, payload: AdminCreateUserIn) -> User:
    """Создает нового пользователя (доступно только Администратору)."""
    existing = (
        await db.execute(select(User).where(User.username == payload.username))
    ).scalar_one_or_none()
    if existing is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Пользователь с логином '{payload.username}' уже существует.",
        )
    role = (
        await db.execute(select(Role).where(Role.code == payload.role_code))
    ).scalar_one_or_none()
    if role is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Роль '{payload.role_code}' не найдена в системе.",
        )
    user = User(
        username=payload.username,
        full_name=payload.full_name.strip(),
        password_hash=hash_password(payload.password),
        role_id=role.id,
        is_active=True,
        is_duty_eligible=payload.is_duty_eligible,
        must_change_password=payload.must_change_password,
        password_changed_at=utc_now_naive(),
    )
    db.add(user)
    await db.commit()
    created = await load_user_with_rbac(db, user.id)
    assert created is not None
    return created


async def update_user_by_admin(
    db: AsyncSession,
    user_id: int,
    payload: AdminUpdateUserIn,
    actor: User,
) -> User:
    """Изменяет ФИО, роль или статус активности пользователя."""
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")

    # Защита от потери последнего активного администратора
    is_losing_admin = user.is_admin and (
        (payload.role_code is not None and payload.role_code != RoleCode.ADMIN)
        or (payload.is_active is False)
    )
    if is_losing_admin:
        if user.id == actor.id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя деактивировать собственный аккаунт или снять с себя роль Администратора.",
            )
        if await _count_other_active_admins(db, exclude_user_id=user.id) == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="В системе должен оставаться хотя бы один активный Администратор.",
            )

    if payload.full_name is not None:
        user.full_name = payload.full_name.strip()
    if payload.role_code is not None and payload.role_code != user.role.code:
        new_role = (
            await db.execute(select(Role).where(Role.code == payload.role_code))
        ).scalar_one_or_none()
        if new_role is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Роль не найдена.")
        user.role_id = new_role.id
    if (payload.is_active is False or payload.is_duty_eligible is False) and await is_user_current_duty(db, user.id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя отключить аккаунт или снять допуск к дежурству у текущего активного дежурного. Сначала переключите дежурного.",
        )
    if payload.is_active is not None:
        user.is_active = payload.is_active
    if payload.is_duty_eligible is not None:
        user.is_duty_eligible = payload.is_duty_eligible
    await db.commit()
    updated = await load_user_with_rbac(db, user.id)
    assert updated is not None
    return updated


async def delete_user_by_admin(
    db: AsyncSession,
    user_id: int,
    actor: User,
) -> UserDeleteResultOut:
    """
    Удаляет пользователя:
    - Запрещает удалять самого себя или последнего активного администратора.
    - Если на пользователя ссылаются задачи, комментарии или вложения —
      выполняет безопасную деактивацию (is_active=False) для сохранения истории.
    - Если ссылок нет — полностью удаляет запись из БД.
    """
    if user_id == actor.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя удалить собственную учетную запись.",
        )
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    if user.is_admin and await _count_other_active_admins(db, exclude_user_id=user.id) == 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя удалить единственного активного Администратора.",
        )
    if await is_user_current_duty(db, user.id):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя удалить или деактивировать текущего активного дежурного. Сначала переключите дежурного.",
        )

    # Проверяем наличие связанных сущностей с ограничением ON DELETE RESTRICT
    tasks_cnt = (
        await db.execute(
            select(func.count(Task.id)).where(
                (Task.author_id == user_id) | (Task.assignee_id == user_id)
            )
        )
    ).scalar_one()
    comments_cnt = (
        await db.execute(select(func.count(TaskComment.id)).where(TaskComment.author_id == user_id))
    ).scalar_one()
    attachments_cnt = (
        await db.execute(
            select(func.count(TaskAttachment.id)).where(TaskAttachment.uploaded_by_id == user_id)
        )
    ).scalar_one()
    duty_cnt = (
        await db.execute(
            select(func.count(DutyHandover.id)).where(
                (DutyHandover.from_user_id == user_id) | (DutyHandover.to_user_id == user_id)
            )
        )
    ).scalar_one()
    recurring_cnt = (
        await db.execute(
            select(func.count(RecurringTaskRule.id)).where(RecurringTaskRule.created_by_id == user_id)
        )
    ).scalar_one()
    kb_cnt = (
        await db.execute(
            select(func.count(KbPage.id)).where(
                (KbPage.created_by_id == user_id) | (KbPage.updated_by_id == user_id)
            )
        )
    ).scalar_one()
    kb_rev_cnt = (
        await db.execute(
            select(func.count(KbPageRevision.id)).where(KbPageRevision.edited_by_id == user_id)
        )
    ).scalar_one()

    if (
        tasks_cnt > 0
        or comments_cnt > 0
        or attachments_cnt > 0
        or duty_cnt > 0
        or recurring_cnt > 0
        or kb_cnt > 0
        or kb_rev_cnt > 0
    ):
        user.is_active = False
        user.password_changed_at = utc_now_naive()
        await db.commit()
        return UserDeleteResultOut(
            user_id=user_id,
            action="deactivated",
            message=(
                "Учетная запись деактивирована (физическое удаление невозможно, "
                "так как за пользователем закреплены задачи, комментарии, вложения, дежурства, правила или база знаний)."
            ),
        )

    await db.delete(user)
    await db.commit()
    return UserDeleteResultOut(
        user_id=user_id,
        action="deleted",
        message="Учетная запись пользователя полностью удалена.",
    )


async def reset_user_password_by_admin(
    db: AsyncSession,
    user_id: int,
    payload: AdminResetPasswordIn,
) -> User:
    """Сбрасывает пароль любому пользователю и отзывает его активные JWT-токены."""
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    user.password_hash = hash_password(payload.new_password)
    user.must_change_password = payload.must_change_password
    user.password_changed_at = utc_now_naive()
    await db.commit()
    refreshed = await load_user_with_rbac(db, user.id)
    assert refreshed is not None
    return refreshed


# =============================================================================
# Управление RBAC-матрицей групп и индивидуальными правами (Администратор)
# =============================================================================
async def get_rbac_matrix(db: AsyncSession) -> list[RolePermissionsMatrixOut]:
    """Возвращает полную матрицу прав по всем ролям."""
    permissions = list(
        (await db.execute(select(Permission).order_by(Permission.id.asc()))).scalars().all()
    )
    roles = list(
        (
            await db.execute(
                select(Role)
                .options(selectinload(Role.role_permissions).selectinload(RolePermission.permission))
                .order_by(Role.id.asc())
                .execution_options(populate_existing=True)
            )
        )
        .scalars()
        .all()
    )
    matrix: list[RolePermissionsMatrixOut] = []
    for role in roles:
        rp_map = {rp.permission.code: rp.is_granted for rp in role.role_permissions}
        items = [
            RolePermissionItem(
                permission_code=perm.code,
                permission_name=perm.name,
                description=perm.description,
                is_granted=True if role.code == RoleCode.ADMIN else rp_map.get(perm.code, False),
            )
            for perm in permissions
        ]
        matrix.append(RolePermissionsMatrixOut(role=RoleOut.model_validate(role), permissions=items))
    return matrix


async def update_role_permissions(
    db: AsyncSession,
    role_code: RoleCode,
    payload: RolePermissionsUpdateIn,
) -> RolePermissionsMatrixOut:
    """Обновляет права для группы (Руководитель или Пользователь)."""
    if role_code == RoleCode.ADMIN:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Роль «Администратор» всегда имеет полный доступ и не подлежит ограничению.",
        )
    role = (
        await db.execute(
            select(Role)
            .where(Role.code == role_code)
            .options(selectinload(Role.role_permissions).selectinload(RolePermission.permission))
        )
    ).scalar_one_or_none()
    if role is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Роль не найдена.")

    all_perms = {
        p.code: p for p in (await db.execute(select(Permission))).scalars().all()
    }
    existing_rp = {rp.permission_id: rp for rp in role.role_permissions}
    for perm_code, is_granted in payload.permissions.items():
        perm = all_perms.get(perm_code)
        if perm is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Неизвестный код права: {perm_code}",
            )
        if perm.id in existing_rp:
            existing_rp[perm.id].is_granted = is_granted
        else:
            db.add(RolePermission(role_id=role.id, permission_id=perm.id, is_granted=is_granted))
    await db.commit()

    matrix = await get_rbac_matrix(db)
    for item in matrix:
        if item.role.code == role_code:
            return item
    raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Роль не найдена.")


async def get_user_permissions_detail(db: AsyncSession, user_id: int) -> UserPermissionsOut:
    """Возвращает права роли, индивидуальные переопределения и итоговые права пользователя."""
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    all_perms = list(
        (await db.execute(select(Permission).order_by(Permission.id.asc()))).scalars().all()
    )
    role_map = {rp.permission.code: rp.is_granted for rp in user.role.role_permissions}
    override_map = {ov.permission.code: ov.is_granted for ov in user.permission_overrides}

    details: list[UserPermissionDetailOut] = []
    for perm in all_perms:
        role_granted = True if user.is_admin else role_map.get(perm.code, False)
        override_granted = None if user.is_admin else override_map.get(perm.code)
        if user.is_admin:
            effective = True
            source = "admin"
        elif override_granted is not None:
            effective = override_granted
            source = "override"
        else:
            effective = role_granted
            source = "role"
        details.append(
            UserPermissionDetailOut(
                permission_code=perm.code,
                permission_name=perm.name,
                description=perm.description,
                role_granted=role_granted,
                override_granted=override_granted,
                effective_granted=effective,
                source=source,  # type: ignore[arg-type]
            )
        )
    return UserPermissionsOut(
        user_id=user.id,
        username=user.username,
        full_name=user.full_name,
        role=RoleOut.model_validate(user.role),
        permissions=details,
    )


async def update_user_permission_overrides(
    db: AsyncSession,
    user_id: int,
    payload: UserPermissionOverridesUpdateIn,
) -> UserPermissionsOut:
    """
    Настраивает индивидуальные переопределения прав конкретного пользователя.
    Передача None для права удаляет переопределение (возврат к праву группы).
    """
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    if user.is_admin:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Для пользователя с ролью «Администратор» индивидуальные ограничения не применяются.",
        )
    all_perms = {
        p.code: p for p in (await db.execute(select(Permission))).scalars().all()
    }
    existing_overrides = {ov.permission_id: ov for ov in user.permission_overrides}
    for perm_code, override_val in payload.overrides.items():
        perm = all_perms.get(perm_code)
        if perm is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Неизвестный код права: {perm_code}",
            )
        existing = existing_overrides.get(perm.id)
        if override_val is None:
            if existing is not None:
                await db.delete(existing)
        else:
            if existing is not None:
                existing.is_granted = override_val
            else:
                db.add(
                    UserPermissionOverride(
                        user_id=user.id,
                        permission_id=perm.id,
                        is_granted=override_val,
                    )
                )
    await db.commit()
    return await get_user_permissions_detail(db, user_id)
