"""
Эндпоинты аутентификации:
- POST /auth/login — вход по логину и паролю (JWT в HTTP-only cookie + Bearer в ответе)
- POST /auth/logout — выход (очистка cookie)
- GET  /auth/me — профиль текущего пользователя и его эффективные права
- POST /auth/change-password — самостоятельная смена пароля
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.core.security import clear_auth_cookie, set_auth_cookie
from app.db.models import User
from app.db.session import get_db
from app.schemas.auth import ChangeOwnPasswordIn, CurrentUserOut, LoginIn, TokenOut
from app.services import auth_user_service
from app.services.audit_service import log_audit

router = APIRouter(prefix="/auth", tags=["Аутентификация"])


@router.post("/login", response_model=TokenOut, summary="Вход в систему по логину и паролю")
async def login(
    payload: LoginIn,
    request: Request,
    response: Response,
    db: AsyncSession = Depends(get_db),
) -> TokenOut:
    ip = request.headers.get("x-real-ip") or (request.client.host if request.client else None)
    try:
        result = await auth_user_service.authenticate_user(db, payload)
    except HTTPException:
        await log_audit(db, action="auth.login_failed", actor_username=payload.username, ip_address=ip, commit=True)
        raise
    await log_audit(db, action="auth.login_success", actor_id=result.user.id, actor_username=result.user.username, ip_address=ip, commit=True)
    set_auth_cookie(response, result.access_token, max_age=result.expires_in)
    return result


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT, summary="Выход из системы")
async def logout(response: Response) -> None:
    clear_auth_cookie(response)


@router.get("/me", response_model=CurrentUserOut, summary="Профиль и права текущего пользователя")
async def get_me(
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CurrentUserOut:
    is_duty = await auth_user_service.is_user_current_duty(db, current_user.id)
    return auth_user_service.build_current_user_out(current_user, is_current_duty=is_duty)


@router.post("/change-password", response_model=TokenOut, summary="Смена собственного пароля")
async def change_password(
    payload: ChangeOwnPasswordIn,
    request: Request,
    response: Response,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TokenOut:
    ip = request.headers.get("x-real-ip") or (request.client.host if request.client else None)
    result = await auth_user_service.change_own_password(db, current_user, payload)
    await log_audit(db, action="auth.change_password", actor=current_user, ip_address=ip, commit=True)
    set_auth_cookie(response, result.access_token, max_age=result.expires_in)
    return result
