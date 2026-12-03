#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# deploy_offline.sh — запускается на сервере в изолированной ЛВС (БЕЗ ИНТЕРНЕТА).
# Совместим с docker-compose 1.29 (Compose v1).
# Включает:
#   - Проверку SHA-256 и конфигурации docker-compose.yml / .env
#   - Автоматический бэкап БД перед обновлением
#   - Безопасный тест совместимости обновления (dry-run) на копии текущей БД
#     ДО остановки контейнеров и изменения боевой базы
#   - Предложение минимального демо-заполнения при первичном деплое
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

ARCHIVE_NAME="taskmanager-images.tar"
DRYRUN_DB="taskmanager_upgrade_dryrun"

log()  { echo -e "\033[1;34m[DEPLOY]\033[0m $*"; }
ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
warn() { echo -e "\033[1;33m[WARN]\033[0m $*"; }
fail() { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

cleanup_dryrun_db() {
  if [[ "$(docker inspect -f '{{.State.Running}}' tm_mysql 2>/dev/null || echo false)" == "true" ]]; then
    docker exec -i tm_mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' <<SQL >/dev/null 2>&1 || true
DROP DATABASE IF EXISTS \`${DRYRUN_DB}\`;
SQL
  fi
}
trap cleanup_dryrun_db EXIT

# 1. Проверка Docker и docker-compose (v1.29)
command -v docker >/dev/null 2>&1 || fail "Docker не установлен на целевом сервере."
docker info >/dev/null 2>&1 || fail "Демон Docker не запущен или недостаточно прав (попробуйте через sudo)."
command -v docker-compose >/dev/null 2>&1 || fail "Утилита docker-compose (v1.29) не найдена."

[[ -f "docker-compose.yml" ]] || fail "Файл docker-compose.yml не найден в ${SCRIPT_DIR}."
[[ -f "${ARCHIVE_NAME}" ]]    || fail "Архив образов ${ARCHIVE_NAME} не найден в ${SCRIPT_DIR}."

# 2. Проверка наличия и корректности .env
if [[ ! -f ".env" ]]; then
  if [[ -f ".env.example" ]]; then
    cp .env.example .env
    chmod 600 .env
    warn "Файл .env отсутствовал — создан шаблон из .env.example."
    echo ""
    echo "Перед первым запуском обязательно отредактируйте .env и задайте:"
    echo "  - MYSQL_ROOT_PASSWORD"
    echo "  - MYSQL_PASSWORD"
    echo "  - JWT_SECRET_KEY (случайная строка >= 32 символов, например: openssl rand -hex 32)"
    echo "  - SEED_ADMIN_PASSWORD"
    echo ""
    echo "После редактирования запустите ./deploy_offline.sh повторно."
    exit 1
  else
    fail "Файл .env не найден. Создайте .env на основе .env.example."
  fi
fi

chmod 600 .env
if grep -qE "CHANGE_ME" .env; then
  fail "В файле .env обнаружены незаполненные заглушки 'CHANGE_ME'. Замените все пароли и JWT_SECRET_KEY перед запуском."
fi

# Проверка синтаксиса docker-compose.yml с текущим .env
log "Проверка конфигурации docker-compose.yml и .env..."
docker-compose config -q || fail "Ошибка в docker-compose.yml или .env! Текущая система не затронута."
ok "Конфигурация docker-compose.yml корректна."

# 3. Проверка целостности перенесённых файлов (если есть SHA256SUMS)
if [[ -f "SHA256SUMS" ]] && command -v sha256sum >/dev/null 2>&1; then
  log "Проверка контрольных сумм SHA-256..."
  sha256sum -c SHA256SUMS || fail "Контрольная сумма не совпала! Возможно, архив повреждён при копировании."
  ok "Целостность файлов подтверждена."
fi

# 3.5. Автоматическое резервное копирование БД перед обновлением (если tm_mysql уже запущен)
UPGRADE_MODE="false"
BACKUP_FILE=""
if [[ "$(docker inspect -f '{{.State.Running}}' tm_mysql 2>/dev/null || echo false)" == "true" ]]; then
  UPGRADE_MODE="true"
  BACKUP_FILE="${SCRIPT_DIR}/db_backup_$(date +%F_%H-%M-%S).sql"
  log "Обнаружена действующая установка — создание резервной копии БД перед обновлением: ${BACKUP_FILE}..."
  if docker-compose exec -T db sh -c 'mysqldump --no-tablespaces --single-transaction --routines --triggers -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE"' > "${BACKUP_FILE}" && [[ -s "${BACKUP_FILE}" ]]; then
    chmod 600 "${BACKUP_FILE}"
    ok "Резервная копия БД сохранена: ${BACKUP_FILE}"
  else
    rm -f "${BACKUP_FILE}"
    fail "Не удалось создать резервную копию БД! Обновление остановлено для сохранности данных."
  fi
else
  log "Контейнер tm_mysql не запущен — первичный запуск (пропуск резервного копирования БД)."
fi

# 4. Загрузка Docker-образов из архива
log "Загрузка Docker-образов из ${ARCHIVE_NAME}..."
docker load -i "${ARCHIVE_NAME}"
ok "Образы успешно загружены в локальное хранилище Docker."

# 4.5. Тест совместимости обновления (Dry-Run) на копии текущей БД ДО замены рабочих контейнеров
if [[ "${UPGRADE_MODE}" == "true" ]] && [[ -n "${BACKUP_FILE}" ]] && [[ "${SKIP_UPGRADE_TEST:-0}" != "1" ]]; then
  echo ""
  log "=== ТЕСТ СОВМЕСТИМОСТИ ОБНОВЛЕНИЯ (БЕЗ ОСТАНОВКИ ТЕКУЩЕЙ ВЕРСИИ ПО) ==="

  BACKEND_IMAGE="$(grep -E '^BACKEND_IMAGE=' .env | tail -n 1 | cut -d '=' -f2- | tr -d '\r' || true)"
  BACKEND_IMAGE="${BACKEND_IMAGE:-taskmanager-backend:1.0.0}"
  MYSQL_NET="$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' tm_mysql | awk '{print $1}')"
  DB_USER="$(docker exec tm_mysql sh -c 'printf "%s" "$MYSQL_USER"')"
  DB_PASS="$(docker exec tm_mysql sh -c 'printf "%s" "$MYSQL_PASSWORD"')"

  if [[ -z "${MYSQL_NET}" ]]; then
    fail "Не удалось определить Docker-сеть контейнера tm_mysql. Текущая версия ПО не затронута."
  fi

  LIVE_USERS_CNT="$(docker exec tm_mysql sh -c 'mysql -N -s -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" -e "SELECT COUNT(*) FROM users;"' 2>/dev/null || echo 0)"
  LIVE_TASKS_CNT="$(docker exec tm_mysql sh -c 'mysql -N -s -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" -e "SELECT COUNT(*) FROM tasks;"' 2>/dev/null || echo 0)"

  log "1/4. Создание временной копии текущей БД (${DRYRUN_DB}) и загрузка дампа..."
  docker exec -i tm_mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' <<SQL 2>/dev/null || fail "Не удалось создать временную БД для теста. Текущая версия ПО не затронута."
DROP DATABASE IF EXISTS \`${DRYRUN_DB}\`;
CREATE DATABASE \`${DRYRUN_DB}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
GRANT ALL PRIVILEGES ON \`${DRYRUN_DB}\`.* TO '${DB_USER}'@'%';
FLUSH PRIVILEGES;
SQL
  docker exec -i tm_mysql sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "'"${DRYRUN_DB}"'"' < "${BACKUP_FILE}" 2>/dev/null \
    || fail "Не удалось развернуть дамп во временную БД! Текущая версия ПО и боевая БД не затронуты."
  ok "Копия текущей БД развёрнута (${LIVE_USERS_CNT} польз., ${LIVE_TASKS_CNT} задач)."

  DRYRUN_URL="mysql+aiomysql://${DB_USER}:${DB_PASS}@tm_mysql:3306/${DRYRUN_DB}?charset=utf8mb4"

  log "2/4. Пробный прогон миграций Alembic нового образа на копии текущей БД..."
  if ! docker run --rm --network "${MYSQL_NET}" -e DATABASE_URL="${DRYRUN_URL}" "${BACKEND_IMAGE}" alembic upgrade head; then
    fail "Пробные миграции на копии текущей БД завершились ошибкой! Текущая версия ПО и боевая БД НЕ ЗАТРОНУТЫ и продолжают работу."
  fi
  ok "Пробные миграции Alembic на копии текущей БД прошли успешно."

  log "3/4. Пробный запуск seed и статических проверок нового образа..."
  if ! docker run --rm --network "${MYSQL_NET}" -e DATABASE_URL="${DRYRUN_URL}" "${BACKEND_IMAGE}" python -m app.db.seed; then
    fail "Пробный запуск seed на копии текущей БД завершился ошибкой! Текущая версия ПО и боевая БД НЕ ЗАТРОНУТЫ."
  fi
  if ! docker run --rm --network "${MYSQL_NET}" "${BACKEND_IMAGE}" python -m app.db.predeploy_checks; then
    fail "Базовые проверки нового образа не пройдены! Текущая версия ПО и боевая БД НЕ ЗАТРОНУТЫ."
  fi
  ok "Пробный seed и проверки нового образа пройдены."

  log "4/4. Проверка сохранности данных после пробного обновления..."
  DRY_USERS_CNT="$(docker exec tm_mysql sh -c 'mysql -N -s -uroot -p"$MYSQL_ROOT_PASSWORD" "'"${DRYRUN_DB}"'" -e "SELECT COUNT(*) FROM users;"' 2>/dev/null)"
  DRY_TASKS_CNT="$(docker exec tm_mysql sh -c 'mysql -N -s -uroot -p"$MYSQL_ROOT_PASSWORD" "'"${DRYRUN_DB}"'" -e "SELECT COUNT(*) FROM tasks;"' 2>/dev/null)"
  if (( DRY_USERS_CNT < LIVE_USERS_CNT )) || (( DRY_TASKS_CNT < LIVE_TASKS_CNT )); then
    fail "Обнаружено расхождение числа записей после пробной миграции (users: ${LIVE_USERS_CNT}->${DRY_USERS_CNT}, tasks: ${LIVE_TASKS_CNT}->${DRY_TASKS_CNT})! Обновление отменено, текущая система не затронута."
  fi
  ok "Сохранность данных подтверждена (пользователей: ${DRY_USERS_CNT}, задач: ${DRY_TASKS_CNT})."

  cleanup_dryrun_db
  ok "=== ТЕСТ СОВМЕСТИМОСТИ ОБНОВЛЕНИЯ ПРОЙДЕН! ПЕРЕХОД К ОБНОВЛЕНИЮ СИСТЕМЫ ==="
  echo ""
fi

# 5. Запуск контейнеров через docker-compose v1 в строго офлайн-режиме
log "Запуск контейнеров через docker-compose..."
docker-compose up -d --no-build

# 6. Ожидание готовности контейнеров (healthcheck)
wait_for_healthy() {
  local container_name="$1" timeout_sec="$2" elapsed=0
  log "Ожидание готовности контейнера ${container_name} (таймаут ${timeout_sec}с)..."
  while (( elapsed < timeout_sec )); do
    local status
    status="$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container_name" 2>/dev/null || echo "missing")"
    case "$status" in
      healthy)
        ok "Контейнер ${container_name} готов (healthy)."
        return 0
        ;;
      unhealthy|exited|dead)
        docker logs --tail 50 "$container_name" || true
        fail "Контейнер ${container_name} перешёл в состояние '${status}'."
        ;;
    esac
    sleep 3
    elapsed=$((elapsed + 3))
  done
  docker logs --tail 50 "$container_name" || true
  fail "Превышено время ожидания готовности контейнера ${container_name}."
}

wait_for_healthy "tm_mysql" 120
wait_for_healthy "tm_backend" 90
wait_for_healthy "tm_frontend" 60

# 7. Применение миграций Alembic (файлы миграций уже внутри образа tm_backend)
log "Выполнение миграций базы данных (alembic upgrade head)..."
docker-compose exec -T backend alembic upgrade head
ok "Миграции базы данных применены."

# 8. Начальное заполнение БД (идемпотентный seed: роли, права, статусы, типы, Администратор)
log "Запуск начальной инициализации БД (python -m app.db.seed)..."
docker-compose exec -T backend python -m app.db.seed
ok "Инициализация БД (seed) завершена."

# 8.5. Предложение минимального тестового заполнения при первичном деплое (если рабочая БД пуста)
if docker-compose exec -T backend python -m app.db.demo_seed --check-empty >/dev/null 2>&1; then
  if [[ -t 0 ]]; then
    echo ""
    warn "Обнаружена чистая (пустая) база данных — первичный деплой."
    read -r -p "Заполнить базу минимальными тестовыми данными для оценки работы системы? [y/N]: " DEMO_ANS || DEMO_ANS="n"
    if [[ "${DEMO_ANS}" =~ ^([yY]|[yY][eE][sS]|[дД]|[дД][аА])$ ]]; then
      log "Заполнение минимальными тестовыми данными (задачи, база знаний, контакты, дежурство)..."
      docker-compose exec -T backend python -m app.db.demo_seed
      ok "Тестовые данные добавлены. Позже вы сможете очистить базу в «Настройки → Общие → Очистить базу»."
    else
      log "Пропуск тестового заполнения — система запускается с чистой базой."
    fi
  else
    log "Неинтерактивный режим — пропуск вопроса о тестовом заполнении БД."
  fi
fi

# 9. Проверка, что таблицы созданы и сервис отвечает через Nginx
log "Проверка таблиц БД и работоспособности системы..."
docker-compose exec -T db sh -c 'mysql -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" -e "SHOW TABLES;"' | grep -q "users" \
  || fail "Таблица users не найдена в БД после миграций!"
docker-compose exec -T frontend wget -qO- http://127.0.0.1/health
echo ""

APP_PORT="$(grep -E '^APP_PORT=' .env | tail -n 1 | cut -d '=' -f2- | tr -d '\r' || true)"
APP_PORT="${APP_PORT:-8080}"
ADMIN_USER="$(grep -E '^SEED_ADMIN_USERNAME=' .env | tail -n 1 | cut -d '=' -f2- | tr -d '\r' || true)"
ADMIN_USER="${ADMIN_USER:-admin}"

echo ""
ok "Корпоративный таск-менеджер успешно развёрнут и запущен!"
echo "-------------------------------------------------------------------"
docker-compose ps
echo "-------------------------------------------------------------------"
echo "Адрес приложения: http://<IP-этого-сервера>:${APP_PORT}"
echo "Логин первого Администратора: ${ADMIN_USER} (пароль из вашего .env)"
echo ""
echo "Полезные команды:"
echo "  Просмотр логов:     docker-compose logs -f"
echo "  Остановка:          docker-compose down"
echo '  Резервная копия БД: docker-compose exec -T db sh -c "mysqldump --no-tablespaces -u\$MYSQL_USER -p\$MYSQL_PASSWORD \$MYSQL_DATABASE" > backup.sql'
