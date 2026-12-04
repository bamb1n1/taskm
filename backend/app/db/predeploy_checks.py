"""
Комплексные автотесты Backend и обновления БД перед деплоем (вывод на русском языке).
Запускается на временной тестовой БД (боевую БД не затрагивает!).
"""
from __future__ import annotations

import asyncio
import os
import re
import sys
from datetime import datetime
from pathlib import Path

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.db.demo_seed import is_workspace_empty, seed_demo_data
from app.db.models import (
    RecurringScheduleType,
    RecurringTaskRule,
    Role,
    RoleCode,
    TaskType,
    User,
)
from app.db.seed import run_seed
from app.schemas.auth import AdminCreateUserIn
from app.schemas.contact import ContactCreateIn
from app.schemas.kb import KbPageAccessUpdateIn, KbPageCreateIn, KbPageUpdateIn
from app.api.v1 import analytics as analytics_api, audit as audit_api, duty as duty_api, search as search_api, tasks as tasks_api
from app.db.models import Task, TaskStatus
from app.schemas.duty import DutyChecklistAnswerIn, DutyEmergencySwitchIn, DutyFieldAnswerIn, DutyHandoverAcceptIn, DutyHandoverSubmitIn
from app.services import auth_user_service, contact_service, duty_service, kb_service, recurring_service, task_service
from app.services.file_storage import file_storage
from app.services.app_settings_service import get_all_module_flags, set_module_flags
from app.services.maintenance_service import reset_workspace_data

OK_PREFIX = "\033[1;32m[ОК]\033[0m"
ERR_PREFIX = "\033[1;31m[ОШИБКА]\033[0m"


def check_migrations_static() -> None:
    versions_dir = Path("/app/alembic/versions")
    if not versions_dir.is_dir():
        versions_dir = Path("backend/alembic/versions")
    files = sorted(versions_dir.glob("*.py"))
    assert files, "Не найдено ни одной миграции Alembic!"

    revisions: dict[str, str | None] = {}
    for f in files:
        txt = f.read_text(encoding="utf-8")
        rev_m = re.search(r'revision(?::[^=]+)?\s*=\s*["\']([^"\']+)["\']', txt)
        down_m = re.search(r'down_revision(?::[^=]+)?\s*=\s*(?:["\']([^"\']+)["\']|None)', txt)
        assert rev_m, f"Не найден revision в {f.name}"
        rev_id = rev_m.group(1)
        down_id = down_m.group(1) if down_m and down_m.group(1) else None
        assert len(rev_id) <= 32, f"Revision ID '{rev_id}' длиннее 32 символов (сломает MySQL alembic_version)!"
        revisions[rev_id] = down_id

    referenced = {d for d in revisions.values() if d is not None}
    heads = [r for r in revisions if r not in referenced]
    roots = [r for r, d in revisions.items() if d is None]
    assert len(roots) == 1, f"Ожидался 1 корень миграций, найдено: {roots}"
    assert len(heads) == 1, f"Обнаружено разветвление миграций (heads): {heads}"
    print(f"{OK_PREFIX} Целостность цепочки миграций Alembic ({len(revisions)} шт., head={heads[0]}, все ID <= 32 симв.)")


def check_recurring_schedule_math() -> None:
    calc = recurring_service.calculate_next_run_at
    assert calc(schedule_type=RecurringScheduleType.DAILY, after_dt=datetime(2026, 12, 3, 15, 0)) == datetime(2026, 12, 4, 0, 0)
    assert calc(schedule_type=RecurringScheduleType.INTERVAL_DAYS, interval_value=5, after_dt=datetime(2026, 12, 3, 15, 0)) == datetime(2026, 12, 8, 0, 0)
    assert calc(schedule_type=RecurringScheduleType.WEEKLY, days_of_week=[0], after_dt=datetime(2026, 12, 3, 15, 0)) == datetime(2026, 12, 7, 0, 0)
    assert calc(schedule_type=RecurringScheduleType.MONTHLY, day_of_month=31, after_dt=datetime(2026, 2, 1, 12, 0)) == datetime(2026, 2, 28, 0, 0)
    print(f"{OK_PREFIX} Расчёт расписания повторяющихся задач (ежедневно / интервал / недели / конец месяца)")


async def run_db_integration_tests(test_db_url: str) -> None:
    await run_seed(test_db_url)
    engine = create_async_engine(test_db_url, echo=False, pool_pre_ping=True)
    session_factory = async_sessionmaker(engine, expire_on_commit=False)

    try:
        # 1. Идемпотентность seed
        async with session_factory() as db:
            types_before = list((await db.execute(select(TaskType))).scalars().all())
            assert len(types_before) >= 2, "Базовые типы задач не созданы"
            await db.delete(types_before[-1])
            await db.commit()
        await run_seed(test_db_url)
        async with session_factory() as db:
            types_after = list((await db.execute(select(TaskType))).scalars().all())
            assert len(types_after) == len(types_before) - 1, "Удалённый тип задач пересоздался после seed!"
        print(f"{OK_PREFIX} Идемпотентность seed и защита от повторного создания удалённых типов задач")

        # 2. Демо-автозаполнение
        async with session_factory() as db:
            assert await is_workspace_empty(db), "БД должна определяться как пустая до demo_seed"
            assert await seed_demo_data(db) is True
            await db.commit()
            assert not await is_workspace_empty(db), "БД должна стать непустой после demo_seed"
        print(f"{OK_PREFIX} Автозаполнение демо-данными на пустой БД (задачи, база знаний, контакты, дежурный, правило)")

        # 3. Модульные флаги
        async with session_factory() as db:
            flags = await get_all_module_flags(db)
            assert flags["duty_module_enabled"] and flags["kb_module_enabled"] and flags["contacts_module_enabled"]
            updated = await set_module_flags(db, duty_module_enabled=False, kb_module_enabled=True)
            assert updated["duty_module_enabled"] is False
            await set_module_flags(db, duty_module_enabled=True)
        print(f"{OK_PREFIX} Переключатели модулей системы (Дежурства / База знаний / Контакты)")

        # 4. База знаний + безопасное удаление пользователя с KB-страницами
        async with session_factory() as db:
            admin_id = (
                await db.execute(
                    select(User.id).join(Role, User.role_id == Role.id).where(Role.code == RoleCode.ADMIN).limit(1)
                )
            ).scalar_one()
            admin = await auth_user_service.load_user_with_rbac(db, admin_id)
            assert admin is not None

            user_obj = await auth_user_service.create_user_by_admin(
                db,
                AdminCreateUserIn(
                    username="autotest_user",
                    full_name="Тестовый Сотрудник",
                    password="TestPassword123!",
                    role_code=RoleCode.USER,
                    must_change_password=False,
                ),
            )
            user_loaded = await auth_user_service.load_user_with_rbac(db, user_obj.id)
            assert user_loaded is not None

            rejected_rgb = False
            try:
                await kb_service.create_page(
                    db, KbPageCreateIn(title="Тест RGB", color_hex="#123456", content="x"), actor=admin
                )
            except HTTPException as exc:
                rejected_rgb = exc.status_code == 400
            assert rejected_rgb, "Не сработала блокировка произвольного RGB-цвета!"

            p_parent = await kb_service.create_page(
                db, KbPageCreateIn(title="Корень теста", color_hex="#2563EB", content="<p>Текст</p>"), actor=user_loaded
            )
            p_child = await kb_service.create_page(
                db, KbPageCreateIn(title="Подстраница", parent_id=p_parent.id, content="<p>Детали</p>"), actor=admin
            )
            assert p_parent.color_hex == "#2563EB"

            blocked_del = False
            try:
                await kb_service.delete_page(db, p_parent.id, actor=admin)
            except HTTPException as exc:
                blocked_del = exc.status_code == 400
            assert blocked_del, "Разрешено удаление родительской страницы с подстраницами!"

            await kb_service.update_page_access(
                db, p_child.id, KbPageAccessUpdateIn(edit_policy="privileged", allowed_editor_ids=[]), actor=admin
            )
            blocked_edit = False
            try:
                await kb_service.update_page(db, p_child.id, KbPageUpdateIn(title="Взлом"), actor=user_loaded)
            except HTTPException as exc:
                blocked_edit = exc.status_code == 403
            assert blocked_edit, "Обычный пользователь смог отредактировать закрытую страницу!"

            hist = await kb_service.list_page_history(db, p_parent.id)
            assert len(hist) >= 1

            del_res = await auth_user_service.delete_user_by_admin(db, user_loaded.id, actor=admin)
            assert del_res.action == "deactivated", f"Ожидалась деактивация, получено: {del_res.action}"
        print(f"{OK_PREFIX} База знаний (7 цветов, запрет RGB, защита родителя, права, история) и безопасное удаление пользователя")

        # 5. Контакты и ручной запуск повторяющейся задачи
        async with session_factory() as db:
            admin_id = (
                await db.execute(
                    select(User.id).join(Role, User.role_id == Role.id).where(Role.code == RoleCode.ADMIN).limit(1)
                )
            ).scalar_one()
            admin = await auth_user_service.load_user_with_rbac(db, admin_id)
            assert admin is not None
            c = await contact_service.create_contact(
                db,
                ContactCreateIn(
                    full_name="Сидоров С.С.",
                    phones=["+7 900 000-00-01", "доб. 500"],
                    organization="ТестОрг",
                    department="ИТ",
                ),
                actor=admin,
            )
            found = await contact_service.list_contacts(db, q="500")
            assert any(item.id == c.id for item in found), "Поиск контакта по дополнительному номеру не сработал!"

            rule = (await db.execute(select(RecurringTaskRule).limit(1))).scalar_one()
            created_task = await recurring_service.run_rule_now(db, rule.id)
            assert created_task.recurring_rule_id == rule.id
        print(f"{OK_PREFIX} Контакты (несколько номеров + поиск) и ручной запуск повторяющейся задачи")

        # 5.5. Полный цикл передачи дежурств, возврат с проверки, глобальный поиск, аудит, CSV и magic bytes (v2.0.1)
        async with session_factory() as db:
            admin_id = (
                await db.execute(
                    select(User.id).join(Role, User.role_id == Role.id).where(Role.code == RoleCode.ADMIN).limit(1)
                )
            ).scalar_one()
            admin = await auth_user_service.load_user_with_rbac(db, admin_id)
            assert admin is not None
            duty2_obj = await auth_user_service.create_user_by_admin(
                db,
                AdminCreateUserIn(
                    username="autotest_duty2",
                    full_name="Второй Дежурный",
                    password="TestPassword123!",
                    role_code=RoleCode.USER,
                    is_duty_eligible=True,
                    must_change_password=False,
                ),
            )
            duty2 = await auth_user_service.load_user_with_rbac(db, duty2_obj.id)
            assert duty2 is not None

            tpl = await duty_service.get_duty_template(db)
            sub = await duty_service.submit_handover(
                db,
                DutyHandoverSubmitIn(
                    checklist=[DutyChecklistAnswerIn(key=i.key, is_checked=True, note="Ок") for i in tpl.checklist_schema],
                    fields=[DutyFieldAnswerIn(key=f.key, value="Без замечаний УникальныйМаркерДежурства") for f in tpl.fields_schema],
                ),
                actor=admin,
            )
            assert sub.status == "submitted"
            acc = await duty_service.accept_handover(db, sub.id, DutyHandoverAcceptIn(receiver_notes="Смену принял"), actor=duty2)
            assert acc.status == "accepted"
            app = await duty_service.approve_handover(db, sub.id, actor=admin)
            assert app.status == "approved"
            emg = await duty_service.emergency_switch_duty(db, DutyEmergencySwitchIn(to_user_id=admin.id, reason="Тест аварийного переключения"), actor=admin)
            assert emg.status == "approved"

            # Проверка экспорта CSV (дежурства, задачи, аналитика)
            csv_duty = await duty_api.export_handovers_csv(status_filter=None, from_user_id=None, to_user_id=None, date_from=None, date_to=None, _=admin, db=db)
            assert b"\xd0\xa0\xd0\xb0\xd0\xb7\xd1\x80\xd0\xb5\xd1\x88\xd0\xb5\xd0\xbd\xd0\xbe" in csv_duty.body
            csv_tasks = await tasks_api.export_tasks_csv(q=None, assignee_id=None, task_type_id=None, priority=None, tag_ids=None, only_overdue=False, only_duty=False, status_slug=None, include_old_closed=True, _=admin, db=db)
            assert len(csv_tasks.body) > 20
            csv_an = await analytics_api.export_employees_analytics_csv(date_from=None, date_to=None, include_inactive=False, _=admin, db=db)
            assert len(csv_an.body) > 20

            # Проверка глобального поиска (дежурства + защита от пробелов и HTML-тегов)
            empty_search = await search_api.global_search(q="  ", current_user=admin, db=db)
            assert not empty_search.tasks and not empty_search.duty_handovers
            duty_search = await search_api.global_search(q="УникальныйМаркерДежурства", current_user=admin, db=db)
            assert any(h.id == sub.id for h in duty_search.duty_handovers)

            # Проверка возврата задачи с проверки и русифицированного журнала аудита
            in_rev = (await db.execute(select(TaskStatus).where(TaskStatus.code == "in_review"))).scalar_one()
            t_any = (await db.execute(select(Task).limit(1))).scalar_one()
            t_any.status_id = in_rev.id
            await db.commit()
            ret_t = await task_service.return_task_from_review(db, t_any.id, "Доработать автотест", actor=admin)
            assert ret_t.status.code == "in_progress"

            audit_res = await audit_api.list_audit_logs(action="task.return_from_review", actor_username=None, date_from=None, date_to=None, limit=10, offset=0, _=admin, db=db)
            assert audit_res.total >= 1 and audit_res.items[0].action_label == "Возврат задачи с проверки в работу"

            # Проверка magic bytes (блокировка EXE под PDF, разрешение UTF-16 BOM)
            blocked_exe = False
            try:
                file_storage.validate_magic_bytes(".pdf", b"MZ\x90\x00fake")
            except HTTPException:
                blocked_exe = True
            assert blocked_exe, "Не заблокирован EXE с расширением .pdf!"
            file_storage.validate_magic_bytes(".csv", b"\xff\xfeA\x00;\x00B\x00")
        print(f"{OK_PREFIX} Дежурства (сдача/принятие/разрешение/аварийка/CSV), поиск, возврат с проверки, аудит и magic bytes (v2.0.1)")

        # 6. Очистка базы данных (сохранение пользователей)
        async with session_factory() as db:
            users_before = (await db.execute(select(func.count(User.id)))).scalar_one()
            deleted = await reset_workspace_data(db)
            assert deleted["tasks"] > 0 and deleted["kb_pages"] > 0 and deleted["contacts"] > 0
            users_after = (await db.execute(select(func.count(User.id)))).scalar_one()
            assert users_after == users_before, "Очистка базы затронула таблицу пользователей!"
            assert await is_workspace_empty(db), "После очистки БД остались рабочие записи!"
        print(f"{OK_PREFIX} Очистка базы данных (рабочие данные удалены, пользователи и настройки сохранены)")
    finally:
        await engine.dispose()


def main() -> None:
    test_db_url = os.getenv("TEST_DATABASE_URL", "")
    print("=== Запуск автотестов Backend и проверки обновления БД ===")
    try:
        check_migrations_static()
        check_recurring_schedule_math()
        if test_db_url:
            asyncio.run(run_db_integration_tests(test_db_url))
        else:
            print("[ИНФО] TEST_DATABASE_URL не задан — интеграционные тесты БД пропущены.")
        print(f"{OK_PREFIX} Все автотесты Backend успешно пройдены!")
    except Exception as exc:
        print(f"{ERR_PREFIX} Автотест провален: {exc}", file=sys.stderr)
        import traceback
        traceback.print_exc()
        sys.exit(1)


if __name__ == "__main__":
    main()
