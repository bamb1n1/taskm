"""
Централизованная конфигурация приложения через переменные окружения.
Рассчитана на запуск в Docker-контейнере внутри изолированной корпоративной сети.
"""
from __future__ import annotations

from functools import lru_cache
from pathlib import Path
from typing import Literal

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Параметры конфигурации Backend."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    # Общие параметры приложения
    app_name: str = "Корпоративный таск-менеджер"
    app_version: str = "2.0.1"
    debug: bool = False
    enable_docs: bool = False
    api_v1_prefix: str = "/api/v1"

    # База данных MySQL 8 (async driver aiomysql)
    database_url: str = Field(
        default="mysql+aiomysql://taskuser:taskpass@mysql:3306/taskmanager?charset=utf8mb4",
        description="Асинхронный DSN подключения к MySQL 8",
    )
    db_pool_size: int = 10
    db_max_overflow: int = 20
    db_echo: bool = False

    # Безопасность и JWT
    jwt_secret_key: str = Field(
        default="CHANGE_ME_IN_PRODUCTION_USE_64_RANDOM_CHARS",
        min_length=16,
        description="Секретный ключ подписи JWT (обязательно переопределить в .env)",
    )
    jwt_algorithm: str = "HS256"
    jwt_access_token_expire_minutes: int = 480  # 8 часов (рабочий день)

    # Параметры HTTP-only cookie для JWT
    auth_cookie_name: str = "tm_access_token"
    auth_cookie_secure: bool = False  # True при работе за HTTPS (Nginx TLS)
    auth_cookie_samesite: Literal["lax", "strict", "none"] = "lax"
    auth_cookie_domain: str | None = None

    # Политика паролей
    min_password_length: int = 8

    # Хранилище вложений (примонтированный Docker volume)
    attachments_dir: Path = Path("/data/attachments")
    max_attachment_size_bytes: int = 50 * 1024 * 1024  # 50 МБ на один файл
    attachments_max_total_mb: int = 10240  # 10 ГБ общая квота хранилища
    allow_db_reset: bool = False  # Защита очистки БД в продакшене

    # CORS (для локальной разработки Vite; в проде фронтенд раздается за тем же Nginx)
    cors_origins: list[str] = Field(
        default_factory=lambda: ["http://localhost:5173", "http://127.0.0.1:5173"]
    )

    @field_validator("cors_origins", mode="before")
    @classmethod
    def parse_cors_origins(cls, value: object) -> object:
        """Поддержка задания CORS_ORIGINS через запятую в .env."""
        if isinstance(value, str) and not value.startswith("["):
            return [origin.strip() for origin in value.split(",") if origin.strip()]
        return value


@lru_cache
def get_settings() -> Settings:
    """Возвращает кешированный экземпляр настроек."""
    return Settings()


settings = get_settings()
