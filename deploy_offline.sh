#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# deploy_offline.sh — запускается на сервере в изолированной ЛВС (БЕЗ ИНТЕРНЕТА).
# Совместим с docker-compose 1.29 (Compose v1).
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

ARCHIVE_NAME="taskmanager-images.tar"

log()  { echo -e "\033[1;34m[DEPLOY]\033[0m $*"; }
ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
warn() { echo -e "\033[1;33m[WARN]\033[0m $*"; }
fail() { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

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

# 3. Проверка целостности перенесённых файлов (если есть SHA256SUMS)
if [[ -f "SHA256SUMS" ]] && command -v sha256sum >/dev/null 2>&1; then
  log "Проверка контрольных сумм SHA-256..."
  sha256sum -c SHA256SUMS || fail "Контрольная сумма не совпала! Возможно, архив повреждён при копировании."
  ok "Целостность файлов подтверждена."
fi

# 3.5. Автоматическое резервное копирование БД перед обновлением (если tm_mysql уже запущен)
if [[ "$(docker inspect -f '{{.State.Running}}' tm_mysql 2>/dev/null || echo false)" == "true" ]]; then
  BACKUP_FILE="${SCRIPT_DIR}/db_backup_$(date +%F_%H-%M-%S).sql"
  log "Создание резервной копии БД перед обновлением: ${BACKUP_FILE}..."
  if docker-compose exec -T db sh -c 'mysqldump --single-transaction --routines --triggers -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE"' > "${BACKUP_FILE}" && [[ -s "${BACKUP_FILE}" ]]; then
    chmod 600 "${BACKUP_FILE}"
    ok "Резервная копия БД сохранена: ${BACKUP_FILE}"
  else
    rm -f "${BACKUP_FILE}"
    fail "Не удалось создать резервную копию БД! Обновление остановлено для сохранности данных."
  fi
else
  log "Контейнер tm_mysql не запущен — пропуск резервного копирования БД (первый запуск)."
fi

# 4. Загрузка Docker-образов из архива
log "Загрузка Docker-образов из ${ARCHIVE_NAME}..."
docker load -i "${ARCHIVE_NAME}"
ok "Образы успешно загружены в локальное хранилище Docker."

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
echo '  Резервная копия БД: docker-compose exec -T db sh -c "mysqldump -u\$MYSQL_USER -p\$MYSQL_PASSWORD \$MYSQL_DATABASE" > backup.sql'
