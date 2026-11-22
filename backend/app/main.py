"""
Точка входа Backend-приложения FastAPI.
Настраивает жизненный цикл (проверка директории вложений, закрытие пула БД),
CORS, глобальные обработчики ошибок и подключение роутеров API v1.
"""
from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError

from app.api.v1.router import api_router
from app.core.config import settings
from app.db.session import AsyncSessionLocal, engine
from app.services.file_storage import file_storage

logging.basicConfig(
    level=logging.DEBUG if settings.debug else logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger("app.main")


@asynccontextmanager
async def lifespan(_: FastAPI):
    """Инициализация ресурсов при старте и корректное освобождение при остановке."""
    if "CHANGE_ME" in settings.jwt_secret_key or len(settings.jwt_secret_key) < 32:
        raise RuntimeError(
            "Небезопасный JWT_SECRET_KEY: задайте случайную строку длиной не менее 32 символов в .env"
        )
    file_storage.ensure_base_dir()
    logger.info("Хранилище вложений готово: %s", file_storage.base_dir)
    yield
    await engine.dispose()
    logger.info("Пул соединений с MySQL закрыт.")


_docs_enabled = settings.debug or settings.enable_docs

app = FastAPI(
    title=settings.app_name,
    version=settings.app_version,
    docs_url="/api/docs" if _docs_enabled else None,
    redoc_url="/api/redoc" if _docs_enabled else None,
    openapi_url="/api/openapi.json" if _docs_enabled else None,
    lifespan=lifespan,
)

# CORS для локальной разработки фронтенда (Vite); в Docker за Nginx работает same-origin
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(IntegrityError)
async def sqlalchemy_integrity_error_handler(
    _: Request,
    exc: IntegrityError,
) -> JSONResponse:
    """Преобразует необработанные ошибки целостности MySQL в понятный HTTP 409."""
    logger.warning("Ошибка целостности БД: %s", exc.orig)
    return JSONResponse(
        status_code=status.HTTP_409_CONFLICT,
        content={
            "detail": "Конфликт целостности данных (дубликат уникального значения или нарушение связей)."
        },
    )


@app.get("/health", tags=["Система"], summary="Проверка состояния сервиса и БД")
async def healthcheck():
    """Healthcheck для Docker Compose и Nginx."""
    try:
        async with AsyncSessionLocal() as session:
            await session.execute(text("SELECT 1"))
        return {"status": "ok", "database": "connected"}
    except Exception:
        logger.exception("Ошибка healthcheck БД")
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"status": "error", "database": "disconnected"},
        )


app.include_router(api_router, prefix=settings.api_v1_prefix)
