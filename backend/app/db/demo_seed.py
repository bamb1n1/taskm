"""
Минимальное демонстрационное заполнение БД для первичного деплоя и оценки работы системы.

Режимы запуска:
    python -m app.db.demo_seed --check-empty   # Код 0 если БД пуста, код 1 если уже есть данные
    python -m app.db.demo_seed                 # Заполняет минимальные тестовые данные (если БД пуста)
"""
from __future__ import annotations

import asyncio
import logging
import os
import sys
from datetime import date, datetime, timedelta, timezone

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.db.models import (
    Contact,
    DutyState,
    KbEditPolicy,
    KbPage,
    KbPageRevision,
    RecurringScheduleType,
    RecurringTaskRule,
    Role,
    RoleCode,
    SystemStatusCode,
    Tag,
    Task,
    TaskChecklistItem,
    TaskComment,
    TaskPriority,
    TaskStatus,
    TaskType,
    User,
)
from app.services.recurring_service import calculate_next_run_at

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
logger = logging.getLogger("db.demo_seed")


async def is_workspace_empty(session: AsyncSession) -> bool:
    counts = [
        (await session.execute(select(func.count(Task.id)))).scalar_one(),
        (await session.execute(select(func.count(KbPage.id)))).scalar_one(),
        (await session.execute(select(func.count(Contact.id)))).scalar_one(),
        (await session.execute(select(func.count(RecurringTaskRule.id)))).scalar_one(),
    ]
    return sum(counts) == 0


async def seed_demo_data(session: AsyncSession) -> bool:
    if not await is_workspace_empty(session):
        logger.info("Рабочая БД не пуста — демо-заполнение пропущено.")
        return False

    admin = (
        await session.execute(
            select(User).join(Role, User.role_id == Role.id).where(Role.code == RoleCode.ADMIN).limit(1)
        )
    ).scalar_one_or_none()
    if admin is None:
        logger.error("Администратор не найден. Сначала выполните python -m app.db.seed.")
        return False

    statuses = {
        s.code: s
        for s in (await session.execute(select(TaskStatus))).scalars().all()
        if s.code
    }
    task_types = list((await session.execute(select(TaskType).order_by(TaskType.id.asc()))).scalars().all())
    if not task_types or SystemStatusCode.NEW.value not in statuses:
        logger.error("Базовые статусы или типы задач не найдены.")
        return False

    tech_type = task_types[0]
    org_type = task_types[1] if len(task_types) > 1 else task_types[0]
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    today = date.today()

    tag_urgent = Tag(name="Срочно", color_hex="#DC2626")
    tag_net = Tag(name="Сеть", color_hex="#2563EB")
    tag_reg = Tag(name="Регламент", color_hex="#059669")
    session.add_all([tag_urgent, tag_net, tag_reg])
    await session.flush()

    admin.is_duty_eligible = True
    duty_state = await session.get(DutyState, 1)
    if duty_state is None:
        session.add(DutyState(id=1, current_user_id=admin.id, shift_started_at=now))
    else:
        duty_state.current_user_id = admin.id
        duty_state.shift_started_at = now

    t1 = Task(
        title="Проверить резервное копирование баз данных",
        description="<p>Убедиться, что ночной дамп БД создан без ошибок и скопирован в хранилище.</p>",
        author_id=admin.id,
        assignee_id=admin.id,
        is_duty_task=True,
        priority=TaskPriority.HIGH,
        task_type_id=tech_type.id,
        status_id=statuses[SystemStatusCode.NEW.value].id,
        deadline=today + timedelta(days=2),
        board_order=10,
        tags=[tag_net, tag_reg],
    )
    t2 = Task(
        title="Обновить регламент передачи дежурства",
        description="<p>Актуализировать пункты чек-листа и проверить список контактов ответственных лиц.</p>",
        author_id=admin.id,
        assignee_id=admin.id,
        is_duty_task=False,
        priority=TaskPriority.MEDIUM,
        task_type_id=org_type.id,
        status_id=statuses.get(SystemStatusCode.IN_PROGRESS.value, statuses[SystemStatusCode.NEW.value]).id,
        deadline=today + timedelta(days=4),
        board_order=10,
        tags=[tag_reg],
    )
    t3 = Task(
        title="Первичная проверка работы таск-менеджера",
        description="<p>Демонстрационная завершённая задача для проверки аналитики и закрытой колонки.</p>",
        author_id=admin.id,
        assignee_id=admin.id,
        is_duty_task=False,
        priority=TaskPriority.LOW,
        task_type_id=tech_type.id,
        status_id=statuses.get(SystemStatusCode.CLOSED.value, statuses[SystemStatusCode.NEW.value]).id,
        deadline=today,
        board_order=10,
        closed_at=now,
        closed_by_id=admin.id,
        tags=[tag_urgent],
    )
    session.add_all([t1, t2, t3])
    await session.flush()

    session.add_all([
        TaskChecklistItem(task_id=t1.id, title="Проверить размер последнего дампа SQL", is_completed=True, completed_by_id=admin.id, completed_at=now, position=10),
        TaskChecklistItem(task_id=t1.id, title="Сверить свободное место на диске", is_completed=False, position=20),
        TaskComment(task_id=t2.id, author_id=admin.id, body="Пример комментария. После знакомства можно очистить тестовую базу в «Настройки → Общие»."),
    ])

    next_run = calculate_next_run_at(
        schedule_type=RecurringScheduleType.WEEKLY,
        days_of_week=[0],
        after_dt=now,
    )
    session.add(
        RecurringTaskRule(
            title="Еженедельный аудит журналов безопасности",
            description="<p>Автоматически создаваемая задача по понедельникам для текущего дежурного.</p>",
            task_type_id=tech_type.id,
            priority=TaskPriority.MEDIUM,
            assignee_id=admin.id,
            assign_to_current_duty=True,
            column_id=statuses[SystemStatusCode.NEW.value].id,
            tags=[tag_reg.id],
            checklist_template=["Проверить ошибки авторизации", "Проверить статус резервных каналов"],
            schedule_type=RecurringScheduleType.WEEKLY,
            interval_value=1,
            days_of_week=[0],
            day_of_month=None,
            deadline_offset_days=2,
            is_active=True,
            next_run_at=next_run,
            created_by_id=admin.id,
        )
    )

    kb_root = KbPage(
        parent_id=None,
        title="Регламенты и инструкции",
        color_hex="#2563EB",
        content="<h2>Добро пожаловать в Базу знаний</h2><p>Здесь команда хранит инструкции, схемы и регламенты. Разделы можно выделять цветом из 7 вариантов и ограничивать редактирование.</p>",
        position=10,
        edit_policy=KbEditPolicy.ALL,
        created_by_id=admin.id,
        updated_by_id=admin.id,
    )
    session.add(kb_root)
    await session.flush()

    kb_child1 = KbPage(
        parent_id=kb_root.id,
        title="Быстрый старт работы в системе",
        color_hex="#059669",
        content="<ul><li><strong>Канбан-доска</strong> — перетаскивайте задачи между колонками.</li><li><strong>Повторяющиеся задачи</strong> — настраивайте регулярные проверки по дням.</li><li><strong>Очистка демо-данных</strong> — раздел «Настройки → Общие → Очистить базу».</li></ul>",
        position=10,
        edit_policy=KbEditPolicy.ALL,
        created_by_id=admin.id,
        updated_by_id=admin.id,
    )
    kb_child2 = KbPage(
        parent_id=kb_root.id,
        title="Порядок передачи дежурства",
        color_hex="#D97706",
        content="<p>Перед сдачей смены отметьте все пункты чек-листа. Неотмеченные пункты подсвечиваются красным для привлечения внимания принимающего сотрудника.</p>",
        position=20,
        edit_policy=KbEditPolicy.PRIVILEGED,
        created_by_id=admin.id,
        updated_by_id=admin.id,
    )
    session.add_all([kb_child1, kb_child2])
    await session.flush()

    session.add_all([
        KbPageRevision(page_id=kb_root.id, edited_by_id=admin.id, edited_at=now),
        KbPageRevision(page_id=kb_child1.id, edited_by_id=admin.id, edited_at=now),
        KbPageRevision(page_id=kb_child2.id, edited_by_id=admin.id, edited_at=now),
    ])

    session.add_all([
        Contact(
            full_name="Иванов И.И.",
            phones=["+7 (495) 100-10-01", "доб. 101"],
            organization="Головной офис",
            department="Отдел информационной безопасности",
            created_by_id=admin.id,
        ),
        Contact(
            full_name="Петров П.П.",
            phones=["+7 (495) 100-10-02"],
            organization="Головной офис",
            department="Сектор сетевой инфраструктуры",
            created_by_id=admin.id,
        ),
        Contact(
            full_name="Дежурная служба провайдера",
            phones=["8-800-555-00-01", "+7 (495) 200-20-20"],
            organization="Оператор связи",
            department="Техническая поддержка 24/7",
            created_by_id=admin.id,
        ),
    ])

    logger.info("Минимальные тестовые данные успешно загружены в БД.")
    return True


async def _run(check_empty_only: bool) -> int:
    database_url = os.getenv(
        "DATABASE_URL",
        "mysql+aiomysql://taskuser:taskpass@localhost:3306/taskmanager?charset=utf8mb4",
    )
    engine = create_async_engine(database_url, echo=False, pool_pre_ping=True)
    session_factory = async_sessionmaker(engine, expire_on_commit=False)
    try:
        async with session_factory() as session:
            if check_empty_only:
                return 0 if await is_workspace_empty(session) else 1
            async with session.begin():
                await seed_demo_data(session)
            return 0
    finally:
        await engine.dispose()


def main() -> None:
    check_empty = "--check-empty" in sys.argv
    try:
        sys.exit(asyncio.run(_run(check_empty)))
    except Exception:
        logger.exception("Ошибка выполнения demo_seed")
        sys.exit(2)


if __name__ == "__main__":
    main()
