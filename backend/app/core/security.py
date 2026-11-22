"""
Криптографические утилиты:
- Безопасное хеширование и верификация паролей (Argon2id).
- Генерация и декодирование JWT-токенов (поддержка HTTP-only cookie и Bearer).
- Утилиты для работы с UTC-временем в формате MySQL DATETIME.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Any

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError
from argon2.profiles import RFC_9106_LOW_MEMORY
from fastapi import Response
from jwt import InvalidTokenError

from app.core.config import settings

# Идентичные параметры Argon2id, что и в seed.py
_password_hasher = PasswordHasher.from_parameters(RFC_9106_LOW_MEMORY)


def utc_now_naive() -> datetime:
    """
    Возвращает текущее UTC-время без tzinfo и микросекунд
    для точного соответствия MySQL DATETIME.
    """
    return datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0)


def hash_password(plain_password: str) -> str:
    """Хеширует пароль алгоритмом Argon2id."""
    return _password_hasher.hash(plain_password)


def verify_password(plain_password: str, password_hash: str) -> bool:
    """Проверяет соответствие пароля его Argon2id-хешу."""
    try:
        return _password_hasher.verify(password_hash, plain_password)
    except (VerifyMismatchError, VerificationError, InvalidHashError):
        return False


def needs_password_rehash(password_hash: str) -> bool:
    """Проверяет, требуется ли перехеширование пароля с обновленными параметрами."""
    return _password_hasher.check_needs_rehash(password_hash)


def create_access_token(
    user_id: int,
    username: str,
    role_code: str,
    expires_delta: timedelta | None = None,
) -> tuple[str, int]:
    """
    Создает подписанный JWT access-токен.
    Возвращает кортеж (encoded_token, expires_in_seconds).
    """
    now = datetime.now(timezone.utc).replace(microsecond=0)
    delta = expires_delta or timedelta(minutes=settings.jwt_access_token_expire_minutes)
    expire = now + delta
    payload: dict[str, Any] = {
        "sub": str(user_id),
        "username": username,
        "role": role_code,
        "iat": int(now.timestamp()),
        "exp": int(expire.timestamp()),
        "type": "access",
    }
    token = jwt.encode(payload, settings.jwt_secret_key, algorithm=settings.jwt_algorithm)
    return token, int(delta.total_seconds())


def decode_access_token(token: str) -> dict[str, Any]:
    """
    Валидирует подпись и срок действия JWT-токена.
    При любой ошибке выбрасывает jwt.InvalidTokenError.
    """
    payload = jwt.decode(
        token,
        settings.jwt_secret_key,
        algorithms=[settings.jwt_algorithm],
        options={"require": ["sub", "exp", "iat"]},
    )
    if payload.get("type") != "access":
        raise InvalidTokenError("Неверный тип токена")
    return payload


def set_auth_cookie(response: Response, token: str, max_age: int) -> None:
    """Устанавливает JWT в защищенную HTTP-only cookie."""
    response.set_cookie(
        key=settings.auth_cookie_name,
        value=token,
        max_age=max_age,
        httponly=True,
        secure=settings.auth_cookie_secure,
        samesite=settings.auth_cookie_samesite,
        domain=settings.auth_cookie_domain,
        path="/",
    )


def clear_auth_cookie(response: Response) -> None:
    """Удаляет cookie аутентификации при выходе из системы."""
    response.delete_cookie(
        key=settings.auth_cookie_name,
        domain=settings.auth_cookie_domain,
        path="/",
    )
