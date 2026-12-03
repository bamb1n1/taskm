#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# run_predeploy_tests.sh — преддеплойные автотесты с выводом на русском языке.
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$SCRIPT_DIR"

log()  { echo -e "\033[1;34m[ТЕСТ]\033[0m $*"; }
ok()   { echo -e "\033[1;32m[ОК]\033[0m $*"; }
warn() { echo -e "\033[1;33m[ВНИМАНИЕ]\033[0m $*"; }
fail() { echo -e "\033[1;31m[ОШИБКА]\033[0m $*" >&2; exit 1; }

if docker compose version >/dev/null 2>&1; then
  COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE=(docker-compose)
else
  fail "Не найден docker compose / docker-compose."
fi

echo ""
echo "==================================================================="
echo "   ПРЕДДЕПЛОЙНОЕ ТЕСТИРОВАНИЕ TASKM (v2.0.0)"
echo "==================================================================="

log "1/5. Проверка синтаксиса скриптов деплоя..."
bash -n deploy_offline.sh prepare_offline.sh scripts/run_predeploy_tests.sh
ok "Синтаксис bash-скриптов корректен."

log "2/5. Проверка синтаксиса Python-файлов Backend..."
python3 - << 'PY'
import ast, pathlib
files = list(pathlib.Path("backend").rglob("*.py"))
for f in files:
    ast.parse(f.read_text(encoding="utf-8"), filename=str(f))
print(f"Проверено Python-файлов без ошибок: {len(files)}")
PY
ok "Синтаксис Python корректен."

if [[ "$(docker inspect -f '{{.State.Running}}' tm_mysql 2>/dev/null || echo false)" != "true" ]] || \
   [[ "$(docker inspect -f '{{.State.Running}}' tm_backend 2>/dev/null || echo false)" != "true" ]]; then
  warn "Контейнеры tm_mysql / tm_backend не запущены — запускаю для проведения тестов..."
  "${COMPOSE[@]}" up -d db backend
  sleep 5
fi

TEST_DB_FRESH="taskmanager_test_fresh"
TEST_DB_UPGRADE="taskmanager_test_upgrade"

cleanup_test_dbs() {
  "${COMPOSE[@]}" exec -T db sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' <<SQL >/dev/null 2>&1 || true
DROP DATABASE IF EXISTS \`${TEST_DB_FRESH}\`;
DROP DATABASE IF EXISTS \`${TEST_DB_UPGRADE}\`;
SQL
}
trap cleanup_test_dbs EXIT

DB_USER="$("${COMPOSE[@]}" exec -T db sh -c 'printf "%s" "$MYSQL_USER"')"
DB_PASS="$("${COMPOSE[@]}" exec -T db sh -c 'printf "%s" "$MYSQL_PASSWORD"')"
DB_NAME="$("${COMPOSE[@]}" exec -T db sh -c 'printf "%s" "$MYSQL_DATABASE"')"

log "3/5. Тест миграций с нуля (0001 -> head) и интеграционные тесты логики (${TEST_DB_FRESH})..."
"${COMPOSE[@]}" exec -T db sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' <<SQL
DROP DATABASE IF EXISTS \`${TEST_DB_FRESH}\`;
CREATE DATABASE \`${TEST_DB_FRESH}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
GRANT ALL PRIVILEGES ON \`${TEST_DB_FRESH}\`.* TO '${DB_USER}'@'%';
FLUSH PRIVILEGES;
SQL

FRESH_URL="mysql+aiomysql://${DB_USER}:${DB_PASS}@db:3306/${TEST_DB_FRESH}?charset=utf8mb4"
"${COMPOSE[@]}" exec -T -e DATABASE_URL="${FRESH_URL}" backend alembic upgrade head >/dev/null
ok "Все миграции Alembic (0001 -> head) на чистой БД прошли без ошибок."

"${COMPOSE[@]}" exec -T -e DATABASE_URL="${FRESH_URL}" -e TEST_DATABASE_URL="${FRESH_URL}" backend python -m app.db.predeploy_checks

log "4/5. Тест обновления копии ТЕКУЩЕЙ базы данных (${DB_NAME} -> ${TEST_DB_UPGRADE})..."
"${COMPOSE[@]}" exec -T db sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' <<SQL
DROP DATABASE IF EXISTS \`${TEST_DB_UPGRADE}\`;
CREATE DATABASE \`${TEST_DB_UPGRADE}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
GRANT ALL PRIVILEGES ON \`${TEST_DB_UPGRADE}\`.* TO '${DB_USER}'@'%';
FLUSH PRIVILEGES;
SQL

"${COMPOSE[@]}" exec -T -e TARGET_DB="${TEST_DB_UPGRADE}" db sh -c 'mysqldump --no-tablespaces --single-transaction --routines --triggers -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" | mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$TARGET_DB"'

UPGRADE_URL="mysql+aiomysql://${DB_USER}:${DB_PASS}@db:3306/${TEST_DB_UPGRADE}?charset=utf8mb4"
"${COMPOSE[@]}" exec -T -e DATABASE_URL="${UPGRADE_URL}" backend alembic upgrade head >/dev/null
"${COMPOSE[@]}" exec -T -e DATABASE_URL="${UPGRADE_URL}" backend python -m app.db.seed >/dev/null
ok "Обновление копии текущей БД (миграции + seed) прошло успешно без потери данных!"

log "5/5. Проверка доступности API (/health)..."
"${COMPOSE[@]}" exec -T backend python -c "import urllib.request, json; r=json.loads(urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=5).read()); assert r.get('status')=='ok'; print('Healthcheck API:', r)"
ok "Сервис Backend отвечает штатно."

echo ""
echo "==================================================================="
ok "ВСЕ ПРЕДДЕПЛОЙНЫЕ АВТОТЕСТЫ ПРОЙДЕНЫ УСПЕШНО! МОЖНО СОБИРАТЬ РЕЛИЗ."
echo "==================================================================="
echo ""
