"""Регистрация всех модульных роутеров API версии v1."""
from __future__ import annotations

from fastapi import APIRouter

from app.api.v1 import analytics, app_settings, audit, auth, calendar, contacts, duty, kanban, kb, notifications, recurring, search, task_types, tasks, users

api_router = APIRouter()
api_router.include_router(auth.router)
api_router.include_router(users.router)
api_router.include_router(task_types.router)
api_router.include_router(kanban.router)
api_router.include_router(tasks.router)
api_router.include_router(calendar.router)
api_router.include_router(analytics.router)
api_router.include_router(app_settings.router)
api_router.include_router(duty.router)
api_router.include_router(recurring.router)
api_router.include_router(kb.router)
api_router.include_router(contacts.router)
api_router.include_router(notifications.router)
api_router.include_router(audit.router)
api_router.include_router(search.router)
