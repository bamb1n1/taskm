#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Единый скрипт полного развёртывания тестового проекта Task Manager с нуля
# =============================================================================

PROJECT_DIR="."

log()  { echo -e "\033[1;34m[SETUP]\033[0m $*"; }
ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
fail() { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

# 1. Проверка наличия docker и docker-compose / docker compose
command -v docker >/dev/null 2>&1 || fail "Docker не установлен. Установите Docker Engine и повторите попытку."
docker info >/dev/null 2>&1 || fail "Демон Docker не запущен или недостаточно прав для его вызова."

dc() {
  if docker compose version >/dev/null 2>&1; then
    docker compose "$@"
  elif command -v docker-compose >/dev/null 2>&1; then
    docker-compose "$@"
  else
    fail "Не найден Docker Compose (ни 'docker compose', ни 'docker-compose')."
  fi
}

log "Создание директории проекта: ${PROJECT_DIR}"
mkdir -p "${PROJECT_DIR}"
cd "${PROJECT_DIR}"

# 2. Создание всей иерархии подпапок проекта
mkdir -p \
  backend/alembic/versions \
  backend/app/core \
  backend/app/db \
  backend/app/schemas \
  backend/app/services \
  backend/app/api/v1 \
  frontend/src/types \
  frontend/src/api \
  frontend/src/context \
  frontend/src/utils \
  frontend/src/components/layout \
  frontend/src/components/kanban \
  frontend/src/components/task \
  frontend/src/components/admin \
  frontend/public \
  frontend/src/pages \
  docs
ok "Структура директорий создана."

# -----------------------------------------------------------------------------
# .env (готовые тестовые учётные данные для быстрого старта)
# -----------------------------------------------------------------------------
log "Запись конфигурации окружения и Docker..."

GENERATED_JWT_SECRET="$(
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import secrets; print(secrets.token_hex(32))'
  else
    head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'
  fi
)"

cat << EOF > .env
# Конфигурация корпоративного таск-менеджера
COMPOSE_PROJECT_NAME=taskmanager
MYSQL_IMAGE=mysql:8.0.40
BACKEND_IMAGE=taskmanager-backend:1.0.0
FRONTEND_IMAGE=taskmanager-frontend:1.0.0

APP_PORT=8080
TZ=Europe/Moscow

MYSQL_ROOT_PASSWORD=TestRootPass_2026
MYSQL_DATABASE=taskmanager
MYSQL_USER=taskuser
MYSQL_PASSWORD=TestDbPass_2026

JWT_SECRET_KEY=${GENERATED_JWT_SECRET}
JWT_ACCESS_TOKEN_EXPIRE_MINUTES=480

AUTH_COOKIE_NAME=tm_access_token
AUTH_COOKIE_SECURE=false
AUTH_COOKIE_SAMESITE=lax

CORS_ORIGINS=["http://localhost:8080"]
DEBUG=false
ENABLE_DOCS=true

MAX_ATTACHMENT_SIZE_BYTES=52428800

SEED_ADMIN_USERNAME=admin
SEED_ADMIN_FULL_NAME=Администратор
SEED_ADMIN_PASSWORD=AdminTestPass123
EOF
chmod 600 .env

# -----------------------------------------------------------------------------
# .env.example
# -----------------------------------------------------------------------------
cat << 'EOF' > .env.example
# =============================================================================
# Конфигурация корпоративного таск-менеджера (скопируйте в .env перед запуском)
# =============================================================================

# --- Теги Docker-образов (должны совпадать при сборке и офлайн-развёртывании) ---
MYSQL_IMAGE=mysql:8.0.40
BACKEND_IMAGE=taskmanager-backend:1.0.0
FRONTEND_IMAGE=taskmanager-frontend:1.0.0

# --- Имя проекта (для docker-compose 1.29) и сетевые настройки ---
COMPOSE_PROJECT_NAME=taskmanager
APP_PORT=8080
TZ=Europe/Moscow

# --- База данных MySQL 8 ---
# ВАЖНО: для MYSQL_PASSWORD используйте только латинские буквы, цифры, "_" и "-"
# (спецсимволы вроде @, #, :, / требуют URL-кодирования в DATABASE_URL).
MYSQL_ROOT_PASSWORD=CHANGE_ME_STRONG_ROOT_PASS_2026
MYSQL_DATABASE=taskmanager
MYSQL_USER=taskuser
MYSQL_PASSWORD=CHANGE_ME_STRONG_DB_PASS_2026

# --- Безопасность Backend и JWT ---
# Сгенерируйте случайную строку >= 32 символов, например: openssl rand -hex 32
JWT_SECRET_KEY=CHANGE_ME_GENERATE_64_HEX_CHARS_WITH_OPENSSL_RAND_HEX_32
JWT_ACCESS_TOKEN_EXPIRE_MINUTES=480

# Для HTTP внутри локальной сети оставьте false.
# Если перед контейнером стоит корпоративный HTTPS-прокси — установите true.
AUTH_COOKIE_NAME=tm_access_token
AUTH_COOKIE_SECURE=false
AUTH_COOKIE_SAMESITE=lax

# Разрешённые origin (JSON-список или значения через запятую)
CORS_ORIGINS=["http://localhost:8080"]
DEBUG=false
# В продакшене рекомендуется оставить false (отключает /api/docs и /api/openapi.json)
ENABLE_DOCS=false

# Максимальный размер одного вложения в байтах (по умолчанию 50 МБ)
MAX_ATTACHMENT_SIZE_BYTES=52428800

# --- Первичный Администратор (создаётся скриптом seed только при первом запуске) ---
SEED_ADMIN_USERNAME=admin
SEED_ADMIN_FULL_NAME=Администратор
SEED_ADMIN_PASSWORD=CHANGE_ME_ADMIN_PASS_1234
EOF

# -----------------------------------------------------------------------------
# docker-compose.yml
# -----------------------------------------------------------------------------
cat << 'EOF' > docker-compose.yml
version: "2.4"

services:
  db:
    image: ${MYSQL_IMAGE:-mysql:8.0.40}
    container_name: tm_mysql
    restart: unless-stopped
    command:
      - --character-set-server=utf8mb4
      - --collation-server=utf8mb4_unicode_ci
      - --default-authentication-plugin=caching_sha2_password
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD:?Задайте MYSQL_ROOT_PASSWORD в .env}
      MYSQL_DATABASE: ${MYSQL_DATABASE:-taskmanager}
      MYSQL_USER: ${MYSQL_USER:-taskuser}
      MYSQL_PASSWORD: ${MYSQL_PASSWORD:?Задайте MYSQL_PASSWORD в .env}
      TZ: ${TZ:-Europe/Moscow}
    volumes:
      - mysql_data:/var/lib/mysql
    healthcheck:
      test: ["CMD-SHELL", "mysqladmin ping -h 127.0.0.1 -u$$MYSQL_USER -p$$MYSQL_PASSWORD --silent"]
      interval: 10s
      timeout: 5s
      retries: 12
      start_period: 30s
    networks:
      - taskmanager_net

  backend:
    image: ${BACKEND_IMAGE:-taskmanager-backend:1.0.0}
    build:
      context: ./backend
      dockerfile: Dockerfile
    container_name: tm_backend
    restart: unless-stopped
    depends_on:
      db:
        condition: service_healthy
    environment:
      DATABASE_URL: 'mysql+aiomysql://${MYSQL_USER:-taskuser}:${MYSQL_PASSWORD:?Задайте MYSQL_PASSWORD в .env}@db:3306/${MYSQL_DATABASE:-taskmanager}?charset=utf8mb4'
      JWT_SECRET_KEY: ${JWT_SECRET_KEY:?Задайте JWT_SECRET_KEY в .env}
      JWT_ACCESS_TOKEN_EXPIRE_MINUTES: ${JWT_ACCESS_TOKEN_EXPIRE_MINUTES:-480}
      AUTH_COOKIE_NAME: ${AUTH_COOKIE_NAME:-tm_access_token}
      AUTH_COOKIE_SECURE: ${AUTH_COOKIE_SECURE:-false}
      AUTH_COOKIE_SAMESITE: ${AUTH_COOKIE_SAMESITE:-lax}
      ATTACHMENTS_DIR: /data/attachments
      MAX_ATTACHMENT_SIZE_BYTES: ${MAX_ATTACHMENT_SIZE_BYTES:-52428800}
      CORS_ORIGINS: '${CORS_ORIGINS:-["http://localhost:8080"]}'
      DEBUG: ${DEBUG:-false}
      ENABLE_DOCS: ${ENABLE_DOCS:-false}
      SEED_ADMIN_USERNAME: ${SEED_ADMIN_USERNAME:-admin}
      SEED_ADMIN_FULL_NAME: ${SEED_ADMIN_FULL_NAME:-Администратор}
      SEED_ADMIN_PASSWORD: ${SEED_ADMIN_PASSWORD:?Задайте SEED_ADMIN_PASSWORD в .env}
      TZ: ${TZ:-Europe/Moscow}
    volumes:
      - attachments_data:/data/attachments
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]
      interval: 15s
      timeout: 5s
      retries: 8
      start_period: 20s
    networks:
      - taskmanager_net

  frontend:
    image: ${FRONTEND_IMAGE:-taskmanager-frontend:1.0.0}
    build:
      context: ./frontend
      dockerfile: Dockerfile
    container_name: tm_frontend
    restart: unless-stopped
    depends_on:
      backend:
        condition: service_healthy
    ports:
      - "${APP_PORT:-8080}:80"
    environment:
      TZ: ${TZ:-Europe/Moscow}
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1/nginx-health"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 10s
    networks:
      - taskmanager_net

volumes:
  mysql_data:
    driver: local
  attachments_data:
    driver: local

networks:
  taskmanager_net:
    driver: bridge
EOF

# -----------------------------------------------------------------------------
# prepare_offline.sh
# -----------------------------------------------------------------------------
cat << 'EOF' > prepare_offline.sh
#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# prepare_offline.sh — запускается на машине С ДОСТУПОМ В ИНТЕРНЕТ.
# Выполняет:
#   1. Скачивание базового образа MySQL 8 и сборку образов Backend и Frontend.
#   2. Экспорт всех нужных образов в единый архив offline_bundle/taskmanager-images.tar.
#   3. Копирование docker-compose.yml, .env.example, deploy_offline.sh и инструкции
#      в папку offline_bundle/, готовую для переноса на флешке в изолированную ЛВС.
# Переопределение целевой архитектуры (по умолчанию linux/amd64):
#   TARGET_PLATFORM=linux/arm64 ./prepare_offline.sh
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

BUNDLE_DIR="$SCRIPT_DIR/offline_bundle"
ARCHIVE_NAME="taskmanager-images.tar"
TARGET_PLATFORM="${TARGET_PLATFORM:-linux/amd64}"

log()  { echo -e "\033[1;34m[PREPARE]\033[0m $*"; }
ok()   { echo -e "\033[1;32m[OK]\033[0m $*"; }
fail() { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

# 1. Проверка окружения
command -v docker >/dev/null 2>&1 || fail "Docker не установлен."
if ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then fail "Не найден Docker Compose."; fi

[[ -f "docker-compose.yml" ]]  || fail "Файл docker-compose.yml не найден в ${SCRIPT_DIR}."
[[ -f ".env.example" ]]        || fail "Файл .env.example не найден в ${SCRIPT_DIR}."
[[ -f "deploy_offline.sh" ]]   || fail "Файл deploy_offline.sh не найден в ${SCRIPT_DIR}."
[[ -f "backend/Dockerfile" ]]  || fail "Файл backend/Dockerfile не найден."
[[ -f "frontend/Dockerfile" ]] || fail "Файл frontend/Dockerfile не найден."

# Читаем имена образов из .env (если есть) или .env.example
ENV_SOURCE=".env.example"
[[ -f ".env" ]] && ENV_SOURCE=".env"

read_env_var() {
  local key="$1" default_val="$2" val
  val="$(grep -E "^${key}=" "$ENV_SOURCE" | tail -n 1 | cut -d '=' -f2- | tr -d '\r' || true)"
  echo "${val:-$default_val}"
}

MYSQL_IMAGE="$(read_env_var "MYSQL_IMAGE" "mysql:8.0.40")"
BACKEND_IMAGE="$(read_env_var "BACKEND_IMAGE" "taskmanager-backend:1.0.0")"
FRONTEND_IMAGE="$(read_env_var "FRONTEND_IMAGE" "taskmanager-frontend:1.0.0")"

log "Целевая архитектура образов: ${TARGET_PLATFORM}"
log "Образы для упаковки:"
log "  - DB:       ${MYSQL_IMAGE}"
log "  - Backend:  ${BACKEND_IMAGE}"
log "  - Frontend: ${FRONTEND_IMAGE}"

# 2. Скачивание базового образа MySQL 8 под целевую архитектуру
log "Скачивание образа MySQL (${MYSQL_IMAGE})..."
docker pull --platform "${TARGET_PLATFORM}" "${MYSQL_IMAGE}"

# 3. Сборка production-образов Backend и Frontend под целевую архитектуру
log "Сборка образа Backend (${BACKEND_IMAGE})..."
docker build \
  --platform "${TARGET_PLATFORM}" \
  --pull \
  -t "${BACKEND_IMAGE}" \
  -f backend/Dockerfile \
  ./backend

log "Сборка образа Frontend (${FRONTEND_IMAGE})..."
docker build \
  --platform "${TARGET_PLATFORM}" \
  --pull \
  -t "${FRONTEND_IMAGE}" \
  -f frontend/Dockerfile \
  ./frontend

# 4. Формирование чистой директории offline_bundle/
log "Подготовка каталога $BUNDLE_DIR..."
rm -rf "${BUNDLE_DIR}"
mkdir -p "${BUNDLE_DIR}"

log "Сохранение всех Docker-образов в единый архив ${ARCHIVE_NAME} (это может занять 1–2 минуты)..."
docker save \
  -o "${BUNDLE_DIR}/${ARCHIVE_NAME}" \
  "${MYSQL_IMAGE}" \
  "${BACKEND_IMAGE}" \
  "${FRONTEND_IMAGE}"

# 5. Формирование docker-compose.yml строго под docker-compose 1.29 (version: "2.4", без build:)
cat << 'COMPOSE_EOF' > "${BUNDLE_DIR}/docker-compose.yml"
version: "2.4"

services:
  db:
    image: ${MYSQL_IMAGE:-mysql:8.0.40}
    container_name: tm_mysql
    restart: unless-stopped
    command:
      - --character-set-server=utf8mb4
      - --collation-server=utf8mb4_unicode_ci
      - --default-authentication-plugin=caching_sha2_password
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD:?Задайте MYSQL_ROOT_PASSWORD в .env}
      MYSQL_DATABASE: ${MYSQL_DATABASE:-taskmanager}
      MYSQL_USER: ${MYSQL_USER:-taskuser}
      MYSQL_PASSWORD: ${MYSQL_PASSWORD:?Задайте MYSQL_PASSWORD в .env}
      TZ: ${TZ:-Europe/Moscow}
    volumes:
      - mysql_data:/var/lib/mysql
    healthcheck:
      test: ["CMD-SHELL", "mysqladmin ping -h 127.0.0.1 -u$$MYSQL_USER -p$$MYSQL_PASSWORD --silent"]
      interval: 10s
      timeout: 5s
      retries: 12
      start_period: 30s
    networks:
      - taskmanager_net

  backend:
    image: ${BACKEND_IMAGE:-taskmanager-backend:1.0.0}
    container_name: tm_backend
    restart: unless-stopped
    depends_on:
      db:
        condition: service_healthy
    environment:
      DATABASE_URL: 'mysql+aiomysql://${MYSQL_USER:-taskuser}:${MYSQL_PASSWORD:?Задайте MYSQL_PASSWORD в .env}@db:3306/${MYSQL_DATABASE:-taskmanager}?charset=utf8mb4'
      JWT_SECRET_KEY: ${JWT_SECRET_KEY:?Задайте JWT_SECRET_KEY в .env}
      JWT_ACCESS_TOKEN_EXPIRE_MINUTES: ${JWT_ACCESS_TOKEN_EXPIRE_MINUTES:-480}
      AUTH_COOKIE_NAME: ${AUTH_COOKIE_NAME:-tm_access_token}
      AUTH_COOKIE_SECURE: ${AUTH_COOKIE_SECURE:-false}
      AUTH_COOKIE_SAMESITE: ${AUTH_COOKIE_SAMESITE:-lax}
      ATTACHMENTS_DIR: /data/attachments
      MAX_ATTACHMENT_SIZE_BYTES: ${MAX_ATTACHMENT_SIZE_BYTES:-52428800}
      CORS_ORIGINS: '${CORS_ORIGINS:-["http://localhost:8080"]}'
      DEBUG: ${DEBUG:-false}
      ENABLE_DOCS: ${ENABLE_DOCS:-false}
      SEED_ADMIN_USERNAME: ${SEED_ADMIN_USERNAME:-admin}
      SEED_ADMIN_FULL_NAME: ${SEED_ADMIN_FULL_NAME:-Администратор}
      SEED_ADMIN_PASSWORD: ${SEED_ADMIN_PASSWORD:?Задайте SEED_ADMIN_PASSWORD в .env}
      TZ: ${TZ:-Europe/Moscow}
    volumes:
      - attachments_data:/data/attachments
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]
      interval: 15s
      timeout: 5s
      retries: 8
      start_period: 20s
    networks:
      - taskmanager_net

  frontend:
    image: ${FRONTEND_IMAGE:-taskmanager-frontend:1.0.0}
    container_name: tm_frontend
    restart: unless-stopped
    depends_on:
      backend:
        condition: service_healthy
    ports:
      - "${APP_PORT:-8080}:80"
    environment:
      TZ: ${TZ:-Europe/Moscow}
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1/nginx-health"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 10s
    networks:
      - taskmanager_net

volumes:
  mysql_data:
    driver: local
  attachments_data:
    driver: local

networks:
  taskmanager_net:
    driver: bridge
COMPOSE_EOF

cp .env.example "${BUNDLE_DIR}/.env.example"
cp deploy_offline.sh "${BUNDLE_DIR}/deploy_offline.sh"
chmod +x "${BUNDLE_DIR}/deploy_offline.sh"

if [[ -f "docs/offline-deploy-guide.md" ]]; then
  cp docs/offline-deploy-guide.md "${BUNDLE_DIR}/README_DEPLOY.md"
fi

# 6. Генерация контрольных сумм SHA-256 для проверки целостности после переноса на флешке
log "Вычисление контрольных сумм SHA-256..."
(
  cd "$BUNDLE_DIR"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${ARCHIVE_NAME}" docker-compose.yml .env.example deploy_offline.sh > SHA256SUMS
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "${ARCHIVE_NAME}" docker-compose.yml .env.example deploy_offline.sh > SHA256SUMS
  fi
)

ARCHIVE_SIZE="$(du -h "${BUNDLE_DIR}/${ARCHIVE_NAME}" | awk '{print $1}')"

echo ""
ok "Офлайн-пакет успешно собран в папке: $BUNDLE_DIR"
echo "Содержимое пакета:"
ls -lh "${BUNDLE_DIR}"
echo ""
echo "Размер архива образов: ${ARCHIVE_SIZE}"
echo "Скопируйте всю папку offline_bundle/ на USB-носитель и перенесите на целевой сервер в ЛВС."
EOF

# -----------------------------------------------------------------------------
# deploy_offline.sh
# -----------------------------------------------------------------------------
cat << 'EOF' > deploy_offline.sh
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
EOF

# -----------------------------------------------------------------------------
# docs/offline-deploy-guide.md
# -----------------------------------------------------------------------------
cat << 'EOF' > docs/offline-deploy-guide.md
# Офлайн-развёртывание Task Manager

1. На машине с интернетом выполните `./prepare_offline.sh`.
2. Скопируйте папку `offline_bundle/` целиком на USB-носитель.
3. На целевом сервере (Docker Engine + Compose v2 уже установлены):
   - `cp .env.example .env` и заполните все пароли и JWT_SECRET_KEY;
   - `./deploy_offline.sh`.
4. Откройте `http://<IP-сервера>:8080` и войдите под учётной записью Администратора.
EOF

# -----------------------------------------------------------------------------
# backend/Dockerfile
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/Dockerfile
# =============================================================================
# Stage 1: Сборка Python-зависимостей в изолированное виртуальное окружение
# =============================================================================
FROM python:3.11-slim-bookworm AS builder

WORKDIR /build

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

# Системные пакеты на случай сборки нативных расширений (cryptography / argon2-cffi)
RUN apt-get update && apt-get install -y --no-install-recommends \
        gcc \
        libffi-dev \
    && rm -rf /var/lib/apt/lists/*

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY pyproject.toml ./

# Извлекаем зависимости из pyproject.toml через встроенный tomllib (Python 3.11+)
RUN python -c "import pathlib, tomllib; deps = tomllib.loads(pathlib.Path('pyproject.toml').read_text(encoding='utf-8'))['project']['dependencies']; pathlib.Path('/tmp/requirements.txt').write_text('\n'.join(deps), encoding='utf-8')" \
    && pip install --no-cache-dir --upgrade pip \
    && pip install --no-cache-dir -r /tmp/requirements.txt

# =============================================================================
# Stage 2: Минимальный production-образ Backend
# =============================================================================
FROM python:3.11-slim-bookworm AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" \
    PYTHONPATH="/app" \
    ATTACHMENTS_DIR="/data/attachments"

# Непривилегированный пользователь для безопасной работы контейнера
RUN groupadd --gid 1000 appuser \
    && useradd --uid 1000 --gid 1000 --shell /usr/sbin/nologin --create-home appuser

WORKDIR /app

COPY --from=builder /opt/venv /opt/venv
COPY --chown=appuser:appuser alembic.ini ./alembic.ini
COPY --chown=appuser:appuser alembic ./alembic
COPY --chown=appuser:appuser app ./app

# Директория для примонтированного volume вложений
RUN mkdir -p /data/attachments \
    && chown -R appuser:appuser /data/attachments /app

USER appuser

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=5 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "2", "--proxy-headers", "--forwarded-allow-ips", "*"]
EOF

# -----------------------------------------------------------------------------
# backend/pyproject.toml
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/pyproject.toml
[project]
name = "corporate-task-manager-backend"
version = "1.0.0"
description = "Корпоративный таск-менеджер для изолированной локальной сети (FastAPI + MySQL 8)"
requires-python = ">=3.11"
dependencies = [
    "fastapi>=0.115.0,<1.0.0",
    "uvicorn[standard]>=0.32.0,<1.0.0",
    "sqlalchemy[asyncio]>=2.0.36,<3.0.0",
    "aiomysql>=0.2.0,<1.0.0",
    "cryptography>=43.0.0,<46.0.0",
    "alembic>=1.14.0,<2.0.0",
    "pydantic>=2.9.0,<3.0.0",
    "pydantic-settings>=2.6.0,<3.0.0",
    "argon2-cffi>=23.1.0,<25.0.0",
    "PyJWT>=2.9.0,<3.0.0",
    "python-multipart>=0.0.17,<1.0.0",
    "aiofiles>=24.1.0,<25.0.0",
]

[project.optional-dependencies]
dev = [
    "pytest>=8.3.0",
    "pytest-asyncio>=0.24.0",
    "httpx>=0.27.0",
    "ruff>=0.7.0",
]

[tool.ruff]
line-length = 100
target-version = "py311"
EOF

# -----------------------------------------------------------------------------
# backend/alembic.ini
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/alembic.ini
[alembic]
script_location = alembic
prepend_sys_path = .
version_path_separator = os
sqlalchemy.url = mysql+aiomysql://taskuser:taskpass@db:3306/taskmanager?charset=utf8mb4

[loggers]
keys = root,sqlalchemy,alembic

[handlers]
keys = console

[formatters]
keys = generic

[logger_root]
level = WARN
handlers = console

[logger_sqlalchemy]
level = WARN
handlers =
qualname = sqlalchemy.engine

[logger_alembic]
level = INFO
handlers = console
qualname = alembic

[handler_console]
class = StreamHandler
args = (sys.stderr,)
level = NOTSET
formatter = generic

[formatter_generic]
format = %(levelname)-5.5s [%(name)s] %(message)s
EOF

# -----------------------------------------------------------------------------
# backend/alembic/env.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/alembic/env.py
import asyncio
import os
from logging.config import fileConfig

from alembic import context
from sqlalchemy import pool
from sqlalchemy.ext.asyncio import async_engine_from_config

from app.db.models import Base

config = context.config
if config.config_file_name is not None:
    fileConfig(config.config_file_name)

target_metadata = Base.metadata

database_url = os.getenv("DATABASE_URL")
if database_url:
    config.set_main_option("sqlalchemy.url", database_url.replace("%", "%%"))


def run_migrations_offline() -> None:
    url = config.get_main_option("sqlalchemy.url")
    context.configure(
        url=url,
        target_metadata=target_metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
    )
    with context.begin_transaction():
        context.run_migrations()


def do_run_migrations(connection) -> None:
    context.configure(connection=connection, target_metadata=target_metadata)
    with context.begin_transaction():
        context.run_migrations()


async def run_async_migrations() -> None:
    connectable = async_engine_from_config(
        config.get_section(config.config_ini_section, {}),
        prefix="sqlalchemy.",
        poolclass=pool.NullPool,
    )
    async with connectable.connect() as connection:
        await connection.run_sync(do_run_migrations)
    await connectable.dispose()


def run_migrations_online() -> None:
    asyncio.run(run_async_migrations())


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
EOF

# -----------------------------------------------------------------------------
# backend/alembic/versions/0001_initial_schema.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/alembic/versions/0001_initial_schema.py
"""Initial database schema for corporate task manager.

Revision ID: 0001_initial_schema
Revises: None
Create Date: 2026-11-19 12:00:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0001_initial_schema"
down_revision: Union[str, None] = None
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

MYSQL_KWARGS = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def upgrade() -> None:
    """Создание всех 11 таблиц схемы БД в порядке зависимостей внешних ключей."""
    # 1. roles
    op.create_table(
        "roles",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("code", sa.String(length=32), nullable=False),
        sa.Column("name", sa.String(length=64), nullable=False),
        sa.Column("description", sa.String(length=255), nullable=True),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.PrimaryKeyConstraint("id", name="pk_roles"),
        sa.UniqueConstraint("code", name="uq_roles_code"),
        sa.UniqueConstraint("name", name="uq_roles_name"),
        **MYSQL_KWARGS,
    )

    # 2. permissions
    op.create_table(
        "permissions",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("code", sa.String(length=64), nullable=False),
        sa.Column("name", sa.String(length=128), nullable=False),
        sa.Column("description", sa.String(length=255), nullable=True),
        sa.PrimaryKeyConstraint("id", name="pk_permissions"),
        sa.UniqueConstraint("code", name="uq_permissions_code"),
        **MYSQL_KWARGS,
    )

    # 3. role_permissions
    op.create_table(
        "role_permissions",
        sa.Column("role_id", sa.Integer(), nullable=False),
        sa.Column("permission_id", sa.Integer(), nullable=False),
        sa.Column("is_granted", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.ForeignKeyConstraint(["role_id"], ["roles.id"], name="fk_role_permissions_role_id_roles", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["permission_id"], ["permissions.id"], name="fk_role_permissions_permission_id_permissions", ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("role_id", "permission_id", name="pk_role_permissions"),
        **MYSQL_KWARGS,
    )

    # 4. users
    op.create_table(
        "users",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("username", sa.String(length=64), nullable=False),
        sa.Column("full_name", sa.String(length=150), nullable=False),
        sa.Column("password_hash", sa.String(length=255), nullable=False),
        sa.Column("role_id", sa.Integer(), nullable=False),
        sa.Column("is_active", sa.Boolean(), server_default=sa.text("1"), nullable=False),
        sa.Column("must_change_password", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("password_changed_at", sa.DateTime(), nullable=True),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.ForeignKeyConstraint(["role_id"], ["roles.id"], name="fk_users_role_id_roles", ondelete="RESTRICT"),
        sa.PrimaryKeyConstraint("id", name="pk_users"),
        sa.UniqueConstraint("username", name="uq_users_username"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_users_username", "users", ["username"], unique=True)
    op.create_index("ix_users_role_id", "users", ["role_id"], unique=False)
    op.create_index("ix_users_is_active", "users", ["is_active"], unique=False)

    # 5. user_permission_overrides
    op.create_table(
        "user_permission_overrides",
        sa.Column("user_id", sa.Integer(), nullable=False),
        sa.Column("permission_id", sa.Integer(), nullable=False),
        sa.Column("is_granted", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.ForeignKeyConstraint(["user_id"], ["users.id"], name="fk_user_permission_overrides_user_id_users", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["permission_id"], ["permissions.id"], name="fk_user_permission_overrides_permission_id_permissions", ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("user_id", "permission_id", name="pk_user_permission_overrides"),
        **MYSQL_KWARGS,
    )

    # 6. task_types
    op.create_table(
        "task_types",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("name", sa.String(length=100), nullable=False),
        sa.Column("color_hex", sa.String(length=7), server_default="#2563EB", nullable=False),
        sa.Column("is_active", sa.Boolean(), server_default=sa.text("1"), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.CheckConstraint("color_hex REGEXP '^#[0-9A-Fa-f]{6}$'", name="ck_task_types_color_hex_format"),
        sa.PrimaryKeyConstraint("id", name="pk_task_types"),
        sa.UniqueConstraint("name", name="uq_task_types_name"),
        **MYSQL_KWARGS,
    )

    # 7. task_statuses (колонки канбана)
    op.create_table(
        "task_statuses",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("code", sa.String(length=64), nullable=True),
        sa.Column("name", sa.String(length=100), nullable=False),
        sa.Column("color_hex", sa.String(length=7), nullable=True),
        sa.Column("position", sa.Integer(), server_default="0", nullable=False),
        sa.Column("wip_limit", sa.Integer(), nullable=True),
        sa.Column("is_closed", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("requires_completed_checklist", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("is_system", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.CheckConstraint("wip_limit IS NULL OR wip_limit > 0", name="ck_task_statuses_wip_limit_positive"),
        sa.CheckConstraint("color_hex IS NULL OR color_hex REGEXP '^#[0-9A-Fa-f]{6}$'", name="ck_task_statuses_status_color_hex_format"),
        sa.PrimaryKeyConstraint("id", name="pk_task_statuses"),
        sa.UniqueConstraint("code", name="uq_task_statuses_code"),
        sa.UniqueConstraint("name", name="uq_task_statuses_name"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_task_statuses_position", "task_statuses", ["position"], unique=False)

    # 8. tasks
    op.create_table(
        "tasks",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("title", sa.String(length=255), nullable=False),
        sa.Column("description", sa.Text(), nullable=False),
        sa.Column("author_id", sa.Integer(), nullable=False),
        sa.Column("assignee_id", sa.Integer(), nullable=False),
        sa.Column("priority", sa.String(length=16), server_default="medium", nullable=False),
        sa.Column("task_type_id", sa.Integer(), nullable=False),
        sa.Column("status_id", sa.Integer(), nullable=False),
        sa.Column("deadline", sa.Date(), nullable=False),
        sa.Column("board_order", sa.Integer(), server_default="0", nullable=False),
        sa.Column("closed_at", sa.DateTime(), nullable=True),
        sa.Column("closed_by_id", sa.Integer(), nullable=True),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.ForeignKeyConstraint(["author_id"], ["users.id"], name="fk_tasks_author_id_users", ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["assignee_id"], ["users.id"], name="fk_tasks_assignee_id_users", ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["closed_by_id"], ["users.id"], name="fk_tasks_closed_by_id_users", ondelete="SET NULL"),
        sa.ForeignKeyConstraint(["task_type_id"], ["task_types.id"], name="fk_tasks_task_type_id_task_types", ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["status_id"], ["task_statuses.id"], name="fk_tasks_status_id_task_statuses", ondelete="RESTRICT"),
        sa.PrimaryKeyConstraint("id", name="pk_tasks"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_tasks_status_board_order", "tasks", ["status_id", "board_order"])
    op.create_index("ix_tasks_assignee_id", "tasks", ["assignee_id"])
    op.create_index("ix_tasks_author_id", "tasks", ["author_id"])
    op.create_index("ix_tasks_task_type_id", "tasks", ["task_type_id"])
    op.create_index("ix_tasks_deadline", "tasks", ["deadline"])
    op.create_index("ix_tasks_priority", "tasks", ["priority"])

    # 9. task_checklist_items
    op.create_table(
        "task_checklist_items",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("task_id", sa.Integer(), nullable=False),
        sa.Column("title", sa.String(length=255), nullable=False),
        sa.Column("is_completed", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("position", sa.Integer(), server_default="0", nullable=False),
        sa.Column("completed_by_id", sa.Integer(), nullable=True),
        sa.Column("completed_at", sa.DateTime(), nullable=True),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.ForeignKeyConstraint(["task_id"], ["tasks.id"], name="fk_task_checklist_items_task_id_tasks", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["completed_by_id"], ["users.id"], name="fk_task_checklist_items_completed_by_id_users", ondelete="SET NULL"),
        sa.PrimaryKeyConstraint("id", name="pk_task_checklist_items"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_task_checklist_items_task_pos", "task_checklist_items", ["task_id", "position"])
    op.create_index("ix_task_checklist_items_task_completed", "task_checklist_items", ["task_id", "is_completed"])

    # 10. task_attachments
    op.create_table(
        "task_attachments",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("task_id", sa.Integer(), nullable=False),
        sa.Column("uploaded_by_id", sa.Integer(), nullable=False),
        sa.Column("original_filename", sa.String(length=255), nullable=False),
        sa.Column("stored_filename", sa.String(length=255), nullable=False),
        sa.Column("storage_path", sa.String(length=512), nullable=False),
        sa.Column("mime_type", sa.String(length=127), server_default="application/octet-stream", nullable=False),
        sa.Column("file_size_bytes", sa.BigInteger(), nullable=False),
        sa.Column("sha256_hash", sa.String(length=64), nullable=True),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.CheckConstraint("file_size_bytes > 0", name="ck_task_attachments_attachment_size_positive"),
        sa.ForeignKeyConstraint(["task_id"], ["tasks.id"], name="fk_task_attachments_task_id_tasks", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["uploaded_by_id"], ["users.id"], name="fk_task_attachments_uploaded_by_id_users", ondelete="RESTRICT"),
        sa.PrimaryKeyConstraint("id", name="pk_task_attachments"),
        sa.UniqueConstraint("stored_filename", name="uq_task_attachments_stored_filename"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_task_attachments_task_id", "task_attachments", ["task_id"])

    # 11. task_comments
    op.create_table(
        "task_comments",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("task_id", sa.Integer(), nullable=False),
        sa.Column("author_id", sa.Integer(), nullable=False),
        sa.Column("body", sa.Text(), nullable=False),
        sa.Column("is_edited", sa.Boolean(), server_default=sa.text("0"), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.ForeignKeyConstraint(["task_id"], ["tasks.id"], name="fk_task_comments_task_id_tasks", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["author_id"], ["users.id"], name="fk_task_comments_author_id_users", ondelete="RESTRICT"),
        sa.PrimaryKeyConstraint("id", name="pk_task_comments"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_task_comments_task_created", "task_comments", ["task_id", "created_at"])


def downgrade() -> None:
    """Полный откат начальной миграции в обратном порядке зависимостей."""
    op.drop_table("task_comments")
    op.drop_table("task_attachments")
    op.drop_table("task_checklist_items")
    op.drop_table("tasks")
    op.drop_table("task_statuses")
    op.drop_table("task_types")
    op.drop_table("user_permission_overrides")
    op.drop_table("users")
    op.drop_table("role_permissions")
    op.drop_table("permissions")
    op.drop_table("roles")
EOF

# -----------------------------------------------------------------------------
# backend/alembic/versions/0002_add_task_tags.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/alembic/versions/0002_add_task_tags.py
"""Add tags and task_tags tables for task categorization and filtering.

Revision ID: 0002_add_task_tags
Revises: 0001_initial_schema
Create Date: 2026-11-19 12:15:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0002_add_task_tags"
down_revision: Union[str, None] = "0001_initial_schema"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

MYSQL_KWARGS = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def upgrade() -> None:
    """Создание справочника тегов и связующей таблицы task_tags."""
    op.create_table(
        "tags",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("name", sa.String(length=64), nullable=False),
        sa.Column("color_hex", sa.String(length=7), server_default="#475569", nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.CheckConstraint("color_hex REGEXP '^#[0-9A-Fa-f]{6}$'", name="ck_tags_tag_color_hex_format"),
        sa.PrimaryKeyConstraint("id", name="pk_tags"),
        sa.UniqueConstraint("name", name="uq_tags_name"),
        **MYSQL_KWARGS,
    )

    op.create_table(
        "task_tags",
        sa.Column("task_id", sa.Integer(), nullable=False),
        sa.Column("tag_id", sa.Integer(), nullable=False),
        sa.ForeignKeyConstraint(["task_id"], ["tasks.id"], name="fk_task_tags_task_id_tasks", ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["tag_id"], ["tags.id"], name="fk_task_tags_tag_id_tags", ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("task_id", "tag_id", name="pk_task_tags"),
        **MYSQL_KWARGS,
    )
    op.create_index("ix_task_tags_tag_id", "task_tags", ["tag_id"], unique=False)


def downgrade() -> None:
    """Откат таблиц тегов."""
    op.drop_table("task_tags")
    op.drop_table("tags")
EOF

# -----------------------------------------------------------------------------
# backend/alembic/versions/0003_add_app_settings.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/alembic/versions/0003_add_app_settings.py
"""Add app_settings table for configurable branding and system settings.

Revision ID: 0003_add_app_settings
Revises: 0002_add_task_tags
Create Date: 2026-11-19 18:00:00
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0003_add_app_settings"
down_revision: Union[str, None] = "0002_add_task_tags"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

MYSQL_KWARGS = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def upgrade() -> None:
    op.create_table(
        "app_settings",
        sa.Column("key", sa.String(length=64), nullable=False),
        sa.Column("value", sa.String(length=255), nullable=False),
        sa.Column("created_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP"), nullable=False),
        sa.Column("updated_at", sa.DateTime(), server_default=sa.text("CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP"), nullable=False),
        sa.PrimaryKeyConstraint("key", name="pk_app_settings"),
        **MYSQL_KWARGS,
    )


def downgrade() -> None:
    op.drop_table("app_settings")
EOF

# -----------------------------------------------------------------------------
# frontend/Dockerfile
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/Dockerfile
# =============================================================================
# Stage 1: Сборка статического бандла React + TypeScript + Vite + TailwindCSS
# =============================================================================
FROM node:20-alpine3.20 AS builder

WORKDIR /app

COPY package.json package-lock.json* ./
RUN if [ -f package-lock.json ]; then \
        npm ci --no-audit --no-fund; \
    else \
        npm install --no-audit --no-fund; \
    fi

COPY . .

# Базовый URL API — относительный /api/v1 (проксируется через Nginx в том же origin)
ARG VITE_API_BASE_URL=/api/v1
ENV VITE_API_BASE_URL=${VITE_API_BASE_URL}

RUN npm run build

# =============================================================================
# Stage 2: Nginx для раздачи SPA и обратного проксирования /api -> backend:8000
# =============================================================================
FROM nginx:1.27-alpine AS runtime

RUN rm -f /etc/nginx/conf.d/default.conf
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=builder /app/dist /usr/share/nginx/html

EXPOSE 80

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=5 \
    CMD ["wget", "-qO-", "http://127.0.0.1/nginx-health"]

CMD ["nginx", "-g", "daemon off;"]
EOF

# -----------------------------------------------------------------------------
# frontend/nginx.conf
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/nginx.conf
# Защита от перебора паролей на эндпоинте входа (10 запросов/мин с IP + burst 10)
limit_req_zone $binary_remote_addr zone=tm_login_limit:10m rate=10r/m;
limit_req_status 429;

server {
    listen 80;
    server_name _;

    server_tokens off;
    charset utf-8;

    # Разрешаем загрузку вложений до 55 МБ (чуть выше лимита FastAPI 50 МБ)
    client_max_body_size 55m;

    root /usr/share/nginx/html;
    index index.html;

    # Базовые заголовки безопасности
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;

    # Сжатие статики и JSON-ответов
    gzip on;
    gzip_vary on;
    gzip_min_length 1024;
    gzip_types
        text/plain
        text/css
        application/javascript
        application/json
        application/xml
        image/svg+xml;

    # Внутренний healthcheck самого Nginx
    location = /nginx-health {
        access_log off;
        add_header Content-Type text/plain;
        return 200 "ok\n";
    }

    # Проксирование healthcheck Backend
    location = /health {
        proxy_pass http://backend:8000/health;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    # Ограничение частоты попыток входа (anti-bruteforce)
    location = /api/v1/auth/login {
        limit_req zone=tm_login_limit burst=10 nodelay;
        proxy_pass http://backend:8000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 30s;
        proxy_send_timeout 30s;
        proxy_read_timeout 30s;
    }

    # Проксирование всех остальных API-запросов на FastAPI
    location /api/ {
        proxy_pass http://backend:8000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 30s;
        proxy_send_timeout 120s;
        proxy_read_timeout 120s;
        proxy_request_buffering off;
    }

    # Долгосрочное кэширование хэшированных ассетов Vite (с повтором security headers)
    location /assets/ {
        expires 30d;
        add_header Cache-Control "public, immutable" always;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        try_files $uri =404;
    }

    # Запрет кэширования index.html + строгая CSP для React SPA
    location = /index.html {
        add_header Cache-Control "no-cache, no-store, must-revalidate" always;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;
        add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; object-src 'none'; frame-ancestors 'self'; base-uri 'self'; form-action 'self'" always;
        try_files $uri =404;
    }

    # SPA fallback для React Router
    location / {
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;
        add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; object-src 'none'; frame-ancestors 'self'; base-uri 'self'; form-action 'self'" always;
        try_files $uri $uri/ /index.html;
    }
}
EOF

# =============================================================================
# ЧАСТЬ 2 из 7: Backend — __init__.py, core/, db/, schemas/*
# =============================================================================
log "Запись модулей ядра Backend, моделей БД, seed и Pydantic-схем..."

# -----------------------------------------------------------------------------
# Пакетные файлы __init__.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/__init__.py
EOF
cat << 'EOF' > backend/app/core/__init__.py
EOF
cat << 'EOF' > backend/app/db/__init__.py
EOF
cat << 'EOF' > backend/app/schemas/__init__.py
EOF
cat << 'EOF' > backend/app/services/__init__.py
EOF
cat << 'EOF' > backend/app/api/__init__.py
EOF
cat << 'EOF' > backend/app/api/v1/__init__.py
EOF

# -----------------------------------------------------------------------------
# backend/app/core/config.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/core/config.py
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
    app_version: str = "1.0.0"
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
EOF

# -----------------------------------------------------------------------------
# backend/app/core/sanitize.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/core/sanitize.py
"""
Серверный санитайзер HTML для описаний задач (защита от Stored XSS).
Использует только стандартную библиотеку Python (без внешних зависимостей).
Разрешает строго ограниченный список тегов форматирования и полностью удаляет
любые HTML-атрибуты (onclick, onerror, style, href и т.п.) и опасные теги.
"""
from __future__ import annotations

import html
from html.parser import HTMLParser

ALLOWED_TAGS = frozenset({
    "p", "br", "b", "strong", "i", "em", "u", "s", "strike",
    "h1", "h2", "h3", "ul", "ol", "li", "pre", "code", "blockquote", "div", "span",
})

VOID_TAGS = frozenset({"br"})

DROP_CONTENT_TAGS = frozenset({
    "script", "style", "iframe", "object", "embed", "svg", "math",
    "noscript", "template", "head", "title", "link", "meta",
})


class _StrictHtmlSanitizer(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._parts: list[str] = []
        self._open_stack: list[str] = []
        self._drop_depth: int = 0

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if t in DROP_CONTENT_TAGS:
            self._drop_depth += 1
            return
        if self._drop_depth > 0:
            return
        if t in ALLOWED_TAGS:
            if t in VOID_TAGS:
                self._parts.append(f"<{t}>")
            else:
                self._parts.append(f"<{t}>")
                self._open_stack.append(t)

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if self._drop_depth > 0:
            return
        if t in VOID_TAGS:
            self._parts.append(f"<{t}>")

    def handle_endtag(self, tag: str) -> None:
        t = tag.lower()
        if t in DROP_CONTENT_TAGS:
            if self._drop_depth > 0:
                self._drop_depth -= 1
            return
        if self._drop_depth > 0:
            return
        if t in ALLOWED_TAGS and t not in VOID_TAGS and t in self._open_stack:
            while self._open_stack:
                top = self._open_stack.pop()
                self._parts.append(f"</{top}>")
                if top == t:
                    break

    def handle_data(self, data: str) -> None:
        if self._drop_depth > 0:
            return
        self._parts.append(html.escape(data, quote=False))

    def get_result(self) -> str:
        while self._open_stack:
            top = self._open_stack.pop()
            self._parts.append(f"</{top}>")
        return "".join(self._parts)


class _TextExtractor(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._chunks: list[str] = []
        self._drop_depth: int = 0

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() in DROP_CONTENT_TAGS:
            self._drop_depth += 1

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() in DROP_CONTENT_TAGS and self._drop_depth > 0:
            self._drop_depth -= 1

    def handle_data(self, data: str) -> None:
        if self._drop_depth == 0:
            self._chunks.append(data)

    def get_text(self) -> str:
        return "".join(self._chunks).replace("\u00a0", " ")


def sanitize_rich_html(raw: str) -> str:
    """Очищает HTML-описание задачи от любых потенциально опасных тегов и атрибутов."""
    if not raw:
        return ""
    parser = _StrictHtmlSanitizer()
    parser.feed(raw)
    parser.close()
    return parser.get_result().strip()


def strip_html_to_text(raw: str) -> str:
    """Извлекает чистый текст из HTML для проверки непустоты описания."""
    if not raw:
        return ""
    extractor = _TextExtractor()
    extractor.feed(raw)
    extractor.close()
    return extractor.get_text()
EOF

# -----------------------------------------------------------------------------
# backend/app/core/security.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/core/security.py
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
EOF

# -----------------------------------------------------------------------------
# backend/app/core/rbac.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/core/rbac.py
"""
Зависимости FastAPI для аутентификации и гибкой проверки прав (RBAC).

Поддерживает:
- Извлечение JWT из HTTP-only cookie ИЛИ из заголовка Authorization: Bearer.
- Автоматический отзыв токенов после смены/сброса пароля (проверка iat >= password_changed_at).
- Проверку роли Администратора и гранулярных прав (с приоритетом индивидуальных переопределений).
"""
from __future__ import annotations

from collections.abc import Callable
from datetime import timezone

from fastapi import Depends, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from jwt import InvalidTokenError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.core.security import decode_access_token
from app.db.models import (
    PermissionCode,
    Role,
    RolePermission,
    User,
    UserPermissionOverride,
)
from app.db.session import get_db

# auto_error=False позволяет прозрачно перейти к чтению cookie, если Bearer не передан
_bearer_scheme = HTTPBearer(auto_error=False)


def _extract_token(
    request: Request,
    bearer: HTTPAuthorizationCredentials | None,
) -> str | None:
    """Извлекает JWT сначала из Authorization: Bearer, затем из HTTP-only cookie."""
    if bearer is not None and bearer.credentials:
        return bearer.credentials
    return request.cookies.get(settings.auth_cookie_name)


async def load_user_with_rbac(db: AsyncSession, user_id: int) -> User | None:
    """Загружает пользователя вместе с его ролью, правами роли и индивидуальными переопределениями."""
    stmt = (
        select(User)
        .where(User.id == user_id)
        .options(
            selectinload(User.role)
            .selectinload(Role.role_permissions)
            .selectinload(RolePermission.permission),
            selectinload(User.permission_overrides).selectinload(
                UserPermissionOverride.permission
            ),
        )
        .execution_options(populate_existing=True)
    )
    return (await db.execute(stmt)).scalar_one_or_none()


async def get_current_user(
    request: Request,
    bearer: HTTPAuthorizationCredentials | None = Depends(_bearer_scheme),
    db: AsyncSession = Depends(get_db),
) -> User:
    """
    Возвращает текущего аутентифицированного активного пользователя
    с предзагруженной RBAC-матрицей.
    """
    unauthorized_exc = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Требуется авторизация. Предоставьте действительный токен доступа.",
        headers={"WWW-Authenticate": "Bearer"},
    )
    token = _extract_token(request, bearer)
    if not token:
        raise unauthorized_exc
    try:
        payload = decode_access_token(token)
        user_id = int(payload["sub"])
        token_iat = int(payload["iat"])
    except (InvalidTokenError, KeyError, ValueError):
        raise unauthorized_exc

    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise unauthorized_exc
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Учетная запись отключена. Обратитесь к Администратору.",
        )

    # Проверка отзыва токена после смены или сброса пароля
    if user.password_changed_at is not None:
        pwd_changed_ts = int(
            user.password_changed_at.replace(tzinfo=timezone.utc).timestamp()
        )
        if token_iat < pwd_changed_ts:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Сессия устарела после смены пароля. Войдите в систему заново.",
                headers={"WWW-Authenticate": "Bearer"},
            )

    # Принудительная смена временного пароля на уровне API (невозможно обойти через прямой запрос)
    if user.must_change_password:
        allowed_paths = {
            f"{settings.api_v1_prefix}/auth/me",
            f"{settings.api_v1_prefix}/auth/change-password",
            f"{settings.api_v1_prefix}/auth/logout",
            f"{settings.api_v1_prefix}/settings/branding",
        }
        if request.url.path not in allowed_paths:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Требуется обязательная смена временного пароля.",
            )
    return user


def user_has_permission(user: User, permission: PermissionCode) -> bool:
    """Проверяет наличие указанного права у пользователя с учетом индивидуального приоритета."""
    return permission in user.resolve_effective_permissions()


def ensure_permission(user: User, permission: PermissionCode, custom_detail: str | None = None) -> None:
    """Императивная проверка права внутри сервисного слоя (выбрасывает HTTP 403)."""
    if not user_has_permission(user, permission):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=custom_detail
            or f"Недостаточно прав для выполнения действия (требуется право '{permission.value}').",
        )


async def require_admin(current_user: User = Depends(get_current_user)) -> User:
    """Зависимость для эндпоинтов, доступных строго Администраторам."""
    if not current_user.is_admin:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Доступ разрешен только пользователям с ролью «Администратор».",
        )
    return current_user


def require_permission(permission: PermissionCode) -> Callable[..., User]:
    """Фабрика FastAPI-зависимостей для проверки конкретного права доступа (RBAC)."""
    async def _checker(current_user: User = Depends(get_current_user)) -> User:
        ensure_permission(current_user, permission)
        return current_user
    return _checker
EOF

# -----------------------------------------------------------------------------
# backend/app/db/session.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/db/session.py
"""
Инициализация асинхронного движка SQLAlchemy 2.0 для MySQL 8
и FastAPI-зависимость для выдачи сессии БД на запрос.
"""
from __future__ import annotations

from collections.abc import AsyncGenerator

from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.core.config import settings

engine = create_async_engine(
    settings.database_url,
    echo=settings.db_echo,
    pool_pre_ping=True,
    pool_size=settings.db_pool_size,
    max_overflow=settings.db_max_overflow,
    pool_recycle=3600,  # Предотвращает обрыв простаивающих соединений MySQL (wait_timeout)
)

AsyncSessionLocal = async_sessionmaker(
    bind=engine,
    class_=AsyncSession,
    expire_on_commit=False,
    autoflush=False,
)


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    """Dependency для получения асинхронной сессии БД в обработчиках FastAPI."""
    async with AsyncSessionLocal() as session:
        try:
            yield session
        except Exception:
            await session.rollback()
            raise
EOF

# -----------------------------------------------------------------------------
# backend/app/db/models.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/db/models.py
"""
Модели базы данных корпоративного таск-менеджера.
Стек: Python 3.11+, SQLAlchemy 2.0 (ORM), MySQL 8.0 (InnoDB, utf8mb4).
Все временные метки хранятся в UTC (DATETIME без смещения часового пояса).
"""
from __future__ import annotations

import enum
from datetime import date, datetime
from typing import Optional

from sqlalchemy import (
    BigInteger,
    Boolean,
    CheckConstraint,
    Column,
    Date,
    DateTime,
    Enum as SAEnum,
    ForeignKey,
    Index,
    Integer,
    MetaData,
    String,
    Table,
    Text,
    UniqueConstraint,
    func,
)
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship

# Единое соглашение об именовании ограничений и индексов.
# Критично для корректной генерации и отката миграций Alembic в MySQL 8.
NAMING_CONVENTION: dict[str, str] = {
    "ix": "ix_%(column_0_label)s",
    "uq": "uq_%(table_name)s_%(column_0_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
    "fk": "fk_%(table_name)s_%(column_0_name)s_%(referred_table_name)s",
    "pk": "pk_%(table_name)s",
}

# Общие параметры таблиц MySQL 8
MYSQL_TABLE_KWARGS: dict[str, str] = {
    "mysql_engine": "InnoDB",
    "mysql_charset": "utf8mb4",
    "mysql_collate": "utf8mb4_unicode_ci",
}


def _enum_values(enum_cls: type[enum.Enum]) -> list[str]:
    """Хранить в БД значения (.value), а не имена (.name) перечислений."""
    return [member.value for member in enum_cls]


class Base(DeclarativeBase):
    """Базовый класс для всех ORM-моделей."""
    metadata = MetaData(naming_convention=NAMING_CONVENTION)


class TimestampMixin:
    """Миксин аудита времени создания и последнего обновления записи (UTC)."""
    created_at: Mapped[datetime] = mapped_column(
        DateTime,
        nullable=False,
        server_default=func.now(),
        comment="Дата и время создания записи (UTC)",
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime,
        nullable=False,
        server_default=func.now(),
        onupdate=func.now(),
        comment="Дата и время последнего обновления записи (UTC)",
    )


# =============================================================================
# Перечисления (Enums)
# =============================================================================
class RoleCode(enum.StrEnum):
    """Системные коды ролей пользователей."""
    ADMIN = "admin"        # Администратор (полный доступ, может быть несколько)
    MANAGER = "manager"    # Руководитель
    USER = "user"          # Пользователь


class PermissionCode(enum.StrEnum):
    """
    Коды настраиваемых прав доступа (RBAC).
    Настраиваются как на уровне роли, так и индивидуально для пользователя.
    """
    TASK_CREATE = "task:create"                    # Создание задач
    TASK_EDIT = "task:edit"                        # Редактирование описания и параметров задач
    TASK_CLOSE = "task:close"                      # Перевод задачи в закрытые статусы
    TASK_REOPEN = "task:reopen"                    # Возврат задачи из закрытого статуса в работу
    TASK_DELETE = "task:delete"                    # Удаление задач
    KANBAN_MANAGE_COLUMNS = "kanban:manage_columns"  # Управление колонками канбана и WIP-лимитами


class TaskPriority(enum.StrEnum):
    """Уровни приоритета задачи."""
    LOW = "low"            # Низкий
    MEDIUM = "medium"      # Средний
    HIGH = "high"          # Высокий
    CRITICAL = "critical"  # Критический


class SystemStatusCode(enum.StrEnum):
    """Коды базовых системных статусов канбана."""
    NEW = "new"                    # Новая
    IN_PROGRESS = "in_progress"    # На исполнении
    IN_REVIEW = "in_review"        # Исполнена, на подтверждении
    CLOSED = "closed"              # Закрыта (успешно)
    FAILED = "failed"              # Задача невыполнена (завалена)


# =============================================================================
# 1. Пользователи, роли и гибкий RBAC
# =============================================================================
class Role(Base, TimestampMixin):
    """Роли пользователей в системе (Администратор, Руководитель, Пользователь)."""
    __tablename__ = "roles"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    code: Mapped[RoleCode] = mapped_column(
        SAEnum(RoleCode, native_enum=False, length=32, validate_strings=True, values_callable=_enum_values),
        unique=True,
        nullable=False,
        comment="Системный код роли",
    )
    name: Mapped[str] = mapped_column(
        String(64), unique=True, nullable=False, comment="Отображаемое название роли"
    )
    description: Mapped[Optional[str]] = mapped_column(
        String(255), nullable=True, comment="Описание назначения роли"
    )

    users: Mapped[list[User]] = relationship("User", back_populates="role")
    role_permissions: Mapped[list[RolePermission]] = relationship(
        "RolePermission",
        back_populates="role",
        cascade="all, delete-orphan",
    )

    def __repr__(self) -> str:
        return f"<Role id={self.id} code={self.code!r}>"


class Permission(Base):
    """Справочник атомарных прав доступа для гибкой матрицы RBAC."""
    __tablename__ = "permissions"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    code: Mapped[PermissionCode] = mapped_column(
        SAEnum(PermissionCode, native_enum=False, length=64, validate_strings=True, values_callable=_enum_values),
        unique=True,
        nullable=False,
        comment="Уникальный код права доступа",
    )
    name: Mapped[str] = mapped_column(
        String(128), nullable=False, comment="Человекочитаемое название права"
    )
    description: Mapped[Optional[str]] = mapped_column(
        String(255), nullable=True, comment="Подробное описание действия, разрешаемого правом"
    )

    role_permissions: Mapped[list[RolePermission]] = relationship(
        "RolePermission",
        back_populates="permission",
        cascade="all, delete-orphan",
    )
    user_overrides: Mapped[list[UserPermissionOverride]] = relationship(
        "UserPermissionOverride",
        back_populates="permission",
        cascade="all, delete-orphan",
    )

    def __repr__(self) -> str:
        return f"<Permission id={self.id} code={self.code!r}>"


class RolePermission(Base, TimestampMixin):
    """
    Матрица прав доступа на уровне группы (роли).
    Хранит явный флаг is_granted для удобного переключения в интерфейсе администратора.
    """
    __tablename__ = "role_permissions"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    role_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("roles.id", ondelete="CASCADE"), primary_key=True
    )
    permission_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("permissions.id", ondelete="CASCADE"), primary_key=True
    )
    is_granted: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Разрешено ли право для роли по умолчанию",
    )

    role: Mapped[Role] = relationship("Role", back_populates="role_permissions")
    permission: Mapped[Permission] = relationship("Permission", back_populates="role_permissions")

    def __repr__(self) -> str:
        return (
            f"<RolePermission role_id={self.role_id} "
            f"permission_id={self.permission_id} is_granted={self.is_granted}>"
        )


class User(Base, TimestampMixin):
    """
    Учетная запись сотрудника.
    Аутентификация строго по username + password (без email и телефона).
    Создание и сброс паролей выполняет только Администратор.
    """
    __tablename__ = "users"
    __table_args__ = (
        Index("ix_users_role_id", "role_id"),
        Index("ix_users_is_active", "is_active"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    username: Mapped[str] = mapped_column(
        String(64), unique=True, nullable=False, index=True, comment="Уникальный логин для входа"
    )
    full_name: Mapped[str] = mapped_column(
        String(150), nullable=False, comment="ФИО / отображаемое имя сотрудника"
    )
    password_hash: Mapped[str] = mapped_column(
        String(255), nullable=False, comment="Хеш пароля (Argon2id)"
    )
    role_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("roles.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Назначенная роль пользователя",
    )
    is_active: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=True,
        server_default="1",
        comment="Флаг активности аккаунта (вместо физического удаления)",
    )
    must_change_password: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Требуется смена временного пароля при следующем входе",
    )
    password_changed_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime,
        nullable=True,
        comment="Время последней смены/сброса пароля (для отзыва старых JWT)",
    )

    role: Mapped[Role] = relationship("Role", back_populates="users")
    permission_overrides: Mapped[list[UserPermissionOverride]] = relationship(
        "UserPermissionOverride",
        back_populates="user",
        cascade="all, delete-orphan",
    )
    authored_tasks: Mapped[list[Task]] = relationship(
        "Task", foreign_keys="Task.author_id", back_populates="author"
    )
    assigned_tasks: Mapped[list[Task]] = relationship(
        "Task", foreign_keys="Task.assignee_id", back_populates="assignee"
    )
    closed_tasks: Mapped[list[Task]] = relationship(
        "Task", foreign_keys="Task.closed_by_id", back_populates="closed_by"
    )
    comments: Mapped[list[TaskComment]] = relationship("TaskComment", back_populates="author")
    uploaded_attachments: Mapped[list[TaskAttachment]] = relationship(
        "TaskAttachment", back_populates="uploaded_by"
    )

    @property
    def is_admin(self) -> bool:
        """Проверка, обладает ли пользователь ролью Администратора."""
        return self.role is not None and self.role.code == RoleCode.ADMIN

    def resolve_effective_permissions(self) -> set[PermissionCode]:
        """
        Вычисляет итоговый набор прав пользователя с учетом приоритета:
        1. Неактивный пользователь -> пустой набор.
        2. Администратор -> все права системы.
        3. Индивидуальные переопределения (user_permission_overrides) перекрывают права роли.
        4. Базовые права роли (role_permissions).

        Примечание: перед вызовом должны быть подгружены связи
        `role.role_permissions -> permission` и `permission_overrides -> permission`.
        """
        if not self.is_active:
            return set()
        if self.is_admin:
            return set(PermissionCode)

        effective: dict[PermissionCode, bool] = {}
        if self.role is not None:
            for rp in self.role.role_permissions:
                effective[rp.permission.code] = rp.is_granted
        for override in self.permission_overrides:
            effective[override.permission.code] = override.is_granted
        return {code for code, granted in effective.items() if granted}

    def __repr__(self) -> str:
        return f"<User id={self.id} username={self.username!r} active={self.is_active}>"


class UserPermissionOverride(Base, TimestampMixin):
    """
    Индивидуальное переопределение конкретного права для пользователя.
    Отсутствие записи означает наследование права от роли пользователя.
    Наличие записи с is_granted=True/False принудительно разрешает или запрещает право.
    """
    __tablename__ = "user_permission_overrides"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    user_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    permission_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("permissions.id", ondelete="CASCADE"), primary_key=True
    )
    is_granted: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        comment="True — индивидуально разрешить, False — индивидуально запретить",
    )

    user: Mapped[User] = relationship("User", back_populates="permission_overrides")
    permission: Mapped[Permission] = relationship("Permission", back_populates="user_overrides")

    def __repr__(self) -> str:
        return (
            f"<UserPermissionOverride user_id={self.user_id} "
            f"permission_id={self.permission_id} is_granted={self.is_granted}>"
        )


# =============================================================================
# 2. Справочники: Типы задач и Статусы (колонки канбана)
# =============================================================================
class TaskType(Base, TimestampMixin):
    """
    Типы задач (управляются Администратором: CRUD).
    По умолчанию: «Технические задачи» и «Организационные задачи».
    """
    __tablename__ = "task_types"
    __table_args__ = (
        CheckConstraint("color_hex REGEXP '^#[0-9A-Fa-f]{6}$'", name="color_hex_format"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(
        String(100), unique=True, nullable=False, comment="Название типа задачи"
    )
    color_hex: Mapped[str] = mapped_column(
        String(7),
        nullable=False,
        default="#2563EB",
        comment="Цвет метки типа задачи в формате HEX (#RRGGBB)",
    )
    is_active: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=True,
        server_default="1",
        comment="Доступен ли тип для выбора при создании новых задач",
    )

    tasks: Mapped[list[Task]] = relationship("Task", back_populates="task_type")

    def __repr__(self) -> str:
        return f"<TaskType id={self.id} name={self.name!r} color={self.color_hex!r}>"


class TaskStatus(Base, TimestampMixin):
    """
    Статусы задач, одновременно являющиеся колонками единой командной канбан-доски.
    Поддерживают сортировку, опциональный WIP-лимит и флаги закрытых статусов.
    """
    __tablename__ = "task_statuses"
    __table_args__ = (
        CheckConstraint("wip_limit IS NULL OR wip_limit > 0", name="wip_limit_positive"),
        CheckConstraint(
            "color_hex IS NULL OR color_hex REGEXP '^#[0-9A-Fa-f]{6}$'",
            name="status_color_hex_format",
        ),
        Index("ix_task_statuses_position", "position"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    code: Mapped[Optional[str]] = mapped_column(
        String(64),
        unique=True,
        nullable=True,
        comment="Системный код (заполнен для базовых статусов, может быть NULL у пользовательских)",
    )
    name: Mapped[str] = mapped_column(
        String(100), unique=True, nullable=False, comment="Название статуса / колонки канбана"
    )
    color_hex: Mapped[Optional[str]] = mapped_column(
        String(7), nullable=True, comment="Акцентный цвет заголовка колонки (#RRGGBB)"
    )
    position: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=0,
        comment="Порядок отображения колонки на канбан-доске (по возрастанию)",
    )
    wip_limit: Mapped[Optional[int]] = mapped_column(
        Integer,
        nullable=True,
        comment="Опциональный WIP-лимит (максимум задач в колонке; NULL — без лимита)",
    )
    is_closed: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Является ли статус финальным закрытым (требует права task:close)",
    )
    requires_completed_checklist: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Жесткая блокировка перевода, пока не выполнены все пункты чек-листа (True для «Закрыта»)",
    )
    is_system: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Защита базовых системных колонок от случайного удаления",
    )

    tasks: Mapped[list[Task]] = relationship("Task", back_populates="status")

    def __repr__(self) -> str:
        return (
            f"<TaskStatus id={self.id} name={self.name!r} "
            f"pos={self.position} closed={self.is_closed}>"
        )


# Таблица связи многие-ко-многим между задачами и тегами
task_tags = Table(
    "task_tags",
    Base.metadata,
    Column("task_id", Integer, ForeignKey("tasks.id", ondelete="CASCADE"), primary_key=True),
    Column("tag_id", Integer, ForeignKey("tags.id", ondelete="CASCADE"), primary_key=True),
    **MYSQL_TABLE_KWARGS,
)


class Tag(Base, TimestampMixin):
    """Теги для категоризации и быстрой фильтрации задач."""
    __tablename__ = "tags"
    __table_args__ = (
        CheckConstraint("color_hex REGEXP '^#[0-9A-Fa-f]{6}$'", name="tag_color_hex_format"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(
        String(64), unique=True, nullable=False, comment="Уникальное название тега"
    )
    color_hex: Mapped[str] = mapped_column(
        String(7),
        nullable=False,
        default="#475569",
        server_default="#475569",
        comment="Цвет тега в формате HEX (#RRGGBB)",
    )

    tasks: Mapped[list[Task]] = relationship(
        "Task", secondary=task_tags, back_populates="tags"
    )

    def __repr__(self) -> str:
        return f"<Tag id={self.id} name={self.name!r}>"


# =============================================================================
# 3. Задачи, чек-листы, вложения и комментарии
# =============================================================================
class Task(Base, TimestampMixin):
    """Основная сущность задачи на общей канбан-доске."""
    __tablename__ = "tasks"
    __table_args__ = (
        Index("ix_tasks_status_board_order", "status_id", "board_order"),
        Index("ix_tasks_assignee_id", "assignee_id"),
        Index("ix_tasks_author_id", "author_id"),
        Index("ix_tasks_task_type_id", "task_type_id"),
        Index("ix_tasks_deadline", "deadline"),
        Index("ix_tasks_priority", "priority"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    title: Mapped[str] = mapped_column(String(255), nullable=False, comment="Заголовок задачи")
    description: Mapped[str] = mapped_column(
        Text, nullable=False, comment="Подробное описание задачи в формате Markdown"
    )
    author_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        comment="От кого задача (автор / постановщик)",
    )
    assignee_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Ответственный исполнитель задачи",
    )
    priority: Mapped[TaskPriority] = mapped_column(
        SAEnum(TaskPriority, native_enum=False, length=16, validate_strings=True, values_callable=_enum_values),
        nullable=False,
        default=TaskPriority.MEDIUM,
        server_default=TaskPriority.MEDIUM.value,
        comment="Приоритет задачи",
    )
    task_type_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("task_types.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Тип задачи",
    )
    status_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("task_statuses.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Текущий статус (колонка на канбан-доске)",
    )
    deadline: Mapped[date] = mapped_column(
        Date, nullable=False, comment="Срок выполнения задачи (дата дедлайна)"
    )
    board_order: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=0,
        server_default="0",
        comment="Порядок сортировки карточки внутри колонки канбана",
    )
    closed_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime,
        nullable=True,
        comment="Дата и время перевода в финальный закрытый статус (UTC)",
    )
    closed_by_id: Mapped[Optional[int]] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="SET NULL"),
        nullable=True,
        comment="Пользователь, закрывший задачу",
    )

    author: Mapped[User] = relationship(
        "User", foreign_keys=[author_id], back_populates="authored_tasks"
    )
    assignee: Mapped[User] = relationship(
        "User", foreign_keys=[assignee_id], back_populates="assigned_tasks"
    )
    closed_by: Mapped[Optional[User]] = relationship(
        "User", foreign_keys=[closed_by_id], back_populates="closed_tasks"
    )
    task_type: Mapped[TaskType] = relationship("TaskType", back_populates="tasks")
    status: Mapped[TaskStatus] = relationship("TaskStatus", back_populates="tasks")
    checklist_items: Mapped[list[TaskChecklistItem]] = relationship(
        "TaskChecklistItem",
        back_populates="task",
        cascade="all, delete-orphan",
        order_by="TaskChecklistItem.position.asc(), TaskChecklistItem.id.asc()",
    )
    attachments: Mapped[list[TaskAttachment]] = relationship(
        "TaskAttachment",
        back_populates="task",
        cascade="all, delete-orphan",
        order_by="TaskAttachment.created_at.desc()",
    )
    comments: Mapped[list[TaskComment]] = relationship(
        "TaskComment",
        back_populates="task",
        cascade="all, delete-orphan",
        order_by="TaskComment.created_at.asc()",
    )
    tags: Mapped[list[Tag]] = relationship(
        "Tag",
        secondary=task_tags,
        back_populates="tasks",
        order_by="Tag.name.asc()",
    )

    @property
    def incomplete_checklist_count(self) -> int:
        """Количество невыполненных пунктов чек-листа (при подгруженных checklist_items)."""
        return sum(1 for item in self.checklist_items if not item.is_completed)

    def can_transition_to(self, target_status: TaskStatus) -> tuple[bool, Optional[str]]:
        """
        Доменная проверка возможности перевода задачи в целевой статус.
        Жестко блокирует перевод в статус «Закрыта» при наличии невыполненных пунктов чек-листа.
        """
        if target_status.requires_completed_checklist and self.incomplete_checklist_count > 0:
            return (
                False,
                (
                    f"Невозможно перевести задачу в статус «{target_status.name}»: "
                    f"осталось невыполненных пунктов чек-листа: {self.incomplete_checklist_count}."
                ),
            )
        return True, None

    def __repr__(self) -> str:
        return f"<Task id={self.id} title={self.title!r} status_id={self.status_id}>"


class TaskChecklistItem(Base, TimestampMixin):
    """
    Пункт чек-листа / подзадача.
    Невыполненные пункты жестко блокируют перевод основной задачи в статус «Закрыта».
    """
    __tablename__ = "task_checklist_items"
    __table_args__ = (
        Index("ix_task_checklist_items_task_pos", "task_id", "position"),
        Index("ix_task_checklist_items_task_completed", "task_id", "is_completed"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    task_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("tasks.id", ondelete="CASCADE"), nullable=False
    )
    title: Mapped[str] = mapped_column(
        String(255), nullable=False, comment="Текст пункта чек-листа"
    )
    is_completed: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Отметка о выполнении пункта",
    )
    position: Mapped[int] = mapped_column(
        Integer,
        nullable=False,
        default=0,
        server_default="0",
        comment="Порядок сортировки пункта в чек-листе",
    )
    completed_by_id: Mapped[Optional[int]] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="SET NULL"),
        nullable=True,
        comment="Кто отметил пункт выполненным",
    )
    completed_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime, nullable=True, comment="Когда пункт был отмечен выполненным (UTC)"
    )

    task: Mapped[Task] = relationship("Task", back_populates="checklist_items")
    completed_by: Mapped[Optional[User]] = relationship("User")

    def __repr__(self) -> str:
        return (
            f"<TaskChecklistItem id={self.id} task_id={self.task_id} "
            f"completed={self.is_completed}>"
        )


class TaskAttachment(Base):
    """
    Метаданные вложения к задаче.
    Сам файл хранится на диске в примонтированном Docker volume.
    """
    __tablename__ = "task_attachments"
    __table_args__ = (
        CheckConstraint("file_size_bytes > 0", name="attachment_size_positive"),
        Index("ix_task_attachments_task_id", "task_id"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    task_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("tasks.id", ondelete="CASCADE"), nullable=False
    )
    uploaded_by_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Кто загрузил файл",
    )
    original_filename: Mapped[str] = mapped_column(
        String(255), nullable=False, comment="Исходное имя файла для отображения и скачивания"
    )
    stored_filename: Mapped[str] = mapped_column(
        String(255), unique=True, nullable=False, comment="Уникальное UUID-имя файла на диске"
    )
    storage_path: Mapped[str] = mapped_column(
        String(512), nullable=False, comment="Относительный путь к файлу внутри volume вложений"
    )
    mime_type: Mapped[str] = mapped_column(
        String(127),
        nullable=False,
        default="application/octet-stream",
        comment="MIME-тип файла",
    )
    file_size_bytes: Mapped[int] = mapped_column(
        BigInteger, nullable=False, comment="Размер файла в байтах"
    )
    sha256_hash: Mapped[Optional[str]] = mapped_column(
        String(64),
        nullable=True,
        comment="Контрольная сумма SHA-256 для проверки целостности файла",
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime, nullable=False, server_default=func.now(), comment="Дата и время загрузки (UTC)"
    )

    task: Mapped[Task] = relationship("Task", back_populates="attachments")
    uploaded_by: Mapped[User] = relationship("User", back_populates="uploaded_attachments")

    def __repr__(self) -> str:
        return (
            f"<TaskAttachment id={self.id} task_id={self.task_id} "
            f"file={self.original_filename!r}>"
        )


class TaskComment(Base, TimestampMixin):
    """Комментарии к задаче (могут оставлять все активные пользователи)."""
    __tablename__ = "task_comments"
    __table_args__ = (
        Index("ix_task_comments_task_created", "task_id", "created_at"),
        MYSQL_TABLE_KWARGS,
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    task_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("tasks.id", ondelete="CASCADE"), nullable=False
    )
    author_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        comment="Автор комментария",
    )
    body: Mapped[str] = mapped_column(Text, nullable=False, comment="Текст комментария")
    is_edited: Mapped[bool] = mapped_column(
        Boolean,
        nullable=False,
        default=False,
        server_default="0",
        comment="Признак того, что комментарий редактировался",
    )

    task: Mapped[Task] = relationship("Task", back_populates="comments")
    author: Mapped[User] = relationship("User", back_populates="comments")

    def __repr__(self) -> str:
        return f"<TaskComment id={self.id} task_id={self.task_id} author_id={self.author_id}>"


class AppSetting(Base, TimestampMixin):
    """Системные настройки приложения (ключ-значение, например название приложения)."""
    __tablename__ = "app_settings"
    __table_args__ = (MYSQL_TABLE_KWARGS,)

    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    value: Mapped[str] = mapped_column(String(255), nullable=False)

    def __repr__(self) -> str:
        return f"<AppSetting key={self.key!r}>"
EOF

# -----------------------------------------------------------------------------
# backend/app/db/seed.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/db/seed.py
"""
Идемпотентный скрипт начального заполнения базы данных (seed).

Выполняет создание:
- Трех системных ролей («Администратор», «Руководитель», «Пользователь»).
- Справочника настраиваемых прав доступа (RBAC).
- Дефолтных матриц прав для ролей (без перезаписи ручных правок при повторном запуске).
- Базовых типов задач («Технические задачи», «Организационные задачи») с HEX-цветами.
- Базовых статусов / колонок канбана («Новая», «На исполнении»,
  «Исполнена, на подтверждении», «Закрыта», «Задача невыполнена»).
- Первого Администратора (если в системе еще нет ни одного администратора).

Запуск:
    DATABASE_URL="mysql+aiomysql://user:pass@localhost:3306/taskmanager"
    SEED_ADMIN_USERNAME="admin"
    SEED_ADMIN_PASSWORD="StrongPassword123!"
    python -m app.db.seed
"""
from __future__ import annotations

import asyncio
import logging
import os
import sys
from datetime import datetime, timezone

from argon2 import PasswordHasher
from argon2.profiles import RFC_9106_LOW_MEMORY
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.db.models import (
    AppSetting,
    Permission,
    PermissionCode,
    Role,
    RoleCode,
    RolePermission,
    SystemStatusCode,
    TaskStatus,
    TaskType,
    User,
)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger("db.seed")

# Безопасное хеширование паролей Argon2id (современный стандарт OWASP)
password_hasher = PasswordHasher.from_parameters(RFC_9106_LOW_MEMORY)

# =============================================================================
# Конфигурация базовых справочников
# =============================================================================
DEFAULT_ROLES: list[dict[str, object]] = [
    {
        "code": RoleCode.ADMIN,
        "name": "Администратор",
        "description": "Полный доступ к системе, управлению пользователями, типами задач и матрицей прав.",
    },
    {
        "code": RoleCode.MANAGER,
        "name": "Руководитель",
        "description": "Управление задачами, закрытие задач и настройка колонок канбана (настраивается через RBAC).",
    },
    {
        "code": RoleCode.USER,
        "name": "Пользователь",
        "description": "Работа с назначенными задачами, чек-листами, вложениями и комментариями.",
    },
]

DEFAULT_PERMISSIONS: list[dict[str, object]] = [
    {
        "code": PermissionCode.TASK_CREATE,
        "name": "Создание задач",
        "description": "Разрешает создавать новые задачи на канбан-доске.",
    },
    {
        "code": PermissionCode.TASK_EDIT,
        "name": "Редактирование задач",
        "description": "Разрешает изменять заголовок, Markdown-описание, приоритет, тип, исполнителя и дедлайн.",
    },
    {
        "code": PermissionCode.TASK_CLOSE,
        "name": "Перевод в закрытые статусы",
        "description": "Разрешает переводить задачи в финальные статусы «Закрыта» и «Задача невыполнена».",
    },
    {
        "code": PermissionCode.TASK_REOPEN,
        "name": "Возврат из закрытых статусов",
        "description": "Разрешает возвращать закрытые задачи обратно в работу.",
    },
    {
        "code": PermissionCode.TASK_DELETE,
        "name": "Удаление задач",
        "description": "Разрешает безвозвратно удалять задачи.",
    },
    {
        "code": PermissionCode.KANBAN_MANAGE_COLUMNS,
        "name": "Управление колонками канбана",
        "description": "Разрешает создавать, переименовывать, сортировать колонки канбана и задавать WIP-лимиты.",
    },
]

# Дефолтная матрица прав для каждой роли
DEFAULT_ROLE_PERMISSION_MATRIX: dict[RoleCode, dict[PermissionCode, bool]] = {
    RoleCode.ADMIN: {code: True for code in PermissionCode},
    RoleCode.MANAGER: {
        PermissionCode.TASK_CREATE: True,
        PermissionCode.TASK_EDIT: True,
        PermissionCode.TASK_CLOSE: True,
        PermissionCode.TASK_REOPEN: True,
        PermissionCode.TASK_DELETE: False,
        PermissionCode.KANBAN_MANAGE_COLUMNS: True,
    },
    RoleCode.USER: {
        PermissionCode.TASK_CREATE: True,
        PermissionCode.TASK_EDIT: False,
        PermissionCode.TASK_CLOSE: False,
        PermissionCode.TASK_REOPEN: False,
        PermissionCode.TASK_DELETE: False,
        PermissionCode.KANBAN_MANAGE_COLUMNS: False,
    },
}

DEFAULT_TASK_TYPES: list[dict[str, str]] = [
    {"name": "Технические задачи", "color_hex": "#2563EB"},   # Синий
    {"name": "Организационные задачи", "color_hex": "#7C3AED"},  # Фиолетовый
]

DEFAULT_TASK_STATUSES: list[dict[str, object]] = [
    {
        "code": SystemStatusCode.NEW.value,
        "name": "Новая",
        "color_hex": "#64748B",
        "position": 10,
        "wip_limit": None,
        "is_closed": False,
        "requires_completed_checklist": False,
        "is_system": True,
    },
    {
        "code": SystemStatusCode.IN_PROGRESS.value,
        "name": "На исполнении",
        "color_hex": "#3B82F6",
        "position": 20,
        "wip_limit": None,
        "is_closed": False,
        "requires_completed_checklist": False,
        "is_system": False,
    },
    {
        "code": SystemStatusCode.IN_REVIEW.value,
        "name": "Исполнена, на подтверждении",
        "color_hex": "#F59E0B",
        "position": 30,
        "wip_limit": None,
        "is_closed": False,
        "requires_completed_checklist": False,
        "is_system": False,
    },
    {
        "code": SystemStatusCode.CLOSED.value,
        "name": "Закрыта",
        "color_hex": "#10B981",
        "position": 40,
        "wip_limit": None,
        "is_closed": True,
        "requires_completed_checklist": True,  # Жесткая блокировка при невыполненном чек-листе
        "is_system": True,
    },
    {
        "code": SystemStatusCode.FAILED.value,
        "name": "Задача невыполнена",
        "color_hex": "#EF4444",
        "position": 50,
        "wip_limit": None,
        "is_closed": True,
        "requires_completed_checklist": False,  # Заваленную задачу можно закрыть без 100% чек-листа
        "is_system": True,
    },
]


# =============================================================================
# Функции идемпотентного заполнения
# =============================================================================
async def seed_roles(session: AsyncSession) -> dict[RoleCode, Role]:
    """Создает отсутствующие системные роли и возвращает словарь {code: Role}."""
    result = await session.execute(select(Role))
    existing = {role.code: role for role in result.scalars().all()}
    for item in DEFAULT_ROLES:
        code = item["code"]
        if code not in existing:
            role = Role(
                code=code,
                name=str(item["name"]),
                description=str(item["description"]),
            )
            session.add(role)
            existing[code] = role
            logger.info("Создана роль: %s (%s)", item["name"], code.value)
    await session.flush()
    return existing


async def seed_permissions(session: AsyncSession) -> dict[PermissionCode, Permission]:
    """Создает отсутствующие записи в справочнике прав и возвращает {code: Permission}."""
    result = await session.execute(select(Permission))
    existing = {perm.code: perm for perm in result.scalars().all()}
    for item in DEFAULT_PERMISSIONS:
        code = item["code"]
        if code not in existing:
            perm = Permission(
                code=code,
                name=str(item["name"]),
                description=str(item["description"]),
            )
            session.add(perm)
            existing[code] = perm
            logger.info("Создано право доступа: %s", code.value)
    await session.flush()
    return existing


async def seed_role_permissions(
    session: AsyncSession,
    roles: dict[RoleCode, Role],
    permissions: dict[PermissionCode, Permission],
) -> None:
    """
    Заполняет дефолтную матрицу прав для ролей.
    Уже существующие пары (role_id, permission_id) НЕ перезаписываются,
    чтобы сохранить ручные настройки Администратора при перезапусках.
    """
    result = await session.execute(select(RolePermission))
    existing_pairs = {(rp.role_id, rp.permission_id) for rp in result.scalars().all()}
    created_count = 0
    for role_code, perm_map in DEFAULT_ROLE_PERMISSION_MATRIX.items():
        role = roles[role_code]
        for perm_code, is_granted in perm_map.items():
            perm = permissions[perm_code]
            pair = (role.id, perm.id)
            if pair not in existing_pairs:
                session.add(
                    RolePermission(
                        role_id=role.id,
                        permission_id=perm.id,
                        is_granted=is_granted,
                    )
                )
                created_count += 1
    if created_count > 0:
        logger.info("Добавлено записей в матрицу прав ролей: %d", created_count)


async def seed_task_types(session: AsyncSession) -> None:
    """Создает базовые типы задач (Технические и Организационные)."""
    result = await session.execute(select(TaskType.name))
    existing_names = set(result.scalars().all())
    for item in DEFAULT_TASK_TYPES:
        if item["name"] not in existing_names:
            session.add(
                TaskType(
                    name=item["name"],
                    color_hex=item["color_hex"],
                    is_active=True,
                )
            )
            logger.info("Создан тип задач: %s (%s)", item["name"], item["color_hex"])


async def seed_task_statuses(session: AsyncSession) -> None:
    """Создает базовые колонки канбана / статусы задач."""
    result = await session.execute(select(TaskStatus))
    existing_statuses = result.scalars().all()
    existing_codes = {s.code for s in existing_statuses if s.code is not None}
    existing_names = {s.name for s in existing_statuses}
    for item in DEFAULT_TASK_STATUSES:
        if item["code"] not in existing_codes and item["name"] not in existing_names:
            session.add(
                TaskStatus(
                    code=str(item["code"]),
                    name=str(item["name"]),
                    color_hex=str(item["color_hex"]),
                    position=int(item["position"]),
                    wip_limit=item["wip_limit"],  # type: ignore[arg-type]
                    is_closed=bool(item["is_closed"]),
                    requires_completed_checklist=bool(item["requires_completed_checklist"]),
                    is_system=bool(item["is_system"]),
                )
            )
            logger.info("Создан статус канбана: %s", item["name"])


async def seed_initial_admin(session: AsyncSession, admin_role: Role) -> None:
    """
    Создает первого Администратора, если в БД еще нет ни одного пользователя с ролью admin.
    Учетные данные берутся из переменных окружения SEED_ADMIN_*.
    """
    admin_count_stmt = select(func.count(User.id)).where(User.role_id == admin_role.id)
    admin_count = (await session.execute(admin_count_stmt)).scalar_one()
    if admin_count > 0:
        logger.info("Администратор уже существует (кол-во: %d). Пропуск создания.", admin_count)
        return

    username = os.getenv("SEED_ADMIN_USERNAME", "admin").strip()
    full_name = os.getenv("SEED_ADMIN_FULL_NAME", "Администратор").strip()
    raw_password = os.getenv("SEED_ADMIN_PASSWORD", "")
    used_fallback_password = False
    if not raw_password:
        raw_password = "ChangeMe_Admin123!"
        used_fallback_password = True
        logger.warning(
            "Переменная SEED_ADMIN_PASSWORD не задана! Использован временный пароль "
            "с обязательной сменой при первом входе."
        )

    # Проверка, не занят ли логин обычным пользователем
    existing_user = (
        await session.execute(select(User).where(User.username == username))
    ).scalar_one_or_none()
    if existing_user is not None:
        logger.error(
            "Невозможно создать администратора: логин '%s' уже занят другим пользователем.",
            username,
        )
        return

    now_utc = datetime.now(timezone.utc).replace(tzinfo=None)
    admin_user = User(
        username=username,
        full_name=full_name,
        password_hash=password_hasher.hash(raw_password),
        role_id=admin_role.id,
        is_active=True,
        must_change_password=used_fallback_password,
        password_changed_at=now_utc,
    )
    session.add(admin_user)
    logger.info("Создан первый Администратор: логин='%s', ФИО='%s'", username, full_name)


async def seed_app_settings(session: AsyncSession) -> None:
    """Создает базовые системные настройки (название приложения), если их еще нет."""
    existing = await session.get(AppSetting, "app_title")
    if existing is None:
        session.add(AppSetting(key="app_title", value="Таск-менеджер"))
        logger.info("Создана настройка по умолчанию: app_title='Таск-менеджер'")


async def run_seed(database_url: str) -> None:
    """Запускает полный цикл инициализации БД в рамках одной транзакции."""
    engine = create_async_engine(database_url, echo=False, pool_pre_ping=True)
    session_factory = async_sessionmaker(engine, expire_on_commit=False)
    try:
        async with session_factory() as session:
            async with session.begin():
                roles = await seed_roles(session)
                permissions = await seed_permissions(session)
                await seed_role_permissions(session, roles, permissions)
                await seed_task_types(session)
                await seed_task_statuses(session)
                await seed_initial_admin(session, roles[RoleCode.ADMIN])
                await seed_app_settings(session)
        logger.info("Инициализация базы данных (seed) успешно завершена.")
    except Exception:
        logger.exception("Ошибка при выполнении начального заполнения БД.")
        raise
    finally:
        await engine.dispose()


def main() -> None:
    """Точка входа CLI-скрипта."""
    database_url = os.getenv(
        "DATABASE_URL",
        "mysql+aiomysql://taskuser:taskpass@localhost:3306/taskmanager?charset=utf8mb4",
    )
    try:
        asyncio.run(run_seed(database_url))
    except Exception:
        sys.exit(1)


if __name__ == "__main__":
    main()
EOF

# -----------------------------------------------------------------------------
# backend/app/schemas/auth.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/schemas/auth.py
"""
Pydantic v2 DTO-схемы для аутентификации, управления пользователями и настройки RBAC.
"""
from __future__ import annotations

from datetime import datetime
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

from app.core.config import settings
from app.db.models import PermissionCode, RoleCode


# =============================================================================
# Роли и права (RBAC)
# =============================================================================
class RoleOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    code: RoleCode
    name: str
    description: Optional[str] = None


class PermissionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    code: PermissionCode
    name: str
    description: Optional[str] = None


class RolePermissionItem(BaseModel):
    permission_code: PermissionCode
    permission_name: str
    description: Optional[str] = None
    is_granted: bool


class RolePermissionsMatrixOut(BaseModel):
    role: RoleOut
    permissions: list[RolePermissionItem]


class RolePermissionsUpdateIn(BaseModel):
    """Обновление матрицы прав для конкретной роли (Руководитель / Пользователь)."""
    permissions: dict[PermissionCode, bool] = Field(
        ..., description="Словарь {код_права: True/False}"
    )


class UserPermissionDetailOut(BaseModel):
    """Детализация права пользователя с указанием источника (роль или переопределение)."""
    permission_code: PermissionCode
    permission_name: str
    description: Optional[str] = None
    role_granted: bool
    override_granted: Optional[bool] = Field(
        default=None,
        description="None — наследуется от роли, True/False — индивидуальное переопределение",
    )
    effective_granted: bool
    source: Literal["admin", "override", "role"]


class UserPermissionsOut(BaseModel):
    user_id: int
    username: str
    full_name: str
    role: RoleOut
    permissions: list[UserPermissionDetailOut]


class UserPermissionOverridesUpdateIn(BaseModel):
    """
    Обновление индивидуальных прав пользователя.
    Передача значения `None` удаляет переопределение (возврат к наследованию от роли).
    """
    overrides: dict[PermissionCode, Optional[bool]] = Field(
        ..., description="Словарь {код_права: True | False | None}"
    )


# =============================================================================
# Пользователи и аутентификация
# =============================================================================
class UserShortOut(BaseModel):
    """Компактное представление пользователя для карточек задач и комментариев."""
    model_config = ConfigDict(from_attributes=True)
    id: int
    username: str
    full_name: str
    is_active: bool


class UserOut(BaseModel):
    """Полный профиль пользователя."""
    model_config = ConfigDict(from_attributes=True)
    id: int
    username: str
    full_name: str
    role: RoleOut
    is_active: bool
    must_change_password: bool
    password_changed_at: Optional[datetime] = None
    created_at: datetime
    updated_at: datetime


class CurrentUserOut(UserOut):
    """Профиль текущего пользователя с вычисленными эффективными правами."""
    effective_permissions: list[PermissionCode]


class LoginIn(BaseModel):
    username: str = Field(..., min_length=2, max_length=64)
    password: str = Field(..., min_length=1, max_length=128)

    @field_validator("username")
    @classmethod
    def normalize_username(cls, v: str) -> str:
        return v.strip()


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    user: CurrentUserOut


class ChangeOwnPasswordIn(BaseModel):
    current_password: str = Field(..., min_length=1, max_length=128)
    new_password: str = Field(..., min_length=settings.min_password_length, max_length=128)


class AdminCreateUserIn(BaseModel):
    username: str = Field(
        ...,
        min_length=3,
        max_length=64,
        pattern=r"^[a-zA-Z0-9_.-]+$",
        description="Латинские буквы, цифры, символы _ . -",
    )
    full_name: str = Field(..., min_length=2, max_length=150)
    password: str = Field(..., min_length=settings.min_password_length, max_length=128)
    role_code: RoleCode = RoleCode.USER
    must_change_password: bool = True


class AdminUpdateUserIn(BaseModel):
    full_name: Optional[str] = Field(default=None, min_length=2, max_length=150)
    role_code: Optional[RoleCode] = None
    is_active: Optional[bool] = None


class AdminResetPasswordIn(BaseModel):
    new_password: str = Field(..., min_length=settings.min_password_length, max_length=128)
    must_change_password: bool = True


class UserDeleteResultOut(BaseModel):
    user_id: int
    action: Literal["deleted", "deactivated"]
    message: str
EOF

# -----------------------------------------------------------------------------
# backend/app/schemas/task.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/schemas/task.py
"""
Pydantic v2 DTO-схемы для типов задач, тегов, колонок канбана,
задач, чек-листов, вложений, комментариев, календаря и аналитики.
"""
from __future__ import annotations

from datetime import date, datetime
from typing import Optional

from pydantic import BaseModel, ConfigDict, Field

from app.db.models import TaskPriority
from app.schemas.auth import UserShortOut

HEX_COLOR_PATTERN = r"^#[0-9A-Fa-f]{6}$"


# =============================================================================
# Типы задач и теги
# =============================================================================
class TaskTypeCreateIn(BaseModel):
    name: str = Field(..., min_length=2, max_length=100)
    color_hex: str = Field(default="#2563EB", pattern=HEX_COLOR_PATTERN)
    is_active: bool = True


class TaskTypeUpdateIn(BaseModel):
    name: Optional[str] = Field(default=None, min_length=2, max_length=100)
    color_hex: Optional[str] = Field(default=None, pattern=HEX_COLOR_PATTERN)
    is_active: Optional[bool] = None


class TaskTypeOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str
    color_hex: str
    is_active: bool
    created_at: datetime
    updated_at: datetime


class TagCreateIn(BaseModel):
    name: str = Field(..., min_length=1, max_length=64)
    color_hex: str = Field(default="#475569", pattern=HEX_COLOR_PATTERN)


class TagUpdateIn(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=64)
    color_hex: Optional[str] = Field(default=None, pattern=HEX_COLOR_PATTERN)


class TagOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str
    color_hex: str


# =============================================================================
# Статусы (колонки канбана)
# =============================================================================
class KanbanColumnCreateIn(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    color_hex: Optional[str] = Field(default="#64748B", pattern=HEX_COLOR_PATTERN)
    position: Optional[int] = Field(default=None, ge=0)
    wip_limit: Optional[int] = Field(default=None, ge=1)
    is_closed: bool = False
    requires_completed_checklist: bool = False


class KanbanColumnUpdateIn(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=100)
    color_hex: Optional[str] = Field(default=None, pattern=HEX_COLOR_PATTERN)
    position: Optional[int] = Field(default=None, ge=0)
    wip_limit: Optional[int] = Field(default=None, ge=1)
    clear_wip_limit: bool = Field(
        default=False,
        description="Установить True, чтобы снять WIP-лимит (wip_limit = NULL)",
    )
    is_closed: Optional[bool] = None
    requires_completed_checklist: Optional[bool] = None


class KanbanColumnsReorderIn(BaseModel):
    """Упорядоченный список ID всех колонок (или переставляемой группы)."""
    column_ids: list[int] = Field(..., min_length=1)


class KanbanColumnOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    code: Optional[str] = None
    name: str
    color_hex: Optional[str] = None
    position: int
    wip_limit: Optional[int] = None
    is_closed: bool
    requires_completed_checklist: bool
    is_system: bool


# =============================================================================
# Чек-листы, вложения и комментарии
# =============================================================================
class ChecklistItemCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    position: Optional[int] = Field(default=None, ge=0)


class ChecklistItemUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    is_completed: Optional[bool] = None
    position: Optional[int] = Field(default=None, ge=0)


class ChecklistItemOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    task_id: int
    title: str
    is_completed: bool
    position: int
    completed_by: Optional[UserShortOut] = None
    completed_at: Optional[datetime] = None
    created_at: datetime
    updated_at: datetime


class AttachmentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    task_id: int
    uploaded_by: UserShortOut
    original_filename: str
    mime_type: str
    file_size_bytes: int
    sha256_hash: Optional[str] = None
    created_at: datetime


class CommentCreateIn(BaseModel):
    body: str = Field(..., min_length=1, max_length=10000)


class CommentUpdateIn(BaseModel):
    body: str = Field(..., min_length=1, max_length=10000)


class CommentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    task_id: int
    author: UserShortOut
    body: str
    is_edited: bool
    created_at: datetime
    updated_at: datetime


# =============================================================================
# Задачи
# =============================================================================
class TaskCreateIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: str = Field(..., min_length=1, description="Описание задачи в формате Markdown")
    author_id: Optional[int] = Field(
        default=None,
        description="От кого задача (по умолчанию — текущий пользователь)",
    )
    assignee_id: int
    priority: TaskPriority = TaskPriority.MEDIUM
    task_type_id: int
    status_id: Optional[int] = Field(
        default=None,
        description="Начальный статус (по умолчанию системный статус «Новая»)",
    )
    deadline: date
    tag_ids: list[int] = Field(default_factory=list)
    checklist_items: list[str] = Field(
        default_factory=list,
        description="Опциональный начальный список пунктов чек-листа",
    )


class TaskUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=255)
    description: Optional[str] = Field(default=None, min_length=1)
    author_id: Optional[int] = None
    assignee_id: Optional[int] = None
    priority: Optional[TaskPriority] = None
    task_type_id: Optional[int] = None
    status_id: Optional[int] = None
    deadline: Optional[date] = None
    tag_ids: Optional[list[int]] = None


class TaskCardOut(BaseModel):
    """Карточка задачи для списка и канбан-доски."""
    id: int
    title: str
    priority: TaskPriority
    deadline: date
    board_order: int
    author: UserShortOut
    assignee: UserShortOut
    task_type: TaskTypeOut
    status: KanbanColumnOut
    tags: list[TagOut]
    checklist_total: int
    checklist_completed: int
    attachments_count: int
    comments_count: int
    closed_at: Optional[datetime] = None
    created_at: datetime
    updated_at: datetime


class TaskDetailOut(TaskCardOut):
    """Полная карточка задачи с Markdown-описанием, чек-листом, вложениями и комментариями."""
    description: str
    closed_by: Optional[UserShortOut] = None
    checklist_items: list[ChecklistItemOut]
    attachments: list[AttachmentOut]
    comments: list[CommentOut]


class TaskListResponseOut(BaseModel):
    total: int
    limit: int
    offset: int
    items: list[TaskCardOut]


# =============================================================================
# Канбан-доска (перемещение карточек и представление доски)
# =============================================================================
class MoveTaskIn(BaseModel):
    target_status_id: int
    target_position: int = Field(
        default=0,
        ge=0,
        description="Новая позиция (0-based индекс) внутри целевой колонки",
    )


class KanbanBoardColumnOut(KanbanColumnOut):
    tasks_count: int
    wip_exceeded: bool
    tasks: list[TaskCardOut]


class KanbanBoardOut(BaseModel):
    columns: list[KanbanBoardColumnOut]
    total_tasks: int


# =============================================================================
# Календарь
# =============================================================================
class CalendarTaskOut(BaseModel):
    id: int
    title: str
    deadline: date
    priority: TaskPriority
    task_type: TaskTypeOut
    status: KanbanColumnOut
    assignee: UserShortOut
    tags: list[TagOut]
    is_overdue: bool


class QuickDeadlineUpdateIn(BaseModel):
    deadline: date


# =============================================================================
# Краткая аналитика по сотрудникам
# =============================================================================
class EmployeeAnalyticsItemOut(BaseModel):
    user_id: int
    username: str
    full_name: str
    role_name: str
    is_active: bool
    completed_count: int = Field(..., description="Количество задач в статусе «Закрыта»")
    failed_count: int = Field(..., description="Количество задач в статусе «Задача невыполнена»")
    total_finalized: int = Field(..., description="Сумма закрытых и заваленных задач")
    in_progress_count: int = Field(..., description="Текущие открытые (незавершенные) задачи")
    completed_percent: float = Field(..., description="Доля успешно выполненных задач (%)")
    failed_percent: float = Field(..., description="Доля заваленных задач (%)")


class TeamAnalyticsSummaryOut(BaseModel):
    total_completed: int
    total_failed: int
    total_finalized: int
    total_in_progress: int
    completed_percent: float
    failed_percent: float


class EmployeeAnalyticsResponseOut(BaseModel):
    date_from: Optional[date] = None
    date_to: Optional[date] = None
    summary: TeamAnalyticsSummaryOut
    employees: list[EmployeeAnalyticsItemOut]
EOF

# =============================================================================
# ЧАСТЬ 3 из 7: Backend — services/, api/v1/, main.py
# =============================================================================
log "Запись сервисного слоя Backend, роутеров API v1 и main.py..."

# -----------------------------------------------------------------------------
# backend/app/services/file_storage.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/services/file_storage.py
"""
Сервис безопасного хранения вложений на локальном диске (Docker volume).

Обеспечивает:
- Защиту от Path Traversal (использование UUID-имен и resolve-проверок).
- Потоковую запись с подсчетом контрольной суммы SHA-256 и контролем максимального размера.
- Безопасную очистку временного/записанного файла при ошибках или удалении вложения.
"""
from __future__ import annotations

import hashlib
import logging
import re
import uuid
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import quote

import aiofiles
from fastapi import HTTPException, UploadFile, status

from app.core.config import settings

logger = logging.getLogger(__name__)

CHUNK_SIZE = 1024 * 1024  # 1 МБ
_SAFE_EXT_RE = re.compile(r"^\.[a-zA-Z0-9]{1,10}$")
_BLOCKED_UPLOAD_EXTENSIONS = frozenset({
    ".html", ".htm", ".xhtml", ".svg", ".js", ".mjs", ".cjs",
    ".php", ".jsp", ".asp", ".aspx", ".exe", ".dll", ".bat", ".cmd", ".ps1",
})


@dataclass(frozen=True)
class StoredFileInfo:
    """Результат успешного сохранения загруженного файла на диск."""
    original_filename: str
    stored_filename: str
    storage_path: str
    mime_type: str
    file_size_bytes: int
    sha256_hash: str


class FileStorageService:
    """Управление файлами вложений в локальной директории volume."""

    def __init__(self, base_dir: Path | None = None, max_size_bytes: int | None = None) -> None:
        self.base_dir = (base_dir or settings.attachments_dir).resolve()
        self.max_size_bytes = max_size_bytes or settings.max_attachment_size_bytes

    def ensure_base_dir(self) -> None:
        """Создает корневую директорию хранилища, если она отсутствует."""
        self.base_dir.mkdir(parents=True, exist_ok=True)

    @staticmethod
    def sanitize_original_filename(filename: str | None) -> str:
        """Очищает исходное имя файла от путей и управляющих символов."""
        if not filename:
            return "attachment.bin"
        # Берем только базовое имя (защита от Windows/Linux путей в имени)
        clean = Path(filename.replace("\\", "/")).name
        clean = re.sub(r"[\x00-\x1f\x7f]", "", clean).strip()
        return clean[:255] if clean else "attachment.bin"

    def resolve_safe_path(self, relative_path: str) -> Path:
        """
        Преобразует относительный путь из БД в абсолютный и проверяет,
        что он строго находится внутри self.base_dir.
        """
        candidate = (self.base_dir / relative_path).resolve()
        try:
            candidate.relative_to(self.base_dir)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Недопустимый путь к файлу вложения.",
            ) from exc
        return candidate

    async def save_upload(self, task_id: int, upload: UploadFile) -> StoredFileInfo:
        """
        Потоково сохраняет UploadFile в поддиректорию task_{task_id}/,
        проверяет лимит размера и вычисляет SHA-256.
        """
        self.ensure_base_dir()
        original_name = self.sanitize_original_filename(upload.filename)
        suffix = Path(original_name).suffix.lower()
        if suffix in _BLOCKED_UPLOAD_EXTENSIONS:
            await upload.close()
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Загрузка файлов с расширением '{suffix}' запрещена политикой безопасности.",
            )
        safe_suffix = suffix if _SAFE_EXT_RE.match(suffix) else ""
        stored_filename = f"{uuid.uuid4().hex}{safe_suffix}"
        relative_path = f"task_{task_id}/{stored_filename}"
        abs_path = self.resolve_safe_path(relative_path)
        abs_path.parent.mkdir(parents=True, exist_ok=True)

        hasher = hashlib.sha256()
        total_bytes = 0
        try:
            async with aiofiles.open(abs_path, "wb") as out_file:
                while True:
                    chunk = await upload.read(CHUNK_SIZE)
                    if not chunk:
                        break
                    total_bytes += len(chunk)
                    if total_bytes > self.max_size_bytes:
                        raise HTTPException(
                            status_code=413,
                            detail=(
                                f"Файл превышает максимально допустимый размер "
                                f"({self.max_size_bytes // (1024 * 1024)} МБ)."
                            ),
                        )
                    hasher.update(chunk)
                    await out_file.write(chunk)
            if total_bytes == 0:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Нельзя загрузить пустой файл (0 байт).",
                )
        except Exception:
            # Удаляем частично записанный файл при любой ошибке
            if abs_path.exists():
                try:
                    abs_path.unlink()
                except OSError:
                    logger.warning("Не удалось удалить неполный файл: %s", abs_path)
            raise
        finally:
            await upload.close()

        mime_type = (upload.content_type or "application/octet-stream")[:127]
        return StoredFileInfo(
            original_filename=original_name,
            stored_filename=stored_filename,
            storage_path=relative_path,
            mime_type=mime_type,
            file_size_bytes=total_bytes,
            sha256_hash=hasher.hexdigest(),
        )

    def delete_file(self, relative_path: str) -> None:
        """Безопасно удаляет файл с диска (игнорирует отсутствие файла)."""
        try:
            abs_path = self.resolve_safe_path(relative_path)
            if abs_path.exists() and abs_path.is_file():
                abs_path.unlink()
        except Exception:
            logger.exception("Ошибка при удалении файла вложения: %s", relative_path)

    @staticmethod
    def build_content_disposition(original_filename: str) -> str:
        """Формирует заголовок Content-Disposition с поддержкой кириллицы (RFC 5987)."""
        ascii_fallback = re.sub(r"[^\x20-\x7e]", "_", original_filename).replace('"', "'")
        encoded = quote(original_filename, safe="")
        return f'attachment; filename="{ascii_fallback}"; filename*=UTF-8\'\'{encoded}'


file_storage = FileStorageService()
EOF

# -----------------------------------------------------------------------------
# backend/app/services/auth_user_service.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/services/auth_user_service.py
"""
Бизнес-логика аутентификации, управления пользователями и настройки RBAC
(матрицы прав ролей и индивидуальных переопределений).
"""
from __future__ import annotations

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.rbac import load_user_with_rbac
from app.core.security import (
    create_access_token,
    hash_password,
    needs_password_rehash,
    utc_now_naive,
    verify_password,
)
from app.db.models import (
    Permission,
    PermissionCode,
    Role,
    RoleCode,
    RolePermission,
    Task,
    TaskAttachment,
    TaskComment,
    User,
    UserPermissionOverride,
)
from app.schemas.auth import (
    AdminCreateUserIn,
    AdminResetPasswordIn,
    AdminUpdateUserIn,
    ChangeOwnPasswordIn,
    CurrentUserOut,
    LoginIn,
    RoleOut,
    RolePermissionItem,
    RolePermissionsMatrixOut,
    RolePermissionsUpdateIn,
    TokenOut,
    UserDeleteResultOut,
    UserPermissionDetailOut,
    UserPermissionOverridesUpdateIn,
    UserPermissionsOut,
)


def build_current_user_out(user: User) -> CurrentUserOut:
    """Собирает DTO текущего пользователя вместе с вычисленными эффективными правами."""
    effective = sorted(user.resolve_effective_permissions(), key=lambda p: p.value)
    return CurrentUserOut(
        id=user.id,
        username=user.username,
        full_name=user.full_name,
        role=RoleOut.model_validate(user.role),
        is_active=user.is_active,
        must_change_password=user.must_change_password,
        password_changed_at=user.password_changed_at,
        created_at=user.created_at,
        updated_at=user.updated_at,
        effective_permissions=effective,
    )


async def authenticate_user(db: AsyncSession, payload: LoginIn) -> TokenOut:
    """Проверяет логин и пароль (Argon2id) и выпускает JWT-токен."""
    stmt = (
        select(User)
        .where(User.username == payload.username)
        .options(
            selectinload(User.role)
            .selectinload(Role.role_permissions)
            .selectinload(RolePermission.permission),
            selectinload(User.permission_overrides).selectinload(
                UserPermissionOverride.permission
            ),
        )
    )
    user = (await db.execute(stmt)).scalar_one_or_none()
    if user is None or not verify_password(payload.password, user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Неверный логин или пароль.",
        )
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Учетная запись отключена. Обратитесь к Администратору.",
        )

    # Плавное обновление параметров Argon2id при необходимости
    if needs_password_rehash(user.password_hash):
        user.password_hash = hash_password(payload.password)
        await db.commit()

    token, expires_in = create_access_token(
        user_id=user.id,
        username=user.username,
        role_code=user.role.code.value,
    )
    return TokenOut(
        access_token=token,
        expires_in=expires_in,
        user=build_current_user_out(user),
    )


async def change_own_password(
    db: AsyncSession,
    current_user: User,
    payload: ChangeOwnPasswordIn,
) -> TokenOut:
    """
    Смена собственного пароля пользователем.
    Отзывает старые сессии через password_changed_at и сразу выдает свежий токен.
    """
    if not verify_password(payload.current_password, current_user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текущий пароль указан неверно.",
        )
    if payload.current_password == payload.new_password:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Новый пароль должен отличаться от текущего.",
        )
    current_user.password_hash = hash_password(payload.new_password)
    current_user.must_change_password = False
    current_user.password_changed_at = utc_now_naive()
    await db.commit()

    refreshed = await load_user_with_rbac(db, current_user.id)
    assert refreshed is not None
    token, expires_in = create_access_token(
        user_id=refreshed.id,
        username=refreshed.username,
        role_code=refreshed.role.code.value,
    )
    return TokenOut(
        access_token=token,
        expires_in=expires_in,
        user=build_current_user_out(refreshed),
    )


# =============================================================================
# Управление пользователями (Администратор)
# =============================================================================
async def _count_other_active_admins(db: AsyncSession, exclude_user_id: int) -> int:
    """Подсчитывает активных администраторов, кроме указанного пользователя."""
    stmt = (
        select(func.count(User.id))
        .join(Role, User.role_id == Role.id)
        .where(
            Role.code == RoleCode.ADMIN,
            User.is_active.is_(True),
            User.id != exclude_user_id,
        )
    )
    return (await db.execute(stmt)).scalar_one()


async def list_users(
    db: AsyncSession,
    include_inactive: bool = True,
    role_code: RoleCode | None = None,
    q: str | None = None,
) -> list[User]:
    """Возвращает список пользователей с предзагруженной ролью."""
    stmt = select(User).options(selectinload(User.role)).order_by(User.full_name.asc())
    if not include_inactive:
        stmt = stmt.where(User.is_active.is_(True))
    if role_code is not None:
        stmt = stmt.join(Role, User.role_id == Role.id).where(Role.code == role_code)
    if q:
        pattern = f"%{q.strip()}%"
        stmt = stmt.where(User.username.ilike(pattern) | User.full_name.ilike(pattern))
    return list((await db.execute(stmt)).scalars().all())


async def create_user_by_admin(db: AsyncSession, payload: AdminCreateUserIn) -> User:
    """Создает нового пользователя (доступно только Администратору)."""
    existing = (
        await db.execute(select(User).where(User.username == payload.username))
    ).scalar_one_or_none()
    if existing is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Пользователь с логином '{payload.username}' уже существует.",
        )
    role = (
        await db.execute(select(Role).where(Role.code == payload.role_code))
    ).scalar_one_or_none()
    if role is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Роль '{payload.role_code}' не найдена в системе.",
        )
    user = User(
        username=payload.username,
        full_name=payload.full_name.strip(),
        password_hash=hash_password(payload.password),
        role_id=role.id,
        is_active=True,
        must_change_password=payload.must_change_password,
        password_changed_at=utc_now_naive(),
    )
    db.add(user)
    await db.commit()
    created = await load_user_with_rbac(db, user.id)
    assert created is not None
    return created


async def update_user_by_admin(
    db: AsyncSession,
    user_id: int,
    payload: AdminUpdateUserIn,
    actor: User,
) -> User:
    """Изменяет ФИО, роль или статус активности пользователя."""
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")

    # Защита от потери последнего активного администратора
    is_losing_admin = user.is_admin and (
        (payload.role_code is not None and payload.role_code != RoleCode.ADMIN)
        or (payload.is_active is False)
    )
    if is_losing_admin:
        if user.id == actor.id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя деактивировать собственный аккаунт или снять с себя роль Администратора.",
            )
        if await _count_other_active_admins(db, exclude_user_id=user.id) == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="В системе должен оставаться хотя бы один активный Администратор.",
            )

    if payload.full_name is not None:
        user.full_name = payload.full_name.strip()
    if payload.role_code is not None and payload.role_code != user.role.code:
        new_role = (
            await db.execute(select(Role).where(Role.code == payload.role_code))
        ).scalar_one_or_none()
        if new_role is None:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Роль не найдена.")
        user.role_id = new_role.id
    if payload.is_active is not None:
        user.is_active = payload.is_active
    await db.commit()
    updated = await load_user_with_rbac(db, user.id)
    assert updated is not None
    return updated


async def delete_user_by_admin(
    db: AsyncSession,
    user_id: int,
    actor: User,
) -> UserDeleteResultOut:
    """
    Удаляет пользователя:
    - Запрещает удалять самого себя или последнего активного администратора.
    - Если на пользователя ссылаются задачи, комментарии или вложения —
      выполняет безопасную деактивацию (is_active=False) для сохранения истории.
    - Если ссылок нет — полностью удаляет запись из БД.
    """
    if user_id == actor.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя удалить собственную учетную запись.",
        )
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    if user.is_admin and await _count_other_active_admins(db, exclude_user_id=user.id) == 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Нельзя удалить единственного активного Администратора.",
        )

    # Проверяем наличие связанных сущностей с ограничением ON DELETE RESTRICT
    tasks_cnt = (
        await db.execute(
            select(func.count(Task.id)).where(
                (Task.author_id == user_id) | (Task.assignee_id == user_id)
            )
        )
    ).scalar_one()
    comments_cnt = (
        await db.execute(select(func.count(TaskComment.id)).where(TaskComment.author_id == user_id))
    ).scalar_one()
    attachments_cnt = (
        await db.execute(
            select(func.count(TaskAttachment.id)).where(TaskAttachment.uploaded_by_id == user_id)
        )
    ).scalar_one()

    if tasks_cnt > 0 or comments_cnt > 0 or attachments_cnt > 0:
        user.is_active = False
        user.password_changed_at = utc_now_naive()
        await db.commit()
        return UserDeleteResultOut(
            user_id=user_id,
            action="deactivated",
            message=(
                "Учетная запись деактивирована (физическое удаление невозможно, "
                "так как за пользователем закреплены задачи, комментарии или вложения)."
            ),
        )

    await db.delete(user)
    await db.commit()
    return UserDeleteResultOut(
        user_id=user_id,
        action="deleted",
        message="Учетная запись пользователя полностью удалена.",
    )


async def reset_user_password_by_admin(
    db: AsyncSession,
    user_id: int,
    payload: AdminResetPasswordIn,
) -> User:
    """Сбрасывает пароль любому пользователю и отзывает его активные JWT-токены."""
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    user.password_hash = hash_password(payload.new_password)
    user.must_change_password = payload.must_change_password
    user.password_changed_at = utc_now_naive()
    await db.commit()
    refreshed = await load_user_with_rbac(db, user.id)
    assert refreshed is not None
    return refreshed


# =============================================================================
# Управление RBAC-матрицей групп и индивидуальными правами (Администратор)
# =============================================================================
async def get_rbac_matrix(db: AsyncSession) -> list[RolePermissionsMatrixOut]:
    """Возвращает полную матрицу прав по всем ролям."""
    permissions = list(
        (await db.execute(select(Permission).order_by(Permission.id.asc()))).scalars().all()
    )
    roles = list(
        (
            await db.execute(
                select(Role)
                .options(selectinload(Role.role_permissions).selectinload(RolePermission.permission))
                .order_by(Role.id.asc())
                .execution_options(populate_existing=True)
            )
        )
        .scalars()
        .all()
    )
    matrix: list[RolePermissionsMatrixOut] = []
    for role in roles:
        rp_map = {rp.permission.code: rp.is_granted for rp in role.role_permissions}
        items = [
            RolePermissionItem(
                permission_code=perm.code,
                permission_name=perm.name,
                description=perm.description,
                is_granted=True if role.code == RoleCode.ADMIN else rp_map.get(perm.code, False),
            )
            for perm in permissions
        ]
        matrix.append(RolePermissionsMatrixOut(role=RoleOut.model_validate(role), permissions=items))
    return matrix


async def update_role_permissions(
    db: AsyncSession,
    role_code: RoleCode,
    payload: RolePermissionsUpdateIn,
) -> RolePermissionsMatrixOut:
    """Обновляет права для группы (Руководитель или Пользователь)."""
    if role_code == RoleCode.ADMIN:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Роль «Администратор» всегда имеет полный доступ и не подлежит ограничению.",
        )
    role = (
        await db.execute(
            select(Role)
            .where(Role.code == role_code)
            .options(selectinload(Role.role_permissions).selectinload(RolePermission.permission))
        )
    ).scalar_one_or_none()
    if role is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Роль не найдена.")

    all_perms = {
        p.code: p for p in (await db.execute(select(Permission))).scalars().all()
    }
    existing_rp = {rp.permission_id: rp for rp in role.role_permissions}
    for perm_code, is_granted in payload.permissions.items():
        perm = all_perms.get(perm_code)
        if perm is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Неизвестный код права: {perm_code}",
            )
        if perm.id in existing_rp:
            existing_rp[perm.id].is_granted = is_granted
        else:
            db.add(RolePermission(role_id=role.id, permission_id=perm.id, is_granted=is_granted))
    await db.commit()

    matrix = await get_rbac_matrix(db)
    for item in matrix:
        if item.role.code == role_code:
            return item
    raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Роль не найдена.")


async def get_user_permissions_detail(db: AsyncSession, user_id: int) -> UserPermissionsOut:
    """Возвращает права роли, индивидуальные переопределения и итоговые права пользователя."""
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    all_perms = list(
        (await db.execute(select(Permission).order_by(Permission.id.asc()))).scalars().all()
    )
    role_map = {rp.permission.code: rp.is_granted for rp in user.role.role_permissions}
    override_map = {ov.permission.code: ov.is_granted for ov in user.permission_overrides}

    details: list[UserPermissionDetailOut] = []
    for perm in all_perms:
        role_granted = True if user.is_admin else role_map.get(perm.code, False)
        override_granted = None if user.is_admin else override_map.get(perm.code)
        if user.is_admin:
            effective = True
            source = "admin"
        elif override_granted is not None:
            effective = override_granted
            source = "override"
        else:
            effective = role_granted
            source = "role"
        details.append(
            UserPermissionDetailOut(
                permission_code=perm.code,
                permission_name=perm.name,
                description=perm.description,
                role_granted=role_granted,
                override_granted=override_granted,
                effective_granted=effective,
                source=source,  # type: ignore[arg-type]
            )
        )
    return UserPermissionsOut(
        user_id=user.id,
        username=user.username,
        full_name=user.full_name,
        role=RoleOut.model_validate(user.role),
        permissions=details,
    )


async def update_user_permission_overrides(
    db: AsyncSession,
    user_id: int,
    payload: UserPermissionOverridesUpdateIn,
) -> UserPermissionsOut:
    """
    Настраивает индивидуальные переопределения прав конкретного пользователя.
    Передача None для права удаляет переопределение (возврат к праву группы).
    """
    user = await load_user_with_rbac(db, user_id)
    if user is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Пользователь не найден.")
    if user.is_admin:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Для пользователя с ролью «Администратор» индивидуальные ограничения не применяются.",
        )
    all_perms = {
        p.code: p for p in (await db.execute(select(Permission))).scalars().all()
    }
    existing_overrides = {ov.permission_id: ov for ov in user.permission_overrides}
    for perm_code, override_val in payload.overrides.items():
        perm = all_perms.get(perm_code)
        if perm is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Неизвестный код права: {perm_code}",
            )
        existing = existing_overrides.get(perm.id)
        if override_val is None:
            if existing is not None:
                await db.delete(existing)
        else:
            if existing is not None:
                existing.is_granted = override_val
            else:
                db.add(
                    UserPermissionOverride(
                        user_id=user.id,
                        permission_id=perm.id,
                        is_granted=override_val,
                    )
                )
    await db.commit()
    return await get_user_permissions_detail(db, user_id)
EOF

# -----------------------------------------------------------------------------
# backend/app/services/kanban_service.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/services/kanban_service.py
"""
Бизнес-логика:
- CRUD типов задач и тегов.
- Управление колонками канбана (создание, переименование, порядок, WIP-лимит).
- Перевод задачи между статусами и drag-and-drop перемещение с проверками:
  RBAC (task:close / task:reopen),
  Блокирующих подзадач (чек-лист для статуса «Закрыта»),
  WIP-лимита целевой колонки.
"""
from __future__ import annotations

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import ensure_permission
from app.core.security import utc_now_naive
from app.db.models import (
    PermissionCode,
    RoleCode,
    Tag,
    Task,
    TaskChecklistItem,
    TaskStatus,
    TaskType,
    User,
)
from app.schemas.task import (
    KanbanColumnCreateIn,
    KanbanColumnsReorderIn,
    KanbanColumnUpdateIn,
    MoveTaskIn,
    TagCreateIn,
    TagUpdateIn,
    TaskTypeCreateIn,
    TaskTypeUpdateIn,
)


# =============================================================================
# Типы задач (CRUD для Администратора)
# =============================================================================
async def list_task_types(db: AsyncSession, only_active: bool = False) -> list[TaskType]:
    stmt = select(TaskType).order_by(TaskType.id.asc())
    if only_active:
        stmt = stmt.where(TaskType.is_active.is_(True))
    return list((await db.execute(stmt)).scalars().all())


async def create_task_type(db: AsyncSession, payload: TaskTypeCreateIn) -> TaskType:
    name = payload.name.strip()
    exists = (
        await db.execute(select(TaskType).where(TaskType.name == name))
    ).scalar_one_or_none()
    if exists is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Тип задач «{name}» уже существует.",
        )
    task_type = TaskType(
        name=name,
        color_hex=payload.color_hex.upper(),
        is_active=payload.is_active,
    )
    db.add(task_type)
    await db.commit()
    await db.refresh(task_type)
    return task_type


async def update_task_type(
    db: AsyncSession,
    task_type_id: int,
    payload: TaskTypeUpdateIn,
) -> TaskType:
    task_type = await db.get(TaskType, task_type_id)
    if task_type is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тип задач не найден.")
    if payload.name is not None:
        new_name = payload.name.strip()
        conflict = (
            await db.execute(
                select(TaskType).where(TaskType.name == new_name, TaskType.id != task_type_id)
            )
        ).scalar_one_or_none()
        if conflict is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Тип задач «{new_name}» уже существует.",
            )
        task_type.name = new_name
    if payload.color_hex is not None:
        task_type.color_hex = payload.color_hex.upper()
    if payload.is_active is not None:
        task_type.is_active = payload.is_active
    await db.commit()
    await db.refresh(task_type)
    return task_type


async def delete_task_type(db: AsyncSession, task_type_id: int) -> None:
    task_type = await db.get(TaskType, task_type_id)
    if task_type is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тип задач не найден.")
    used_count = (
        await db.execute(select(func.count(Task.id)).where(Task.task_type_id == task_type_id))
    ).scalar_one()
    if used_count > 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Невозможно удалить тип задач «{task_type.name}»: "
                f"к нему привязано задач: {used_count}. Вы можете деактивировать его (is_active=false)."
            ),
        )
    await db.delete(task_type)
    await db.commit()


# =============================================================================
# Теги задач
# =============================================================================
async def list_tags(db: AsyncSession) -> list[Tag]:
    return list((await db.execute(select(Tag).order_by(Tag.name.asc()))).scalars().all())


async def create_tag(db: AsyncSession, payload: TagCreateIn) -> Tag:
    name = payload.name.strip()
    exists = (await db.execute(select(Tag).where(Tag.name == name))).scalar_one_or_none()
    if exists is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Тег «{name}» уже существует.",
        )
    tag = Tag(name=name, color_hex=payload.color_hex.upper())
    db.add(tag)
    await db.commit()
    await db.refresh(tag)
    return tag


async def update_tag(db: AsyncSession, tag_id: int, payload: TagUpdateIn) -> Tag:
    tag = await db.get(Tag, tag_id)
    if tag is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тег не найден.")
    if payload.name is not None:
        new_name = payload.name.strip()
        conflict = (
            await db.execute(select(Tag).where(Tag.name == new_name, Tag.id != tag_id))
        ).scalar_one_or_none()
        if conflict is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Тег «{new_name}» уже существует.",
            )
        tag.name = new_name
    if payload.color_hex is not None:
        tag.color_hex = payload.color_hex.upper()
    await db.commit()
    await db.refresh(tag)
    return tag


async def delete_tag(db: AsyncSession, tag_id: int) -> None:
    tag = await db.get(Tag, tag_id)
    if tag is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Тег не найден.")
    await db.delete(tag)
    await db.commit()


# =============================================================================
# Колонки канбана / Статусы задач
# =============================================================================
async def list_columns(db: AsyncSession) -> list[TaskStatus]:
    stmt = select(TaskStatus).order_by(TaskStatus.position.asc(), TaskStatus.id.asc())
    return list((await db.execute(stmt)).scalars().all())


async def create_column(db: AsyncSession, payload: KanbanColumnCreateIn) -> TaskStatus:
    name = payload.name.strip()
    exists = (
        await db.execute(select(TaskStatus).where(TaskStatus.name == name))
    ).scalar_one_or_none()
    if exists is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Колонка (статус) «{name}» уже существует.",
        )
    position = payload.position
    if position is None:
        max_pos = (await db.execute(select(func.max(TaskStatus.position)))).scalar_one()
        position = (max_pos or 0) + 10
    column = TaskStatus(
        code=None,
        name=name,
        color_hex=payload.color_hex.upper() if payload.color_hex else None,
        position=position,
        wip_limit=payload.wip_limit,
        is_closed=payload.is_closed,
        requires_completed_checklist=payload.requires_completed_checklist,
        is_system=False,
    )
    db.add(column)
    await db.commit()
    await db.refresh(column)
    return column


async def update_column(
    db: AsyncSession,
    column_id: int,
    payload: KanbanColumnUpdateIn,
) -> TaskStatus:
    column = await db.get(TaskStatus, column_id)
    if column is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Колонка не найдена.")
    if payload.name is not None:
        new_name = payload.name.strip()
        conflict = (
            await db.execute(
                select(TaskStatus).where(TaskStatus.name == new_name, TaskStatus.id != column_id)
            )
        ).scalar_one_or_none()
        if conflict is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=f"Колонка «{new_name}» уже существует.",
            )
        column.name = new_name
    if payload.color_hex is not None:
        column.color_hex = payload.color_hex.upper()
    if payload.position is not None:
        column.position = payload.position
    if payload.clear_wip_limit:
        column.wip_limit = None
    elif payload.wip_limit is not None:
        column.wip_limit = payload.wip_limit

    # Защита ключевых бизнес-флагов у системных статусов
    if payload.is_closed is not None and payload.is_closed != column.is_closed:
        if column.is_system:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя изменять признак закрытости (is_closed) у системной колонки.",
            )
        column.is_closed = payload.is_closed
    if (
        payload.requires_completed_checklist is not None
        and payload.requires_completed_checklist != column.requires_completed_checklist
    ):
        if column.is_system:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Нельзя отключать системную проверку чек-листа у базовой колонки.",
            )
        column.requires_completed_checklist = payload.requires_completed_checklist
    await db.commit()
    await db.refresh(column)
    return column


async def reorder_columns(
    db: AsyncSession,
    payload: KanbanColumnsReorderIn,
) -> list[TaskStatus]:
    """Обновляет порядок колонок канбана на основе переданного списка ID."""
    columns = await list_columns(db)
    columns_by_id = {c.id: c for c in columns}
    seen: set[int] = set()
    ordered_ids: list[int] = []
    for col_id in payload.column_ids:
        if col_id not in columns_by_id:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Колонка с ID={col_id} не существует.",
            )
        if col_id not in seen:
            seen.add(col_id)
            ordered_ids.append(col_id)
    # Неуказанные колонки сохраняют свой относительный порядок в конце
    for col in columns:
        if col.id not in seen:
            ordered_ids.append(col.id)
    for idx, col_id in enumerate(ordered_ids, start=1):
        columns_by_id[col_id].position = idx * 10
    await db.commit()
    return await list_columns(db)


async def delete_column(db: AsyncSession, column_id: int) -> None:
    column = await db.get(TaskStatus, column_id)
    if column is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Колонка не найдена.")
    if column.is_system:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Системную колонку «{column.name}» нельзя удалить.",
        )
    tasks_count = (
        await db.execute(select(func.count(Task.id)).where(Task.status_id == column_id))
    ).scalar_one()
    if tasks_count > 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Невозможно удалить колонку «{column.name}»: в ней находятся задачи ({tasks_count}). "
                "Перенесите задачи в другие колонки перед удалением."
            ),
        )
    await db.delete(column)
    await db.commit()


# =============================================================================
# Доменная проверка смены статуса и перетаскивание карточки на канбане
# =============================================================================
def ensure_can_manage_task_status(
    task: Task,
    current_status: TaskStatus,
    actor: User,
) -> None:
    """
    Правило доступа к изменению статуса задачи:
    - Администратор и Руководитель могут менять статус любых задач.
    - Пользователь может менять статус только своей задачи (assignee_id == actor.id)
      и только если задача не находится в закрытом статусе.
    """
    is_privileged = actor.is_admin or (
        actor.role is not None and actor.role.code == RoleCode.MANAGER
    )
    if is_privileged:
        return
    if task.assignee_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Изменять статус можно только для задач, назначенных на вас.",
        )
    if current_status.is_closed:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Нельзя изменять статус закрытой задачи («{current_status.name}»).",
        )


async def validate_status_transition(
    db: AsyncSession,
    task: Task,
    current_status: TaskStatus,
    target_status: TaskStatus,
    actor: User,
) -> None:
    """
    Централизованная проверка всех бизнес-правил при переходе задачи в другой статус:
    1. RBAC: перевод в закрытые статусы («Закрыта», «Задача невыполнена») требует `task:close`.
    2. RBAC: возврат из закрытого статуса в открытый требует `task:reopen`.
    3. Блокирующие подзадачи: запрет перевода в статус с `requires_completed_checklist=True`
       («Закрыта»), пока есть невыполненные пункты чек-листа (HTTP 400).
    4. WIP-лимит целевой колонки (HTTP 400 при превышении).
    """
    if current_status.id == target_status.id:
        return

    # 0. Проверка принадлежности задачи (руководитель/админ — все, пользователь — только свои открытые)
    ensure_can_manage_task_status(task, current_status, actor)

    # 1. Права на перевод в закрытый статус
    if target_status.is_closed:
        ensure_permission(
            actor,
            PermissionCode.TASK_CLOSE,
            custom_detail=(
                f"Недостаточно прав для перевода задачи в закрытый статус «{target_status.name}»."
            ),
        )
    # 2. Права на возврат задачи из закрытого статуса в работу
    if current_status.is_closed and not target_status.is_closed:
        ensure_permission(
            actor,
            PermissionCode.TASK_REOPEN,
            custom_detail=(
                f"Недостаточно прав для возврата задачи из закрытого статуса «{current_status.name}»."
            ),
        )
    # 3. Жесткая валидация блокирующих подзадач (чек-листа)
    if target_status.requires_completed_checklist:
        incomplete_count = (
            await db.execute(
                select(func.count(TaskChecklistItem.id)).where(
                    TaskChecklistItem.task_id == task.id,
                    TaskChecklistItem.is_completed.is_(False),
                )
            )
        ).scalar_one()
        if incomplete_count > 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Невозможно перевести задачу в статус «{target_status.name}»: "
                    f"не выполнены все пункты чек-листа (осталось невыполненных: {incomplete_count})."
                ),
            )
    # 4. Проверка WIP-лимита целевой колонки
    if target_status.wip_limit is not None:
        current_count = (
            await db.execute(
                select(func.count(Task.id)).where(Task.status_id == target_status.id)
            )
        ).scalar_one()
        if current_count >= target_status.wip_limit:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Превышен WIP-лимит колонки «{target_status.name}» "
                    f"(максимум задач: {target_status.wip_limit}, текущее количество: {current_count})."
                ),
            )


def apply_closed_audit_fields(
    task: Task,
    current_status: TaskStatus,
    target_status: TaskStatus,
    actor: User,
) -> None:
    """Обновляет поля closed_at и closed_by_id при входе или выходе из закрытого статуса."""
    if target_status.is_closed and not current_status.is_closed:
        task.closed_at = utc_now_naive()
        task.closed_by_id = actor.id
    elif target_status.is_closed and current_status.is_closed and task.closed_at is None:
        task.closed_at = utc_now_naive()
        task.closed_by_id = actor.id
    elif not target_status.is_closed and current_status.is_closed:
        task.closed_at = None
        task.closed_by_id = None


async def move_task_on_board(
    db: AsyncSession,
    task_id: int,
    payload: MoveTaskIn,
    actor: User,
) -> Task:
    """
    Перемещает карточку задачи между колонками и/или меняет ее порядок (drag-and-drop).
    Использует пессимистическую блокировку FOR UPDATE для защиты от гонок по WIP-лимиту.
    """
    task = (
        await db.execute(select(Task).where(Task.id == task_id).with_for_update())
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    current_status = await db.get(TaskStatus, task.status_id)
    target_status = (
        await db.execute(
            select(TaskStatus).where(TaskStatus.id == payload.target_status_id).with_for_update()
        )
    ).scalar_one_or_none()
    if target_status is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Целевая колонка канбана не найдена.",
        )
    assert current_status is not None

    ensure_can_manage_task_status(task, current_status, actor)
    is_cross_column = current_status.id != target_status.id
    if is_cross_column:
        await validate_status_transition(db, task, current_status, target_status, actor)
        apply_closed_audit_fields(task, current_status, target_status, actor)

    # Пересчет порядка карточек внутри целевой (и при необходимости исходной) колонки
    target_tasks = list(
        (
            await db.execute(
                select(Task)
                .where(Task.status_id == target_status.id, Task.id != task.id)
                .order_by(Task.board_order.asc(), Task.id.asc())
            )
        )
        .scalars()
        .all()
    )
    insert_idx = max(0, min(payload.target_position, len(target_tasks)))
    task.status_id = target_status.id
    target_tasks.insert(insert_idx, task)
    for idx, t in enumerate(target_tasks):
        t.board_order = (idx + 1) * 10

    if is_cross_column:
        source_tasks = list(
            (
                await db.execute(
                    select(Task)
                    .where(Task.status_id == current_status.id, Task.id != task.id)
                    .order_by(Task.board_order.asc(), Task.id.asc())
                )
            )
            .scalars()
            .all()
        )
        for idx, t in enumerate(source_tasks):
            t.board_order = (idx + 1) * 10

    await db.commit()
    return task
EOF

# -----------------------------------------------------------------------------
# backend/app/services/task_service.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/services/task_service.py
"""
Бизнес-логика для задач и связанных модулей:
- CRUD задач + поиск по заголовку/описанию + фильтрация (исполнитель, тип, теги, приоритет, статус).
- Подзадачи / чек-листы (с защитой инварианта уже закрытых задач).
- Вложения (загрузка/скачивание/удаление через FileStorageService).
- Комментарии.
- Канбан-представление доски.
- Календарь (диапазон дедлайнов и быстрое перетаскивание даты).
- Краткая аналитика эффективности по каждому сотруднику.
"""
from __future__ import annotations

from datetime import date
from pathlib import Path
from typing import Optional

from fastapi import HTTPException, UploadFile, status
from sqlalchemy import case, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.rbac import ensure_permission, user_has_permission
from app.core.sanitize import sanitize_rich_html, strip_html_to_text
from app.core.security import utc_now_naive
from app.db.models import (
    PermissionCode,
    RoleCode,
    SystemStatusCode,
    Tag,
    Task,
    TaskAttachment,
    TaskChecklistItem,
    TaskComment,
    TaskPriority,
    TaskStatus,
    TaskType,
    User,
)
from app.schemas.auth import UserShortOut
from app.schemas.task import (
    AttachmentOut,
    CalendarTaskOut,
    ChecklistItemCreateIn,
    ChecklistItemOut,
    ChecklistItemUpdateIn,
    CommentCreateIn,
    CommentOut,
    CommentUpdateIn,
    EmployeeAnalyticsItemOut,
    EmployeeAnalyticsResponseOut,
    KanbanBoardColumnOut,
    KanbanBoardOut,
    KanbanColumnOut,
    QuickDeadlineUpdateIn,
    TagOut,
    TaskCardOut,
    TaskCreateIn,
    TaskDetailOut,
    TaskListResponseOut,
    TaskTypeOut,
    TaskUpdateIn,
    TeamAnalyticsSummaryOut,
)
from app.services.file_storage import file_storage
from app.services.kanban_service import (
    apply_closed_audit_fields,
    list_columns,
    validate_status_transition,
)


# =============================================================================
# Вспомогательные загрузчики и мапперы ORM -> Pydantic
# =============================================================================
def _task_card_options():
    """Оптимальные опции предзагрузки связей для списка карточек и канбана."""
    return (
        selectinload(Task.author),
        selectinload(Task.assignee),
        selectinload(Task.task_type),
        selectinload(Task.status),
        selectinload(Task.tags),
        selectinload(Task.checklist_items),
        selectinload(Task.attachments),
        selectinload(Task.comments),
    )


def _task_detail_options():
    """Полная предзагрузка связей для карточки задачи."""
    return (
        selectinload(Task.author),
        selectinload(Task.assignee),
        selectinload(Task.closed_by),
        selectinload(Task.task_type),
        selectinload(Task.status),
        selectinload(Task.tags),
        selectinload(Task.checklist_items).selectinload(TaskChecklistItem.completed_by),
        selectinload(Task.attachments).selectinload(TaskAttachment.uploaded_by),
        selectinload(Task.comments).selectinload(TaskComment.author),
    )


def map_task_to_card(task: Task) -> TaskCardOut:
    """Преобразует ORM-модель Task в компактную карточку TaskCardOut."""
    checklist_total = len(task.checklist_items)
    checklist_completed = sum(1 for item in task.checklist_items if item.is_completed)
    return TaskCardOut(
        id=task.id,
        title=task.title,
        priority=task.priority,
        deadline=task.deadline,
        board_order=task.board_order,
        author=UserShortOut.model_validate(task.author),
        assignee=UserShortOut.model_validate(task.assignee),
        task_type=TaskTypeOut.model_validate(task.task_type),
        status=KanbanColumnOut.model_validate(task.status),
        tags=[TagOut.model_validate(t) for t in task.tags],
        checklist_total=checklist_total,
        checklist_completed=checklist_completed,
        attachments_count=len(task.attachments),
        comments_count=len(task.comments),
        closed_at=task.closed_at,
        created_at=task.created_at,
        updated_at=task.updated_at,
    )


def map_task_to_detail(task: Task) -> TaskDetailOut:
    """Преобразует ORM-модель Task в детальное представление TaskDetailOut."""
    card = map_task_to_card(task)
    return TaskDetailOut(
        **card.model_dump(),
        description=task.description,
        closed_by=UserShortOut.model_validate(task.closed_by) if task.closed_by else None,
        checklist_items=[ChecklistItemOut.model_validate(i) for i in task.checklist_items],
        attachments=[AttachmentOut.model_validate(a) for a in task.attachments],
        comments=[CommentOut.model_validate(c) for c in task.comments],
    )


def _apply_task_filters(
    stmt,
    *,
    q: Optional[str] = None,
    assignee_id: Optional[int] = None,
    author_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    status_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
    is_closed: Optional[bool] = None,
    deadline_from: Optional[date] = None,
    deadline_to: Optional[date] = None,
):
    """Единая логика поиска и фильтрации задач для списка, канбана и календаря."""
    if q and q.strip():
        pattern = f"%{q.strip()}%"
        stmt = stmt.where(or_(Task.title.ilike(pattern), Task.description.ilike(pattern)))
    if assignee_id is not None:
        stmt = stmt.where(Task.assignee_id == assignee_id)
    if author_id is not None:
        stmt = stmt.where(Task.author_id == author_id)
    if task_type_id is not None:
        stmt = stmt.where(Task.task_type_id == task_type_id)
    if status_id is not None:
        stmt = stmt.where(Task.status_id == status_id)
    if priority is not None:
        stmt = stmt.where(Task.priority == priority)
    if deadline_from is not None:
        stmt = stmt.where(Task.deadline >= deadline_from)
    if deadline_to is not None:
        stmt = stmt.where(Task.deadline <= deadline_to)
    if is_closed is not None:
        stmt = stmt.join(TaskStatus, Task.status_id == TaskStatus.id).where(
            TaskStatus.is_closed.is_(is_closed)
        )
    if tag_ids:
        # Задача должна содержать хотя бы один из указанных тегов (без дубликатов строк)
        stmt = stmt.where(Task.tags.any(Tag.id.in_(tag_ids)))
    return stmt


async def _resolve_tags(db: AsyncSession, tag_ids: list[int]) -> list[Tag]:
    if not tag_ids:
        return []
    unique_ids = list(dict.fromkeys(tag_ids))
    tags = list((await db.execute(select(Tag).where(Tag.id.in_(unique_ids)))).scalars().all())
    if len(tags) != len(unique_ids):
        found_ids = {t.id for t in tags}
        missing = [tid for tid in unique_ids if tid not in found_ids]
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Не найдены теги с ID: {missing}",
        )
    return tags


async def _get_active_user_or_400(db: AsyncSession, user_id: int, field_label: str) -> User:
    user = await db.get(User, user_id)
    if user is None or not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"{field_label} (ID={user_id}) не найден или деактивирован.",
        )
    return user


# =============================================================================
# CRUD задач
# =============================================================================
def _is_privileged_actor(actor: User) -> bool:
    return actor.is_admin or (actor.role is not None and actor.role.code == RoleCode.MANAGER)


def _ensure_can_modify_checklist(task: Task, actor: User) -> None:
    """Менять чек-лист могут Админ, Руководитель, пользователь с task:edit или исполнитель открытой задачи."""
    if _is_privileged_actor(actor) or user_has_permission(actor, PermissionCode.TASK_EDIT):
        return
    if task.assignee_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Изменять чек-лист можно только в своих задачах.",
        )
    if task.status.is_closed:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Нельзя изменять чек-лист закрытой задачи.",
        )


def _ensure_can_upload_attachment(task: Task, actor: User) -> None:
    """Загружать файлы могут Админ, Руководитель, пользователь с task:edit, а также автор/исполнитель открытой задачи."""
    if _is_privileged_actor(actor) or user_has_permission(actor, PermissionCode.TASK_EDIT):
        return
    if task.assignee_id != actor.id and task.author_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Прикреплять файлы можно только к задачам, где вы автор или исполнитель.",
        )
    if task.status.is_closed:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Нельзя прикреплять файлы к закрытой задаче.",
        )


async def get_task_detail(db: AsyncSession, task_id: int) -> TaskDetailOut:
    stmt = (
        select(Task)
        .where(Task.id == task_id)
        .options(*_task_detail_options())
        .execution_options(populate_existing=True)
    )
    task = (await db.execute(stmt)).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    return map_task_to_detail(task)


async def list_tasks(
    db: AsyncSession,
    *,
    q: Optional[str] = None,
    assignee_id: Optional[int] = None,
    author_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    status_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
    is_closed: Optional[bool] = None,
    deadline_from: Optional[date] = None,
    deadline_to: Optional[date] = None,
    limit: int = 50,
    offset: int = 0,
) -> TaskListResponseOut:
    """Поиск и фильтрация списка задач с пагинацией."""
    count_stmt = select(func.count(Task.id))
    count_stmt = _apply_task_filters(
        count_stmt,
        q=q,
        assignee_id=assignee_id,
        author_id=author_id,
        task_type_id=task_type_id,
        status_id=status_id,
        priority=priority,
        tag_ids=tag_ids,
        is_closed=is_closed,
        deadline_from=deadline_from,
        deadline_to=deadline_to,
    )
    total = (await db.execute(count_stmt)).scalar_one()

    stmt = (
        select(Task)
        .options(*_task_card_options())
        .order_by(Task.deadline.asc(), Task.id.desc())
        .limit(limit)
        .offset(offset)
    )
    stmt = _apply_task_filters(
        stmt,
        q=q,
        assignee_id=assignee_id,
        author_id=author_id,
        task_type_id=task_type_id,
        status_id=status_id,
        priority=priority,
        tag_ids=tag_ids,
        is_closed=is_closed,
        deadline_from=deadline_from,
        deadline_to=deadline_to,
    )
    tasks = list((await db.execute(stmt)).scalars().all())
    return TaskListResponseOut(
        total=total,
        limit=limit,
        offset=offset,
        items=[map_task_to_card(t) for t in tasks],
    )


async def create_task(db: AsyncSession, payload: TaskCreateIn, actor: User) -> TaskDetailOut:
    """Создает новую задачу с проверкой справочников, WIP-лимита и прав на закрытый статус."""
    ensure_permission(actor, PermissionCode.TASK_CREATE)
    if not _is_privileged_actor(actor) and payload.assignee_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Пользователь может назначать задачи только самому себе.",
        )
    clean_description = sanitize_rich_html(payload.description)
    if not strip_html_to_text(clean_description).strip():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Описание задачи не может быть пустым.",
        )
    author_id = payload.author_id or actor.id
    await _get_active_user_or_400(db, author_id, "Автор задачи")
    await _get_active_user_or_400(db, payload.assignee_id, "Исполнитель задачи")

    task_type = await db.get(TaskType, payload.task_type_id)
    if task_type is None or not task_type.is_active:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Указанный тип задачи не найден или неактивен.",
        )

    # Определяем целевой статус (по умолчанию системный «Новая»)
    if payload.status_id is not None:
        target_status = (
            await db.execute(
                select(TaskStatus).where(TaskStatus.id == payload.status_id).with_for_update()
            )
        ).scalar_one_or_none()
    else:
        target_status = (
            await db.execute(
                select(TaskStatus)
                .where(TaskStatus.code == SystemStatusCode.NEW.value)
                .with_for_update()
            )
        ).scalar_one_or_none()
        if target_status is None:
            target_status = (
                await db.execute(select(TaskStatus).order_by(TaskStatus.position.asc()).limit(1))
            ).scalar_one_or_none()
    if target_status is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Не найден статус для создания задачи.",
        )

    if target_status.is_closed:
        ensure_permission(
            actor,
            PermissionCode.TASK_CLOSE,
            custom_detail="Недостаточно прав для создания задачи сразу в закрытом статусе.",
        )
    clean_checklist = [item.strip() for item in payload.checklist_items if item.strip()]
    if target_status.requires_completed_checklist and clean_checklist:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Нельзя создать задачу сразу в статусе «{target_status.name}» "
                "с невыполненными пунктами чек-листа."
            ),
        )
    if target_status.wip_limit is not None:
        current_count = (
            await db.execute(
                select(func.count(Task.id)).where(Task.status_id == target_status.id)
            )
        ).scalar_one()
        if current_count >= target_status.wip_limit:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Превышен WIP-лимит колонки «{target_status.name}» "
                    f"(максимум задач: {target_status.wip_limit})."
                ),
            )

    tags = await _resolve_tags(db, payload.tag_ids)
    max_order = (
        await db.execute(
            select(func.max(Task.board_order)).where(Task.status_id == target_status.id)
        )
    ).scalar_one()
    now = utc_now_naive()
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Заголовок задачи не может быть пустым.",
        )
    task = Task(
        title=clean_title,
        description=clean_description,
        author_id=author_id,
        assignee_id=payload.assignee_id,
        priority=payload.priority,
        task_type_id=task_type.id,
        status_id=target_status.id,
        deadline=payload.deadline,
        board_order=(max_order or 0) + 10,
        closed_at=now if target_status.is_closed else None,
        closed_by_id=actor.id if target_status.is_closed else None,
        tags=tags,
    )
    db.add(task)
    await db.flush()
    for idx, item_title in enumerate(clean_checklist, start=1):
        db.add(
            TaskChecklistItem(
                task_id=task.id,
                title=item_title[:255],
                is_completed=False,
                position=idx * 10,
            )
        )
    await db.commit()
    return await get_task_detail(db, task.id)


async def update_task(
    db: AsyncSession,
    task_id: int,
    payload: TaskUpdateIn,
    actor: User,
) -> TaskDetailOut:
    """
    Редактирует задачу с раздельной проверкой прав:
    - Изменение описания/заголовка/исполнителя/приоритета/дедлайна/тегов требует `task:edit`.
    - Изменение статуса проверяет `task:close`/`task:reopen`, чек-лист и WIP-лимит.
    """
    task = (
        await db.execute(
            select(Task)
            .where(Task.id == task_id)
            .options(selectinload(Task.tags))
            .with_for_update()
        )
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")

    fields_set = payload.model_fields_set
    content_fields = fields_set - {"status_id"}
    if content_fields:
        ensure_permission(
            actor,
            PermissionCode.TASK_EDIT,
            custom_detail="Недостаточно прав для редактирования описания и параметров задачи.",
        )

    if "title" in fields_set and payload.title is not None:
        clean_title = payload.title.strip()
        if not clean_title:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Заголовок задачи не может быть пустым.",
            )
        task.title = clean_title
    if "description" in fields_set and payload.description is not None:
        clean_description = sanitize_rich_html(payload.description)
        if not strip_html_to_text(clean_description).strip():
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Описание задачи не может быть пустым.",
            )
        task.description = clean_description
    if "author_id" in fields_set and payload.author_id is not None:
        await _get_active_user_or_400(db, payload.author_id, "Автор задачи")
        task.author_id = payload.author_id
    if "assignee_id" in fields_set and payload.assignee_id is not None:
        if not _is_privileged_actor(actor) and payload.assignee_id != task.assignee_id and payload.assignee_id != actor.id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Пользователь может назначать задачи только самому себе.",
            )
        await _get_active_user_or_400(db, payload.assignee_id, "Исполнитель задачи")
        task.assignee_id = payload.assignee_id
    if "priority" in fields_set and payload.priority is not None:
        task.priority = payload.priority
    if "deadline" in fields_set and payload.deadline is not None:
        task.deadline = payload.deadline
    if "task_type_id" in fields_set and payload.task_type_id is not None:
        task_type = await db.get(TaskType, payload.task_type_id)
        if task_type is None or not task_type.is_active:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Указанный тип задачи не найден или неактивен.",
            )
        task.task_type_id = task_type.id
    if "tag_ids" in fields_set and payload.tag_ids is not None:
        task.tags = await _resolve_tags(db, payload.tag_ids)

    if "status_id" in fields_set and payload.status_id is not None and payload.status_id != task.status_id:
        current_status = await db.get(TaskStatus, task.status_id)
        target_status = (
            await db.execute(
                select(TaskStatus).where(TaskStatus.id == payload.status_id).with_for_update()
            )
        ).scalar_one_or_none()
        if target_status is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Целевой статус не найден.",
            )
        assert current_status is not None
        await validate_status_transition(db, task, current_status, target_status, actor)
        apply_closed_audit_fields(task, current_status, target_status, actor)
        max_order = (
            await db.execute(
                select(func.max(Task.board_order)).where(Task.status_id == target_status.id)
            )
        ).scalar_one()
        task.status_id = target_status.id
        task.board_order = (max_order or 0) + 10

    await db.commit()
    return await get_task_detail(db, task.id)


async def delete_task(db: AsyncSession, task_id: int, actor: User) -> None:
    """Удаляет задачу (требуется task:delete) и очищает ее вложения с диска."""
    ensure_permission(actor, PermissionCode.TASK_DELETE)
    stmt = select(Task).where(Task.id == task_id).options(selectinload(Task.attachments))
    task = (await db.execute(stmt)).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    paths_to_delete = [att.storage_path for att in task.attachments]
    await db.delete(task)
    await db.commit()
    for rel_path in paths_to_delete:
        file_storage.delete_file(rel_path)


# =============================================================================
# Чек-листы (подзадачи)
# =============================================================================
async def add_checklist_item(
    db: AsyncSession,
    task_id: int,
    payload: ChecklistItemCreateIn,
    actor: User,
) -> ChecklistItemOut:
    task = (
        await db.execute(select(Task).where(Task.id == task_id).options(selectinload(Task.status)))
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    _ensure_can_modify_checklist(task, actor)
    if task.status.requires_completed_checklist:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Нельзя добавлять невыполненные подзадачи в уже закрытую задачу "
                f"(статус «{task.status.name}»). Сначала верните задачу в работу."
            ),
        )
    clean_title = payload.title.strip()
    if not clean_title:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текст пункта чек-листа не может быть пустым.",
        )
    position = payload.position
    if position is None:
        max_pos = (
            await db.execute(
                select(func.max(TaskChecklistItem.position)).where(
                    TaskChecklistItem.task_id == task_id
                )
            )
        ).scalar_one()
        position = (max_pos or 0) + 10
    item = TaskChecklistItem(
        task_id=task_id,
        title=clean_title,
        is_completed=False,
        position=position,
    )
    db.add(item)
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskChecklistItem)
            .where(TaskChecklistItem.id == item.id)
            .options(selectinload(TaskChecklistItem.completed_by))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return ChecklistItemOut.model_validate(loaded)


async def update_checklist_item(
    db: AsyncSession,
    task_id: int,
    item_id: int,
    payload: ChecklistItemUpdateIn,
    actor: User,
) -> ChecklistItemOut:
    item = (
        await db.execute(
            select(TaskChecklistItem)
            .where(TaskChecklistItem.id == item_id, TaskChecklistItem.task_id == task_id)
            .options(
                selectinload(TaskChecklistItem.task).selectinload(Task.status),
                selectinload(TaskChecklistItem.completed_by),
            )
        )
    ).scalar_one_or_none()
    if item is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Пункт чек-листа не найден.",
        )
    _ensure_can_modify_checklist(item.task, actor)
    if payload.title is not None:
        clean_title = payload.title.strip()
        if not clean_title:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Текст пункта чек-листа не может быть пустым.",
            )
        item.title = clean_title
    if payload.position is not None:
        item.position = payload.position
    if payload.is_completed is not None and payload.is_completed != item.is_completed:
        if not payload.is_completed and item.task.status.requires_completed_checklist:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Нельзя снять отметку выполнения у подзадачи, пока задача находится "
                    f"в статусе «{item.task.status.name}»."
                ),
            )
        item.is_completed = payload.is_completed
        if payload.is_completed:
            item.completed_by_id = actor.id
            item.completed_at = utc_now_naive()
        else:
            item.completed_by_id = None
            item.completed_at = None
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskChecklistItem)
            .where(TaskChecklistItem.id == item.id)
            .options(selectinload(TaskChecklistItem.completed_by))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return ChecklistItemOut.model_validate(loaded)


async def delete_checklist_item(db: AsyncSession, task_id: int, item_id: int, actor: User) -> None:
    item = (
        await db.execute(
            select(TaskChecklistItem)
            .where(
                TaskChecklistItem.id == item_id,
                TaskChecklistItem.task_id == task_id,
            )
            .options(selectinload(TaskChecklistItem.task).selectinload(Task.status))
        )
    ).scalar_one_or_none()
    if item is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Пункт чек-листа не найден.",
        )
    _ensure_can_modify_checklist(item.task, actor)
    await db.delete(item)
    await db.commit()


# =============================================================================
# Вложения к задачам
# =============================================================================
async def upload_task_attachment(
    db: AsyncSession,
    task_id: int,
    upload: UploadFile,
    actor: User,
) -> AttachmentOut:
    task = (
        await db.execute(select(Task).where(Task.id == task_id).options(selectinload(Task.status)))
    ).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    _ensure_can_upload_attachment(task, actor)
    stored = await file_storage.save_upload(task_id, upload)
    attachment = TaskAttachment(
        task_id=task_id,
        uploaded_by_id=actor.id,
        original_filename=stored.original_filename,
        stored_filename=stored.stored_filename,
        storage_path=stored.storage_path,
        mime_type=stored.mime_type,
        file_size_bytes=stored.file_size_bytes,
        sha256_hash=stored.sha256_hash,
    )
    db.add(attachment)
    try:
        await db.commit()
    except Exception:
        await db.rollback()
        file_storage.delete_file(stored.storage_path)
        raise
    loaded = (
        await db.execute(
            select(TaskAttachment)
            .where(TaskAttachment.id == attachment.id)
            .options(selectinload(TaskAttachment.uploaded_by))
        )
    ).scalar_one()
    return AttachmentOut.model_validate(loaded)


async def get_attachment_for_download(
    db: AsyncSession,
    task_id: int,
    attachment_id: int,
) -> tuple[TaskAttachment, Path]:
    attachment = (
        await db.execute(
            select(TaskAttachment).where(
                TaskAttachment.id == attachment_id,
                TaskAttachment.task_id == task_id,
            )
        )
    ).scalar_one_or_none()
    if attachment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Вложение не найдено.")
    abs_path = file_storage.resolve_safe_path(attachment.storage_path)
    if not abs_path.exists() or not abs_path.is_file():
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Файл вложения отсутствует на сервере.",
        )
    return attachment, abs_path


async def delete_task_attachment(
    db: AsyncSession,
    task_id: int,
    attachment_id: int,
    actor: User,
) -> None:
    attachment = (
        await db.execute(
            select(TaskAttachment).where(
                TaskAttachment.id == attachment_id,
                TaskAttachment.task_id == task_id,
            )
        )
    ).scalar_one_or_none()
    if attachment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Вложение не найдено.")
    can_delete = (
        actor.is_admin
        or attachment.uploaded_by_id == actor.id
        or user_has_permission(actor, PermissionCode.TASK_EDIT)
    )
    if not can_delete:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Удалять вложение может его автор, Администратор или пользователь с правом редактирования задач.",
        )
    rel_path = attachment.storage_path
    await db.delete(attachment)
    await db.commit()
    file_storage.delete_file(rel_path)


# =============================================================================
# Комментарии к задачам
# =============================================================================
async def create_comment(
    db: AsyncSession,
    task_id: int,
    payload: CommentCreateIn,
    actor: User,
) -> CommentOut:
    task = await db.get(Task, task_id)
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    clean_body = payload.body.strip()
    if not clean_body:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текст комментария не может быть пустым.",
        )
    comment = TaskComment(
        task_id=task_id,
        author_id=actor.id,
        body=clean_body,
        is_edited=False,
    )
    db.add(comment)
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskComment)
            .where(TaskComment.id == comment.id)
            .options(selectinload(TaskComment.author))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return CommentOut.model_validate(loaded)


async def update_comment(
    db: AsyncSession,
    task_id: int,
    comment_id: int,
    payload: CommentUpdateIn,
    actor: User,
) -> CommentOut:
    comment = (
        await db.execute(
            select(TaskComment)
            .where(TaskComment.id == comment_id, TaskComment.task_id == task_id)
            .options(selectinload(TaskComment.author))
        )
    ).scalar_one_or_none()
    if comment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Комментарий не найден.")
    if not actor.is_admin and comment.author_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Редактировать комментарий может только его автор или Администратор.",
        )
    clean_body = payload.body.strip()
    if not clean_body:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Текст комментария не может быть пустым.",
        )
    comment.body = clean_body
    comment.is_edited = True
    await db.commit()
    loaded = (
        await db.execute(
            select(TaskComment)
            .where(TaskComment.id == comment.id)
            .options(selectinload(TaskComment.author))
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    return CommentOut.model_validate(loaded)


async def delete_comment(
    db: AsyncSession,
    task_id: int,
    comment_id: int,
    actor: User,
) -> None:
    comment = (
        await db.execute(
            select(TaskComment).where(
                TaskComment.id == comment_id,
                TaskComment.task_id == task_id,
            )
        )
    ).scalar_one_or_none()
    if comment is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Комментарий не найден.")
    if not actor.is_admin and comment.author_id != actor.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Удалять комментарий может только его автор или Администратор.",
        )
    await db.delete(comment)
    await db.commit()


# =============================================================================
# Канбан-доска (агрегация колонок и карточек)
# =============================================================================
async def get_kanban_board(
    db: AsyncSession,
    *,
    q: Optional[str] = None,
    assignee_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
) -> KanbanBoardOut:
    """Возвращает единую командную канбан-доску с колонками и карточками задач."""
    columns = await list_columns(db)
    stmt = (
        select(Task)
        .options(*_task_card_options())
        .order_by(Task.board_order.asc(), Task.id.asc())
    )
    stmt = _apply_task_filters(
        stmt,
        q=q,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
    )
    tasks = list((await db.execute(stmt)).scalars().all())

    # Точное количество всех задач в каждой колонке (для корректного отображения WIP-лимита даже при фильтрации)
    counts_rows = (
        await db.execute(select(Task.status_id, func.count(Task.id)).group_by(Task.status_id))
    ).all()
    total_per_column = {status_id: cnt for status_id, cnt in counts_rows}

    tasks_by_col: dict[int, list[TaskCardOut]] = {c.id: [] for c in columns}
    for task in tasks:
        if task.status_id in tasks_by_col:
            tasks_by_col[task.status_id].append(map_task_to_card(task))

    board_columns: list[KanbanBoardColumnOut] = []
    for col in columns:
        col_total = total_per_column.get(col.id, 0)
        board_columns.append(
            KanbanBoardColumnOut(
                **KanbanColumnOut.model_validate(col).model_dump(),
                tasks_count=col_total,
                wip_exceeded=(col.wip_limit is not None and col_total >= col.wip_limit),
                tasks=tasks_by_col[col.id],
            )
        )
    return KanbanBoardOut(columns=board_columns, total_tasks=len(tasks))


# =============================================================================
# Календарь
# =============================================================================
async def get_calendar_tasks(
    db: AsyncSession,
    *,
    date_from: date,
    date_to: date,
    assignee_id: Optional[int] = None,
    task_type_id: Optional[int] = None,
    priority: Optional[TaskPriority] = None,
    tag_ids: Optional[list[int]] = None,
    include_closed: bool = True,
) -> list[CalendarTaskOut]:
    """Возвращает задачи, дедлайны которых попадают в заданный диапазон дат."""
    if date_from > date_to:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Дата начала периода (date_from) не может быть позже даты окончания (date_to).",
        )
    stmt = (
        select(Task)
        .options(
            selectinload(Task.task_type),
            selectinload(Task.status),
            selectinload(Task.assignee),
            selectinload(Task.tags),
        )
        .order_by(Task.deadline.asc(), Task.priority.desc(), Task.id.asc())
    )
    stmt = _apply_task_filters(
        stmt,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
        is_closed=False if not include_closed else None,
        deadline_from=date_from,
        deadline_to=date_to,
    )
    today = date.today()
    tasks = list((await db.execute(stmt)).scalars().all())
    return [
        CalendarTaskOut(
            id=t.id,
            title=t.title,
            deadline=t.deadline,
            priority=t.priority,
            task_type=TaskTypeOut.model_validate(t.task_type),
            status=KanbanColumnOut.model_validate(t.status),
            assignee=UserShortOut.model_validate(t.assignee),
            tags=[TagOut.model_validate(tag) for tag in t.tags],
            is_overdue=(not t.status.is_closed and t.deadline < today),
        )
        for t in tasks
    ]


async def quick_update_task_deadline(
    db: AsyncSession,
    task_id: int,
    payload: QuickDeadlineUpdateIn,
    actor: User,
) -> CalendarTaskOut:
    """Быстрое изменение дедлайна задачи (для перетаскивания карточки в календаре)."""
    ensure_permission(
        actor,
        PermissionCode.TASK_EDIT,
        custom_detail="Недостаточно прав для изменения даты дедлайна задачи.",
    )
    stmt = (
        select(Task)
        .where(Task.id == task_id)
        .options(
            selectinload(Task.task_type),
            selectinload(Task.status),
            selectinload(Task.assignee),
            selectinload(Task.tags),
        )
    )
    task = (await db.execute(stmt)).scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Задача не найдена.")
    task.deadline = payload.deadline
    await db.commit()
    task = (
        await db.execute(
            select(Task)
            .where(Task.id == task.id)
            .options(
                selectinload(Task.task_type),
                selectinload(Task.status),
                selectinload(Task.assignee),
                selectinload(Task.tags),
            )
            .execution_options(populate_existing=True)
        )
    ).scalar_one()
    today = date.today()
    return CalendarTaskOut(
        id=task.id,
        title=task.title,
        deadline=task.deadline,
        priority=task.priority,
        task_type=TaskTypeOut.model_validate(task.task_type),
        status=KanbanColumnOut.model_validate(task.status),
        assignee=UserShortOut.model_validate(task.assignee),
        tags=[TagOut.model_validate(tag) for tag in task.tags],
        is_overdue=(not task.status.is_closed and task.deadline < today),
    )


# =============================================================================
# Краткая аналитика по сотрудникам
# =============================================================================
async def get_employees_analytics(
    db: AsyncSession,
    *,
    date_from: Optional[date] = None,
    date_to: Optional[date] = None,
    include_inactive: bool = False,
) -> EmployeeAnalyticsResponseOut:
    """
    Рассчитывает статистику по каждому сотруднику:
    - количество выполненных задач («Закрыта»),
    - количество заваленных задач («Задача невыполнена»),
    - процентное соотношение между ними,
    - количество текущих незавершенных задач.
    """
    if date_from and date_to and date_from > date_to:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Дата начала периода не может быть позже даты окончания.",
        )

    # 1. Получаем список сотрудников
    users_stmt = (
        select(User)
        .options(selectinload(User.role))
        .order_by(User.full_name.asc())
    )
    if not include_inactive:
        users_stmt = users_stmt.where(User.is_active.is_(True))
    users = list((await db.execute(users_stmt)).scalars().all())

    # 2. Агрегируем статистику задач по assignee_id одним SQL-запросом
    completed_expr = func.sum(
        case((TaskStatus.code == SystemStatusCode.CLOSED.value, 1), else_=0)
    )
    failed_expr = func.sum(
        case((TaskStatus.code == SystemStatusCode.FAILED.value, 1), else_=0)
    )
    in_progress_expr = func.sum(
        case((TaskStatus.is_closed.is_(False), 1), else_=0)
    )
    stats_stmt = (
        select(
            Task.assignee_id,
            completed_expr.label("completed_count"),
            failed_expr.label("failed_count"),
            in_progress_expr.label("in_progress_count"),
        )
        .join(TaskStatus, Task.status_id == TaskStatus.id)
        .group_by(Task.assignee_id)
    )
    if date_from is not None:
        stats_stmt = stats_stmt.where(Task.deadline >= date_from)
    if date_to is not None:
        stats_stmt = stats_stmt.where(Task.deadline <= date_to)
    stats_rows = (await db.execute(stats_stmt)).all()
    stats_map = {
        row.assignee_id: (
            int(row.completed_count or 0),
            int(row.failed_count or 0),
            int(row.in_progress_count or 0),
        )
        for row in stats_rows
    }

    items: list[EmployeeAnalyticsItemOut] = []
    sum_completed = 0
    sum_failed = 0
    sum_in_progress = 0
    for user in users:
        completed, failed, in_progress = stats_map.get(user.id, (0, 0, 0))
        finalized = completed + failed
        completed_pct = round((completed / finalized) * 100.0, 2) if finalized > 0 else 0.0
        failed_pct = round((failed / finalized) * 100.0, 2) if finalized > 0 else 0.0
        sum_completed += completed
        sum_failed += failed
        sum_in_progress += in_progress
        items.append(
            EmployeeAnalyticsItemOut(
                user_id=user.id,
                username=user.username,
                full_name=user.full_name,
                role_name=user.role.name,
                is_active=user.is_active,
                completed_count=completed,
                failed_count=failed,
                total_finalized=finalized,
                in_progress_count=in_progress,
                completed_percent=completed_pct,
                failed_percent=failed_pct,
            )
        )

    total_finalized = sum_completed + sum_failed
    summary = TeamAnalyticsSummaryOut(
        total_completed=sum_completed,
        total_failed=sum_failed,
        total_finalized=total_finalized,
        total_in_progress=sum_in_progress,
        completed_percent=round((sum_completed / total_finalized) * 100.0, 2)
        if total_finalized > 0
        else 0.0,
        failed_percent=round((sum_failed / total_finalized) * 100.0, 2)
        if total_finalized > 0
        else 0.0,
    )
    return EmployeeAnalyticsResponseOut(
        date_from=date_from,
        date_to=date_to,
        summary=summary,
        employees=items,
    )
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/auth.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/auth.py
"""
Эндпоинты аутентификации:
- POST /auth/login — вход по логину и паролю (JWT в HTTP-only cookie + Bearer в ответе)
- POST /auth/logout — выход (очистка cookie)
- GET  /auth/me — профиль текущего пользователя и его эффективные права
- POST /auth/change-password — самостоятельная смена пароля
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.core.security import clear_auth_cookie, set_auth_cookie
from app.db.models import User
from app.db.session import get_db
from app.schemas.auth import ChangeOwnPasswordIn, CurrentUserOut, LoginIn, TokenOut
from app.services import auth_user_service

router = APIRouter(prefix="/auth", tags=["Аутентификация"])


@router.post("/login", response_model=TokenOut, summary="Вход в систему по логину и паролю")
async def login(
    payload: LoginIn,
    response: Response,
    db: AsyncSession = Depends(get_db),
) -> TokenOut:
    result = await auth_user_service.authenticate_user(db, payload)
    set_auth_cookie(response, result.access_token, max_age=result.expires_in)
    return result


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT, summary="Выход из системы")
async def logout(response: Response) -> None:
    clear_auth_cookie(response)


@router.get("/me", response_model=CurrentUserOut, summary="Профиль и права текущего пользователя")
async def get_me(current_user: User = Depends(get_current_user)) -> CurrentUserOut:
    return auth_user_service.build_current_user_out(current_user)


@router.post("/change-password", response_model=TokenOut, summary="Смена собственного пароля")
async def change_password(
    payload: ChangeOwnPasswordIn,
    response: Response,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TokenOut:
    result = await auth_user_service.change_own_password(db, current_user, payload)
    set_auth_cookie(response, result.access_token, max_age=result.expires_in)
    return result
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/users.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/users.py
"""
Эндпоинты управления пользователями и гибкой матрицей прав (RBAC):
- GET /users/directory — список активных сотрудников для выбора исполнителя/фильтрации (доступен всем)
- Админ-панель (строго require_admin):
  CRUD пользователей
  Сброс пароля любому пользователю
  Матрица прав групп (Руководитель / Пользователь)
  Индивидуальные переопределения прав конкретного пользователя
"""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_admin
from app.db.models import RoleCode, User
from app.db.session import get_db
from app.schemas.auth import (
    AdminCreateUserIn,
    AdminResetPasswordIn,
    AdminUpdateUserIn,
    RolePermissionsMatrixOut,
    RolePermissionsUpdateIn,
    UserDeleteResultOut,
    UserOut,
    UserPermissionOverridesUpdateIn,
    UserPermissionsOut,
    UserShortOut,
)
from app.services import auth_user_service

router = APIRouter(tags=["Пользователи и RBAC"])


# =============================================================================
# Справочник сотрудников (доступен всем авторизованным для селекторов задач)
# =============================================================================
@router.get(
    "/users/directory",
    response_model=list[UserShortOut],
    summary="Список активных сотрудников для выбора исполнителя",
)
async def get_users_directory(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[UserShortOut]:
    users = await auth_user_service.list_users(db, include_inactive=False)
    return [UserShortOut.model_validate(u) for u in users]


# =============================================================================
# Администрирование пользователей (только Администратор)
# =============================================================================
@router.get("/users", response_model=list[UserOut], summary="[Админ] Список всех пользователей")
async def admin_list_users(
    include_inactive: bool = Query(default=True),
    role_code: Optional[RoleCode] = Query(default=None),
    q: Optional[str] = Query(default=None, description="Поиск по логину или ФИО"),
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> list[UserOut]:
    users = await auth_user_service.list_users(
        db,
        include_inactive=include_inactive,
        role_code=role_code,
        q=q,
    )
    return [UserOut.model_validate(u) for u in users]


@router.post(
    "/users",
    response_model=UserOut,
    status_code=status.HTTP_201_CREATED,
    summary="[Админ] Создание нового пользователя",
)
async def admin_create_user(
    payload: AdminCreateUserIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserOut:
    user = await auth_user_service.create_user_by_admin(db, payload)
    return UserOut.model_validate(user)


@router.patch(
    "/users/{user_id}",
    response_model=UserOut,
    summary="[Админ] Обновление профиля, роли или статуса активности пользователя",
)
async def admin_update_user(
    user_id: int,
    payload: AdminUpdateUserIn,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserOut:
    user = await auth_user_service.update_user_by_admin(db, user_id, payload, actor=admin)
    return UserOut.model_validate(user)


@router.delete(
    "/users/{user_id}",
    response_model=UserDeleteResultOut,
    summary="[Админ] Удаление (или деактивация при наличии истории) пользователя",
)
async def admin_delete_user(
    user_id: int,
    admin: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserDeleteResultOut:
    return await auth_user_service.delete_user_by_admin(db, user_id, actor=admin)


@router.post(
    "/users/{user_id}/reset-password",
    response_model=UserOut,
    summary="[Админ] Принудительный сброс пароля пользователя",
)
async def admin_reset_password(
    user_id: int,
    payload: AdminResetPasswordIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserOut:
    user = await auth_user_service.reset_user_password_by_admin(db, user_id, payload)
    return UserOut.model_validate(user)


# =============================================================================
# Гибкий RBAC: права групп и индивидуальные переопределения (только Администратор)
# =============================================================================
@router.get(
    "/rbac/matrix",
    response_model=list[RolePermissionsMatrixOut],
    summary="[Админ] Получить матрицу прав для всех ролей",
)
async def admin_get_rbac_matrix(
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> list[RolePermissionsMatrixOut]:
    return await auth_user_service.get_rbac_matrix(db)


@router.put(
    "/rbac/roles/{role_code}/permissions",
    response_model=RolePermissionsMatrixOut,
    summary="[Админ] Настроить права доступа для группы (Руководитель / Пользователь)",
)
async def admin_update_role_permissions(
    role_code: RoleCode,
    payload: RolePermissionsUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> RolePermissionsMatrixOut:
    return await auth_user_service.update_role_permissions(db, role_code, payload)


@router.get(
    "/rbac/users/{user_id}/permissions",
    response_model=UserPermissionsOut,
    summary="[Админ] Получить права и индивидуальные переопределения пользователя",
)
async def admin_get_user_permissions(
    user_id: int,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserPermissionsOut:
    return await auth_user_service.get_user_permissions_detail(db, user_id)


@router.put(
    "/rbac/users/{user_id}/permissions",
    response_model=UserPermissionsOut,
    summary="[Админ] Задать или сбросить индивидуальные права конкретного пользователя",
)
async def admin_update_user_permissions(
    user_id: int,
    payload: UserPermissionOverridesUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> UserPermissionsOut:
    return await auth_user_service.update_user_permission_overrides(db, user_id, payload)
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/task_types.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/task_types.py
"""
Эндпоинты управления типами задач (CRUD строго для Администратора) и тегами задач.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_admin, require_permission
from app.db.models import PermissionCode, User
from app.db.session import get_db
from app.schemas.task import (
    TagCreateIn,
    TagOut,
    TagUpdateIn,
    TaskTypeCreateIn,
    TaskTypeOut,
    TaskTypeUpdateIn,
)
from app.services import kanban_service

router = APIRouter(tags=["Типы задач и теги"])


# =============================================================================
# Типы задач
# =============================================================================
@router.get("/task-types", response_model=list[TaskTypeOut], summary="Список типов задач")
async def get_task_types(
    only_active: bool = Query(default=False),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[TaskTypeOut]:
    items = await kanban_service.list_task_types(db, only_active=only_active)
    return [TaskTypeOut.model_validate(i) for i in items]


@router.post(
    "/task-types",
    response_model=TaskTypeOut,
    status_code=status.HTTP_201_CREATED,
    summary="[Админ] Создать тип задач",
)
async def create_task_type(
    payload: TaskTypeCreateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> TaskTypeOut:
    created = await kanban_service.create_task_type(db, payload)
    return TaskTypeOut.model_validate(created)


@router.patch(
    "/task-types/{task_type_id}",
    response_model=TaskTypeOut,
    summary="[Админ] Изменить тип задач и его HEX-цвет",
)
async def update_task_type(
    task_type_id: int,
    payload: TaskTypeUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> TaskTypeOut:
    updated = await kanban_service.update_task_type(db, task_type_id, payload)
    return TaskTypeOut.model_validate(updated)


@router.delete(
    "/task-types/{task_type_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="[Админ] Удалить тип задач",
)
async def delete_task_type(
    task_type_id: int,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kanban_service.delete_task_type(db, task_type_id)


# =============================================================================
# Теги задач
# =============================================================================
@router.get("/tags", response_model=list[TagOut], summary="Список всех тегов")
async def get_tags(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[TagOut]:
    tags = await kanban_service.list_tags(db)
    return [TagOut.model_validate(t) for t in tags]


@router.post("/tags", response_model=TagOut, status_code=status.HTTP_201_CREATED, summary="Создать тег")
async def create_tag(
    payload: TagCreateIn,
    _: User = Depends(require_permission(PermissionCode.TASK_CREATE)),
    db: AsyncSession = Depends(get_db),
) -> TagOut:
    tag = await kanban_service.create_tag(db, payload)
    return TagOut.model_validate(tag)


@router.patch("/tags/{tag_id}", response_model=TagOut, summary="Редактировать тег")
async def update_tag(
    tag_id: int,
    payload: TagUpdateIn,
    _: User = Depends(require_permission(PermissionCode.TASK_EDIT)),
    db: AsyncSession = Depends(get_db),
) -> TagOut:
    tag = await kanban_service.update_tag(db, tag_id, payload)
    return TagOut.model_validate(tag)


@router.delete(
    "/tags/{tag_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="[Админ] Удалить тег",
)
async def delete_tag(
    tag_id: int,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kanban_service.delete_tag(db, tag_id)
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/kanban.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/kanban.py
"""
Эндпоинты единой командной канбан-доски:
- Получение доски с колонками и карточками (+ фильтрация).
- Перемещение карточек между колонками и изменение порядка (drag-and-drop)
  с проверкой WIP-лимита и чек-листа.
- Управление колонками (создание, переименование, порядок, WIP-лимит, удаление)
  по праву `kanban:manage_columns`.
"""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user, require_permission
from app.db.models import PermissionCode, TaskPriority, User
from app.db.session import get_db
from app.schemas.task import (
    KanbanBoardOut,
    KanbanColumnCreateIn,
    KanbanColumnOut,
    KanbanColumnsReorderIn,
    KanbanColumnUpdateIn,
    MoveTaskIn,
    TaskDetailOut,
)
from app.services import kanban_service, task_service

router = APIRouter(prefix="/kanban", tags=["Канбан-доска"])


@router.get(
    "/board",
    response_model=KanbanBoardOut,
    summary="Получить общую канбан-доску с колонками и карточками",
)
async def get_board(
    q: Optional[str] = Query(default=None, description="Поиск по заголовку и описанию"),
    assignee_id: Optional[int] = Query(default=None),
    task_type_id: Optional[int] = Query(default=None),
    priority: Optional[TaskPriority] = Query(default=None),
    tag_ids: Optional[list[int]] = Query(default=None),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> KanbanBoardOut:
    return await task_service.get_kanban_board(
        db,
        q=q,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
    )


@router.post(
    "/tasks/{task_id}/move",
    response_model=TaskDetailOut,
    summary="Переместить карточку задачи (drag-and-drop) с проверкой прав, чек-листа и WIP-лимита",
)
async def move_task(
    task_id: int,
    payload: MoveTaskIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    await kanban_service.move_task_on_board(db, task_id, payload, actor=current_user)
    return await task_service.get_task_detail(db, task_id)


# =============================================================================
# Управление колонками канбана (по умолчанию Администратор и Руководитель)
# =============================================================================
@router.get(
    "/columns",
    response_model=list[KanbanColumnOut],
    summary="Список колонок (статусов) канбан-доски",
)
async def get_columns(
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[KanbanColumnOut]:
    columns = await kanban_service.list_columns(db)
    return [KanbanColumnOut.model_validate(c) for c in columns]


@router.post(
    "/columns",
    response_model=KanbanColumnOut,
    status_code=status.HTTP_201_CREATED,
    summary="Создать новую колонку канбана",
)
async def create_column(
    payload: KanbanColumnCreateIn,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> KanbanColumnOut:
    col = await kanban_service.create_column(db, payload)
    return KanbanColumnOut.model_validate(col)


@router.put(
    "/columns/reorder",
    response_model=list[KanbanColumnOut],
    summary="Изменить порядок колонок канбана",
)
async def reorder_columns(
    payload: KanbanColumnsReorderIn,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> list[KanbanColumnOut]:
    columns = await kanban_service.reorder_columns(db, payload)
    return [KanbanColumnOut.model_validate(c) for c in columns]


@router.patch(
    "/columns/{column_id}",
    response_model=KanbanColumnOut,
    summary="Переименовать колонку, изменить цвет, порядок или WIP-лимит",
)
async def update_column(
    column_id: int,
    payload: KanbanColumnUpdateIn,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> KanbanColumnOut:
    col = await kanban_service.update_column(db, column_id, payload)
    return KanbanColumnOut.model_validate(col)


@router.delete(
    "/columns/{column_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить несистемную пустую колонку канбана",
)
async def delete_column(
    column_id: int,
    _: User = Depends(require_permission(PermissionCode.KANBAN_MANAGE_COLUMNS)),
    db: AsyncSession = Depends(get_db),
) -> None:
    await kanban_service.delete_column(db, column_id)
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/tasks.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/tasks.py
"""
Эндпоинты задач:
- CRUD задач + поиск по заголовку/описанию + фильтрация по исполнителю, типу, тегам, приоритету.
- Чек-листы (подзадачи), блокирующие перевод в «Закрыта».
- Загрузка, скачивание и удаление вложений.
- Комментарии к задачам.
"""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, File, Query, UploadFile, status
from fastapi.responses import FileResponse
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.db.models import TaskPriority, User
from app.db.session import get_db
from app.schemas.task import (
    AttachmentOut,
    ChecklistItemCreateIn,
    ChecklistItemOut,
    ChecklistItemUpdateIn,
    CommentCreateIn,
    CommentOut,
    CommentUpdateIn,
    TaskCreateIn,
    TaskDetailOut,
    TaskListResponseOut,
    TaskUpdateIn,
)
from app.services import task_service
from app.services.file_storage import file_storage

router = APIRouter(prefix="/tasks", tags=["Задачи"])


# =============================================================================
# CRUD задач + поиск и фильтрация
# =============================================================================
@router.get(
    "",
    response_model=TaskListResponseOut,
    summary="Список задач с поиском по заголовку/описанию и фильтрацией",
)
async def list_tasks(
    q: Optional[str] = Query(default=None, description="Поиск по заголовку и описанию"),
    assignee_id: Optional[int] = Query(default=None, description="Фильтр по исполнителю"),
    author_id: Optional[int] = Query(default=None, description="Фильтр по автору"),
    task_type_id: Optional[int] = Query(default=None, description="Фильтр по типу задачи"),
    status_id: Optional[int] = Query(default=None, description="Фильтр по статусу"),
    priority: Optional[TaskPriority] = Query(default=None, description="Фильтр по приоритету"),
    tag_ids: Optional[list[int]] = Query(default=None, description="Фильтр по ID тегов"),
    is_closed: Optional[bool] = Query(default=None, description="Только открытые или закрытые"),
    deadline_from: Optional[date] = Query(default=None),
    deadline_to: Optional[date] = Query(default=None),
    limit: int = Query(default=50, ge=1, le=200),
    offset: int = Query(default=0, ge=0),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskListResponseOut:
    return await task_service.list_tasks(
        db,
        q=q,
        assignee_id=assignee_id,
        author_id=author_id,
        task_type_id=task_type_id,
        status_id=status_id,
        priority=priority,
        tag_ids=tag_ids,
        is_closed=is_closed,
        deadline_from=deadline_from,
        deadline_to=deadline_to,
        limit=limit,
        offset=offset,
    )


@router.post("", response_model=TaskDetailOut, status_code=status.HTTP_201_CREATED, summary="Создать задачу")
async def create_task(
    payload: TaskCreateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await task_service.create_task(db, payload, actor=current_user)


@router.get("/{task_id}", response_model=TaskDetailOut, summary="Получить детальную карточку задачи")
async def get_task(
    task_id: int,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await task_service.get_task_detail(db, task_id)


@router.patch(
    "/{task_id}",
    response_model=TaskDetailOut,
    summary="Редактировать задачу или сменить статус (с проверкой RBAC, чек-листа и WIP)",
)
async def update_task(
    task_id: int,
    payload: TaskUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> TaskDetailOut:
    return await task_service.update_task(db, task_id, payload, actor=current_user)


@router.delete("/{task_id}", status_code=status.HTTP_204_NO_CONTENT, summary="Удалить задачу")
async def delete_task(
    task_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_task(db, task_id, actor=current_user)


# =============================================================================
# Подзадачи / чек-листы
# =============================================================================
@router.post(
    "/{task_id}/checklist",
    response_model=ChecklistItemOut,
    status_code=status.HTTP_201_CREATED,
    summary="Добавить пункт чек-листа",
)
async def add_checklist_item(
    task_id: int,
    payload: ChecklistItemCreateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ChecklistItemOut:
    return await task_service.add_checklist_item(db, task_id, payload, actor=current_user)


@router.patch(
    "/{task_id}/checklist/{item_id}",
    response_model=ChecklistItemOut,
    summary="Обновить пункт чек-листа или отметить его выполненным",
)
async def update_checklist_item(
    task_id: int,
    item_id: int,
    payload: ChecklistItemUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> ChecklistItemOut:
    return await task_service.update_checklist_item(
        db, task_id, item_id, payload, actor=current_user
    )


@router.delete(
    "/{task_id}/checklist/{item_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить пункт чек-листа",
)
async def delete_checklist_item(
    task_id: int,
    item_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_checklist_item(db, task_id, item_id, actor=current_user)


# =============================================================================
# Вложения (файлы в Docker volume)
# =============================================================================
@router.post(
    "/{task_id}/attachments",
    response_model=AttachmentOut,
    status_code=status.HTTP_201_CREATED,
    summary="Загрузить файл вложения к задаче",
)
async def upload_attachment(
    task_id: int,
    file: UploadFile = File(...),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> AttachmentOut:
    return await task_service.upload_task_attachment(db, task_id, file, actor=current_user)


@router.get("/{task_id}/attachments/{attachment_id}/download", summary="Скачать прикрепленный файл")
async def download_attachment(
    task_id: int,
    attachment_id: int,
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> FileResponse:
    attachment, abs_path = await task_service.get_attachment_for_download(
        db, task_id, attachment_id
    )
    headers = {
        "Content-Disposition": file_storage.build_content_disposition(attachment.original_filename),
        "X-Content-Type-Options": "nosniff",
    }
    return FileResponse(
        path=abs_path,
        media_type="application/octet-stream",
        headers=headers,
    )


@router.delete(
    "/{task_id}/attachments/{attachment_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить вложение задачи",
)
async def delete_attachment(
    task_id: int,
    attachment_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_task_attachment(db, task_id, attachment_id, actor=current_user)


# =============================================================================
# Комментарии к задачам
# =============================================================================
@router.post(
    "/{task_id}/comments",
    response_model=CommentOut,
    status_code=status.HTTP_201_CREATED,
    summary="Оставить комментарий к задаче (доступно всем пользователям)",
)
async def create_comment(
    task_id: int,
    payload: CommentCreateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CommentOut:
    return await task_service.create_comment(db, task_id, payload, actor=current_user)


@router.patch(
    "/{task_id}/comments/{comment_id}",
    response_model=CommentOut,
    summary="Редактировать комментарий (автор или Администратор)",
)
async def update_comment(
    task_id: int,
    comment_id: int,
    payload: CommentUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CommentOut:
    return await task_service.update_comment(db, task_id, comment_id, payload, actor=current_user)


@router.delete(
    "/{task_id}/comments/{comment_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Удалить комментарий (автор или Администратор)",
)
async def delete_comment(
    task_id: int,
    comment_id: int,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> None:
    await task_service.delete_comment(db, task_id, comment_id, actor=current_user)
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/calendar.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/calendar.py
"""
Эндпоинты календаря дедлайнов:
- Получение задач по диапазону дат дедлайна (с опциональными фильтрами).
- Быстрое обновление даты дедлайна при перетаскивании карточки в календаре.
"""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.db.models import TaskPriority, User
from app.db.session import get_db
from app.schemas.task import CalendarTaskOut, QuickDeadlineUpdateIn
from app.services import task_service

router = APIRouter(prefix="/calendar", tags=["Календарь"])


@router.get(
    "/tasks",
    response_model=list[CalendarTaskOut],
    summary="Получить задачи по диапазону дат дедлайна",
)
async def get_calendar_tasks(
    date_from: date = Query(..., description="Начало диапазона (включительно), YYYY-MM-DD"),
    date_to: date = Query(..., description="Конец диапазона (включительно), YYYY-MM-DD"),
    assignee_id: Optional[int] = Query(default=None),
    task_type_id: Optional[int] = Query(default=None),
    priority: Optional[TaskPriority] = Query(default=None),
    tag_ids: Optional[list[int]] = Query(default=None),
    include_closed: bool = Query(default=True),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[CalendarTaskOut]:
    return await task_service.get_calendar_tasks(
        db,
        date_from=date_from,
        date_to=date_to,
        assignee_id=assignee_id,
        task_type_id=task_type_id,
        priority=priority,
        tag_ids=tag_ids,
        include_closed=include_closed,
    )


@router.patch(
    "/tasks/{task_id}/deadline",
    response_model=CalendarTaskOut,
    summary="Быстро обновить дату дедлайна задачи (drag-and-drop в календаре)",
)
async def quick_update_deadline(
    task_id: int,
    payload: QuickDeadlineUpdateIn,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> CalendarTaskOut:
    return await task_service.quick_update_task_deadline(db, task_id, payload, actor=current_user)
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/analytics.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/analytics.py
"""
Эндпоинт краткой аналитики по сотрудникам:
количество выполненных задач («Закрыта»), заваленных («Задача невыполнена»)
и их процентное соотношение.
"""
from __future__ import annotations

from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import get_current_user
from app.db.models import User
from app.db.session import get_db
from app.schemas.task import EmployeeAnalyticsResponseOut
from app.services import task_service

router = APIRouter(prefix="/analytics", tags=["Аналитика"])


@router.get(
    "/employees",
    response_model=EmployeeAnalyticsResponseOut,
    summary="Статистика выполненных и заваленных задач по каждому сотруднику",
)
async def get_employees_analytics(
    date_from: Optional[date] = Query(default=None, description="Фильтр по дедлайну с даты"),
    date_to: Optional[date] = Query(default=None, description="Фильтр по дедлайну по дату"),
    include_inactive: bool = Query(
        default=False,
        description="Включать ли деактивированных сотрудников в отчет",
    ),
    _: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> EmployeeAnalyticsResponseOut:
    return await task_service.get_employees_analytics(
        db,
        date_from=date_from,
        date_to=date_to,
        include_inactive=include_inactive,
    )
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/app_settings.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/app_settings.py
"""
Эндпоинты общих настроек интерфейса (название приложения в шапке/сайдбаре).
"""
from __future__ import annotations

import re

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.rbac import require_admin
from app.db.models import AppSetting, User
from app.db.session import get_db

router = APIRouter(prefix="/settings", tags=["Настройки"])

DEFAULT_APP_TITLE = "Таск-менеджер"
_CTRL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")


class BrandingOut(BaseModel):
    app_title: str


class BrandingUpdateIn(BaseModel):
    app_title: str = Field(..., min_length=1, max_length=80)


@router.get("/branding", response_model=BrandingOut, summary="Получить название приложения")
async def get_branding(db: AsyncSession = Depends(get_db)) -> BrandingOut:
    row = await db.get(AppSetting, "app_title")
    title = row.value.strip() if row and row.value.strip() else DEFAULT_APP_TITLE
    return BrandingOut(app_title=title)


@router.put(
    "/branding",
    response_model=BrandingOut,
    summary="[Админ] Изменить название приложения",
)
async def update_branding(
    payload: BrandingUpdateIn,
    _: User = Depends(require_admin),
    db: AsyncSession = Depends(get_db),
) -> BrandingOut:
    clean_title = _CTRL_CHARS_RE.sub("", payload.app_title).strip()
    if not clean_title:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Название приложения не может быть пустым.",
        )
    row = await db.get(AppSetting, "app_title")
    if row is None:
        db.add(AppSetting(key="app_title", value=clean_title))
    else:
        row.value = clean_title
    await db.commit()
    return BrandingOut(app_title=clean_title)
EOF

# -----------------------------------------------------------------------------
# backend/app/api/v1/router.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/api/v1/router.py
"""Регистрация всех модульных роутеров API версии v1."""
from __future__ import annotations

from fastapi import APIRouter

from app.api.v1 import analytics, app_settings, auth, calendar, kanban, task_types, tasks, users

api_router = APIRouter()
api_router.include_router(auth.router)
api_router.include_router(users.router)
api_router.include_router(task_types.router)
api_router.include_router(kanban.router)
api_router.include_router(tasks.router)
api_router.include_router(calendar.router)
api_router.include_router(analytics.router)
api_router.include_router(app_settings.router)
EOF

# -----------------------------------------------------------------------------
# backend/app/main.py
# -----------------------------------------------------------------------------
cat << 'EOF' > backend/app/main.py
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
EOF

# =============================================================================
# ЧАСТЬ 4 из 7: Frontend — Конфиги, Types, Axios API, Contexts, Layout
# =============================================================================
log "Запись конфигурации Frontend, типов, API-клиента, контекстов и Layout..."

# -----------------------------------------------------------------------------
# frontend/package.json
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/package.json
{
  "name": "corporate-task-manager-frontend",
  "private": true,
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "tsc -b && vite build",
    "preview": "vite preview"
  },
  "dependencies": {
    "axios": "^1.7.9",
    "lucide-react": "^0.468.0",
    "react": "^18.3.1",
    "react-dom": "^18.3.1",
    "react-router-dom": "^6.28.0"
  },
  "devDependencies": {
    "@types/react": "^18.3.12",
    "@types/react-dom": "^18.3.5",
    "@vitejs/plugin-react": "^4.3.4",
    "autoprefixer": "^10.4.20",
    "postcss": "^8.4.49",
    "tailwindcss": "^3.4.17",
    "typescript": "^5.7.2",
    "vite": "^6.0.5"
  }
}
EOF

# -----------------------------------------------------------------------------
# frontend/index.html
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/public/favicon.svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32">
  <rect width="32" height="32" rx="8" fill="#171717" />
  <g transform="translate(4 4)" fill="none" stroke="#FFFFFF" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round">
    <path d="M6 5v11" />
    <path d="M12 5v6" />
    <path d="M18 5v14" />
  </g>
</svg>
EOF

cat << 'EOF' > frontend/index.html
<!doctype html>
<html lang="ru">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <link rel="icon" type="image/svg+xml" href="/favicon.svg" />
    <link rel="shortcut icon" href="/favicon.svg" />
    <title>Таск-менеджер</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
EOF

# -----------------------------------------------------------------------------
# frontend/vite.config.ts
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/vite.config.ts
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      '/api': {
        target: 'http://localhost:8000',
        changeOrigin: true,
      },
    },
  },
});
EOF

# -----------------------------------------------------------------------------
# frontend/tsconfig.json
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/tsconfig.json
{
  "compilerOptions": {
    "composite": true,
    "tsBuildInfoFile": "./node_modules/.tmp/tsconfig.tsbuildinfo",
    "outDir": "./node_modules/.tmp/tsc",
    "emitDeclarationOnly": true,
    "target": "ES2020",
    "useDefineForClassFields": true,
    "lib": ["ES2020", "DOM", "DOM.Iterable"],
    "module": "ESNext",
    "skipLibCheck": true,
    "moduleResolution": "bundler",
    "isolatedModules": true,
    "moduleDetection": "force",
    "jsx": "react-jsx",
    "strict": true,
    "noUnusedLocals": false,
    "noUnusedParameters": false,
    "noFallthroughCasesInSwitch": true
  },
  "include": ["src"]
}
EOF

# -----------------------------------------------------------------------------
# frontend/postcss.config.js
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/postcss.config.js
export default {
  plugins: {
    tailwindcss: {},
    autoprefixer: {},
  },
};
EOF

# -----------------------------------------------------------------------------
# frontend/tailwind.config.js
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/tailwind.config.js
/** @type {import('tailwindcss').Config} */
export default {
  content: ['./index.html', './src/**/*.{ts,tsx}'],
  darkMode: 'class',
  theme: {
    extend: {
      fontFamily: {
        sans: [
          '-apple-system',
          'BlinkMacSystemFont',
          '"SF Pro Text"',
          '"SF Pro Display"',
          '"Segoe UI"',
          'Roboto',
          'Helvetica',
          'Arial',
          'sans-serif',
        ],
        mono: [
          '"SF Mono"',
          'ui-monospace',
          'SFMono-Regular',
          'Menlo',
          'Monaco',
          'Consolas',
          'monospace',
        ],
      },
      colors: {
        // Строгая монохромная база + один спокойный акцент в духе macOS
        accent: {
          DEFAULT: '#0071E3',
          hover: '#0062C4',
          dark: '#0A84FF',
          darkHover: '#3399FF',
        },
        surface: {
          light: '#FFFFFF',
          lightMuted: '#F5F5F7',
          lightSubtle: '#ECECEE',
          dark: '#1C1C1E',
          darkMuted: '#141416',
          darkSubtle: '#262629',
        },
      },
      boxShadow: {
        macos: '0 1px 2px rgba(0, 0, 0, 0.04), 0 4px 12px rgba(0, 0, 0, 0.05)',
        'macos-lg': '0 12px 36px rgba(0, 0, 0, 0.14), 0 2px 8px rgba(0, 0, 0, 0.06)',
      },
    },
  },
  plugins: [],
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/vite-env.d.ts
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/vite-env.d.ts
/// <reference types="vite/client" />
EOF

# -----------------------------------------------------------------------------
# frontend/src/index.css
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/index.css
@tailwind base;
@tailwind components;
@tailwind utilities;

@layer base {
  html {
    font-size: 16px;
    -webkit-font-smoothing: antialiased;
    -moz-osx-font-smoothing: grayscale;
    text-rendering: optimizeLegibility;
  }
  body {
    @apply min-w-[1024px] bg-surface-lightMuted text-neutral-900 transition-colors duration-150;
    @apply dark:bg-surface-darkMuted dark:text-neutral-100;
  }
  /* Аккуратные скроллбары в стиле macOS */
  ::-webkit-scrollbar {
    width: 8px;
    height: 8px;
  }
  ::-webkit-scrollbar-track {
    background: transparent;
  }
  ::-webkit-scrollbar-thumb {
    @apply rounded-full bg-neutral-300 dark:bg-neutral-700;
  }
  ::-webkit-scrollbar-thumb:hover {
    @apply bg-neutral-400 dark:bg-neutral-600;
  }
}

@layer components {
  /* Крупные удобные кнопки и поля ввода — единый стандарт для всего приложения */
  .btn-primary {
    @apply inline-flex h-11 items-center justify-center gap-2 rounded-xl px-5 text-sm font-medium text-white;
    @apply bg-accent hover:bg-accent-hover dark:bg-accent-dark dark:hover:bg-accent-darkHover;
    @apply transition-colors focus:outline-none focus:ring-2 focus:ring-accent/40 disabled:cursor-not-allowed disabled:opacity-50;
  }
  .btn-secondary {
    @apply inline-flex h-11 items-center justify-center gap-2 rounded-xl px-4 text-sm font-medium;
    @apply border border-neutral-200 bg-white text-neutral-800 hover:bg-neutral-50;
    @apply dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100 dark:hover:bg-neutral-800;
    @apply transition-colors focus:outline-none focus:ring-2 focus:ring-accent/30 disabled:cursor-not-allowed disabled:opacity-50;
  }
  .btn-danger {
    @apply inline-flex h-11 items-center justify-center gap-2 rounded-xl px-4 text-sm font-medium text-white;
    @apply bg-red-600 hover:bg-red-700 dark:bg-red-500 dark:hover:bg-red-600;
    @apply transition-colors focus:outline-none focus:ring-2 focus:ring-red-500/40 disabled:cursor-not-allowed disabled:opacity-50;
  }
  .input-base {
    @apply h-11 w-full rounded-xl border border-neutral-200 bg-white px-3.5 text-sm text-neutral-900 placeholder:text-neutral-400;
    @apply focus:border-accent focus:outline-none focus:ring-2 focus:ring-accent/20;
    @apply dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100 dark:placeholder:text-neutral-500 dark:focus:border-accent-dark;
    @apply disabled:cursor-not-allowed disabled:bg-neutral-100 disabled:text-neutral-500 dark:disabled:bg-neutral-800/60;
  }
  .card-surface {
    @apply rounded-2xl border border-neutral-200/80 bg-surface-light shadow-macos;
    @apply dark:border-neutral-800 dark:bg-surface-dark dark:shadow-none;
  }
  .rich-editor-content:empty::before {
    content: attr(data-placeholder);
    @apply pointer-events-none text-neutral-400 dark:text-neutral-500;
  }
  .rich-editor-content > :first-child {
    @apply mt-0;
  }
  .rich-editor-content h1 {
    @apply mb-2 mt-3 text-lg font-semibold text-neutral-950 dark:text-white;
  }
  .rich-editor-content h2 {
    @apply mb-1.5 mt-3 text-base font-semibold text-neutral-900 dark:text-white;
  }
  .rich-editor-content h3 {
    @apply mb-1 mt-2.5 text-sm font-semibold text-neutral-900 dark:text-neutral-100;
  }
  .rich-editor-content p {
    @apply my-1.5;
  }
  .rich-editor-content ul {
    @apply my-2 list-disc space-y-1 pl-6;
  }
  .rich-editor-content ol {
    @apply my-2 list-decimal space-y-1 pl-6;
  }
  .rich-editor-content b,
  .rich-editor-content strong {
    @apply font-semibold text-neutral-950 dark:text-white;
  }
  .rich-editor-content i,
  .rich-editor-content em {
    @apply italic;
  }
  .rich-editor-content u {
    @apply underline;
  }
  .rich-editor-content pre {
    @apply my-2.5 overflow-x-auto rounded-xl border border-neutral-200/90 bg-neutral-50 p-3 font-mono text-xs leading-relaxed text-neutral-800 dark:border-neutral-800 dark:bg-neutral-900 dark:text-neutral-200;
  }
  .rich-editor-content code {
    @apply rounded bg-neutral-100 px-1.5 py-0.5 font-mono text-[13px] text-neutral-800 dark:bg-neutral-800 dark:text-neutral-200;
  }
  .rich-editor-content pre code {
    @apply bg-transparent p-0 text-xs;
  }
  .rich-editor-content blockquote {
    @apply my-2 border-l-2 border-neutral-300 pl-3 text-neutral-600 dark:border-neutral-700 dark:text-neutral-400;
  }
}
EOF

# -----------------------------------------------------------------------------
# frontend/src/main.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/main.tsx
import React from 'react';
import ReactDOM from 'react-dom/client';
import { BrowserRouter } from 'react-router-dom';
import App from './App';
import { AuthProvider } from './context/AuthContext';
import { BrandingProvider } from './context/BrandingContext';
import { ThemeProvider } from './context/ThemeContext';
import './index.css';

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <BrowserRouter>
      <ThemeProvider>
        <BrandingProvider>
          <AuthProvider>
            <App />
          </AuthProvider>
        </BrandingProvider>
      </ThemeProvider>
    </BrowserRouter>
  </React.StrictMode>
);
EOF

# -----------------------------------------------------------------------------
# frontend/src/types/index.ts
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/types/index.ts
// =============================================================================
// Перечисления (1-в-1 с backend/app/db/models.py)
// =============================================================================
export type RoleCode = 'admin' | 'manager' | 'user';

export type PermissionCode =
  | 'task:create'
  | 'task:edit'
  | 'task:close'
  | 'task:reopen'
  | 'task:delete'
  | 'kanban:manage_columns';

export type TaskPriority = 'low' | 'medium' | 'high' | 'critical';

export type SystemStatusCode =
  | 'new'
  | 'in_progress'
  | 'in_review'
  | 'closed'
  | 'failed';

// =============================================================================
// Роли, права (RBAC) и пользователи
// =============================================================================
export interface Role {
  id: number;
  code: RoleCode;
  name: string;
  description: string | null;
}

export interface Permission {
  id: number;
  code: PermissionCode;
  name: string;
  description: string | null;
}

export interface RolePermissionItem {
  permission_code: PermissionCode;
  permission_name: string;
  description: string | null;
  is_granted: boolean;
}

export interface RolePermissionsMatrix {
  role: Role;
  permissions: RolePermissionItem[];
}

export interface UserPermissionDetail {
  permission_code: PermissionCode;
  permission_name: string;
  description: string | null;
  role_granted: boolean;
  override_granted: boolean | null;
  effective_granted: boolean;
  source: 'admin' | 'override' | 'role';
}

export interface UserPermissions {
  user_id: number;
  username: string;
  full_name: string;
  role: Role;
  permissions: UserPermissionDetail[];
}

export interface UserShort {
  id: number;
  username: string;
  full_name: string;
  is_active: boolean;
}

export interface User {
  id: number;
  username: string;
  full_name: string;
  role: Role;
  is_active: boolean;
  must_change_password: boolean;
  password_changed_at: string | null;
  created_at: string;
  updated_at: string;
}

export interface CurrentUser extends User {
  effective_permissions: PermissionCode[];
}

export interface LoginRequest {
  username: string;
  password: string;
}

export interface AuthTokenResponse {
  access_token: string;
  token_type: 'bearer';
  expires_in: number;
  user: CurrentUser;
}

export interface ChangeOwnPasswordRequest {
  current_password: string;
  new_password: string;
}

export interface AdminCreateUserRequest {
  username: string;
  full_name: string;
  password: string;
  role_code: RoleCode;
  must_change_password?: boolean;
}

export interface AdminUpdateUserRequest {
  full_name?: string;
  role_code?: RoleCode;
  is_active?: boolean;
}

export interface AdminResetPasswordRequest {
  new_password: string;
  must_change_password?: boolean;
}

export interface UserDeleteResult {
  user_id: number;
  action: 'deleted' | 'deactivated';
  message: string;
}

// =============================================================================
// Типы задач, теги и колонки канбана (с WIP-лимитом)
// =============================================================================
export interface TaskType {
  id: number;
  name: string;
  color_hex: string;
  is_active: boolean;
  created_at: string;
  updated_at: string;
}

export interface TaskTypeCreateRequest {
  name: string;
  color_hex: string;
  is_active?: boolean;
}

export interface TaskTypeUpdateRequest {
  name?: string;
  color_hex?: string;
  is_active?: boolean;
}

export interface Tag {
  id: number;
  name: string;
  color_hex: string;
}

export interface TagCreateRequest {
  name: string;
  color_hex?: string;
}

export interface TagUpdateRequest {
  name?: string;
  color_hex?: string;
}

export interface Column {
  id: number;
  code: SystemStatusCode | string | null;
  name: string;
  color_hex: string | null;
  position: number;
  wip_limit: number | null;
  is_closed: boolean;
  requires_completed_checklist: boolean;
  is_system: boolean;
}

export interface ColumnCreateRequest {
  name: string;
  color_hex?: string | null;
  position?: number;
  wip_limit?: number | null;
  is_closed?: boolean;
  requires_completed_checklist?: boolean;
}

export interface ColumnUpdateRequest {
  name?: string;
  color_hex?: string | null;
  position?: number;
  wip_limit?: number | null;
  clear_wip_limit?: boolean;
  is_closed?: boolean;
  requires_completed_checklist?: boolean;
}

// =============================================================================
// Подзадачи (чек-лист), вложения, комментарии и задачи
// =============================================================================
export interface Subtask {
  id: number;
  task_id: number;
  title: string;
  is_completed: boolean;
  position: number;
  completed_by: UserShort | null;
  completed_at: string | null;
  created_at: string;
  updated_at: string;
}

export interface SubtaskCreateRequest {
  title: string;
  position?: number;
}

export interface SubtaskUpdateRequest {
  title?: string;
  is_completed?: boolean;
  position?: number;
}

export interface Attachment {
  id: number;
  task_id: number;
  uploaded_by: UserShort;
  original_filename: string;
  mime_type: string;
  file_size_bytes: number;
  sha256_hash: string | null;
  created_at: string;
}

export interface Comment {
  id: number;
  task_id: number;
  author: UserShort;
  body: string;
  is_edited: boolean;
  created_at: string;
  updated_at: string;
}

/**
 * Компактная карточка задачи (Канбан-доска и списки).
 * Бизнес-правило: дата начала задачи всегда равна created_at.
 */
export interface Task {
  id: number;
  title: string;
  priority: TaskPriority;
  deadline: string; // YYYY-MM-DD
  board_order: number;
  author: UserShort;
  assignee: UserShort;
  task_type: TaskType;
  status: Column;
  tags: Tag[];
  checklist_total: number;
  checklist_completed: number;
  attachments_count: number;
  comments_count: number;
  closed_at: string | null;
  created_at: string; // Дата начала задачи = дата создания (ISO UTC)
  updated_at: string;
}

/** Полная карточка задачи для модального окна редактирования */
export interface TaskDetail extends Task {
  description: string; // Markdown
  closed_by: UserShort | null;
  checklist_items: Subtask[];
  attachments: Attachment[];
  comments: Comment[];
}

export interface TaskListResponse {
  total: number;
  limit: number;
  offset: number;
  items: Task[];
}

export interface TaskFilterParams {
  q?: string;
  assignee_id?: number;
  author_id?: number;
  task_type_id?: number;
  status_id?: number;
  priority?: TaskPriority;
  tag_ids?: number[];
  is_closed?: boolean;
  deadline_from?: string;
  deadline_to?: string;
  limit?: number;
  offset?: number;
}

export interface TaskCreateRequest {
  title: string;
  description: string;
  author_id?: number;
  assignee_id: number;
  priority?: TaskPriority;
  task_type_id: number;
  status_id?: number;
  deadline: string; // YYYY-MM-DD
  tag_ids?: number[];
  checklist_items?: string[];
}

export interface TaskUpdateRequest {
  title?: string;
  description?: string;
  author_id?: number;
  assignee_id?: number;
  priority?: TaskPriority;
  task_type_id?: number;
  status_id?: number;
  deadline?: string;
  tag_ids?: number[];
}

export interface KanbanBoardColumn extends Column {
  tasks_count: number;
  wip_exceeded: boolean;
  tasks: Task[];
}

export interface KanbanBoard {
  columns: KanbanBoardColumn[];
  total_tasks: number;
}

export interface MoveTaskRequest {
  target_status_id: number;
  target_position: number;
}

// =============================================================================
// Календарь и аналитика
// =============================================================================
export interface CalendarTask {
  id: number;
  title: string;
  deadline: string; // YYYY-MM-DD
  priority: TaskPriority;
  task_type: TaskType;
  status: Column;
  assignee: UserShort;
  tags: Tag[];
  is_overdue: boolean;
}

export interface CalendarFilterParams {
  date_from: string; // YYYY-MM-DD
  date_to: string; // YYYY-MM-DD
  assignee_id?: number;
  task_type_id?: number;
  priority?: TaskPriority;
  tag_ids?: number[];
  include_closed?: boolean;
}

export interface AnalyticsRow {
  user_id: number;
  username: string;
  full_name: string;
  role_name: string;
  is_active: boolean;
  completed_count: number;
  failed_count: number;
  total_finalized: number;
  in_progress_count: number;
  completed_percent: number;
  failed_percent: number;
}

export interface TeamAnalyticsSummary {
  total_completed: number;
  total_failed: number;
  total_finalized: number;
  total_in_progress: number;
  completed_percent: number;
  failed_percent: number;
}

export interface EmployeeAnalyticsResponse {
  date_from: string | null;
  date_to: string | null;
  summary: TeamAnalyticsSummary;
  employees: AnalyticsRow[];
}

export interface AnalyticsFilterParams {
  date_from?: string;
  date_to?: string;
  include_inactive?: boolean;
}

/**
 * Единая утилита бизнес-правила:
 * дата начала любой задачи всегда равна дате ее создания (created_at).
 */
export function getTaskStartDate(task: Pick<Task, 'created_at'>): Date {
  return new Date(task.created_at);
}
EOF

# -----------------------------------------------------------------------------
# frontend/src/api/client.ts
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/api/client.ts
import axios, { AxiosError, InternalAxiosRequestConfig } from 'axios';

export const ACCESS_TOKEN_STORAGE_KEY = 'tm_access_token';
export const UNAUTHORIZED_EVENT = 'tm:auth:unauthorized';

const API_BASE_URL =
  import.meta.env.VITE_API_BASE_URL?.replace(/\/+$/, '') || '/api/v1';

export const tokenStorage = {
  get(): string | null {
    try {
      return localStorage.getItem(ACCESS_TOKEN_STORAGE_KEY);
    } catch {
      return null;
    }
  },
  set(token: string): void {
    try {
      localStorage.setItem(ACCESS_TOKEN_STORAGE_KEY, token);
    } catch {
      // Игнорируем ограничения storage; HTTP-only cookie продолжит работать
    }
  },
  clear(): void {
    try {
      localStorage.removeItem(ACCESS_TOKEN_STORAGE_KEY);
    } catch {
      // no-op
    }
  },
};

export const apiClient = axios.create({
  baseURL: API_BASE_URL,
  withCredentials: true, // Передача HTTP-only cookie tm_access_token
  timeout: 30000,
  paramsSerializer: {
    // FastAPI ожидает повторяющиеся параметры: ?tag_ids=1&tag_ids=2
    indexes: null,
  },
});

// Интерцептор запросов: добавляем Authorization: Bearer, если токен сохранен
apiClient.interceptors.request.use(
  (config: InternalAxiosRequestConfig) => {
    const token = tokenStorage.get();
    if (token && !config.headers.Authorization) {
      config.headers.Authorization = `Bearer ${token}`;
    }
    return config;
  },
  (error) => Promise.reject(error)
);

// Интерцептор ответов: централизованная обработка 401 (отзыв/истечение JWT)
apiClient.interceptors.response.use(
  (response) => response,
  (error: AxiosError<{ detail?: string | Array<{ msg: string }> }>) => {
    const status = error.response?.status;
    const requestUrl = error.config?.url ?? '';
    if (status === 401 && !requestUrl.includes('/auth/login')) {
      tokenStorage.clear();
      window.dispatchEvent(new CustomEvent(UNAUTHORIZED_EVENT));
    }
    return Promise.reject(error);
  }
);

/**
 * Извлекает понятное пользователю сообщение об ошибке из ответа FastAPI.
 */
export function extractApiErrorMessage(
  error: unknown,
  fallback = 'Произошла ошибка при обращении к серверу.'
): string {
  if (axios.isAxiosError(error)) {
    const detail = error.response?.data?.detail;
    if (typeof detail === 'string' && detail.trim()) {
      return detail;
    }
    if (Array.isArray(detail) && detail.length > 0) {
      return detail.map((item) => item.msg).join('; ');
    }
    if (error.code === 'ERR_NETWORK') {
      return 'Нет соединения с сервером. Проверьте доступность локальной сети.';
    }
  }
  if (error instanceof Error && error.message) {
    return error.message;
  }
  return fallback;
}
EOF

# -----------------------------------------------------------------------------
# frontend/src/api/endpoints.ts
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/api/endpoints.ts
import { apiClient, tokenStorage } from './client';
import type {
  AdminCreateUserRequest,
  AdminResetPasswordRequest,
  AdminUpdateUserRequest,
  AnalyticsFilterParams,
  Attachment,
  AuthTokenResponse,
  CalendarFilterParams,
  CalendarTask,
  ChangeOwnPasswordRequest,
  Column,
  ColumnCreateRequest,
  ColumnUpdateRequest,
  Comment,
  CurrentUser,
  EmployeeAnalyticsResponse,
  KanbanBoard,
  LoginRequest,
  MoveTaskRequest,
  PermissionCode,
  RoleCode,
  RolePermissionsMatrix,
  Subtask,
  SubtaskCreateRequest,
  SubtaskUpdateRequest,
  Tag,
  TagCreateRequest,
  TagUpdateRequest,
  TaskCreateRequest,
  TaskDetail,
  TaskFilterParams,
  TaskListResponse,
  TaskType,
  TaskTypeCreateRequest,
  TaskTypeUpdateRequest,
  TaskUpdateRequest,
  User,
  UserDeleteResult,
  UserPermissions,
  UserShort,
} from '../types';

// =============================================================================
// 1. Аутентификация
// =============================================================================
export const authApi = {
  async login(payload: LoginRequest): Promise<AuthTokenResponse> {
    const { data } = await apiClient.post<AuthTokenResponse>('/auth/login', payload);
    tokenStorage.set(data.access_token);
    return data;
  },
  async logout(): Promise<void> {
    try {
      await apiClient.post('/auth/logout');
    } finally {
      tokenStorage.clear();
    }
  },
  async me(): Promise<CurrentUser> {
    const { data } = await apiClient.get<CurrentUser>('/auth/me');
    return data;
  },
  async changePassword(payload: ChangeOwnPasswordRequest): Promise<AuthTokenResponse> {
    const { data } = await apiClient.post<AuthTokenResponse>('/auth/change-password', payload);
    tokenStorage.set(data.access_token);
    return data;
  },
};

// =============================================================================
// 2. Пользователи и RBAC
// =============================================================================
export const usersApi = {
  async getDirectory(): Promise<UserShort[]> {
    const { data } = await apiClient.get<UserShort[]>('/users/directory');
    return data;
  },
  async list(params?: {
    include_inactive?: boolean;
    role_code?: RoleCode;
    q?: string;
  }): Promise<User[]> {
    const { data } = await apiClient.get<User[]>('/users', { params });
    return data;
  },
  async create(payload: AdminCreateUserRequest): Promise<User> {
    const { data } = await apiClient.post<User>('/users', payload);
    return data;
  },
  async update(userId: number, payload: AdminUpdateUserRequest): Promise<User> {
    const { data } = await apiClient.patch<User>(`/users/${userId}`, payload);
    return data;
  },
  async delete(userId: number): Promise<UserDeleteResult> {
    const { data } = await apiClient.delete<UserDeleteResult>(`/users/${userId}`);
    return data;
  },
  async resetPassword(userId: number, payload: AdminResetPasswordRequest): Promise<User> {
    const { data } = await apiClient.post<User>(`/users/${userId}/reset-password`, payload);
    return data;
  },
};

export const rbacApi = {
  async getMatrix(): Promise<RolePermissionsMatrix[]> {
    const { data } = await apiClient.get<RolePermissionsMatrix[]>('/rbac/matrix');
    return data;
  },
  async updateRolePermissions(
    roleCode: RoleCode,
    permissions: Partial<Record<PermissionCode, boolean>>
  ): Promise<RolePermissionsMatrix> {
    const { data } = await apiClient.put<RolePermissionsMatrix>(
      `/rbac/roles/${roleCode}/permissions`,
      { permissions }
    );
    return data;
  },
  async getUserPermissions(userId: number): Promise<UserPermissions> {
    const { data } = await apiClient.get<UserPermissions>(`/rbac/users/${userId}/permissions`);
    return data;
  },
  async updateUserOverrides(
    userId: number,
    overrides: Partial<Record<PermissionCode, boolean | null>>
  ): Promise<UserPermissions> {
    const { data } = await apiClient.put<UserPermissions>(
      `/rbac/users/${userId}/permissions`,
      { overrides }
    );
    return data;
  },
};

// =============================================================================
// 3. Типы задач и теги
// =============================================================================
export const taskTypesApi = {
  async list(onlyActive = false): Promise<TaskType[]> {
    const { data } = await apiClient.get<TaskType[]>('/task-types', {
      params: { only_active: onlyActive },
    });
    return data;
  },
  async create(payload: TaskTypeCreateRequest): Promise<TaskType> {
    const { data } = await apiClient.post<TaskType>('/task-types', payload);
    return data;
  },
  async update(taskTypeId: number, payload: TaskTypeUpdateRequest): Promise<TaskType> {
    const { data } = await apiClient.patch<TaskType>(`/task-types/${taskTypeId}`, payload);
    return data;
  },
  async delete(taskTypeId: number): Promise<void> {
    await apiClient.delete(`/task-types/${taskTypeId}`);
  },
};

export const tagsApi = {
  async list(): Promise<Tag[]> {
    const { data } = await apiClient.get<Tag[]>('/tags');
    return data;
  },
  async create(payload: TagCreateRequest): Promise<Tag> {
    const { data } = await apiClient.post<Tag>('/tags', payload);
    return data;
  },
  async update(tagId: number, payload: TagUpdateRequest): Promise<Tag> {
    const { data } = await apiClient.patch<Tag>(`/tags/${tagId}`, payload);
    return data;
  },
  async delete(tagId: number): Promise<void> {
    await apiClient.delete(`/tags/${tagId}`);
  },
};

// =============================================================================
// 4. Канбан-доска и колонки
// =============================================================================
export const kanbanApi = {
  async getBoard(
    params?: Pick<TaskFilterParams, 'q' | 'assignee_id' | 'task_type_id' | 'priority' | 'tag_ids'>
  ): Promise<KanbanBoard> {
    const { data } = await apiClient.get<KanbanBoard>('/kanban/board', { params });
    return data;
  },
  async moveTask(taskId: number, payload: MoveTaskRequest): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>(`/kanban/tasks/${taskId}/move`, payload);
    return data;
  },
  async listColumns(): Promise<Column[]> {
    const { data } = await apiClient.get<Column[]>('/kanban/columns');
    return data;
  },
  async createColumn(payload: ColumnCreateRequest): Promise<Column> {
    const { data } = await apiClient.post<Column>('/kanban/columns', payload);
    return data;
  },
  async updateColumn(columnId: number, payload: ColumnUpdateRequest): Promise<Column> {
    const { data } = await apiClient.patch<Column>(`/kanban/columns/${columnId}`, payload);
    return data;
  },
  async reorderColumns(columnIds: number[]): Promise<Column[]> {
    const { data } = await apiClient.put<Column[]>('/kanban/columns/reorder', {
      column_ids: columnIds,
    });
    return data;
  },
  async deleteColumn(columnId: number): Promise<void> {
    await apiClient.delete(`/kanban/columns/${columnId}`);
  },
};

// =============================================================================
// 5. Задачи, чек-листы, вложения и комментарии
// =============================================================================
export const tasksApi = {
  async list(params?: TaskFilterParams): Promise<TaskListResponse> {
    const { data } = await apiClient.get<TaskListResponse>('/tasks', { params });
    return data;
  },
  async getById(taskId: number): Promise<TaskDetail> {
    const { data } = await apiClient.get<TaskDetail>(`/tasks/${taskId}`);
    return data;
  },
  async create(payload: TaskCreateRequest): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>('/tasks', payload);
    return data;
  },
  async update(taskId: number, payload: TaskUpdateRequest): Promise<TaskDetail> {
    const { data } = await apiClient.patch<TaskDetail>(`/tasks/${taskId}`, payload);
    return data;
  },
  async delete(taskId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}`);
  },

  // Подзадачи / чек-листы
  async addSubtask(taskId: number, payload: SubtaskCreateRequest): Promise<Subtask> {
    const { data } = await apiClient.post<Subtask>(`/tasks/${taskId}/checklist`, payload);
    return data;
  },
  async updateSubtask(
    taskId: number,
    itemId: number,
    payload: SubtaskUpdateRequest
  ): Promise<Subtask> {
    const { data } = await apiClient.patch<Subtask>(
      `/tasks/${taskId}/checklist/${itemId}`,
      payload
    );
    return data;
  },
  async deleteSubtask(taskId: number, itemId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}/checklist/${itemId}`);
  },

  // Вложения
  async uploadAttachment(taskId: number, file: File): Promise<Attachment> {
    const formData = new FormData();
    formData.append('file', file);
    const { data } = await apiClient.post<Attachment>(
      `/tasks/${taskId}/attachments`,
      formData,
      { headers: { 'Content-Type': 'multipart/form-data' } }
    );
    return data;
  },
  async downloadAttachment(
    taskId: number,
    attachmentId: number,
    originalFilename: string
  ): Promise<void> {
    const response = await apiClient.get(
      `/tasks/${taskId}/attachments/${attachmentId}/download`,
      { responseType: 'blob' }
    );
    const blobUrl = window.URL.createObjectURL(response.data);
    const link = document.createElement('a');
    link.href = blobUrl;
    link.download = originalFilename;
    document.body.appendChild(link);
    link.click();
    link.remove();
    window.URL.revokeObjectURL(blobUrl);
  },
  async deleteAttachment(taskId: number, attachmentId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}/attachments/${attachmentId}`);
  },

  // Комментарии
  async addComment(taskId: number, body: string): Promise<Comment> {
    const { data } = await apiClient.post<Comment>(`/tasks/${taskId}/comments`, { body });
    return data;
  },
  async updateComment(taskId: number, commentId: number, body: string): Promise<Comment> {
    const { data } = await apiClient.patch<Comment>(
      `/tasks/${taskId}/comments/${commentId}`,
      { body }
    );
    return data;
  },
  async deleteComment(taskId: number, commentId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}/comments/${commentId}`);
  },
};

// =============================================================================
// 6. Календарь и Аналитика
// =============================================================================
export const calendarApi = {
  async getTasks(params: CalendarFilterParams): Promise<CalendarTask[]> {
    const { data } = await apiClient.get<CalendarTask[]>('/calendar/tasks', { params });
    return data;
  },
  async quickUpdateDeadline(taskId: number, deadline: string): Promise<CalendarTask> {
    const { data } = await apiClient.patch<CalendarTask>(
      `/calendar/tasks/${taskId}/deadline`,
      { deadline }
    );
    return data;
  },
};

export const analyticsApi = {
  async getEmployeesStats(params?: AnalyticsFilterParams): Promise<EmployeeAnalyticsResponse> {
    const { data } = await apiClient.get<EmployeeAnalyticsResponse>(
      '/analytics/employees',
      { params }
    );
    return data;
  },
};

export const settingsApi = {
  async getBranding(): Promise<{ app_title: string }> {
    const { data } = await apiClient.get<{ app_title: string }>('/settings/branding');
    return data;
  },
  async updateBranding(appTitle: string): Promise<{ app_title: string }> {
    const { data } = await apiClient.put<{ app_title: string }>('/settings/branding', {
      app_title: appTitle,
    });
    return data;
  },
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/context/BrandingContext.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/context/BrandingContext.tsx
import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { settingsApi } from '../api/endpoints';

const DEFAULT_TITLE = 'Таск-менеджер';

interface BrandingContextValue {
  appTitle: string;
  refreshBranding: () => Promise<void>;
  updateAppTitle: (nextTitle: string) => Promise<string>;
}

const BrandingContext = createContext<BrandingContextValue | undefined>(undefined);

export const BrandingProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [appTitle, setAppTitle] = useState<string>(DEFAULT_TITLE);

  const refreshBranding = useCallback(async () => {
    try {
      const data = await settingsApi.getBranding();
      if (data.app_title && data.app_title.trim()) {
        setAppTitle(data.app_title.trim());
      }
    } catch {
      // Оставляем значение по умолчанию при недоступности API
    }
  }, []);

  useEffect(() => {
    refreshBranding();
  }, [refreshBranding]);

  useEffect(() => {
    document.title = appTitle;
  }, [appTitle]);

  const updateAppTitle = useCallback(async (nextTitle: string): Promise<string> => {
    const data = await settingsApi.updateBranding(nextTitle);
    setAppTitle(data.app_title);
    return data.app_title;
  }, []);

  const value = useMemo(
    () => ({ appTitle, refreshBranding, updateAppTitle }),
    [appTitle, refreshBranding, updateAppTitle]
  );

  return <BrandingContext.Provider value={value}>{children}</BrandingContext.Provider>;
};

export function useBranding(): BrandingContextValue {
  const ctx = useContext(BrandingContext);
  if (!ctx) {
    throw new Error('useBranding должен использоваться внутри BrandingProvider');
  }
  return ctx;
}
EOF

# -----------------------------------------------------------------------------
# frontend/src/context/ThemeContext.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/context/ThemeContext.tsx
import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';

export type Theme = 'light' | 'dark';

const THEME_STORAGE_KEY = 'tm_ui_theme';

interface ThemeContextValue {
  theme: Theme;
  isDark: boolean;
  setTheme: (theme: Theme) => void;
  toggleTheme: () => void;
}

const ThemeContext = createContext<ThemeContextValue | undefined>(undefined);

function getInitialTheme(): Theme {
  try {
    const saved = localStorage.getItem(THEME_STORAGE_KEY);
    if (saved === 'light' || saved === 'dark') {
      return saved;
    }
  } catch {
    // ignore storage errors
  }
  if (
    typeof window !== 'undefined' &&
    window.matchMedia('(prefers-color-scheme: dark)').matches
  ) {
    return 'dark';
  }
  return 'light';
}

export const ThemeProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [theme, setThemeState] = useState<Theme>(getInitialTheme);

  useEffect(() => {
    const root = document.documentElement;
    if (theme === 'dark') {
      root.classList.add('dark');
    } else {
      root.classList.remove('dark');
    }
    try {
      localStorage.setItem(THEME_STORAGE_KEY, theme);
    } catch {
      // ignore storage errors
    }
  }, [theme]);

  const setTheme = useCallback((nextTheme: Theme) => {
    setThemeState(nextTheme);
  }, []);

  const toggleTheme = useCallback(() => {
    setThemeState((prev) => (prev === 'light' ? 'dark' : 'light'));
  }, []);

  const value = useMemo(
    () => ({ theme, isDark: theme === 'dark', setTheme, toggleTheme }),
    [theme, setTheme, toggleTheme]
  );

  return <ThemeContext.Provider value={value}>{children}</ThemeContext.Provider>;
};

export function useTheme(): ThemeContextValue {
  const ctx = useContext(ThemeContext);
  if (!ctx) {
    throw new Error('useTheme должен использоваться внутри ThemeProvider');
  }
  return ctx;
}
EOF

# -----------------------------------------------------------------------------
# frontend/src/context/AuthContext.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/context/AuthContext.tsx
import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
} from 'react';
import { UNAUTHORIZED_EVENT, tokenStorage } from '../api/client';
import { authApi } from '../api/endpoints';
import type {
  ChangeOwnPasswordRequest,
  CurrentUser,
  LoginRequest,
  PermissionCode,
  RoleCode,
} from '../types';

interface AuthContextValue {
  user: CurrentUser | null;
  isLoading: boolean;
  isAuthenticated: boolean;
  isAdmin: boolean;
  isManager: boolean;
  canAccessSettings: boolean;
  login: (payload: LoginRequest) => Promise<CurrentUser>;
  logout: () => Promise<void>;
  refreshUser: () => Promise<CurrentUser | null>;
  changeOwnPassword: (payload: ChangeOwnPasswordRequest) => Promise<CurrentUser>;
  hasRole: (...roles: RoleCode[]) => boolean;
  hasPermission: (permission: PermissionCode) => boolean;
  hasAnyPermission: (...permissions: PermissionCode[]) => boolean;
}

const AuthContext = createContext<AuthContextValue | undefined>(undefined);

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [user, setUser] = useState<CurrentUser | null>(null);
  const [isLoading, setIsLoading] = useState(true);

  const refreshUser = useCallback(async (): Promise<CurrentUser | null> => {
    try {
      const me = await authApi.me();
      setUser(me);
      return me;
    } catch {
      setUser(null);
      return null;
    }
  }, []);

  // Первичная проверка сессии при загрузке приложения (JWT из cookie или localStorage)
  useEffect(() => {
    let active = true;
    (async () => {
      try {
        const me = await authApi.me();
        if (active) setUser(me);
      } catch {
        if (active) setUser(null);
      } finally {
        if (active) setIsLoading(false);
      }
    })();
    return () => {
      active = false;
    };
  }, []);

  // Глобальная реакция на 401 от Axios-интерцептора (например, после сброса пароля админом)
  useEffect(() => {
    const handleUnauthorized = () => {
      tokenStorage.clear();
      setUser(null);
    };
    window.addEventListener(UNAUTHORIZED_EVENT, handleUnauthorized);
    return () => window.removeEventListener(UNAUTHORIZED_EVENT, handleUnauthorized);
  }, []);

  const login = useCallback(async (payload: LoginRequest): Promise<CurrentUser> => {
    const res = await authApi.login(payload);
    setUser(res.user);
    return res.user;
  }, []);

  const logout = useCallback(async (): Promise<void> => {
    await authApi.logout();
    setUser(null);
  }, []);

  const changeOwnPassword = useCallback(
    async (payload: ChangeOwnPasswordRequest): Promise<CurrentUser> => {
      const res = await authApi.changePassword(payload);
      setUser(res.user);
      return res.user;
    },
    []
  );

  const hasRole = useCallback(
    (...roles: RoleCode[]): boolean => {
      if (!user) return false;
      return roles.includes(user.role.code);
    },
    [user]
  );

  const hasPermission = useCallback(
    (permission: PermissionCode): boolean => {
      if (!user || !user.is_active) return false;
      if (user.role.code === 'admin') return true;
      return user.effective_permissions.includes(permission);
    },
    [user]
  );

  const hasAnyPermission = useCallback(
    (...permissions: PermissionCode[]): boolean => {
      return permissions.some((perm) => hasPermission(perm));
    },
    [hasPermission]
  );

  const isAdmin = user?.role.code === 'admin';
  const isManager = user?.role.code === 'manager';

  // Раздел «Настройки / Админка» виден Администратору, Руководителю
  // или пользователю с индивидуальным правом управления колонками канбана
  const canAccessSettings = Boolean(
    isAdmin || isManager || hasPermission('kanban:manage_columns')
  );

  const value = useMemo(
    () => ({
      user,
      isLoading,
      isAuthenticated: Boolean(user),
      isAdmin,
      isManager,
      canAccessSettings,
      login,
      logout,
      refreshUser,
      changeOwnPassword,
      hasRole,
      hasPermission,
      hasAnyPermission,
    }),
    [
      user,
      isLoading,
      isAdmin,
      isManager,
      canAccessSettings,
      login,
      logout,
      refreshUser,
      changeOwnPassword,
      hasRole,
      hasPermission,
      hasAnyPermission,
    ]
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
};

export function useAuth(): AuthContextValue {
  const ctx = useContext(AuthContext);
  if (!ctx) {
    throw new Error('useAuth должен использоваться внутри AuthProvider');
  }
  return ctx;
}
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/layout/ChangePasswordModal.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/layout/ChangePasswordModal.tsx
import React, { useEffect, useState } from 'react';
import { AlertCircle, CheckCircle2, KeyRound, X } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { useAuth } from '../../context/AuthContext';

interface ChangePasswordModalProps {
  isOpen: boolean;
  onClose: () => void;
  /** Принудительный режим (например, после сброса пароля Администратором) */
  forceChange?: boolean;
}

export const ChangePasswordModal: React.FC<ChangePasswordModalProps> = ({
  isOpen,
  onClose,
  forceChange = false,
}) => {
  const { changeOwnPassword } = useAuth();
  const [currentPassword, setCurrentPassword] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState(false);
  const [isSubmitting, setIsSubmitting] = useState(false);

  useEffect(() => {
    if (isOpen) {
      setCurrentPassword('');
      setNewPassword('');
      setConfirmPassword('');
      setError(null);
      setSuccess(false);
    }
  }, [isOpen]);

  useEffect(() => {
    if (!isOpen || forceChange) return;
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [isOpen, forceChange, onClose]);

  if (!isOpen) return null;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    if (newPassword.length < 8) {
      setError('Новый пароль должен содержать не менее 8 символов.');
      return;
    }
    if (newPassword !== confirmPassword) {
      setError('Новый пароль и подтверждение не совпадают.');
      return;
    }
    if (currentPassword === newPassword) {
      setError('Новый пароль должен отличаться от текущего.');
      return;
    }
    setIsSubmitting(true);
    try {
      await changeOwnPassword({
        current_password: currentPassword,
        new_password: newPassword,
      });
      setSuccess(true);
      setTimeout(() => {
        onClose();
      }, 900);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось изменить пароль.'));
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => {
        if (!forceChange && !isSubmitting) onClose();
      }}
    >
      <div
        className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="mb-5 flex items-start justify-between gap-4">
          <div className="flex items-center gap-3">
            <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-accent/10 text-accent dark:bg-accent-dark/15 dark:text-accent-dark">
              <KeyRound className="h-5 w-5" />
            </div>
            <div>
              <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
                Смена пароля
              </h2>
              <p className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                {forceChange
                  ? 'Администратор запросил обязательную смену временного пароля.'
                  : 'Минимум 8 символов. Текущая сессия обновится автоматически.'}
              </p>
            </div>
          </div>
          {!forceChange && (
            <button
              type="button"
              onClick={onClose}
              aria-label="Закрыть"
              className="flex h-9 w-9 items-center justify-center rounded-xl text-neutral-400 transition-colors hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
            >
              <X className="h-5 w-5" />
            </button>
          )}
        </div>

        {error && (
          <div className="mb-5 flex items-start gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
            <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
            <span>{error}</span>
          </div>
        )}
        {success && (
          <div className="mb-5 flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
            <CheckCircle2 className="h-4 w-4 shrink-0" />
            <span>Пароль успешно обновлен.</span>
          </div>
        )}

        <form onSubmit={handleSubmit} className="space-y-4">
          <div>
            <label
              htmlFor="current-password"
              className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300"
            >
              Текущий пароль
            </label>
            <input
              id="current-password"
              type="password"
              required
              autoFocus
              autoComplete="current-password"
              value={currentPassword}
              onChange={(e) => setCurrentPassword(e.target.value)}
              placeholder="Введите текущий пароль"
              className="input-base"
              disabled={isSubmitting || success}
            />
          </div>
          <div>
            <label
              htmlFor="new-password"
              className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300"
            >
              Новый пароль
            </label>
            <input
              id="new-password"
              type="password"
              required
              minLength={8}
              autoComplete="new-password"
              value={newPassword}
              onChange={(e) => setNewPassword(e.target.value)}
              placeholder="Не менее 8 символов"
              className="input-base"
              disabled={isSubmitting || success}
            />
          </div>
          <div>
            <label
              htmlFor="confirm-password"
              className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300"
            >
              Подтверждение нового пароля
            </label>
            <input
              id="confirm-password"
              type="password"
              required
              minLength={8}
              autoComplete="new-password"
              value={confirmPassword}
              onChange={(e) => setConfirmPassword(e.target.value)}
              placeholder="Повторите новый пароль"
              className="input-base"
              disabled={isSubmitting || success}
            />
          </div>
          <div className="flex items-center justify-end gap-3 pt-3">
            {!forceChange && (
              <button
                type="button"
                onClick={onClose}
                disabled={isSubmitting}
                className="btn-secondary"
              >
                Отмена
              </button>
            )}
            <button
              type="submit"
              disabled={isSubmitting || success}
              className="btn-primary min-w-[160px]"
            >
              {isSubmitting ? 'Сохранение...' : 'Обновить пароль'}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/layout/Sidebar.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/layout/Sidebar.tsx
import React, { useMemo } from 'react';
import { NavLink } from 'react-router-dom';
import {
  BarChart3,
  CalendarDays,
  CheckSquare,
  Kanban,
  KeyRound,
  LogOut,
  Moon,
  Settings,
  Sun,
  Users,
} from 'lucide-react';
import { useAuth } from '../../context/AuthContext';
import { useBranding } from '../../context/BrandingContext';
import { useTheme } from '../../context/ThemeContext';

interface SidebarProps {
  onOpenChangePassword: () => void;
}

interface NavItem {
  to: string;
  label: string;
  icon: React.ComponentType<{ className?: string }>;
  visible: boolean;
}

function getInitials(fullName: string): string {
  const parts = fullName.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
}

export const Sidebar: React.FC<SidebarProps> = ({ onOpenChangePassword }) => {
  const { user, canAccessSettings, logout } = useAuth();
  const { isDark, toggleTheme } = useTheme();
  const { appTitle } = useBranding();

  const navItems = useMemo<NavItem[]>(
    () => [
      { to: '/board', label: 'Канбан-доска', icon: Kanban, visible: true },
      { to: '/my-tasks', label: 'Мои задачи', icon: CheckSquare, visible: true },
      { to: '/by-employees', label: 'Задачи по сотрудникам', icon: Users, visible: true },
      { to: '/calendar', label: 'Календарь', icon: CalendarDays, visible: true },
      { to: '/analytics', label: 'Аналитика', icon: BarChart3, visible: true },
      {
        to: '/settings',
        label: 'Настройки',
        icon: Settings,
        visible: canAccessSettings,
      },
    ],
    [canAccessSettings]
  );

  const handleLogout = async () => {
    await logout();
  };

  return (
    <aside className="flex w-[280px] shrink-0 flex-col border-r border-neutral-200/80 bg-white px-5 py-6 dark:border-neutral-800 dark:bg-surface-dark">
      {/* Логотип / Название системы */}
      <div className="mb-6 flex items-center gap-3 px-1">
        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-neutral-900 text-white dark:bg-white dark:text-neutral-900">
          <Kanban className="h-5 w-5" />
        </div>
        <div className="min-w-0">
          <div className="truncate text-base font-semibold text-neutral-900 dark:text-white" title={appTitle}>
            {appTitle}
          </div>
          <div className="text-xs text-neutral-500 dark:text-neutral-400">
            Рабочее пространство
          </div>
        </div>
      </div>

      {/* Основная навигация — крупные и удобные для клика пункты */}
      <nav className="flex-1 space-y-1.5 overflow-y-auto pr-0.5" aria-label="Основная навигация">
        {navItems
          .filter((item) => item.visible)
          .map((item) => {
            const Icon = item.icon;
            return (
              <NavLink
                key={item.to}
                to={item.to}
                className={({ isActive }) =>
                  [
                    'flex h-11 items-center gap-3.5 rounded-xl px-3.5 text-sm font-medium transition-colors',
                    isActive
                      ? 'bg-accent text-white shadow-sm dark:bg-accent-dark'
                      : 'text-neutral-700 hover:bg-neutral-100 hover:text-neutral-950 dark:text-neutral-300 dark:hover:bg-neutral-800/80 dark:hover:text-white',
                  ].join(' ')
                }
              >
                <Icon className="h-[19px] w-[19px] shrink-0" />
                <span className="truncate">{item.label}</span>
              </NavLink>
            );
          })}
      </nav>

      {/* Нижний блок: переключатель темы и профиль пользователя */}
      <div className="mt-4 space-y-3 border-t border-neutral-200/80 pt-4 dark:border-neutral-800">
        {/* Переключатель Светлая / Темная тема */}
        <button
          type="button"
          onClick={toggleTheme}
          className="flex h-11 w-full items-center justify-between rounded-xl border border-neutral-200/90 bg-surface-lightMuted px-3.5 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-200/60 dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
        >
          <span className="flex items-center gap-2.5">
            {isDark ? (
              <Moon className="h-4 w-4 text-accent-dark" />
            ) : (
              <Sun className="h-4 w-4 text-neutral-700" />
            )}
            <span>{isDark ? 'Темная тема' : 'Светлая тема'}</span>
          </span>
          <span
            className={[
              'relative inline-flex h-6 w-11 items-center rounded-full transition-colors',
              isDark ? 'bg-accent-dark' : 'bg-neutral-300',
            ].join(' ')}
          >
            <span
              className={[
                'inline-block h-4 w-4 transform rounded-full bg-white shadow transition-transform',
                isDark ? 'translate-x-6' : 'translate-x-1',
              ].join(' ')}
            />
          </span>
        </button>

        {/* Карточка текущего пользователя */}
        {user && (
          <div className="rounded-2xl border border-neutral-200/80 bg-surface-lightMuted p-3.5 dark:border-neutral-800 dark:bg-surface-darkSubtle">
            <div className="flex items-center gap-3">
              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                {getInitials(user.full_name)}
              </div>
              <div className="min-w-0 flex-1">
                <div className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                  {user.full_name}
                </div>
                <div className="mt-0.5 flex items-center gap-1.5">
                  <span className="truncate text-xs text-neutral-500 dark:text-neutral-400">
                    @{user.username}
                  </span>
                  <span className="text-neutral-300 dark:text-neutral-600">•</span>
                  <span className="truncate text-xs font-medium text-neutral-600 dark:text-neutral-300">
                    {user.role.name}
                  </span>
                </div>
              </div>
            </div>
            <div className="mt-3 grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={onOpenChangePassword}
                className="flex h-10 items-center justify-center gap-1.5 rounded-xl border border-neutral-200 bg-white px-2.5 text-xs font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:bg-neutral-800"
              >
                <KeyRound className="h-3.5 w-3.5 shrink-0" />
                <span>Пароль</span>
              </button>
              <button
                type="button"
                onClick={handleLogout}
                className="flex h-10 items-center justify-center gap-1.5 rounded-xl border border-neutral-200 bg-white px-2.5 text-xs font-medium text-neutral-700 transition-colors hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:border-red-900/60 dark:hover:bg-red-950/40 dark:hover:text-red-400"
              >
                <LogOut className="h-3.5 w-3.5 shrink-0" />
                <span>Выйти</span>
              </button>
            </div>
          </div>
        )}
      </div>
    </aside>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/layout/Layout.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/layout/Layout.tsx
import React, { useState } from 'react';
import { Outlet } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
import { ChangePasswordModal } from './ChangePasswordModal';
import { Sidebar } from './Sidebar';

export const Layout: React.FC = () => {
  const { user } = useAuth();
  const [isPasswordModalOpen, setIsPasswordModalOpen] = useState(false);

  // Если Администратор выставил must_change_password=true — открываем модалку принудительно
  const forcePasswordChange = Boolean(user?.must_change_password);
  const showPasswordModal = forcePasswordChange || isPasswordModalOpen;

  return (
    <div className="flex h-screen overflow-hidden bg-surface-lightMuted dark:bg-surface-darkMuted">
      <Sidebar onOpenChangePassword={() => setIsPasswordModalOpen(true)} />
      <main className="flex min-w-0 flex-1 flex-col overflow-hidden">
        <div className="flex-1 overflow-y-auto px-8 py-7">
          {!forcePasswordChange && <Outlet />}
        </div>
      </main>
      <ChangePasswordModal
        isOpen={showPasswordModal}
        forceChange={forcePasswordChange}
        onClose={() => setIsPasswordModalOpen(false)}
      />
    </div>
  );
};
EOF

# =============================================================================
# ЧАСТЬ 5 из 7: Frontend — Utils, Kanban-компоненты, Board, Employees, MyTasks
# =============================================================================
log "Запись утилит, компонентов Канбана и экранов задач (Board, Employees, MyTasks)..."

# -----------------------------------------------------------------------------
# frontend/src/utils/taskHelpers.ts
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/utils/taskHelpers.ts
import { getTaskStartDate } from '../types';
import type { Task, TaskPriority } from '../types';

export interface PriorityMeta {
  label: string;
  badgeClass: string;
  dotClass: string;
}

export const PRIORITY_CONFIG: Record<TaskPriority, PriorityMeta> = {
  low: {
    label: 'Низкий',
    badgeClass: 'bg-neutral-100 text-neutral-600 dark:bg-neutral-800 dark:text-neutral-300',
    dotClass: 'bg-neutral-400',
  },
  medium: {
    label: 'Средний',
    badgeClass: 'bg-sky-50 text-sky-700 dark:bg-sky-950/60 dark:text-sky-300',
    dotClass: 'bg-sky-500',
  },
  high: {
    label: 'Высокий',
    badgeClass: 'bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300',
    dotClass: 'bg-amber-500',
  },
  critical: {
    label: 'Критический',
    badgeClass: 'bg-red-50 text-red-700 dark:bg-red-950/60 dark:text-red-300',
    dotClass: 'bg-red-500',
  },
};

export const PRIORITY_OPTIONS: Array<{ value: TaskPriority; label: string }> = [
  { value: 'low', label: 'Низкий' },
  { value: 'medium', label: 'Средний' },
  { value: 'high', label: 'Высокий' },
  { value: 'critical', label: 'Критический' },
];

export function getInitials(fullName: string): string {
  const parts = fullName.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
}

/**
 * Извлекает фамилию для алфавитной группировки (первое слово в ФИО).
 */
export function extractSurname(fullName: string): string {
  const trimmed = fullName.trim();
  if (!trimmed) return 'Без фамилии';
  return trimmed.split(/\s+/)[0];
}

/**
 * Форматирует YYYY-MM-DD в ДД.ММ.ГГГГ.
 */
export function formatDeadlineDate(dateStr: string): string {
  const [year, month, day] = dateStr.split('-');
  if (!year || !month || !day) return dateStr;
  return `${day}.${month}.${year}`;
}

/**
 * Бизнес-правило: дата начала задачи всегда равна дате создания (created_at).
 */
export function formatTaskStartDate(task: Pick<Task, 'created_at'>): string {
  const date = getTaskStartDate(task);
  if (Number.isNaN(date.getTime())) return '—';
  return date.toLocaleDateString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
  });
}

export interface DeadlineVisualMeta {
  formatted: string;
  isOverdue: boolean;
  isToday: boolean;
  isSoon: boolean;
  label: string;
  badgeClass: string;
}

/**
 * Вычисляет визуальное состояние дедлайна (просрочена / сегодня / скоро / норма).
 */
export function getDeadlineMeta(deadline: string, isClosed: boolean): DeadlineVisualMeta {
  const formatted = formatDeadlineDate(deadline);
  const now = new Date();
  const todayUtc = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
  const [y, m, d] = deadline.split('-').map(Number);
  const targetUtc = Date.UTC(y, (m || 1) - 1, d || 1);
  const diffDays = Math.round((targetUtc - todayUtc) / (1000 * 60 * 60 * 24));

  if (isClosed) {
    return {
      formatted,
      isOverdue: false,
      isToday: false,
      isSoon: false,
      label: formatted,
      badgeClass: 'bg-neutral-100 text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400',
    };
  }
  if (diffDays < 0) {
    return {
      formatted,
      isOverdue: true,
      isToday: false,
      isSoon: false,
      label: `${formatted} (просрочено)`,
      badgeClass:
        'bg-red-50 text-red-700 border border-red-200/80 dark:bg-red-950/50 dark:text-red-300 dark:border-red-900/60',
    };
  }
  if (diffDays === 0) {
    return {
      formatted,
      isOverdue: false,
      isToday: true,
      isSoon: true,
      label: `${formatted} (сегодня)`,
      badgeClass:
        'bg-amber-50 text-amber-800 border border-amber-200/80 dark:bg-amber-950/50 dark:text-amber-300 dark:border-amber-900/60',
    };
  }
  if (diffDays <= 2) {
    return {
      formatted,
      isOverdue: false,
      isToday: false,
      isSoon: true,
      label: formatted,
      badgeClass: 'bg-amber-50/70 text-amber-700 dark:bg-amber-950/40 dark:text-amber-300',
    };
  }
  return {
    formatted,
    isOverdue: false,
    isToday: false,
    isSoon: false,
    label: formatted,
    badgeClass: 'bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-300',
  };
}

/**
 * Сравнение двух задач по дедлайну (по возрастанию), затем по ID.
 */
export function compareTasksByDeadline(a: Task, b: Task): number {
  const cmp = a.deadline.localeCompare(b.deadline);
  if (cmp !== 0) return cmp;
  return a.id - b.id;
}
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/kanban/TaskCard.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/kanban/TaskCard.tsx
import React from 'react';
import { Calendar, CheckSquare, MessageSquare, Paperclip } from 'lucide-react';
import type { Task } from '../../types';
import {
  PRIORITY_CONFIG,
  formatTaskStartDate,
  getDeadlineMeta,
  getInitials,
} from '../../utils/taskHelpers';

interface TaskCardProps {
  task: Task;
  canDrag?: boolean;
  isDragging?: boolean;
  isDropTargetBefore?: boolean;
  onClick: (taskId: number) => void;
  onDragStart: (e: React.DragEvent, task: Task) => void;
  onDragEnd: () => void;
  onDragOverCard: (e: React.DragEvent, task: Task) => void;
}

export const TaskCard: React.FC<TaskCardProps> = ({
  task,
  canDrag = true,
  isDragging = false,
  isDropTargetBefore = false,
  onClick,
  onDragStart,
  onDragEnd,
  onDragOverCard,
}) => {
  const priority = PRIORITY_CONFIG[task.priority];
  const deadlineMeta = getDeadlineMeta(task.deadline, task.status.is_closed);
  const startDateLabel = formatTaskStartDate(task);
  const hasChecklist = task.checklist_total > 0;
  const checklistDone = hasChecklist && task.checklist_completed === task.checklist_total;

  return (
    <div className="relative">
      {isDropTargetBefore && (
        <div className="mb-2 h-1 rounded-full bg-accent dark:bg-accent-dark" />
      )}
      <div
        draggable={canDrag}
        onDragStart={(e) => {
          if (!canDrag) {
            e.preventDefault();
            return;
          }
          onDragStart(e, task);
        }}
        onDragEnd={onDragEnd}
        onDragOver={(e) => onDragOverCard(e, task)}
        onClick={() => onClick(task.id)}
        role="button"
        tabIndex={0}
        onKeyDown={(e) => {
          if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault();
            onClick(task.id);
          }
        }}
        className={[
          'group cursor-pointer select-none rounded-2xl border bg-white p-4 transition-all duration-150',
          'border-neutral-200/90 shadow-macos hover:border-neutral-300 hover:shadow-md',
          'dark:border-neutral-800 dark:bg-surface-dark dark:shadow-none dark:hover:border-neutral-700',
          isDragging ? 'scale-[0.98] opacity-40 ring-2 ring-accent/40' : '',
        ].join(' ')}
      >
        {/* Верхняя строка: цветной бейдж типа задачи + приоритет */}
        <div className="mb-2.5 flex items-center justify-between gap-2">
          <span
            className="inline-flex max-w-[180px] items-center gap-1.5 truncate rounded-lg px-2.5 py-1 text-xs font-medium"
            style={{
              backgroundColor: `${task.task_type.color_hex}18`,
              color: task.task_type.color_hex,
            }}
          >
            <span
              className="h-2 w-2 shrink-0 rounded-full"
              style={{ backgroundColor: task.task_type.color_hex }}
            />
            <span className="truncate">{task.task_type.name}</span>
          </span>
          <span
            className={[
              'inline-flex shrink-0 items-center gap-1.5 rounded-lg px-2 py-1 text-xs font-medium',
              priority.badgeClass,
            ].join(' ')}
          >
            <span className={['h-1.5 w-1.5 rounded-full', priority.dotClass].join(' ')} />
            {priority.label}
          </span>
        </div>

        {/* Заголовок задачи */}
        <h3 className="mb-3 line-clamp-2 text-[15px] font-semibold leading-snug text-neutral-900 group-hover:text-accent dark:text-neutral-100 dark:group-hover:text-accent-dark">
          {task.title}
        </h3>

        {/* Теги (если есть) */}
        {task.tags.length > 0 && (
          <div className="mb-3 flex flex-wrap gap-1.5">
            {task.tags.slice(0, 3).map((tag) => (
              <span
                key={tag.id}
                className="inline-flex items-center rounded-md px-2 py-0.5 text-[11px] font-medium"
                style={{ backgroundColor: `${tag.color_hex}1A`, color: tag.color_hex }}
              >
                #{tag.name}
              </span>
            ))}
            {task.tags.length > 3 && (
              <span className="rounded-md bg-neutral-100 px-2 py-0.5 text-[11px] font-medium text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400">
                +{task.tags.length - 3}
              </span>
            )}
          </div>
        )}

        {/* Прогресс подзадач (чек-лист) */}
        {hasChecklist && (
          <div className="mb-3">
            <div className="mb-1 flex items-center justify-between text-xs">
              <span
                className={[
                  'inline-flex items-center gap-1.5 font-medium',
                  checklistDone
                    ? 'text-emerald-600 dark:text-emerald-400'
                    : 'text-neutral-600 dark:text-neutral-400',
                ].join(' ')}
              >
                <CheckSquare className="h-3.5 w-3.5" />
                Подзадачи
              </span>
              <span
                className={[
                  'font-semibold tabular-nums',
                  checklistDone
                    ? 'text-emerald-600 dark:text-emerald-400'
                    : 'text-neutral-700 dark:text-neutral-300',
                ].join(' ')}
              >
                {task.checklist_completed}/{task.checklist_total}
              </span>
            </div>
            <div className="h-1.5 w-full overflow-hidden rounded-full bg-neutral-100 dark:bg-neutral-800">
              <div
                className={[
                  'h-full rounded-full transition-all duration-200',
                  checklistDone ? 'bg-emerald-500' : 'bg-accent dark:bg-accent-dark',
                ].join(' ')}
                style={{
                  width: `${Math.round((task.checklist_completed / task.checklist_total) * 100)}%`,
                }}
              />
            </div>
          </div>
        )}

        {/* Нижняя строка: исполнитель + дедлайн + счетчики */}
        <div className="flex items-center justify-between gap-2 border-t border-neutral-100 pt-3 dark:border-neutral-800/80">
          <div
            className="flex min-w-0 items-center gap-2"
            title={`Исполнитель: ${task.assignee.full_name} • Начало: ${startDateLabel}`}
          >
            <div className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-[11px] font-semibold text-white dark:bg-neutral-200 dark:text-neutral-900">
              {getInitials(task.assignee.full_name)}
            </div>
            <span className="truncate text-xs font-medium text-neutral-700 dark:text-neutral-300">
              {task.assignee.full_name}
            </span>
          </div>
          <div className="flex shrink-0 items-center gap-2">
            {task.attachments_count > 0 && (
              <span
                className="inline-flex items-center gap-1 text-xs text-neutral-400 dark:text-neutral-500"
                title="Вложения"
              >
                <Paperclip className="h-3.5 w-3.5" />
                {task.attachments_count}
              </span>
            )}
            {task.comments_count > 0 && (
              <span
                className="inline-flex items-center gap-1 text-xs text-neutral-400 dark:text-neutral-500"
                title="Комментарии"
              >
                <MessageSquare className="h-3.5 w-3.5" />
                {task.comments_count}
              </span>
            )}
            <span
              title={`Дата начала: ${startDateLabel} • Дедлайн: ${deadlineMeta.formatted}`}
              className={[
                'inline-flex items-center gap-1 rounded-lg px-2 py-1 text-xs font-medium tabular-nums',
                deadlineMeta.badgeClass,
              ].join(' ')}
            >
              <Calendar className="h-3.5 w-3.5 shrink-0" />
              {deadlineMeta.formatted}
            </span>
          </div>
        </div>
      </div>
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/kanban/BoardFilterBar.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/kanban/BoardFilterBar.tsx
import React, { useEffect, useRef, useState } from 'react';
import {
  Check,
  ChevronDown,
  Columns3,
  Plus,
  RotateCcw,
  Search,
  Tag as TagIcon,
  X,
} from 'lucide-react';
import type { Tag, TaskPriority, TaskType, UserShort } from '../../types';
import { PRIORITY_OPTIONS } from '../../utils/taskHelpers';

export interface BoardFiltersState {
  q: string;
  assignee_id: number | '';
  task_type_id: number | '';
  priority: TaskPriority | '';
  tag_ids: number[];
}

interface BoardFilterBarProps {
  filters: BoardFiltersState;
  onChange: (next: BoardFiltersState) => void;
  onReset: () => void;
  users: UserShort[];
  taskTypes: TaskType[];
  tags: Tag[];
  canCreateTask: boolean;
  canManageColumns: boolean;
  onCreateTask: () => void;
  onOpenColumnManager: () => void;
}

export const BoardFilterBar: React.FC<BoardFilterBarProps> = ({
  filters,
  onChange,
  onReset,
  users,
  taskTypes,
  tags,
  canCreateTask,
  canManageColumns,
  onCreateTask,
  onOpenColumnManager,
}) => {
  const [isTagsOpen, setIsTagsOpen] = useState(false);
  const tagsDropdownRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const handleClickOutside = (e: MouseEvent) => {
      if (tagsDropdownRef.current && !tagsDropdownRef.current.contains(e.target as Node)) {
        setIsTagsOpen(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  const hasActiveFilters = Boolean(
    filters.q.trim() ||
      filters.assignee_id !== '' ||
      filters.task_type_id !== '' ||
      filters.priority !== '' ||
      filters.tag_ids.length > 0
  );

  const toggleTag = (tagId: number) => {
    const exists = filters.tag_ids.includes(tagId);
    const nextTags = exists
      ? filters.tag_ids.filter((id) => id !== tagId)
      : [...filters.tag_ids, tagId];
    onChange({ ...filters, tag_ids: nextTags });
  };

  return (
    <div className="space-y-5">
      {/* Первая строка: Заголовок + основные крупные кнопки действий */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Канбан-доска
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Перетаскивайте карточки между колонками для смены статуса задачи
          </p>
        </div>
        <div className="flex items-center gap-3">
          {canManageColumns && (
            <button type="button" onClick={onOpenColumnManager} className="btn-secondary">
              <Columns3 className="h-4 w-4" />
              <span>Колонки доски</span>
            </button>
          )}
          {canCreateTask && (
            <button type="button" onClick={onCreateTask} className="btn-primary px-6">
              <Plus className="h-5 w-5" />
              <span>Новая задача</span>
            </button>
          )}
        </div>
      </div>

      {/* Вторая строка: Поиск и быстрые фильтры */}
      <div className="card-surface flex flex-wrap items-center gap-3 p-3.5">
        {/* Поиск по заголовку и описанию */}
        <div className="relative min-w-[260px] flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={filters.q}
            onChange={(e) => onChange({ ...filters, q: e.target.value })}
            placeholder="Поиск по заголовку и описанию..."
            className="input-base pl-10 pr-9"
          />
          {filters.q && (
            <button
              type="button"
              onClick={() => onChange({ ...filters, q: '' })}
              aria-label="Очистить поиск"
              className="absolute right-2.5 top-1/2 flex h-7 w-7 -translate-y-1/2 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>

        {/* Фильтр: Исполнитель */}
        <select
          aria-label="Фильтр по исполнителю"
          value={filters.assignee_id}
          onChange={(e) =>
            onChange({ ...filters, assignee_id: e.target.value ? Number(e.target.value) : '' })
          }
          className="input-base w-[210px]"
        >
          <option value="">Все исполнители</option>
          {users.map((u) => (
            <option key={u.id} value={u.id}>
              {u.full_name}
            </option>
          ))}
        </select>

        {/* Фильтр: Тип задачи */}
        <select
          aria-label="Фильтр по типу задачи"
          value={filters.task_type_id}
          onChange={(e) =>
            onChange({ ...filters, task_type_id: e.target.value ? Number(e.target.value) : '' })
          }
          className="input-base w-[200px]"
        >
          <option value="">Все типы задач</option>
          {taskTypes.map((tt) => (
            <option key={tt.id} value={tt.id}>
              {tt.name}
            </option>
          ))}
        </select>

        {/* Фильтр: Приоритет */}
        <select
          aria-label="Фильтр по приоритету"
          value={filters.priority}
          onChange={(e) =>
            onChange({ ...filters, priority: (e.target.value as TaskPriority) || '' })
          }
          className="input-base w-[170px]"
        >
          <option value="">Любой приоритет</option>
          {PRIORITY_OPTIONS.map((opt) => (
            <option key={opt.value} value={opt.value}>
              {opt.label}
            </option>
          ))}
        </select>

        {/* Фильтр: Теги (мультивыбор) */}
        <div className="relative" ref={tagsDropdownRef}>
          <button
            type="button"
            onClick={() => setIsTagsOpen((prev) => !prev)}
            className={[
              'btn-secondary min-w-[155px] justify-between px-3.5',
              filters.tag_ids.length > 0
                ? 'border-accent/60 text-accent dark:border-accent-dark/60 dark:text-accent-dark'
                : '',
            ].join(' ')}
          >
            <span className="flex items-center gap-2">
              <TagIcon className="h-4 w-4" />
              <span>
                {filters.tag_ids.length > 0 ? `Теги (${filters.tag_ids.length})` : 'Все теги'}
              </span>
            </span>
            <ChevronDown className="h-4 w-4 opacity-70" />
          </button>
          {isTagsOpen && (
            <div className="absolute right-0 z-30 mt-2 w-64 rounded-2xl border border-neutral-200 bg-white p-2 shadow-macos-lg dark:border-neutral-700 dark:bg-surface-dark">
              {tags.length === 0 ? (
                <div className="px-3 py-4 text-center text-sm text-neutral-500 dark:text-neutral-400">
                  Теги еще не созданы
                </div>
              ) : (
                <div className="max-h-64 space-y-1 overflow-y-auto">
                  {tags.map((tag) => {
                    const selected = filters.tag_ids.includes(tag.id);
                    return (
                      <button
                        key={tag.id}
                        type="button"
                        onClick={() => toggleTag(tag.id)}
                        className={[
                          'flex h-10 w-full items-center justify-between rounded-xl px-3 text-sm transition-colors',
                          selected
                            ? 'bg-neutral-100 font-medium text-neutral-900 dark:bg-neutral-800 dark:text-white'
                            : 'text-neutral-700 hover:bg-neutral-50 dark:text-neutral-300 dark:hover:bg-neutral-800/60',
                        ].join(' ')}
                      >
                        <span className="flex items-center gap-2.5 truncate">
                          <span
                            className="h-2.5 w-2.5 shrink-0 rounded-full"
                            style={{ backgroundColor: tag.color_hex }}
                          />
                          <span className="truncate">#{tag.name}</span>
                        </span>
                        {selected && (
                          <Check className="h-4 w-4 shrink-0 text-accent dark:text-accent-dark" />
                        )}
                      </button>
                    );
                  })}
                </div>
              )}
              {filters.tag_ids.length > 0 && (
                <button
                  type="button"
                  onClick={() => onChange({ ...filters, tag_ids: [] })}
                  className="mt-2 flex h-9 w-full items-center justify-center rounded-xl border border-neutral-200 text-xs font-medium text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-300 dark:hover:bg-neutral-800"
                >
                  Сбросить теги
                </button>
              )}
            </div>
          )}
        </div>

        {/* Сброс всех фильтров */}
        {hasActiveFilters && (
          <button
            type="button"
            onClick={onReset}
            className="btn-secondary px-3.5 text-neutral-600 dark:text-neutral-300"
            title="Сбросить все фильтры"
          >
            <RotateCcw className="h-4 w-4" />
            <span>Сбросить</span>
          </button>
        )}
      </div>
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/kanban/ColumnManagerModal.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/kanban/ColumnManagerModal.tsx
import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  ArrowDown,
  ArrowUp,
  Check,
  Lock,
  Pencil,
  Plus,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { kanbanApi } from '../../api/endpoints';
import type { Column } from '../../types';

interface ColumnManagerModalProps {
  isOpen: boolean;
  columns: Column[];
  onClose: () => void;
  onColumnsChanged: () => Promise<void> | void;
}

const PRESET_COLORS = [
  '#64748B',
  '#3B82F6',
  '#0071E3',
  '#8B5CF6',
  '#F59E0B',
  '#10B981',
  '#EF4444',
];

export const ColumnManagerModal: React.FC<ColumnManagerModalProps> = ({
  isOpen,
  columns,
  onClose,
  onColumnsChanged,
}) => {
  const [localColumns, setLocalColumns] = useState<Column[]>(columns);
  const [editingId, setEditingId] = useState<number | null>(null);
  const [editName, setEditName] = useState('');
  const [editColor, setEditColor] = useState('#64748B');
  const [editWipLimit, setEditWipLimit] = useState('');
  const [newName, setNewName] = useState('');
  const [newColor, setNewColor] = useState('#3B82F6');
  const [newWipLimit, setNewWipLimit] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (isOpen) {
      setLocalColumns(columns);
      setEditingId(null);
      setError(null);
    }
  }, [isOpen, columns]);

  useEffect(() => {
    if (!isOpen) return;
    const handleKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && !busy) onClose();
    };
    window.addEventListener('keydown', handleKey);
    return () => window.removeEventListener('keydown', handleKey);
  }, [isOpen, busy, onClose]);

  if (!isOpen) return null;

  const startEdit = (col: Column) => {
    setError(null);
    setEditingId(col.id);
    setEditName(col.name);
    setEditColor(col.color_hex || '#64748B');
    setEditWipLimit(col.wip_limit !== null ? String(col.wip_limit) : '');
  };

  const handleSaveEdit = async (col: Column) => {
    const trimmed = editName.trim();
    if (!trimmed) {
      setError('Название колонки не может быть пустым.');
      return;
    }
    const parsedWip = editWipLimit.trim() ? Number(editWipLimit.trim()) : null;
    if (parsedWip !== null && (!Number.isInteger(parsedWip) || parsedWip < 1)) {
      setError('WIP-лимит должен быть целым числом больше 0 (или пустым).');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.updateColumn(col.id, {
        name: trimmed,
        color_hex: editColor,
        wip_limit: parsedWip,
        clear_wip_limit: parsedWip === null,
      });
      setEditingId(null);
      await onColumnsChanged();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить колонку.'));
    } finally {
      setBusy(false);
    }
  };

  const handleCreateColumn = async (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) {
      setError('Введите название новой колонки.');
      return;
    }
    const parsedWip = newWipLimit.trim() ? Number(newWipLimit.trim()) : null;
    if (parsedWip !== null && (!Number.isInteger(parsedWip) || parsedWip < 1)) {
      setError('WIP-лимит должен быть целым числом больше 0 (или пустым).');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.createColumn({
        name: trimmed,
        color_hex: newColor,
        wip_limit: parsedWip,
      });
      setNewName('');
      setNewWipLimit('');
      await onColumnsChanged();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось создать колонку.'));
    } finally {
      setBusy(false);
    }
  };

  const handleMove = async (index: number, direction: -1 | 1) => {
    const targetIdx = index + direction;
    if (targetIdx < 0 || targetIdx >= localColumns.length) return;
    const reordered = [...localColumns];
    const [moved] = reordered.splice(index, 1);
    reordered.splice(targetIdx, 0, moved);
    setLocalColumns(reordered);
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.reorderColumns(reordered.map((c) => c.id));
      await onColumnsChanged();
    } catch (err) {
      setLocalColumns(columns);
      setError(extractApiErrorMessage(err, 'Не удалось изменить порядок колонок.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async (col: Column) => {
    if (col.is_system) return;
    if (!window.confirm(`Удалить колонку «${col.name}»?`)) return;
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.deleteColumn(col.id);
      await onColumnsChanged();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить колонку.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => {
        if (!busy) onClose();
      }}
    >
      <div
        className="flex max-h-[85vh] w-full max-w-2xl flex-col rounded-2xl border border-neutral-200 bg-white shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
        onClick={(e) => e.stopPropagation()}
      >
        {/* Шапка */}
        <div className="flex items-start justify-between gap-4 border-b border-neutral-200/80 px-7 py-5 dark:border-neutral-800">
          <div>
            <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
              Управление колонками канбана
            </h2>
            <p className="mt-0.5 text-sm text-neutral-500 dark:text-neutral-400">
              Переименовывайте колонки, задавайте WIP-лимит и меняйте порядок отображения
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            disabled={busy}
            aria-label="Закрыть"
            className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* Тело модалки */}
        <div className="flex-1 space-y-5 overflow-y-auto px-7 py-5">
          {error && (
            <div className="flex items-start gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
              <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
              <span>{error}</span>
            </div>
          )}

          {/* Список существующих колонок */}
          <div className="space-y-2.5">
            {localColumns.map((col, idx) => {
              const isEditing = editingId === col.id;
              return (
                <div
                  key={col.id}
                  className="rounded-xl border border-neutral-200/90 bg-surface-lightMuted/70 p-3.5 dark:border-neutral-800 dark:bg-surface-darkSubtle/70"
                >
                  {isEditing ? (
                    <div className="space-y-3">
                      <div className="grid grid-cols-[1fr_140px] gap-3">
                        <input
                          type="text"
                          value={editName}
                          onChange={(e) => setEditName(e.target.value)}
                          placeholder="Название колонки"
                          className="input-base"
                          disabled={busy}
                        />
                        <input
                          type="number"
                          min={1}
                          value={editWipLimit}
                          onChange={(e) => setEditWipLimit(e.target.value)}
                          placeholder="WIP (нет)"
                          className="input-base"
                          disabled={busy}
                        />
                      </div>
                      <div className="flex items-center justify-between gap-3">
                        <div className="flex items-center gap-2">
                          <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                            Цвет:
                          </span>
                          {PRESET_COLORS.map((hex) => (
                            <button
                              key={hex}
                              type="button"
                              onClick={() => setEditColor(hex)}
                              className={[
                                'h-7 w-7 rounded-full border-2 transition-transform',
                                editColor.toUpperCase() === hex
                                  ? 'scale-110 border-neutral-900 dark:border-white'
                                  : 'border-transparent',
                              ].join(' ')}
                              style={{ backgroundColor: hex }}
                              aria-label={`Цвет ${hex}`}
                            />
                          ))}
                        </div>
                        <div className="flex items-center gap-2">
                          <button
                            type="button"
                            onClick={() => setEditingId(null)}
                            disabled={busy}
                            className="btn-secondary h-9 px-3 text-xs"
                          >
                            Отмена
                          </button>
                          <button
                            type="button"
                            onClick={() => handleSaveEdit(col)}
                            disabled={busy}
                            className="btn-primary h-9 px-4 text-xs"
                          >
                            <Check className="h-4 w-4" />
                            Сохранить
                          </button>
                        </div>
                      </div>
                    </div>
                  ) : (
                    <div className="flex items-center justify-between gap-3">
                      <div className="flex min-w-0 items-center gap-3">
                        <span
                          className="h-3.5 w-3.5 shrink-0 rounded-full"
                          style={{ backgroundColor: col.color_hex || '#64748B' }}
                        />
                        <div className="min-w-0">
                          <div className="flex items-center gap-2">
                            <span className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                              {col.name}
                            </span>
                            {col.is_system && (
                              <span
                                title="Системная колонка (защищена от удаления)"
                                className="inline-flex items-center gap-1 rounded-md bg-neutral-200/80 px-2 py-0.5 text-[11px] font-medium text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400"
                              >
                                <Lock className="h-3 w-3" />
                                Системная
                              </span>
                            )}
                            {col.is_closed && (
                              <span className="rounded-md bg-emerald-100 px-2 py-0.5 text-[11px] font-medium text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300">
                                Финальный статус
                              </span>
                            )}
                          </div>
                          <div className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                            WIP-лимит:{' '}
                            <span className="font-medium text-neutral-700 dark:text-neutral-300">
                              {col.wip_limit !== null ? `макс. ${col.wip_limit}` : 'без ограничений'}
                            </span>
                          </div>
                        </div>
                      </div>
                      <div className="flex shrink-0 items-center gap-1.5">
                        <button
                          type="button"
                          onClick={() => handleMove(idx, -1)}
                          disabled={busy || idx === 0}
                          title="Переместить левее"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:bg-neutral-800"
                        >
                          <ArrowUp className="h-4 w-4" />
                        </button>
                        <button
                          type="button"
                          onClick={() => handleMove(idx, 1)}
                          disabled={busy || idx === localColumns.length - 1}
                          title="Переместить правее"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:bg-neutral-800"
                        >
                          <ArrowDown className="h-4 w-4" />
                        </button>
                        <button
                          type="button"
                          onClick={() => startEdit(col)}
                          disabled={busy}
                          title="Редактировать"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:bg-neutral-800"
                        >
                          <Pencil className="h-4 w-4" />
                        </button>
                        {!col.is_system && (
                          <button
                            type="button"
                            onClick={() => handleDelete(col)}
                            disabled={busy}
                            title="Удалить колонку"
                            className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                          >
                            <Trash2 className="h-4 w-4" />
                          </button>
                        )}
                      </div>
                    </div>
                  )}
                </div>
              );
            })}
          </div>

          {/* Форма добавления новой колонки */}
          <form
            onSubmit={handleCreateColumn}
            className="rounded-2xl border border-dashed border-neutral-300 bg-neutral-50/70 p-4 dark:border-neutral-700 dark:bg-surface-darkSubtle/40"
          >
            <div className="mb-3 text-sm font-semibold text-neutral-900 dark:text-white">
              Добавить новую колонку
            </div>
            <div className="grid grid-cols-[1fr_140px_auto] gap-3">
              <input
                type="text"
                value={newName}
                onChange={(e) => setNewName(e.target.value)}
                placeholder="Например: На тестировании"
                className="input-base"
                disabled={busy}
              />
              <input
                type="number"
                min={1}
                value={newWipLimit}
                onChange={(e) => setNewWipLimit(e.target.value)}
                placeholder="WIP-лимит"
                className="input-base"
                disabled={busy}
              />
              <button
                type="submit"
                disabled={busy || !newName.trim()}
                className="btn-primary px-5"
              >
                <Plus className="h-4 w-4" />
                Добавить
              </button>
            </div>
            <div className="mt-3 flex items-center gap-2">
              <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                Цвет заголовка:
              </span>
              {PRESET_COLORS.map((hex) => (
                <button
                  key={hex}
                  type="button"
                  onClick={() => setNewColor(hex)}
                  className={[
                    'h-6 w-6 rounded-full border-2 transition-transform',
                    newColor === hex
                      ? 'scale-110 border-neutral-900 dark:border-white'
                      : 'border-transparent',
                  ].join(' ')}
                  style={{ backgroundColor: hex }}
                  aria-label={`Выбрать цвет ${hex}`}
                />
              ))}
            </div>
          </form>
        </div>

        {/* Подвал */}
        <div className="flex justify-end border-t border-neutral-200/80 px-7 py-4 dark:border-neutral-800">
          <button
            type="button"
            onClick={onClose}
            disabled={busy}
            className="btn-secondary min-w-[120px]"
          >
            Готово
          </button>
        </div>
      </div>
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/pages/BoardPage.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/pages/BoardPage.tsx
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { AlertCircle, AlertTriangle, Calendar, Plus, SlidersHorizontal, X } from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kanbanApi, tagsApi, taskTypesApi, usersApi } from '../api/endpoints';
import {
  BoardFilterBar,
  type BoardFiltersState,
} from '../components/kanban/BoardFilterBar';
import { ColumnManagerModal } from '../components/kanban/ColumnManagerModal';
import { TaskCard } from '../components/kanban/TaskCard';
import { useAuth } from '../context/AuthContext';
import type { KanbanBoard, KanbanBoardColumn, Tag, Task, TaskType, UserShort } from '../types';
import { formatDeadlineDate, getDeadlineMeta } from '../utils/taskHelpers';

export interface BoardPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: (defaultStatusId?: number) => void;
  refreshKey?: number;
}

const INITIAL_FILTERS: BoardFiltersState = {
  q: '',
  assignee_id: '',
  task_type_id: '',
  priority: '',
  tag_ids: [],
};

interface DragState {
  taskId: number;
  sourceColumnId: number;
}

export const BoardPage: React.FC<BoardPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { user, isAdmin, isManager, hasPermission } = useAuth();
  const canCreateTask = hasPermission('task:create');
  const canManageColumns = hasPermission('kanban:manage_columns');

  const [board, setBoard] = useState<KanbanBoard | null>(null);
  const [users, setUsers] = useState<UserShort[]>([]);
  const [taskTypes, setTaskTypes] = useState<TaskType[]>([]);
  const [tags, setTags] = useState<Tag[]>([]);
  const [filters, setFilters] = useState<BoardFiltersState>(INITIAL_FILTERS);
  const [debouncedQuery, setDebouncedQuery] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);
  const [isColumnManagerOpen, setIsColumnManagerOpen] = useState(false);
  const [expandedClosedColumns, setExpandedClosedColumns] = useState<Record<number, boolean>>({});

  // Состояние HTML5 Drag-and-Drop
  const [dragState, setDragState] = useState<DragState | null>(null);
  const [dragOverColumnId, setDragOverColumnId] = useState<number | null>(null);
  const [dropBeforeTaskId, setDropBeforeTaskId] = useState<number | null>(null);

  // Дебаунс строки поиска (250 мс)
  useEffect(() => {
    const timer = window.setTimeout(() => {
      setDebouncedQuery(filters.q.trim());
    }, 250);
    return () => window.clearTimeout(timer);
  }, [filters.q]);

  // Загрузка справочников для фильтров
  useEffect(() => {
    let active = true;
    (async () => {
      try {
        const [usersData, typesData, tagsData] = await Promise.all([
          usersApi.getDirectory(),
          taskTypesApi.list(false),
          tagsApi.list(),
        ]);
        if (!active) return;
        setUsers(usersData);
        setTaskTypes(typesData);
        setTags(tagsData);
      } catch (err) {
        if (active) {
          setErrorBanner(
            extractApiErrorMessage(err, 'Не удалось загрузить справочники фильтров.')
          );
        }
      }
    })();
    return () => {
      active = false;
    };
  }, [refreshKey]);

  // Загрузка канбан-доски с учетом активных фильтров
  const loadBoard = useCallback(async () => {
    try {
      const data = await kanbanApi.getBoard({
        q: debouncedQuery || undefined,
        assignee_id: filters.assignee_id || undefined,
        task_type_id: filters.task_type_id || undefined,
        priority: filters.priority || undefined,
        tag_ids: filters.tag_ids.length > 0 ? filters.tag_ids : undefined,
      });
      setBoard(data);
    } catch (err) {
      setErrorBanner(extractApiErrorMessage(err, 'Не удалось загрузить канбан-доску.'));
    } finally {
      setIsLoading(false);
    }
  }, [
    debouncedQuery,
    filters.assignee_id,
    filters.task_type_id,
    filters.priority,
    filters.tag_ids,
  ]);

  useEffect(() => {
    loadBoard();
  }, [loadBoard, refreshKey]);

  const canMoveTask = useCallback(
    (task: Task): boolean => {
      if (!user) return false;
      if (isAdmin || isManager) return true;
      return task.assignee.id === user.id && !task.status.is_closed;
    },
    [user, isAdmin, isManager]
  );

  // Список просроченных открытых задач для блока напоминаний под строкой поиска
  const overdueTasks = useMemo<Task[]>(() => {
    if (!board) return [];
    const list: Task[] = [];
    for (const col of board.columns) {
      if (col.is_closed) continue;
      for (const task of col.tasks) {
        if (getDeadlineMeta(task.deadline, false).isOverdue) {
          list.push(task);
        }
      }
    }
    return list.sort((a, b) => a.deadline.localeCompare(b.deadline) || a.id - b.id);
  }, [board]);

  // =========================================================================
  // HTML5 Drag-and-Drop с оптимистичным обновлением и откатом при ошибке API
  // =========================================================================
  const handleDragStart = (e: React.DragEvent, task: Task) => {
    if (!canMoveTask(task)) {
      e.preventDefault();
      return;
    }
    e.dataTransfer.effectAllowed = 'move';
    e.dataTransfer.setData('text/plain', String(task.id));
    setDragState({ taskId: task.id, sourceColumnId: task.status.id });
    setErrorBanner(null);
  };

  const handleDragEnd = () => {
    setDragState(null);
    setDragOverColumnId(null);
    setDropBeforeTaskId(null);
  };

  const handleDragOverColumn = (e: React.DragEvent, columnId: number) => {
    e.preventDefault();
    e.dataTransfer.dropEffect = 'move';
    if (dragOverColumnId !== columnId) {
      setDragOverColumnId(columnId);
      setDropBeforeTaskId(null);
    }
  };

  const handleDragOverCard = (e: React.DragEvent, targetTask: Task) => {
    e.preventDefault();
    e.stopPropagation();
    e.dataTransfer.dropEffect = 'move';
    if (dragState && dragState.taskId === targetTask.id) {
      return;
    }
    setDragOverColumnId(targetTask.status.id);
    setDropBeforeTaskId(targetTask.id);
  };

  const handleDropOnColumn = async (e: React.DragEvent, targetColumn: KanbanBoardColumn) => {
    e.preventDefault();
    if (!board || !dragState) {
      handleDragEnd();
      return;
    }
    const { taskId, sourceColumnId } = dragState;
    const sourceColumn = board.columns.find((c) => c.id === sourceColumnId);
    const movedTask = sourceColumn?.tasks.find((t) => t.id === taskId);
    if (!sourceColumn || !movedTask) {
      handleDragEnd();
      return;
    }
    const targetTasksWithoutMoved = targetColumn.tasks.filter((t) => t.id !== taskId);
    let targetPosition = targetTasksWithoutMoved.length;
    if (dropBeforeTaskId !== null) {
      const idx = targetTasksWithoutMoved.findIndex((t) => t.id === dropBeforeTaskId);
      if (idx >= 0) {
        targetPosition = idx;
      }
    }
    const isSameColumn = sourceColumnId === targetColumn.id;
    const oldIndex = sourceColumn.tasks.findIndex((t) => t.id === taskId);
    handleDragEnd();
    if (isSameColumn && oldIndex === targetPosition) {
      return;
    }

    // Сохраняем снимок доски для мгновенного отката при ошибке (например, 400 чек-лист / WIP / 403 RBAC)
    const previousBoard = board;
    const updatedTask: Task = {
      ...movedTask,
      status: {
        id: targetColumn.id,
        code: targetColumn.code,
        name: targetColumn.name,
        color_hex: targetColumn.color_hex,
        position: targetColumn.position,
        wip_limit: targetColumn.wip_limit,
        is_closed: targetColumn.is_closed,
        requires_completed_checklist: targetColumn.requires_completed_checklist,
        is_system: targetColumn.is_system,
      },
    };
    const optimisticColumns: KanbanBoardColumn[] = board.columns.map((col) => {
      if (isSameColumn && col.id === targetColumn.id) {
        const nextTasks = [...targetTasksWithoutMoved];
        nextTasks.splice(targetPosition, 0, updatedTask);
        return { ...col, tasks: nextTasks };
      }
      if (col.id === sourceColumnId) {
        const nextTasks = col.tasks.filter((t) => t.id !== taskId);
        const nextCount = Math.max(0, col.tasks_count - 1);
        return {
          ...col,
          tasks: nextTasks,
          tasks_count: nextCount,
          wip_exceeded: col.wip_limit !== null ? nextCount >= col.wip_limit : false,
        };
      }
      if (col.id === targetColumn.id) {
        const nextTasks = [...targetTasksWithoutMoved];
        nextTasks.splice(targetPosition, 0, updatedTask);
        const nextCount = col.tasks_count + 1;
        return {
          ...col,
          tasks: nextTasks,
          tasks_count: nextCount,
          wip_exceeded: col.wip_limit !== null ? nextCount >= col.wip_limit : false,
        };
      }
      return col;
    });
    setBoard({ ...board, columns: optimisticColumns });

    try {
      await kanbanApi.moveTask(taskId, {
        target_status_id: targetColumn.id,
        target_position: targetPosition,
      });
      // Синхронизируем актуальное состояние с сервером (board_order, closed_at, WIP)
      await loadBoard();
    } catch (err) {
      setBoard(previousBoard);
      setErrorBanner(
        extractApiErrorMessage(err, 'Не удалось переместить задачу в выбранную колонку.')
      );
    }
  };

  return (
    <div className="flex h-full flex-col">
      <BoardFilterBar
        filters={filters}
        onChange={setFilters}
        onReset={() => setFilters(INITIAL_FILTERS)}
        users={users}
        taskTypes={taskTypes}
        tags={tags}
        canCreateTask={canCreateTask}
        canManageColumns={canManageColumns}
        onCreateTask={() => onCreateTask?.()}
        onOpenColumnManager={() => setIsColumnManagerOpen(true)}
      />

      {/* Область просроченных задач (напоминание под строкой поиска) */}
      {overdueTasks.length > 0 && (
        <section
          aria-label="Просроченные задачи"
          className="mt-4 rounded-2xl border border-red-200/90 bg-red-50/70 p-4 dark:border-red-900/60 dark:bg-red-950/25"
        >
          <div className="mb-3 flex items-center justify-between gap-2">
            <div className="flex items-center gap-2 text-sm font-semibold text-red-700 dark:text-red-300">
              <AlertTriangle className="h-4 w-4 shrink-0" />
              <span>Просроченные задачи ({overdueTasks.length})</span>
            </div>
          </div>
          <div className="grid max-h-[220px] grid-cols-1 gap-2.5 overflow-y-auto pr-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
            {overdueTasks.map((task) => (
              <button
                key={task.id}
                type="button"
                onClick={() => onSelectTask(task.id)}
                className="flex flex-col gap-1.5 rounded-xl border border-red-200/80 bg-white p-3 text-left transition-colors hover:border-red-400 hover:bg-red-50/30 dark:border-red-900/50 dark:bg-surface-dark dark:hover:border-red-700"
              >
                <div className="flex items-start justify-between gap-2">
                  <span
                    className="line-clamp-1 text-sm font-semibold text-neutral-900 dark:text-white"
                    title={task.title}
                  >
                    {task.title}
                  </span>
                  <span className="inline-flex shrink-0 items-center gap-1 rounded-md bg-red-100 px-2 py-0.5 text-[11px] font-semibold tabular-nums text-red-700 dark:bg-red-950/80 dark:text-red-300">
                    <Calendar className="h-3 w-3" />
                    {formatDeadlineDate(task.deadline)}
                  </span>
                </div>
                <div className="flex flex-col gap-0.5 text-xs text-neutral-600 dark:text-neutral-400">
                  <span className="truncate">
                    От кого:{' '}
                    <span className="font-medium text-neutral-800 dark:text-neutral-200">
                      {task.author.full_name}
                    </span>
                  </span>
                  <span className="truncate">
                    Кому:{' '}
                    <span className="font-medium text-neutral-800 dark:text-neutral-200">
                      {task.assignee.full_name}
                    </span>
                  </span>
                </div>
              </button>
            ))}
          </div>
        </section>
      )}

      {/* Баннер ошибок (WIP-лимит, невыполненный чек-лист, нехватка прав) */}
      {errorBanner && (
        <div className="mb-5 mt-5 flex items-center justify-between gap-3 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <div className="flex items-center gap-2.5">
            <AlertCircle className="h-5 w-5 shrink-0" />
            <span>{errorBanner}</span>
          </div>
          <button
            type="button"
            onClick={() => setErrorBanner(null)}
            aria-label="Скрыть уведомление"
            className="flex h-8 w-8 items-center justify-center rounded-lg hover:bg-red-100 dark:hover:bg-red-900/50"
          >
            <X className="h-4 w-4" />
          </button>
        </div>
      )}

      {/* Сетка колонок канбана */}
      {isLoading ? (
        <div className="mt-5 grid grid-cols-5 gap-5">
          {Array.from({ length: 5 }).map((_, idx) => (
            <div
              key={idx}
              className="h-[520px] animate-pulse rounded-2xl border border-neutral-200/70 bg-white/70 p-4 dark:border-neutral-800 dark:bg-surface-dark/60"
            />
          ))}
        </div>
      ) : !board || board.columns.length === 0 ? (
        <div className="card-surface mt-5 flex flex-col items-center justify-center py-20 text-center">
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            На доске пока нет колонок
          </p>
          {canManageColumns && (
            <button
              type="button"
              onClick={() => setIsColumnManagerOpen(true)}
              className="btn-primary mt-4"
            >
              Настроить колонки
            </button>
          )}
        </div>
      ) : (
        <div className="mt-5 flex flex-1 gap-5 overflow-x-auto pb-4">
          {board.columns.map((column) => {
            const isOver = dragOverColumnId === column.id;
            const hasWip = column.wip_limit !== null;
            const isWipAlert =
              hasWip && column.wip_limit !== null && column.tasks_count >= column.wip_limit;
            const orderedTasks = column.is_closed
              ? [...column.tasks].sort((a, b) => {
                  const dateA = a.closed_at || a.updated_at || a.created_at;
                  const dateB = b.closed_at || b.updated_at || b.created_at;
                  return dateB.localeCompare(dateA) || b.id - a.id;
                })
              : column.tasks;
            const isExpanded = Boolean(expandedClosedColumns[column.id]);
            const hiddenClosedCount =
              column.is_closed && !isExpanded && orderedTasks.length > 10
                ? orderedTasks.length - 10
                : 0;
            const visibleTasks =
              hiddenClosedCount > 0 ? orderedTasks.slice(0, 10) : orderedTasks;
            return (
              <section
                key={column.id}
                onDragOver={(e) => handleDragOverColumn(e, column.id)}
                onDrop={(e) => handleDropOnColumn(e, column)}
                className={[
                  'flex w-[332px] shrink-0 flex-col rounded-2xl border transition-colors',
                  isOver
                    ? 'border-accent bg-accent/5 dark:border-accent-dark dark:bg-accent-dark/10'
                    : isWipAlert
                      ? 'border-red-300/90 bg-red-50/40 dark:border-red-900/70 dark:bg-red-950/15'
                      : 'border-neutral-200/80 bg-neutral-100/70 dark:border-neutral-800/90 dark:bg-surface-dark/50',
                ].join(' ')}
              >
                {/* Шапка колонки */}
                <div
                  className={[
                    'flex items-center justify-between gap-2 rounded-t-2xl border-b px-4 py-3.5',
                    isWipAlert
                      ? 'border-red-200/80 bg-red-50/80 dark:border-red-900/60 dark:bg-red-950/35'
                      : 'border-neutral-200/70 bg-white/80 dark:border-neutral-800 dark:bg-surface-dark',
                  ].join(' ')}
                >
                  <div className="flex min-w-0 items-center gap-2.5">
                    <span
                      className="h-3 w-3 shrink-0 rounded-full"
                      style={{ backgroundColor: column.color_hex || '#64748B' }}
                    />
                    <h2
                      className="truncate text-sm font-semibold text-neutral-900 dark:text-white"
                      title={column.name}
                    >
                      {column.name}
                    </h2>
                  </div>
                  <div className="flex shrink-0 items-center gap-1.5">
                    {/* Индикатор количества и WIP-лимита */}
                    <span
                      title={
                        hasWip
                          ? `Задач в колонке: ${column.tasks_count} из ${column.wip_limit} (WIP-лимит)`
                          : `Задач в колонке: ${column.tasks_count}`
                      }
                      className={[
                        'inline-flex items-center rounded-lg px-2.5 py-1 text-xs font-semibold tabular-nums',
                        isWipAlert
                          ? 'bg-red-600 text-white dark:bg-red-500'
                          : 'bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-300',
                      ].join(' ')}
                    >
                      {hasWip ? `${column.tasks_count} / ${column.wip_limit}` : column.tasks_count}
                    </span>
                    {canManageColumns && (
                      <button
                        type="button"
                        onClick={() => setIsColumnManagerOpen(true)}
                        title="Настроить колонки и WIP-лимиты"
                        className="flex h-8 w-8 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
                      >
                        <SlidersHorizontal className="h-3.5 w-3.5" />
                      </button>
                    )}
                  </div>
                </div>

                {/* Список карточек колонки */}
                <div className="flex-1 space-y-3 overflow-y-auto p-3.5">
                  {visibleTasks.length === 0 ? (
                    <div className="flex h-28 items-center justify-center rounded-xl border border-dashed border-neutral-300/80 px-4 text-center text-xs text-neutral-400 dark:border-neutral-700/80 dark:text-neutral-500">
                      {isOver ? 'Отпустите карточку здесь' : 'Нет задач'}
                    </div>
                  ) : (
                    <>
                      {visibleTasks.map((task) => (
                        <TaskCard
                          key={task.id}
                          task={task}
                          canDrag={canMoveTask(task)}
                          isDragging={dragState?.taskId === task.id}
                          isDropTargetBefore={
                            dragOverColumnId === column.id && dropBeforeTaskId === task.id
                          }
                          onClick={onSelectTask}
                          onDragStart={handleDragStart}
                          onDragEnd={handleDragEnd}
                          onDragOverCard={handleDragOverCard}
                        />
                      ))}
                      {column.is_closed && orderedTasks.length > 10 && (
                        <button
                          type="button"
                          onClick={() =>
                            setExpandedClosedColumns((prev) => ({
                              ...prev,
                              [column.id]: !prev[column.id],
                            }))
                          }
                          className="flex h-10 w-full items-center justify-center rounded-xl border border-neutral-200/90 bg-white text-xs font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:bg-neutral-800"
                        >
                          {isExpanded
                            ? 'Свернуть до последних 10'
                            : `Показать все (ещё ${hiddenClosedCount})`}
                        </button>
                      )}
                    </>
                  )}
                </div>

                {/* Быстрое создание задачи в открытой колонке */}
                {canCreateTask && !column.is_closed && (
                  <div className="border-t border-neutral-200/70 p-2.5 dark:border-neutral-800">
                    <button
                      type="button"
                      onClick={() => onCreateTask?.(column.id)}
                      className="flex h-10 w-full items-center justify-center gap-1.5 rounded-xl text-xs font-medium text-neutral-600 transition-colors hover:bg-white hover:text-neutral-900 dark:text-neutral-400 dark:hover:bg-neutral-800 dark:hover:text-white"
                    >
                      <Plus className="h-4 w-4" />
                      <span>Добавить задачу</span>
                    </button>
                  </div>
                )}
              </section>
            );
          })}
        </div>
      )}

      {/* Модалка управления колонками (Администратор / Руководитель) */}
      {canManageColumns && (
        <ColumnManagerModal
          isOpen={isColumnManagerOpen}
          columns={board?.columns ?? []}
          onClose={() => setIsColumnManagerOpen(false)}
          onColumnsChanged={loadBoard}
        />
      )}
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/pages/EmployeeTasksPage.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/pages/EmployeeTasksPage.tsx
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Calendar,
  CheckSquare,
  ChevronDown,
  ChevronRight,
  Plus,
  Search,
  Users,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { tasksApi } from '../api/endpoints';
import { useAuth } from '../context/AuthContext';
import type { Task, UserShort } from '../types';
import {
  PRIORITY_CONFIG,
  compareTasksByDeadline,
  extractSurname,
  formatTaskStartDate,
  getDeadlineMeta,
  getInitials,
} from '../utils/taskHelpers';

export interface EmployeeTasksPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

interface EmployeeTaskGroup {
  assignee: UserShort;
  surname: string;
  tasks: Task[];
  overdueCount: number;
}

export const EmployeeTasksPage: React.FC<EmployeeTasksPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { hasPermission } = useAuth();
  const canCreateTask = hasPermission('task:create');

  const [tasks, setTasks] = useState<Task[]>([]);
  const [search, setSearch] = useState('');
  const [hideClosed, setHideClosed] = useState(false);
  const [collapsedIds, setCollapsedIds] = useState<Record<number, boolean>>({});
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadAllTasks = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const collected: Task[] = [];
      const pageSize = 200;
      let offset = 0;
      while (true) {
        const res = await tasksApi.list({
          is_closed: hideClosed ? false : undefined,
          limit: pageSize,
          offset,
        });
        collected.push(...res.items);
        if (collected.length >= res.total || res.items.length < pageSize) {
          break;
        }
        offset += pageSize;
      }
      setTasks(collected);
    } catch (err) {
      setError(
        extractApiErrorMessage(err, 'Не удалось загрузить список задач по сотрудникам.')
      );
    } finally {
      setIsLoading(false);
    }
  }, [hideClosed]);

  useEffect(() => {
    loadAllTasks();
  }, [loadAllTasks, refreshKey]);

  // Группировка по фамилии исполнителя + сортировка задач внутри группы по дедлайну
  const groups = useMemo<EmployeeTaskGroup[]>(() => {
    const query = search.trim().toLowerCase();
    const filtered = query
      ? tasks.filter(
          (t) =>
            t.assignee.full_name.toLowerCase().includes(query) ||
            t.title.toLowerCase().includes(query) ||
            t.task_type.name.toLowerCase().includes(query)
        )
      : tasks;

    const map = new Map<number, EmployeeTaskGroup>();
    for (const task of filtered) {
      const uid = task.assignee.id;
      let group = map.get(uid);
      if (!group) {
        group = {
          assignee: task.assignee,
          surname: extractSurname(task.assignee.full_name),
          tasks: [],
          overdueCount: 0,
        };
        map.set(uid, group);
      }
      group.tasks.push(task);
      if (getDeadlineMeta(task.deadline, task.status.is_closed).isOverdue) {
        group.overdueCount += 1;
      }
    }
    const result = Array.from(map.values());
    // Сортируем сотрудников по фамилии (русская локаль)
    result.sort((a, b) => {
      const surnameCmp = a.surname.localeCompare(b.surname, 'ru', { sensitivity: 'base' });
      if (surnameCmp !== 0) return surnameCmp;
      return a.assignee.full_name.localeCompare(b.assignee.full_name, 'ru', {
        sensitivity: 'base',
      });
    });
    // Внутри каждой группы сортируем задачи строго по дате выполнения (дедлайну)
    for (const group of result) {
      group.tasks.sort(compareTasksByDeadline);
    }
    return result;
  }, [tasks, search]);

  const toggleGroup = (userId: number) => {
    setCollapsedIds((prev) => ({ ...prev, [userId]: !prev[userId] }));
  };

  return (
    <div className="space-y-5">
      {/* Заголовок страницы */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Задачи по сотрудникам
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Группировка по фамилии исполнителя с сортировкой по дате выполнения
          </p>
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      {/* Панель поиска и переключатель скрытия закрытых */}
      <div className="card-surface flex items-center justify-between gap-4 p-3.5">
        <div className="relative max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск по фамилии, задаче или типу..."
            className="input-base pl-10 pr-9"
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch('')}
              aria-label="Очистить поиск"
              className="absolute right-2.5 top-1/2 flex h-7 w-7 -translate-y-1/2 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
        <label className="flex h-11 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-4 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
          <input
            type="checkbox"
            checked={hideClosed}
            onChange={(e) => setHideClosed(e.target.checked)}
            className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
          />
          <span>Скрыть закрытые задачи</span>
        </label>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {/* Список групп по фамилиям */}
      {isLoading ? (
        <div className="space-y-4">
          {Array.from({ length: 3 }).map((_, i) => (
            <div
              key={i}
              className="h-44 animate-pulse rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark"
            />
          ))}
        </div>
      ) : groups.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <Users className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            Задачи не найдены
          </p>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Измените параметры поиска или создайте новую задачу
          </p>
        </div>
      ) : (
        <div className="space-y-5">
          {groups.map((group) => {
            const isCollapsed = Boolean(collapsedIds[group.assignee.id]);
            return (
              <section key={group.assignee.id} className="card-surface overflow-hidden">
                {/* Заголовок сотрудника */}
                <button
                  type="button"
                  onClick={() => toggleGroup(group.assignee.id)}
                  className="flex w-full items-center justify-between gap-4 border-b border-neutral-200/70 bg-neutral-50/70 px-6 py-4 text-left transition-colors hover:bg-neutral-100/70 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:hover:bg-neutral-800/70"
                >
                  <div className="flex items-center gap-3.5">
                    {isCollapsed ? (
                      <ChevronRight className="h-5 w-5 text-neutral-400" />
                    ) : (
                      <ChevronDown className="h-5 w-5 text-neutral-400" />
                    )}
                    <div className="flex h-10 w-10 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                      {getInitials(group.assignee.full_name)}
                    </div>
                    <div>
                      <div className="text-base font-semibold text-neutral-900 dark:text-white">
                        {group.assignee.full_name}
                      </div>
                      <div className="text-xs text-neutral-500 dark:text-neutral-400">
                        @{group.assignee.username}
                      </div>
                    </div>
                  </div>
                  <div className="flex items-center gap-2.5">
                    {group.overdueCount > 0 && (
                      <span className="rounded-lg bg-red-50 px-3 py-1 text-xs font-semibold text-red-700 dark:bg-red-950/60 dark:text-red-300">
                        Просрочено: {group.overdueCount}
                      </span>
                    )}
                    <span className="rounded-lg bg-neutral-200/80 px-3 py-1 text-xs font-semibold text-neutral-700 dark:bg-neutral-800 dark:text-neutral-200">
                      Задач: {group.tasks.length}
                    </span>
                  </div>
                </button>

                {/* Таблица задач сотрудника (отсортирована по дедлайну) */}
                {!isCollapsed && (
                  <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
                    {group.tasks.map((task) => {
                      const priority = PRIORITY_CONFIG[task.priority];
                      const deadlineMeta = getDeadlineMeta(task.deadline, task.status.is_closed);
                      const startDateLabel = formatTaskStartDate(task);
                      return (
                        <div
                          key={task.id}
                          onClick={() => onSelectTask(task.id)}
                          role="button"
                          tabIndex={0}
                          onKeyDown={(e) => {
                            if (e.key === 'Enter' || e.key === ' ') {
                              e.preventDefault();
                              onSelectTask(task.id);
                            }
                          }}
                          className="grid cursor-pointer grid-cols-[1fr_180px_130px_110px_190px] items-center gap-4 px-6 py-4 transition-colors hover:bg-neutral-50 dark:hover:bg-neutral-800/50"
                        >
                          {/* Заголовок + тип задачи */}
                          <div className="min-w-0">
                            <div className="flex items-center gap-2.5">
                              <span
                                className="inline-flex shrink-0 items-center gap-1.5 rounded-md px-2 py-0.5 text-xs font-medium"
                                style={{
                                  backgroundColor: `${task.task_type.color_hex}18`,
                                  color: task.task_type.color_hex,
                                }}
                              >
                                <span
                                  className="h-1.5 w-1.5 rounded-full"
                                  style={{ backgroundColor: task.task_type.color_hex }}
                                />
                                {task.task_type.name}
                              </span>
                              <span className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                                {task.title}
                              </span>
                            </div>
                            <div className="mt-1 text-xs text-neutral-500 dark:text-neutral-400">
                              От: {task.author.full_name} • Начало: {startDateLabel}
                            </div>
                          </div>
                          {/* Статус */}
                          <div className="flex items-center">
                            <span className="inline-flex max-w-full items-center gap-2 truncate rounded-lg border border-neutral-200/80 bg-white px-2.5 py-1 text-xs font-medium text-neutral-700 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200">
                              <span
                                className="h-2 w-2 shrink-0 rounded-full"
                                style={{ backgroundColor: task.status.color_hex || '#64748B' }}
                              />
                              <span className="truncate">{task.status.name}</span>
                            </span>
                          </div>
                          {/* Приоритет */}
                          <div>
                            <span
                              className={[
                                'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium',
                                priority.badgeClass,
                              ].join(' ')}
                            >
                              <span
                                className={['h-1.5 w-1.5 rounded-full', priority.dotClass].join(' ')}
                              />
                              {priority.label}
                            </span>
                          </div>
                          {/* Подзадачи */}
                          <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                            {task.checklist_total > 0 ? (
                              <span className="inline-flex items-center gap-1.5 tabular-nums">
                                <CheckSquare className="h-3.5 w-3.5" />
                                {task.checklist_completed}/{task.checklist_total}
                              </span>
                            ) : (
                              <span>—</span>
                            )}
                          </div>
                          {/* Дедлайн */}
                          <div className="flex justify-end">
                            <span
                              className={[
                                'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium tabular-nums',
                                deadlineMeta.badgeClass,
                              ].join(' ')}
                            >
                              <Calendar className="h-3.5 w-3.5 shrink-0" />
                              {deadlineMeta.label}
                            </span>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </section>
            );
          })}
        </div>
      )}
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/pages/MyTasksPage.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/pages/MyTasksPage.tsx
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Calendar,
  CheckCircle2,
  CheckSquare,
  Clock,
  Lock,
  Plus,
  Search,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { tasksApi } from '../api/endpoints';
import { useAuth } from '../context/AuthContext';
import type { Task } from '../types';
import {
  PRIORITY_CONFIG,
  compareTasksByDeadline,
  formatTaskStartDate,
  getDeadlineMeta,
} from '../utils/taskHelpers';

export interface MyTasksPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

type MyTasksTab = 'active' | 'overdue' | 'closed' | 'all';

export const MyTasksPage: React.FC<MyTasksPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { user, isAuthenticated, hasPermission } = useAuth();
  const canCreateTask = hasPermission('task:create');

  const [tasks, setTasks] = useState<Task[]>([]);
  const [activeTab, setActiveTab] = useState<MyTasksTab>('active');
  const [search, setSearch] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadMyTasks = useCallback(async () => {
    if (!user) return;
    setIsLoading(true);
    setError(null);
    try {
      const collected: Task[] = [];
      const pageSize = 200;
      let offset = 0;
      while (true) {
        const res = await tasksApi.list({
          assignee_id: user.id,
          limit: pageSize,
          offset,
        });
        collected.push(...res.items);
        if (collected.length >= res.total || res.items.length < pageSize) {
          break;
        }
        offset += pageSize;
      }
      collected.sort(compareTasksByDeadline);
      setTasks(collected);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить ваши задачи.'));
    } finally {
      setIsLoading(false);
    }
  }, [user]);

  useEffect(() => {
    loadMyTasks();
  }, [loadMyTasks, refreshKey]);

  // Счётчики по категориям
  const stats = useMemo(() => {
    let active = 0;
    let overdue = 0;
    let closed = 0;
    for (const task of tasks) {
      if (task.status.is_closed) {
        closed += 1;
      } else {
        active += 1;
        if (getDeadlineMeta(task.deadline, false).isOverdue) {
          overdue += 1;
        }
      }
    }
    return { all: tasks.length, active, overdue, closed };
  }, [tasks]);

  // Отфильтрованный список задач
  const visibleTasks = useMemo(() => {
    const query = search.trim().toLowerCase();
    return tasks.filter((task) => {
      if (activeTab === 'active' && task.status.is_closed) return false;
      if (activeTab === 'closed' && !task.status.is_closed) return false;
      if (
        activeTab === 'overdue' &&
        (task.status.is_closed || !getDeadlineMeta(task.deadline, false).isOverdue)
      ) {
        return false;
      }
      if (query) {
        const matchTitle = task.title.toLowerCase().includes(query);
        const matchType = task.task_type.name.toLowerCase().includes(query);
        const matchStatus = task.status.name.toLowerCase().includes(query);
        if (!matchTitle && !matchType && !matchStatus) return false;
      }
      return true;
    });
  }, [tasks, activeTab, search]);

  // Защита экрана: доступен только авторизованной учётной записи
  if (!isAuthenticated || !user) {
    return (
      <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
        <Lock className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
        <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
          Требуется авторизация
        </p>
        <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
          Раздел «Мои задачи» доступен только после входа в учётную запись.
        </p>
      </div>
    );
  }

  const tabs: Array<{ key: MyTasksTab; label: string; count: number }> = [
    { key: 'active', label: 'В работе', count: stats.active },
    { key: 'overdue', label: 'Просроченные', count: stats.overdue },
    { key: 'closed', label: 'Закрытые', count: stats.closed },
    { key: 'all', label: 'Все задачи', count: stats.all },
  ];

  return (
    <div className="space-y-5">
      {/* Шапка */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Мои задачи
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Исполнитель: {user.full_name}
          </p>
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      {/* Компактные карточки сводки */}
      <div className="grid grid-cols-3 gap-4">
        <div className="card-surface flex items-center justify-between px-5 py-4">
          <div>
            <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
              В работе
            </div>
            <div className="mt-1 text-2xl font-semibold tabular-nums text-neutral-900 dark:text-white">
              {stats.active}
            </div>
          </div>
          <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-200">
            <Clock className="h-5 w-5" />
          </div>
        </div>
        <div className="card-surface flex items-center justify-between px-5 py-4">
          <div>
            <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
              Просрочено
            </div>
            <div
              className={[
                'mt-1 text-2xl font-semibold tabular-nums',
                stats.overdue > 0
                  ? 'text-red-600 dark:text-red-400'
                  : 'text-neutral-900 dark:text-white',
              ].join(' ')}
            >
              {stats.overdue}
            </div>
          </div>
          <div
            className={[
              'flex h-11 w-11 items-center justify-center rounded-xl',
              stats.overdue > 0
                ? 'bg-red-50 text-red-600 dark:bg-red-950/50 dark:text-red-400'
                : 'bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-200',
            ].join(' ')}
          >
            <AlertCircle className="h-5 w-5" />
          </div>
        </div>
        <div className="card-surface flex items-center justify-between px-5 py-4">
          <div>
            <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
              Завершено
            </div>
            <div className="mt-1 text-2xl font-semibold tabular-nums text-emerald-600 dark:text-emerald-400">
              {stats.closed}
            </div>
          </div>
          <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-emerald-50 text-emerald-600 dark:bg-emerald-950/50 dark:text-emerald-400">
            <CheckCircle2 className="h-5 w-5" />
          </div>
        </div>
      </div>

      {/* Вкладки + поиск */}
      <div className="card-surface flex flex-wrap items-center justify-between gap-4 p-3.5">
        <div className="flex items-center gap-1.5 rounded-xl bg-surface-lightMuted p-1 dark:bg-surface-darkSubtle">
          {tabs.map((tab) => {
            const isSelected = activeTab === tab.key;
            return (
              <button
                key={tab.key}
                type="button"
                onClick={() => setActiveTab(tab.key)}
                className={[
                  'flex h-9 items-center gap-2 rounded-lg px-3.5 text-sm font-medium transition-colors',
                  isSelected
                    ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                    : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                ].join(' ')}
              >
                <span>{tab.label}</span>
                <span
                  className={[
                    'rounded-md px-1.5 py-0.5 text-xs tabular-nums',
                    isSelected
                      ? 'bg-neutral-100 text-neutral-800 dark:bg-neutral-800 dark:text-neutral-200'
                      : 'bg-neutral-200/70 text-neutral-600 dark:bg-neutral-800/80 dark:text-neutral-400',
                  ].join(' ')}
                >
                  {tab.count}
                </span>
              </button>
            );
          })}
        </div>
        <div className="relative w-80">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск среди моих задач..."
            className="input-base pl-10 pr-9"
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch('')}
              aria-label="Очистить поиск"
              className="absolute right-2.5 top-1/2 flex h-7 w-7 -translate-y-1/2 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {/* Перечень задач текущего пользователя */}
      {isLoading ? (
        <div className="space-y-3">
          {Array.from({ length: 4 }).map((_, i) => (
            <div
              key={i}
              className="h-20 animate-pulse rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark"
            />
          ))}
        </div>
      ) : visibleTasks.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <CheckCircle2 className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            В этом разделе задач нет
          </p>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Переключите вкладку или проверьте общую канбан-доску
          </p>
        </div>
      ) : (
        <div className="card-surface overflow-hidden">
          <div className="grid grid-cols-[1fr_190px_130px_110px_190px] gap-4 border-b border-neutral-200/80 bg-neutral-50/80 px-6 py-3 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
            <div>Задача</div>
            <div>Статус</div>
            <div>Приоритет</div>
            <div>Подзадачи</div>
            <div className="text-right">Дедлайн</div>
          </div>
          <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {visibleTasks.map((task) => {
              const priority = PRIORITY_CONFIG[task.priority];
              const deadlineMeta = getDeadlineMeta(task.deadline, task.status.is_closed);
              const startDateLabel = formatTaskStartDate(task);
              return (
                <div
                  key={task.id}
                  onClick={() => onSelectTask(task.id)}
                  role="button"
                  tabIndex={0}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' || e.key === ' ') {
                      e.preventDefault();
                      onSelectTask(task.id);
                    }
                  }}
                  className="grid cursor-pointer grid-cols-[1fr_190px_130px_110px_190px] items-center gap-4 px-6 py-4 transition-colors hover:bg-neutral-50 dark:hover:bg-neutral-800/50"
                >
                  {/* Тип + Заголовок + Постановщик + Дата начала */}
                  <div className="min-w-0">
                    <div className="flex items-center gap-2.5">
                      <span
                        className="inline-flex shrink-0 items-center gap-1.5 rounded-md px-2 py-0.5 text-xs font-medium"
                        style={{
                          backgroundColor: `${task.task_type.color_hex}18`,
                          color: task.task_type.color_hex,
                        }}
                      >
                        <span
                          className="h-1.5 w-1.5 rounded-full"
                          style={{ backgroundColor: task.task_type.color_hex }}
                        />
                        {task.task_type.name}
                      </span>
                      <span className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                        {task.title}
                      </span>
                    </div>
                    <div className="mt-1 flex items-center gap-2 text-xs text-neutral-500 dark:text-neutral-400">
                      <span>Постановщик: {task.author.full_name}</span>
                      <span>•</span>
                      <span>Начало: {startDateLabel}</span>
                    </div>
                  </div>
                  {/* Статус */}
                  <div>
                    <span className="inline-flex max-w-full items-center gap-2 truncate rounded-lg border border-neutral-200/80 bg-white px-2.5 py-1 text-xs font-medium text-neutral-700 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200">
                      <span
                        className="h-2 w-2 shrink-0 rounded-full"
                        style={{ backgroundColor: task.status.color_hex || '#64748B' }}
                      />
                      <span className="truncate">{task.status.name}</span>
                    </span>
                  </div>
                  {/* Приоритет */}
                  <div>
                    <span
                      className={[
                        'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium',
                        priority.badgeClass,
                      ].join(' ')}
                    >
                      <span className={['h-1.5 w-1.5 rounded-full', priority.dotClass].join(' ')} />
                      {priority.label}
                    </span>
                  </div>
                  {/* Прогресс чек-листа */}
                  <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                    {task.checklist_total > 0 ? (
                      <span
                        className={[
                          'inline-flex items-center gap-1.5 tabular-nums',
                          task.checklist_completed === task.checklist_total
                            ? 'text-emerald-600 dark:text-emerald-400'
                            : '',
                        ].join(' ')}
                      >
                        <CheckSquare className="h-3.5 w-3.5" />
                        {task.checklist_completed}/{task.checklist_total}
                      </span>
                    ) : (
                      <span>—</span>
                    )}
                  </div>
                  {/* Дедлайн */}
                  <div className="flex justify-end">
                    <span
                      className={[
                        'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium tabular-nums',
                        deadlineMeta.badgeClass,
                      ].join(' ')}
                    >
                      <Calendar className="h-3.5 w-3.5 shrink-0" />
                      {deadlineMeta.label}
                    </span>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
};
EOF

# =============================================================================
# ЧАСТЬ 6 из 7: Frontend — Модальное окно задачи (TaskModal) и вложенные компоненты
# =============================================================================
log "Запись компонентов модального окна задачи (MarkdownEditor, Checklist, Attachments, Comments, TaskModal)..."

# -----------------------------------------------------------------------------
# frontend/src/components/task/MarkdownEditor.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/task/MarkdownEditor.tsx
import React, { useEffect, useRef } from 'react';
import {
  Bold,
  Code2,
  Eraser,
  Heading2,
  Italic,
  List,
  ListOrdered,
  Lock,
  Type,
  Underline,
} from 'lucide-react';

interface MarkdownEditorProps {
  value: string;
  onChange: (nextValue: string) => void;
  readOnly?: boolean;
  placeholder?: string;
}

const ALLOWED_TAGS = new Set([
  'p', 'br', 'b', 'strong', 'i', 'em', 'u', 's', 'strike',
  'h1', 'h2', 'h3', 'ul', 'ol', 'li', 'pre', 'code', 'blockquote', 'div', 'span',
]);

const DROP_TAGS = new Set([
  'script', 'style', 'iframe', 'object', 'embed', 'svg', 'math',
  'link', 'meta', 'form', 'input', 'button', 'textarea', 'select', 'option', 'noscript',
]);

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function sanitizeRichHtml(rawHtml: string): string {
  if (!rawHtml || !rawHtml.trim()) return '';
  const parser = new DOMParser();
  const doc = parser.parseFromString(rawHtml, 'text/html');

  const sanitizeNode = (node: Node): Node | null => {
    if (node.nodeType === Node.TEXT_NODE) {
      return document.createTextNode(node.textContent ?? '');
    }
    if (node.nodeType !== Node.ELEMENT_NODE) {
      return null;
    }
    const el = node as Element;
    const tag = el.tagName.toLowerCase();
    if (DROP_TAGS.has(tag)) {
      return null;
    }
    if (ALLOWED_TAGS.has(tag)) {
      const clean = document.createElement(tag);
      for (const child of Array.from(el.childNodes)) {
        const sanitizedChild = sanitizeNode(child);
        if (sanitizedChild) clean.appendChild(sanitizedChild);
      }
      return clean;
    }
    const fragment = document.createDocumentFragment();
    for (const child of Array.from(el.childNodes)) {
      const sanitizedChild = sanitizeNode(child);
      if (sanitizedChild) fragment.appendChild(sanitizedChild);
    }
    return fragment;
  };

  const container = document.createElement('div');
  for (const child of Array.from(doc.body.childNodes)) {
    const sanitized = sanitizeNode(child);
    if (sanitized) container.appendChild(sanitized);
  }
  return container.innerHTML;
}

function legacyMarkdownToHtml(text: string): string {
  const renderInline = (line: string): string => {
    const escaped = escapeHtml(line);
    return escaped
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
      .replace(/\*([^*]+)\*/g, '<em>$1</em>');
  };

  const lines = text.replace(/\r\n/g, '\n').split('\n');
  const out: string[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    if (line.trim().startsWith('```')) {
      const codeLines: string[] = [];
      i += 1;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.push(lines[i]);
        i += 1;
      }
      i += 1;
      out.push(`<pre><code>${escapeHtml(codeLines.join('\n'))}</code></pre>`);
      continue;
    }
    const hMatch = line.match(/^(#{1,3})\s+(.+)$/);
    if (hMatch) {
      const lvl = hMatch[1].length;
      out.push(`<h${lvl}>${renderInline(hMatch[2])}</h${lvl}>`);
      i += 1;
      continue;
    }
    if (/^\s*[-*]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*[-*]\s+/.test(lines[i])) {
        items.push(`<li>${renderInline(lines[i].replace(/^\s*[-*]\s+/, ''))}</li>`);
        i += 1;
      }
      out.push(`<ul>${items.join('')}</ul>`);
      continue;
    }
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        items.push(`<li>${renderInline(lines[i].replace(/^\s*\d+\.\s+/, ''))}</li>`);
        i += 1;
      }
      out.push(`<ol>${items.join('')}</ol>`);
      continue;
    }
    if (!line.trim()) {
      i += 1;
      continue;
    }
    out.push(`<p>${renderInline(line)}</p>`);
    i += 1;
  }
  return out.join('');
}

function normalizeDescriptionToHtml(raw: string): string {
  if (!raw || !raw.trim()) return '';
  if (/<\/?(p|div|h[1-3]|ul|ol|li|pre|code|b|strong|i|em|u|s|br|blockquote)\b/i.test(raw)) {
    return sanitizeRichHtml(raw);
  }
  return sanitizeRichHtml(legacyMarkdownToHtml(raw));
}

export function stripHtmlToText(raw: string): string {
  if (!raw) return '';
  const parser = new DOMParser();
  const doc = parser.parseFromString(raw, 'text/html');
  return (doc.body.textContent ?? '').replace(/\u00a0/g, ' ');
}

export const MarkdownEditor: React.FC<MarkdownEditorProps> = ({
  value,
  onChange,
  readOnly = false,
  placeholder = 'Опишите задачу, требования и ожидаемый результат...',
}) => {
  const editorRef = useRef<HTMLDivElement>(null);
  const lastEmittedValueRef = useRef<string | null>(null);

  const safeHtml = readOnly ? normalizeDescriptionToHtml(value) : '';

  useEffect(() => {
    if (readOnly) {
      lastEmittedValueRef.current = null;
      return;
    }
    const el = editorRef.current;
    if (!el) return;
    if (value === lastEmittedValueRef.current) {
      return;
    }
    el.innerHTML = normalizeDescriptionToHtml(value);
    lastEmittedValueRef.current = value;
  }, [value, readOnly]);

  const emitChangeFromDom = () => {
    const el = editorRef.current;
    if (!el) return;
    const plain = (el.textContent ?? '').replace(/\u00a0/g, ' ').trim();
    const cleaned = plain ? sanitizeRichHtml(el.innerHTML) : '';
    lastEmittedValueRef.current = cleaned;
    onChange(cleaned);
  };

  const handleBlur = () => {
    const el = editorRef.current;
    if (el) {
      const plain = (el.textContent ?? '').replace(/\u00a0/g, ' ').trim();
      if (!plain && el.innerHTML) {
        el.innerHTML = '';
      }
    }
    emitChangeFromDom();
  };

  const applyCommand = (command: string, commandValue?: string) => {
    if (readOnly || !editorRef.current) return;
    editorRef.current.focus();
    document.execCommand(command, false, commandValue);
    emitChangeFromDom();
  };

  const insertCodeBlock = () => {
    if (readOnly || !editorRef.current) return;
    editorRef.current.focus();
    const sel = window.getSelection();
    const selectedText = sel && sel.toString() ? sel.toString() : 'код или команда';
    document.execCommand(
      'insertHTML',
      false,
      `<pre><code>${escapeHtml(selectedText)}</code></pre><p><br></p>`
    );
    emitChangeFromDom();
  };

  const handlePaste = (e: React.ClipboardEvent<HTMLDivElement>) => {
    if (readOnly) return;
    e.preventDefault();
    const text = e.clipboardData.getData('text/plain');
    if (text) {
      document.execCommand('insertText', false, text);
      emitChangeFromDom();
    }
  };

  const toolbarBtnClass =
    'flex h-9 items-center gap-1.5 rounded-lg px-2.5 text-xs font-medium text-neutral-700 hover:bg-neutral-100 dark:text-neutral-200 dark:hover:bg-neutral-800';

  return (
    <div className="overflow-hidden rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-neutral-200/70 bg-neutral-50/70 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
        <span className="flex items-center gap-2 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
          Описание задачи
          {readOnly && (
            <span className="inline-flex items-center gap-1 rounded-md bg-neutral-200/80 px-2 py-0.5 text-[11px] font-medium normal-case text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400">
              <Lock className="h-3 w-3" />
              Только чтение
            </span>
          )}
        </span>
      </div>

      {!readOnly && (
        <div className="flex flex-wrap items-center gap-1 border-b border-neutral-200/70 bg-white px-3 py-2 dark:border-neutral-800 dark:bg-surface-dark">
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('bold')} title="Жирный" className={toolbarBtnClass}>
            <Bold className="h-4 w-4" /><span>Жирный</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('italic')} title="Курсив" className={toolbarBtnClass}>
            <Italic className="h-4 w-4" /><span>Курсив</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('underline')} title="Подчёркнутый" className={toolbarBtnClass}>
            <Underline className="h-4 w-4" />
          </button>
          <div className="mx-1 h-5 w-px bg-neutral-200 dark:bg-neutral-800" />
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('formatBlock', 'H2')} title="Заголовок" className={toolbarBtnClass}>
            <Heading2 className="h-4 w-4" /><span>Заголовок</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('formatBlock', 'P')} title="Обычный текст" className={toolbarBtnClass}>
            <Type className="h-4 w-4" /><span>Текст</span>
          </button>
          <div className="mx-1 h-5 w-px bg-neutral-200 dark:bg-neutral-800" />
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('insertUnorderedList')} title="Маркированный список" className={toolbarBtnClass}>
            <List className="h-4 w-4" /><span>Список</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('insertOrderedList')} title="Нумерованный список" className={toolbarBtnClass}>
            <ListOrdered className="h-4 w-4" /><span>Нумерация</span>
          </button>
          <div className="mx-1 h-5 w-px bg-neutral-200 dark:bg-neutral-800" />
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={insertCodeBlock} title="Блок кода" className={toolbarBtnClass}>
            <Code2 className="h-4 w-4" /><span>Код</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('removeFormat')} title="Сбросить форматирование" className={toolbarBtnClass}>
            <Eraser className="h-4 w-4" />
          </button>
        </div>
      )}

      {readOnly ? (
        safeHtml ? (
          <div
            className="rich-editor-content min-h-[140px] px-4 py-3.5 text-sm leading-relaxed text-neutral-800 dark:text-neutral-200"
            dangerouslySetInnerHTML={{ __html: safeHtml }}
          />
        ) : (
          <p className="min-h-[100px] px-4 py-3.5 text-sm italic text-neutral-400 dark:text-neutral-500">
            Описание пока не заполнено
          </p>
        )
      ) : (
        <div
          ref={editorRef}
          contentEditable
          suppressContentEditableWarning
          role="textbox"
          aria-multiline="true"
          data-placeholder={placeholder}
          onInput={emitChangeFromDom}
          onBlur={handleBlur}
          onPaste={handlePaste}
          className="rich-editor-content min-h-[168px] max-h-[360px] overflow-y-auto px-4 py-3.5 text-sm leading-relaxed text-neutral-900 focus:outline-none dark:text-neutral-100"
        />
      )}
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/task/ChecklistSection.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/task/ChecklistSection.tsx
import React, { useState } from 'react';
import {
  AlertTriangle,
  Check,
  CheckCircle2,
  CheckSquare,
  Plus,
  Trash2,
} from 'lucide-react';
import type { Subtask } from '../../types';

export interface LocalChecklistDraft {
  tempId: string;
  title: string;
}

interface ChecklistSectionProps {
  /** Режим создания задачи (храним пункты локально до отправки POST /tasks) */
  isCreateMode: boolean;
  items: Subtask[];
  draftItems: LocalChecklistDraft[];
  isTaskClosedWithChecklistLock: boolean;
  canModify?: boolean;
  busy?: boolean;
  onAddItem: (title: string) => Promise<boolean | void> | boolean | void;
  onToggleItem: (item: Subtask) => Promise<void> | void;
  onDeleteItem: (itemId: number) => Promise<void> | void;
  onRemoveDraftItem: (tempId: string) => void;
}

export const ChecklistSection: React.FC<ChecklistSectionProps> = ({
  isCreateMode,
  items,
  draftItems,
  isTaskClosedWithChecklistLock,
  canModify = true,
  busy = false,
  onAddItem,
  onToggleItem,
  onDeleteItem,
  onRemoveDraftItem,
}) => {
  const [newTitle, setNewTitle] = useState('');

  const totalCount = isCreateMode ? draftItems.length : items.length;
  const completedCount = isCreateMode ? 0 : items.filter((item) => item.is_completed).length;
  const incompleteCount = totalCount - completedCount;
  const progressPercent = totalCount > 0 ? Math.round((completedCount / totalCount) * 100) : 0;

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    e.stopPropagation();
    const trimmed = newTitle.trim();
    if (!trimmed || !canModify) return;
    const ok = await onAddItem(trimmed);
    if (ok !== false) {
      setNewTitle('');
    }
  };

  return (
    <section className="rounded-2xl border border-neutral-200/80 bg-white p-5 dark:border-neutral-800 dark:bg-surface-dark">
      {/* Заголовок + счетчик */}
      <div className="mb-3 flex items-center justify-between gap-3">
        <h3 className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
          <CheckSquare className="h-4 w-4 text-neutral-500 dark:text-neutral-400" />
          Чек-лист (подзадачи)
        </h3>
        {totalCount > 0 && (
          <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
            Выполнено: {completedCount} из {totalCount} ({progressPercent}%)
          </span>
        )}
      </div>

      {/* Прогресс-бар */}
      {totalCount > 0 && (
        <div className="mb-3.5 h-2 w-full overflow-hidden rounded-full bg-neutral-100 dark:bg-neutral-800">
          <div
            className={[
              'h-full rounded-full transition-all duration-200',
              incompleteCount === 0 ? 'bg-emerald-500' : 'bg-accent dark:bg-accent-dark',
            ].join(' ')}
            style={{ width: `${progressPercent}%` }}
          />
        </div>
      )}

      {/* Наглядный баннер блокировки закрытия */}
      {totalCount > 0 && incompleteCount > 0 && (
        <div className="mb-4 flex items-start gap-2.5 rounded-xl border border-amber-200/90 bg-amber-50/90 px-3.5 py-2.5 text-xs font-medium text-amber-800 dark:border-amber-900/60 dark:bg-amber-950/35 dark:text-amber-300">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>
            Незавершённые подзадачи ({incompleteCount}) блокируют перевод задачи в статус
            «Закрыта». Отметьте все пункты выполненными для успешного закрытия.
          </span>
        </div>
      )}
      {!isCreateMode && totalCount > 0 && incompleteCount === 0 && (
        <div className="mb-4 flex items-center gap-2 rounded-xl border border-emerald-200/80 bg-emerald-50/80 px-3.5 py-2.5 text-xs font-medium text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/35 dark:text-emerald-300">
          <CheckCircle2 className="h-4 w-4 shrink-0" />
          <span>Все пункты чек-листа выполнены — перевод в статус «Закрыта» разблокирован.</span>
        </div>
      )}

      {/* Список пунктов */}
      <div className="space-y-2">
        {isCreateMode ? (
          draftItems.length === 0 ? (
            <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">
              Добавьте подзадачи, которые нужно выполнить перед закрытием задачи.
            </p>
          ) : (
            draftItems.map((draft) => (
              <div
                key={draft.tempId}
                className="flex items-center justify-between gap-3 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="flex min-w-0 items-center gap-3">
                  <span className="flex h-5 w-5 shrink-0 items-center justify-center rounded-md border border-neutral-300 bg-white dark:border-neutral-600 dark:bg-surface-darkSubtle" />
                  <span className="truncate text-sm text-neutral-800 dark:text-neutral-200">
                    {draft.title}
                  </span>
                </div>
                <button
                  type="button"
                  onClick={() => onRemoveDraftItem(draft.tempId)}
                  aria-label="Удалить пункт"
                  className="flex h-8 w-8 shrink-0 items-center justify-center rounded-lg text-neutral-400 hover:bg-red-50 hover:text-red-600 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                >
                  <Trash2 className="h-4 w-4" />
                </button>
              </div>
            ))
          )
        ) : items.length === 0 ? (
          <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">Подзадач пока нет.</p>
        ) : (
          items.map((item) => {
            const disableUncheck = item.is_completed && isTaskClosedWithChecklistLock;
            return (
              <div
                key={item.id}
                className={[
                  'flex items-center justify-between gap-3 rounded-xl border px-3.5 py-2.5 transition-colors',
                  item.is_completed
                    ? 'border-neutral-200/60 bg-neutral-50/60 dark:border-neutral-800/70 dark:bg-surface-dark/60'
                    : 'border-neutral-200/90 bg-white dark:border-neutral-700/80 dark:bg-surface-dark',
                ].join(' ')}
              >
                <button
                  type="button"
                  disabled={busy || disableUncheck || !canModify}
                  onClick={() => onToggleItem(item)}
                  title={
                    disableUncheck
                      ? 'Нельзя снять отметку у закрытой задачи'
                      : 'Отметить выполнение'
                  }
                  className="flex min-w-0 flex-1 items-center gap-3 text-left disabled:cursor-not-allowed"
                >
                  <span
                    className={[
                      'flex h-5 w-5 shrink-0 items-center justify-center rounded-md border transition-colors',
                      item.is_completed
                        ? 'border-emerald-500 bg-emerald-500 text-white'
                        : 'border-neutral-300 bg-white hover:border-accent dark:border-neutral-600 dark:bg-surface-darkSubtle',
                    ].join(' ')}
                  >
                    {item.is_completed && <Check className="h-3.5 w-3.5 stroke-[3]" />}
                  </span>
                  <div className="min-w-0">
                    <div
                      className={[
                        'truncate text-sm',
                        item.is_completed
                          ? 'text-neutral-400 line-through dark:text-neutral-500'
                          : 'font-medium text-neutral-800 dark:text-neutral-100',
                      ].join(' ')}
                    >
                      {item.title}
                    </div>
                    {item.is_completed && item.completed_by && (
                      <div className="text-[11px] text-neutral-400 dark:text-neutral-500">
                        Выполнил(а): {item.completed_by.full_name}
                      </div>
                    )}
                  </div>
                </button>
                {canModify && (
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => onDeleteItem(item.id)}
                    aria-label="Удалить подзадачу"
                    className="flex h-8 w-8 shrink-0 items-center justify-center rounded-lg text-neutral-400 transition-colors hover:bg-red-50 hover:text-red-600 disabled:opacity-40 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                  >
                    <Trash2 className="h-4 w-4" />
                  </button>
                )}
              </div>
            );
          })
        )}
      </div>

      {/* Форма добавления нового пункта */}
      {canModify && !isTaskClosedWithChecklistLock && (
        <form onSubmit={handleAdd} className="mt-3.5 flex items-center gap-2.5">
          <input
            type="text"
            value={newTitle}
            onChange={(e) => setNewTitle(e.target.value)}
            placeholder="Добавить пункт чек-листа..."
            disabled={busy}
            className="input-base h-10 flex-1 text-sm"
          />
          <button type="submit" disabled={busy || !newTitle.trim()} className="btn-secondary h-10 px-4">
            <Plus className="h-4 w-4" />
            <span>Добавить</span>
          </button>
        </form>
      )}
    </section>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/task/AttachmentsSection.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/task/AttachmentsSection.tsx
import React, { useRef, useState } from 'react';
import { AlertCircle, Download, FileText, Paperclip, Trash2, Upload } from 'lucide-react';
import type { Attachment } from '../../types';

interface AttachmentsSectionProps {
  isCreateMode: boolean;
  attachments: Attachment[];
  pendingFiles: File[];
  currentUserId: number;
  canUpload?: boolean;
  canDeleteAny: boolean;
  busy?: boolean;
  onUploadFile: (file: File) => Promise<void> | void;
  onDownloadFile: (attachment: Attachment) => Promise<void> | void;
  onDeleteAttachment: (attachmentId: number) => Promise<void> | void;
  onRemovePendingFile: (index: number) => void;
}

const BLOCKED_IMAGE_EXTENSIONS = [
  '.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg', '.ico',
  '.tiff', '.tif', '.heic', '.avif',
];

function isImageFile(file: File): boolean {
  if (file.type.toLowerCase().startsWith('image/')) {
    return true;
  }
  const lowerName = file.name.toLowerCase();
  return BLOCKED_IMAGE_EXTENSIONS.some((ext) => lowerName.endsWith(ext));
}

function formatFileSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} Б`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} КБ`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} МБ`;
}

export const AttachmentsSection: React.FC<AttachmentsSectionProps> = ({
  isCreateMode,
  attachments,
  pendingFiles,
  currentUserId,
  canUpload = true,
  canDeleteAny,
  busy = false,
  onUploadFile,
  onDownloadFile,
  onDeleteAttachment,
  onRemovePendingFile,
}) => {
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [localError, setLocalError] = useState<string | null>(null);

  const handleFileSelected = async (e: React.ChangeEvent<HTMLInputElement>) => {
    setLocalError(null);
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    // Строгий запрет загрузки изображений (галерея/превью не используются)
    if (isImageFile(file)) {
      setLocalError(
        'Загрузка изображений отключена. Прикрепляйте документы, таблицы, PDF, архивы и текстовые файлы.'
      );
      return;
    }
    await onUploadFile(file);
  };

  return (
    <section className="rounded-2xl border border-neutral-200/80 bg-white p-5 dark:border-neutral-800 dark:bg-surface-dark">
      <div className="mb-3 flex items-center justify-between gap-3">
        <h3 className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
          <Paperclip className="h-4 w-4 text-neutral-500 dark:text-neutral-400" />
          Файлы и документы
          <span className="rounded-md bg-neutral-100 px-2 py-0.5 text-xs font-semibold tabular-nums text-neutral-600 dark:bg-neutral-800 dark:text-neutral-300">
            {isCreateMode ? pendingFiles.length : attachments.length}
          </span>
        </h3>
        <input
          ref={fileInputRef}
          type="file"
          onChange={handleFileSelected}
          accept=".pdf,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.txt,.csv,.md,.zip,.rar,.7z,.json,.xml,.log"
          className="hidden"
        />
        {canUpload && (
          <button
            type="button"
            disabled={busy}
            onClick={() => fileInputRef.current?.click()}
            className="btn-secondary h-10 px-4"
          >
            <Upload className="h-4 w-4" />
            <span>Прикрепить файл</span>
          </button>
        )}
      </div>

      {localError && (
        <div className="mb-3 flex items-start gap-2 rounded-xl border border-red-200 bg-red-50 px-3.5 py-2.5 text-xs text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{localError}</span>
        </div>
      )}

      {/* Список файлов (строго без предпросмотра изображений) */}
      {isCreateMode ? (
        pendingFiles.length === 0 ? (
          <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">
            Прикреплённые файлы будут автоматически загружены после создания задачи.
          </p>
        ) : (
          <div className="space-y-2">
            {pendingFiles.map((file, idx) => (
              <div
                key={`${file.name}-${idx}`}
                className="flex items-center justify-between gap-3 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="flex min-w-0 items-center gap-3">
                  <FileText className="h-4 w-4 shrink-0 text-neutral-500 dark:text-neutral-400" />
                  <div className="min-w-0">
                    <div className="truncate text-sm font-medium text-neutral-800 dark:text-neutral-100">
                      {file.name}
                    </div>
                    <div className="text-xs text-neutral-500 dark:text-neutral-400">
                      {formatFileSize(file.size)} • Ожидает сохранения задачи
                    </div>
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => onRemovePendingFile(idx)}
                  aria-label="Убрать файл"
                  className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-neutral-400 hover:bg-red-50 hover:text-red-600 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                >
                  <Trash2 className="h-4 w-4" />
                </button>
              </div>
            ))}
          </div>
        )
      ) : attachments.length === 0 ? (
        <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">
          К задаче пока не прикреплено ни одного файла.
        </p>
      ) : (
        <div className="space-y-2">
          {attachments.map((att) => {
            const canDelete = canDeleteAny || att.uploaded_by.id === currentUserId;
            return (
              <div
                key={att.id}
                className="flex items-center justify-between gap-3 rounded-xl border border-neutral-200/80 bg-neutral-50/60 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="flex min-w-0 items-center gap-3">
                  <FileText className="h-4 w-4 shrink-0 text-neutral-500 dark:text-neutral-400" />
                  <div className="min-w-0">
                    <div
                      className="truncate text-sm font-medium text-neutral-900 dark:text-neutral-100"
                      title={att.original_filename}
                    >
                      {att.original_filename}
                    </div>
                    <div className="text-xs text-neutral-500 dark:text-neutral-400">
                      {formatFileSize(att.file_size_bytes)} • {att.uploaded_by.full_name} •{' '}
                      {new Date(att.created_at).toLocaleDateString('ru-RU')}
                    </div>
                  </div>
                </div>
                <div className="flex shrink-0 items-center gap-1.5">
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => onDownloadFile(att)}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <Download className="h-3.5 w-3.5" />
                    <span>Скачать</span>
                  </button>
                  {canDelete && (
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => onDeleteAttachment(att.id)}
                      aria-label="Удалить файл"
                      title="Удалить файл"
                      className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-400 hover:border-red-200 hover:bg-red-50 hover:text-red-600 disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                    >
                      <Trash2 className="h-4 w-4" />
                    </button>
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/task/CommentsSection.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/task/CommentsSection.tsx
import React, { useState } from 'react';
import { Check, MessageSquare, Pencil, Send, Trash2, X } from 'lucide-react';
import type { Comment } from '../../types';
import { getInitials } from '../../utils/taskHelpers';

interface CommentsSectionProps {
  comments: Comment[];
  currentUserId: number;
  isAdmin: boolean;
  busy?: boolean;
  onAddComment: (body: string) => Promise<boolean | void>;
  onUpdateComment: (commentId: number, body: string) => Promise<boolean | void>;
  onDeleteComment: (commentId: number) => Promise<void>;
}

function formatCommentTime(isoString: string): string {
  const date = new Date(isoString);
  if (Number.isNaN(date.getTime())) return isoString;
  return date.toLocaleString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export const CommentsSection: React.FC<CommentsSectionProps> = ({
  comments,
  currentUserId,
  isAdmin,
  busy = false,
  onAddComment,
  onUpdateComment,
  onDeleteComment,
}) => {
  const [newBody, setNewBody] = useState('');
  const [editingId, setEditingId] = useState<number | null>(null);
  const [editBody, setEditBody] = useState('');

  const submitNewComment = async () => {
    const trimmed = newBody.trim();
    if (!trimmed || busy) return;
    const ok = await onAddComment(trimmed);
    if (ok !== false) {
      setNewBody('');
    }
  };

  const handleSubmitNew = async (e: React.FormEvent) => {
    e.preventDefault();
    e.stopPropagation();
    await submitNewComment();
  };

  const handleKeyDownNew = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if ((e.ctrlKey || e.metaKey) && e.key === 'Enter' && newBody.trim()) {
      e.preventDefault();
      e.stopPropagation();
      void submitNewComment();
    }
  };

  const startEdit = (comment: Comment) => {
    setEditingId(comment.id);
    setEditBody(comment.body);
  };

  const handleSaveEdit = async (commentId: number) => {
    const trimmed = editBody.trim();
    if (!trimmed || busy) return;
    const ok = await onUpdateComment(commentId, trimmed);
    if (ok !== false) {
      setEditingId(null);
      setEditBody('');
    }
  };

  return (
    <section className="rounded-2xl border border-neutral-200/80 bg-white p-5 dark:border-neutral-800 dark:bg-surface-dark">
      <h3 className="mb-3 flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
        <MessageSquare className="h-4 w-4 text-neutral-500 dark:text-neutral-400" />
        Комментарии
        <span className="rounded-md bg-neutral-100 px-2 py-0.5 text-xs font-semibold tabular-nums text-neutral-600 dark:bg-neutral-800 dark:text-neutral-300">
          {comments.length}
        </span>
      </h3>

      {/* Лента сообщений */}
      <div className="mb-4 space-y-3">
        {comments.length === 0 ? (
          <p className="py-3 text-center text-xs text-neutral-400 dark:text-neutral-500">
            Комментариев пока нет. Напишите первый комментарий ниже.
          </p>
        ) : (
          comments.map((comment) => {
            const canModify = isAdmin || comment.author.id === currentUserId;
            const isEditing = editingId === comment.id;
            return (
              <div
                key={comment.id}
                className="rounded-xl border border-neutral-200/80 bg-neutral-50/70 p-3.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="mb-2 flex items-center justify-between gap-3">
                  <div className="flex items-center gap-2.5">
                    <div className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-[11px] font-semibold text-white dark:bg-neutral-200 dark:text-neutral-900">
                      {getInitials(comment.author.full_name)}
                    </div>
                    <div>
                      <span className="text-xs font-semibold text-neutral-900 dark:text-white">
                        {comment.author.full_name}
                      </span>
                      <span className="ml-2 text-[11px] text-neutral-400 dark:text-neutral-500">
                        {formatCommentTime(comment.created_at)}
                        {comment.is_edited ? ' (изменён)' : ''}
                      </span>
                    </div>
                  </div>
                  {canModify && !isEditing && (
                    <div className="flex items-center gap-1">
                      <button
                        type="button"
                        disabled={busy}
                        onClick={() => startEdit(comment)}
                        title="Редактировать"
                        className="flex h-7 w-7 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-200/70 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
                      >
                        <Pencil className="h-3.5 w-3.5" />
                      </button>
                      <button
                        type="button"
                        disabled={busy}
                        onClick={() => onDeleteComment(comment.id)}
                        title="Удалить"
                        className="flex h-7 w-7 items-center justify-center rounded-lg text-neutral-400 hover:bg-red-50 hover:text-red-600 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                      >
                        <Trash2 className="h-3.5 w-3.5" />
                      </button>
                    </div>
                  )}
                </div>
                {isEditing ? (
                  <div className="space-y-2">
                    <textarea
                      value={editBody}
                      onChange={(e) => setEditBody(e.target.value)}
                      rows={3}
                      disabled={busy}
                      className="w-full rounded-xl border border-neutral-300 bg-white px-3 py-2 text-sm text-neutral-900 focus:border-accent focus:outline-none dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100"
                    />
                    <div className="flex justify-end gap-2">
                      <button
                        type="button"
                        onClick={() => setEditingId(null)}
                        className="btn-secondary h-9 px-3 text-xs"
                      >
                        <X className="h-3.5 w-3.5" />
                        Отмена
                      </button>
                      <button
                        type="button"
                        disabled={busy || !editBody.trim()}
                        onClick={() => handleSaveEdit(comment.id)}
                        className="btn-primary h-9 px-3.5 text-xs"
                      >
                        <Check className="h-3.5 w-3.5" />
                        Сохранить
                      </button>
                    </div>
                  </div>
                ) : (
                  <p className="whitespace-pre-wrap text-sm leading-relaxed text-neutral-800 dark:text-neutral-200">
                    {comment.body}
                  </p>
                )}
              </div>
            );
          })
        )}
      </div>

      {/* Форма нового комментария */}
      <form onSubmit={handleSubmitNew} className="space-y-2.5">
        <textarea
          value={newBody}
          onChange={(e) => setNewBody(e.target.value)}
          onKeyDown={handleKeyDownNew}
          rows={3}
          disabled={busy}
          placeholder="Напишите комментарий... (Ctrl+Enter для отправки)"
          className="w-full resize-none rounded-xl border border-neutral-200 bg-white px-3.5 py-2.5 text-sm text-neutral-900 placeholder:text-neutral-400 focus:border-accent focus:outline-none focus:ring-2 focus:ring-accent/20 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100 dark:placeholder:text-neutral-500"
        />
        <div className="flex justify-end">
          <button type="submit" disabled={busy || !newBody.trim()} className="btn-primary h-10 px-5">
            <Send className="h-4 w-4" />
            <span>Отправить</span>
          </button>
        </div>
      </form>
    </section>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/task/TaskModal.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/task/TaskModal.tsx
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Calendar,
  Check,
  Clock,
  Lock,
  Save,
  Tag as TagIcon,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { kanbanApi, tagsApi, taskTypesApi, tasksApi, usersApi } from '../../api/endpoints';
import { useAuth } from '../../context/AuthContext';
import type {
  Attachment,
  Column,
  Subtask,
  Tag,
  TaskDetail,
  TaskPriority,
  TaskType,
  UserShort,
} from '../../types';
import { PRIORITY_OPTIONS, formatTaskStartDate } from '../../utils/taskHelpers';
import { AttachmentsSection } from './AttachmentsSection';
import { ChecklistSection, type LocalChecklistDraft } from './ChecklistSection';
import { CommentsSection } from './CommentsSection';
import { MarkdownEditor, stripHtmlToText } from './MarkdownEditor';

export interface TaskModalProps {
  isOpen: boolean;
  /** null — создание новой задачи; number — просмотр/редактирование существующей */
  taskId: number | null;
  /** Предвыбранная колонка при создании задачи с канбан-доски */
  defaultStatusId?: number;
  onClose: () => void;
  /** Вызывается после создания/изменения/удаления задачи для обновления списков и доски */
  onSaved: () => void;
}

function getTodayIsoDate(): string {
  const now = new Date();
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, '0');
  const d = String(now.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export const TaskModal: React.FC<TaskModalProps> = ({
  isOpen,
  taskId,
  defaultStatusId,
  onClose,
  onSaved,
}) => {
  const { user, isAdmin, isManager, hasPermission } = useAuth();
  const isCreateMode = taskId === null;

  // Права текущего пользователя
  const canEditFields = isCreateMode ? hasPermission('task:create') : hasPermission('task:edit');
  const canAssignOthers = isAdmin || isManager;
  const canCloseTask = hasPermission('task:close');
  const canReopenTask = hasPermission('task:reopen');
  const canDeleteTask = !isCreateMode && hasPermission('task:delete');

  // Справочники
  const [users, setUsers] = useState<UserShort[]>([]);
  const [taskTypes, setTaskTypes] = useState<TaskType[]>([]);
  const [columns, setColumns] = useState<Column[]>([]);
  const [tags, setTags] = useState<Tag[]>([]);

  // Данные существующей задачи
  const [task, setTask] = useState<TaskDetail | null>(null);

  // Поля формы
  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [authorId, setAuthorId] = useState<number>(user?.id ?? 0);
  const [assigneeId, setAssigneeId] = useState<number>(user?.id ?? 0);
  const [priority, setPriority] = useState<TaskPriority>('medium');
  const [taskTypeId, setTaskTypeId] = useState<number>(0);
  const [statusId, setStatusId] = useState<number>(0);
  const [deadline, setDeadline] = useState<string>(getTodayIsoDate());
  const [selectedTagIds, setSelectedTagIds] = useState<number[]>([]);

  // Черновики чек-листа и файлов для режима создания новой задачи
  const [draftChecklist, setDraftChecklist] = useState<LocalChecklistDraft[]>([]);
  const [pendingFiles, setPendingFiles] = useState<File[]>([]);

  // Состояния UI
  const [isLoading, setIsLoading] = useState(false);
  const [isSaving, setIsSaving] = useState(false);
  const [subBusy, setSubBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // Закрытие по Escape
  useEffect(() => {
    if (!isOpen) return;
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && !isSaving) {
        onClose();
      }
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [isOpen, isSaving, onClose]);

  const applyTaskToForm = useCallback((detail: TaskDetail) => {
    setTask(detail);
    setTitle(detail.title);
    setDescription(detail.description);
    setAuthorId(detail.author.id);
    setAssigneeId(detail.assignee.id);
    setPriority(detail.priority);
    setTaskTypeId(detail.task_type.id);
    setStatusId(detail.status.id);
    setDeadline(detail.deadline);
    setSelectedTagIds(detail.tags.map((t) => t.id));
  }, []);

  // Загрузка справочников и карточки задачи при открытии
  useEffect(() => {
    if (!isOpen) return;
    let active = true;
    setIsLoading(true);
    setError(null);
    setDraftChecklist([]);
    setPendingFiles([]);
    (async () => {
      try {
        const [usersData, typesData, colsData, tagsData] = await Promise.all([
          usersApi.getDirectory(),
          taskTypesApi.list(isCreateMode),
          kanbanApi.listColumns(),
          tagsApi.list(),
        ]);
        if (!active) return;
        setUsers(usersData);
        setTaskTypes(typesData);
        setColumns(colsData);
        setTags(tagsData);

        if (taskId !== null) {
          const detail = await tasksApi.getById(taskId);
          if (!active) return;
          applyTaskToForm(detail);
        } else {
          setTask(null);
          setTitle('');
          setDescription('');
          setAuthorId(user?.id ?? usersData[0]?.id ?? 0);
          setAssigneeId(user?.id ?? usersData[0]?.id ?? 0);
          setPriority('medium');
          setTaskTypeId(typesData[0]?.id ?? 0);
          const defaultCol =
            colsData.find((c) => c.id === defaultStatusId) ||
            colsData.find((c) => c.code === 'new') ||
            colsData[0];
          setStatusId(defaultCol?.id ?? 0);
          setDeadline(getTodayIsoDate());
          setSelectedTagIds([]);
        }
      } catch (err) {
        if (active) {
          setError(extractApiErrorMessage(err, 'Не удалось загрузить данные задачи.'));
        }
      } finally {
        if (active) setIsLoading(false);
      }
    })();
    return () => {
      active = false;
    };
  }, [isOpen, taskId, isCreateMode, defaultStatusId, user?.id, applyTaskToForm]);

  // Вычисляем блокирующие условия для статусов
  const incompleteChecklistCount = useMemo(() => {
    if (isCreateMode) return draftChecklist.length;
    if (!task) return 0;
    return task.checklist_items.filter((i) => !i.is_completed).length;
  }, [isCreateMode, draftChecklist.length, task]);

  const isCurrentlyClosed = Boolean(task?.status.is_closed);
  const isOwnTask = Boolean(task && user && task.assignee.id === user.id);
  const isTaskAuthor = Boolean(task && user && task.author.id === user.id);
  const canChangeStatus = isCreateMode
    ? canEditFields
    : isAdmin || isManager
      ? !isCurrentlyClosed || canReopenTask
      : isOwnTask && !isCurrentlyClosed;
  const isStatusSelectLocked = !isCreateMode && !canChangeStatus;
  const canModifyChecklist = isCreateMode
    ? canEditFields
    : isAdmin || isManager || canEditFields || (isOwnTask && !isCurrentlyClosed);
  const canUploadAttachments = isCreateMode
    ? canEditFields
    : isAdmin || isManager || canEditFields || ((isOwnTask || isTaskAuthor) && !isCurrentlyClosed);

  const isStatusOptionDisabled = (col: Column): { disabled: boolean; reason?: string } => {
    // Текущий статус задачи всегда разрешён как выбранное значение
    if (task && col.id === task.status.id) {
      return { disabled: false };
    }
    if (col.is_closed && !canCloseTask) {
      return { disabled: true, reason: 'Нет права закрытия' };
    }
    if (col.requires_completed_checklist && incompleteChecklistCount > 0) {
      return { disabled: true, reason: `Не выполнено подзадач: ${incompleteChecklistCount}` };
    }
    return { disabled: false };
  };

  // =========================================================================
  // Сохранение и удаление задачи
  // =========================================================================
  const handleSave = async () => {
    setError(null);

    if (canEditFields) {
      if (!title.trim()) {
        setError('Введите заголовок задачи.');
        return;
      }
      if (!stripHtmlToText(description).trim()) {
        setError('Заполните описание задачи.');
        return;
      }
      if (!assigneeId || !taskTypeId || !deadline) {
        setError('Заполните обязательные поля: исполнитель, тип задачи и дедлайн.');
        return;
      }
    }

    // Фронтенд-проверка блокирующего чек-листа перед отправкой
    const selectedCol = columns.find((c) => c.id === statusId);
    if (
      selectedCol &&
      (!task || selectedCol.id !== task.status.id) &&
      selectedCol.requires_completed_checklist &&
      incompleteChecklistCount > 0
    ) {
      setError(
        `Невозможно перевести задачу в статус «${selectedCol.name}»: выполните все пункты чек-листа (осталось ${incompleteChecklistCount}).`
      );
      return;
    }

    setIsSaving(true);
    try {
      if (isCreateMode) {
        const created = await tasksApi.create({
          title: title.trim(),
          description: description.trim(),
          author_id: authorId || undefined,
          assignee_id: canAssignOthers ? assigneeId : (user?.id ?? assigneeId),
          priority,
          task_type_id: taskTypeId,
          status_id: statusId || undefined,
          deadline,
          tag_ids: selectedTagIds,
          checklist_items: draftChecklist.map((d) => d.title),
        });
        // Загружаем прикреплённые файлы, если пользователь добавил их до создания
        for (const file of pendingFiles) {
          await tasksApi.uploadAttachment(created.id, file);
        }
        onSaved();
        onClose();
      } else if (task) {
        if (canEditFields) {
          const updated = await tasksApi.update(task.id, {
            title: title.trim(),
            description: description.trim(),
            author_id: authorId,
            assignee_id: assigneeId,
            priority,
            task_type_id: taskTypeId,
            status_id: statusId,
            deadline,
            tag_ids: selectedTagIds,
          });
          applyTaskToForm(updated);
          onSaved();
          onClose();
        } else if (statusId !== task.status.id) {
          // У пользователя нет права task:edit, но он может сменить статус
          const updated = await tasksApi.update(task.id, { status_id: statusId });
          applyTaskToForm(updated);
          onSaved();
          onClose();
        } else {
          onClose();
        }
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить задачу.'));
    } finally {
      setIsSaving(false);
    }
  };

  const handleDeleteTask = async () => {
    if (!task || !canDeleteTask) return;
    if (!window.confirm(`Удалить задачу «${task.title}» безвозвратно?`)) return;
    setIsSaving(true);
    setError(null);
    try {
      await tasksApi.delete(task.id);
      onSaved();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить задачу.'));
      setIsSaving(false);
    }
  };

  // =========================================================================
  // Обработчики чек-листа, файлов и комментариев
  // =========================================================================
  const handleAddChecklist = async (itemTitle: string): Promise<boolean> => {
    setError(null);
    if (isCreateMode) {
      setDraftChecklist((prev) => [
        ...prev,
        { tempId: `${Date.now()}-${Math.random()}`, title: itemTitle },
      ]);
      return true;
    }
    if (!task) return false;
    setSubBusy(true);
    try {
      const created = await tasksApi.addSubtask(task.id, { title: itemTitle });
      setTask((prev) =>
        prev
          ? {
              ...prev,
              checklist_items: [...prev.checklist_items, created],
              checklist_total: prev.checklist_total + 1,
            }
          : prev
      );
      onSaved();
      return true;
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось добавить подзадачу.'));
      return false;
    } finally {
      setSubBusy(false);
    }
  };

  const handleToggleChecklist = async (item: Subtask) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      const updated = await tasksApi.updateSubtask(task.id, item.id, {
        is_completed: !item.is_completed,
      });
      setTask((prev) => {
        if (!prev) return prev;
        const nextItems = prev.checklist_items.map((i) => (i.id === item.id ? updated : i));
        return {
          ...prev,
          checklist_items: nextItems,
          checklist_completed: nextItems.filter((i) => i.is_completed).length,
        };
      });
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить подзадачу.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleDeleteChecklist = async (itemId: number) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      await tasksApi.deleteSubtask(task.id, itemId);
      setTask((prev) => {
        if (!prev) return prev;
        const nextItems = prev.checklist_items.filter((i) => i.id !== itemId);
        return {
          ...prev,
          checklist_items: nextItems,
          checklist_total: nextItems.length,
          checklist_completed: nextItems.filter((i) => i.is_completed).length,
        };
      });
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить подзадачу.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleUploadFile = async (file: File) => {
    setError(null);
    if (isCreateMode) {
      setPendingFiles((prev) => [...prev, file]);
      return;
    }
    if (!task) return;
    setSubBusy(true);
    try {
      const uploaded = await tasksApi.uploadAttachment(task.id, file);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              attachments: [uploaded, ...prev.attachments],
              attachments_count: prev.attachments_count + 1,
            }
          : prev
      );
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить файл.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleDownloadFile = async (attachment: Attachment) => {
    if (!task) return;
    setError(null);
    try {
      await tasksApi.downloadAttachment(task.id, attachment.id, attachment.original_filename);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось скачать файл.'));
    }
  };

  const handleDeleteAttachment = async (attachmentId: number) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      await tasksApi.deleteAttachment(task.id, attachmentId);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              attachments: prev.attachments.filter((a) => a.id !== attachmentId),
              attachments_count: Math.max(0, prev.attachments_count - 1),
            }
          : prev
      );
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить файл.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleAddComment = async (body: string): Promise<boolean> => {
    if (!task) return false;
    setError(null);
    setSubBusy(true);
    try {
      const created = await tasksApi.addComment(task.id, body);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              comments: [...prev.comments, created],
              comments_count: prev.comments_count + 1,
            }
          : prev
      );
      onSaved();
      return true;
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось добавить комментарий.'));
      return false;
    } finally {
      setSubBusy(false);
    }
  };

  const handleUpdateComment = async (commentId: number, body: string): Promise<boolean> => {
    if (!task) return false;
    setError(null);
    setSubBusy(true);
    try {
      const updated = await tasksApi.updateComment(task.id, commentId, body);
      setTask((prev) =>
        prev
          ? { ...prev, comments: prev.comments.map((c) => (c.id === commentId ? updated : c)) }
          : prev
      );
      return true;
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить комментарий.'));
      return false;
    } finally {
      setSubBusy(false);
    }
  };

  const handleDeleteComment = async (commentId: number) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      await tasksApi.deleteComment(task.id, commentId);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              comments: prev.comments.filter((c) => c.id !== commentId),
              comments_count: Math.max(0, prev.comments_count - 1),
            }
          : prev
      );
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить комментарий.'));
    } finally {
      setSubBusy(false);
    }
  };

  const toggleTag = (tagId: number) => {
    if (!canEditFields) return;
    setSelectedTagIds((prev) =>
      prev.includes(tagId) ? prev.filter((id) => id !== tagId) : [...prev, tagId]
    );
  };

  if (!isOpen) return null;

  const canSaveAnything =
    isCreateMode ||
    canEditFields ||
    (!isStatusSelectLocked && task && statusId !== task.status.id);

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => {
        if (!isSaving) onClose();
      }}
    >
      <div
        onClick={(e) => e.stopPropagation()}
        className="flex h-[90vh] w-full max-w-6xl flex-col overflow-hidden rounded-2xl border border-neutral-200 bg-surface-lightMuted shadow-macos-lg dark:border-neutral-800 dark:bg-surface-darkMuted"
      >
        {/* Шапка модального окна */}
        <header className="flex items-center justify-between gap-4 border-b border-neutral-200/80 bg-white px-7 py-4 dark:border-neutral-800 dark:bg-surface-dark">
          <div className="flex min-w-0 items-center gap-3">
            <h2 className="truncate text-base font-semibold tracking-wide text-neutral-900 dark:text-white">
              {isCreateMode ? 'НОВАЯ ЗАДАЧА' : `ЗАДАЧА #${task?.id ?? taskId}`}
            </h2>
            {!isCreateMode && !canEditFields && (
              <span className="inline-flex items-center gap-1.5 rounded-md bg-neutral-100 px-2.5 py-1 text-[11px] font-medium text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400">
                <Lock className="h-3 w-3" />
                Редактирование параметров ограничено правами
              </span>
            )}
          </div>
          <div className="flex items-center gap-2.5">
            {canDeleteTask && (
              <button
                type="button"
                disabled={isSaving}
                onClick={handleDeleteTask}
                className="btn-secondary h-10 border-red-200 px-3.5 text-red-600 hover:bg-red-50 dark:border-red-900/60 dark:text-red-400 dark:hover:bg-red-950/40"
              >
                <Trash2 className="h-4 w-4" />
                <span>Удалить</span>
              </button>
            )}
            <button
              type="button"
              onClick={onClose}
              disabled={isSaving}
              aria-label="Закрыть"
              className="flex h-10 w-10 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
            >
              <X className="h-5 w-5" />
            </button>
          </div>
        </header>

        {/* Основная двухколоночная область */}
        {isLoading ? (
          <div className="flex flex-1 items-center justify-center">
            <div className="text-sm text-neutral-500 dark:text-neutral-400">Загрузка задачи...</div>
          </div>
        ) : (
          <div className="grid min-h-0 flex-1 grid-cols-[1fr_340px] divide-x divide-neutral-200/80 dark:divide-neutral-800">
            {/* Левая колонка: Заголовок, Markdown-описание, Чек-лист, Файлы, Комментарии */}
            <div className="space-y-5 overflow-y-auto px-7 py-6">
              {error && (
                <div className="flex items-start gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
                  <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
                  <span>{error}</span>
                </div>
              )}

              {/* Заголовок */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-title-input"
                    className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400"
                  >
                    Заголовок задачи
                  </label>
                  {!canEditFields && (
                    <span className="inline-flex items-center gap-1 text-xs text-neutral-400">
                      <Lock className="h-3 w-3" />
                      Заблокировано
                    </span>
                  )}
                </div>
                <input
                  id="task-title-input"
                  type="text"
                  value={title}
                  onChange={(e) => setTitle(e.target.value)}
                  disabled={!canEditFields || isSaving}
                  placeholder="Кратко и понятно сформулируйте задачу..."
                  className="input-base h-12 text-base font-semibold"
                />
              </div>

              {/* Гибридный редактор Markdown */}
              <MarkdownEditor
                value={description}
                onChange={setDescription}
                readOnly={!canEditFields || isSaving}
              />

              {/* Блок чек-листа (подзадач) */}
              <ChecklistSection
                isCreateMode={isCreateMode}
                items={task?.checklist_items ?? []}
                draftItems={draftChecklist}
                isTaskClosedWithChecklistLock={Boolean(task?.status.requires_completed_checklist)}
                canModify={canModifyChecklist}
                busy={subBusy || isSaving}
                onAddItem={handleAddChecklist}
                onToggleItem={handleToggleChecklist}
                onDeleteItem={handleDeleteChecklist}
                onRemoveDraftItem={(tempId) =>
                  setDraftChecklist((prev) => prev.filter((i) => i.tempId !== tempId))
                }
              />

              {/* Блок вложений (без изображений) */}
              <AttachmentsSection
                isCreateMode={isCreateMode}
                attachments={task?.attachments ?? []}
                pendingFiles={pendingFiles}
                currentUserId={user?.id ?? 0}
                canUpload={canUploadAttachments}
                canDeleteAny={isAdmin || hasPermission('task:edit')}
                busy={subBusy || isSaving}
                onUploadFile={handleUploadFile}
                onDownloadFile={handleDownloadFile}
                onDeleteAttachment={handleDeleteAttachment}
                onRemovePendingFile={(index) =>
                  setPendingFiles((prev) => prev.filter((_, i) => i !== index))
                }
              />

              {/* Лента комментариев (для существующих задач) */}
              {!isCreateMode && task && (
                <CommentsSection
                  comments={task.comments}
                  currentUserId={user?.id ?? 0}
                  isAdmin={isAdmin}
                  busy={subBusy || isSaving}
                  onAddComment={handleAddComment}
                  onUpdateComment={handleUpdateComment}
                  onDeleteComment={handleDeleteComment}
                />
              )}
            </div>

            {/* Правая колонка: Панель полей задачи с визуальной блокировкой по RBAC */}
            <aside className="space-y-4 overflow-y-auto bg-white px-6 py-6 dark:bg-surface-dark">
              <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                Параметры задачи
              </div>

              {/* Статус */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-status-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Статус
                  </label>
                  {(isStatusSelectLocked || !canCloseTask) && (
                    <span
                      title={
                        isStatusSelectLocked
                          ? !isOwnTask && !isAdmin && !isManager
                            ? 'Изменять статус может только исполнитель задачи или руководитель'
                            : 'Нельзя изменять статус закрытой задачи'
                          : 'Закрывающие статусы недоступны по вашим правам'
                      }
                      className="inline-flex items-center gap-1 text-[11px] font-medium text-neutral-400"
                    >
                      <Lock className="h-3 w-3" />
                      {isStatusSelectLocked ? 'Заблокировано' : 'Закрытие ограничено'}
                    </span>
                  )}
                </div>
                <select
                  id="task-status-select"
                  value={statusId}
                  disabled={isStatusSelectLocked || isSaving}
                  onChange={(e) => setStatusId(Number(e.target.value))}
                  className="input-base"
                >
                  {columns.map((col) => {
                    const check = isStatusOptionDisabled(col);
                    return (
                      <option key={col.id} value={col.id} disabled={check.disabled}>
                        {col.name}
                        {check.disabled && check.reason ? ` — 🔒 ${check.reason}` : ''}
                      </option>
                    );
                  })}
                </select>
                {incompleteChecklistCount > 0 && (
                  <p className="mt-1.5 text-[11px] text-amber-600 dark:text-amber-400">
                    Статус «Закрыта» заблокирован до выполнения всех подзадач ({incompleteChecklistCount}).
                  </p>
                )}
              </div>

              {/* Тип задачи */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-type-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Тип задачи
                  </label>
                  {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                </div>
                <select
                  id="task-type-select"
                  value={taskTypeId}
                  disabled={!canEditFields || isSaving}
                  onChange={(e) => setTaskTypeId(Number(e.target.value))}
                  className="input-base"
                >
                  {taskTypes.map((tt) => (
                    <option key={tt.id} value={tt.id}>
                      {tt.name}
                    </option>
                  ))}
                </select>
              </div>

              {/* Приоритет */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-priority-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Приоритет
                  </label>
                  {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                </div>
                <select
                  id="task-priority-select"
                  value={priority}
                  disabled={!canEditFields || isSaving}
                  onChange={(e) => setPriority(e.target.value as TaskPriority)}
                  className="input-base"
                >
                  {PRIORITY_OPTIONS.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>

              {/* Исполнитель */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-assignee-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Исполнитель
                  </label>
                  {(!canEditFields || !canAssignOthers) && (
                    <span
                      title={
                        !canAssignOthers
                          ? 'Обычный пользователь может назначить задачу только себе'
                          : 'Заблокировано'
                      }
                      className="inline-flex items-center gap-1 text-[11px] font-medium text-neutral-400"
                    >
                      <Lock className="h-3 w-3" />
                      {!canAssignOthers && isCreateMode ? 'Только себе' : ''}
                    </span>
                  )}
                </div>
                <select
                  id="task-assignee-select"
                  value={canAssignOthers || !isCreateMode ? assigneeId : (user?.id ?? assigneeId)}
                  disabled={!canEditFields || !canAssignOthers || isSaving}
                  onChange={(e) => setAssigneeId(Number(e.target.value))}
                  className="input-base"
                >
                  {(canAssignOthers || !isCreateMode
                    ? users
                    : user
                      ? [{ id: user.id, full_name: user.full_name }]
                      : []
                  ).map((u) => (
                    <option key={u.id} value={u.id}>
                      {u.full_name}
                    </option>
                  ))}
                </select>
              </div>

              {/* От кого задача (автор) */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-author-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    От кого задача
                  </label>
                  {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                </div>
                <select
                  id="task-author-select"
                  value={authorId}
                  disabled={!canEditFields || isSaving}
                  onChange={(e) => setAuthorId(Number(e.target.value))}
                  className="input-base"
                >
                  {users.map((u) => (
                    <option key={u.id} value={u.id}>
                      {u.full_name}
                    </option>
                  ))}
                </select>
              </div>

              {/* Дата начала (= дата создания, только чтение) */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <span className="text-sm font-medium text-neutral-700 dark:text-neutral-300">
                    Дата начала
                  </span>
                  <span className="inline-flex items-center gap-1 text-[11px] text-neutral-400">
                    <Lock className="h-3 w-3" />
                    Дата создания
                  </span>
                </div>
                <div className="flex h-11 items-center gap-2.5 rounded-xl border border-neutral-200/80 bg-neutral-100/80 px-3.5 text-sm text-neutral-600 dark:border-neutral-800 dark:bg-neutral-800/60 dark:text-neutral-400">
                  <Clock className="h-4 w-4 shrink-0" />
                  <span className="tabular-nums">
                    {task ? formatTaskStartDate(task) : `${new Date().toLocaleDateString('ru-RU')} (авто)`}
                  </span>
                </div>
              </div>

              {/* Дедлайн */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-deadline-input"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Дедлайн
                  </label>
                  {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                </div>
                <div className="relative">
                  <Calendar className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
                  <input
                    id="task-deadline-input"
                    type="date"
                    value={deadline}
                    disabled={!canEditFields || isSaving}
                    onChange={(e) => setDeadline(e.target.value)}
                    className="input-base pl-10 tabular-nums"
                  />
                </div>
              </div>

              {/* Теги */}
              {tags.length > 0 && (
                <div>
                  <div className="mb-2 flex items-center justify-between">
                    <span className="inline-flex items-center gap-1.5 text-sm font-medium text-neutral-700 dark:text-neutral-300">
                      <TagIcon className="h-3.5 w-3.5" />
                      Теги
                    </span>
                    {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {tags.map((tag) => {
                      const active = selectedTagIds.includes(tag.id);
                      return (
                        <button
                          key={tag.id}
                          type="button"
                          disabled={!canEditFields || isSaving}
                          onClick={() => toggleTag(tag.id)}
                          className={[
                            'inline-flex h-8 items-center gap-1.5 rounded-lg border px-2.5 text-xs font-medium transition-colors disabled:cursor-not-allowed',
                            active
                              ? 'border-neutral-900 bg-neutral-900 text-white dark:border-white dark:bg-white dark:text-neutral-900'
                              : 'border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300',
                          ].join(' ')}
                        >
                          <span
                            className="h-2 w-2 rounded-full"
                            style={{ backgroundColor: tag.color_hex }}
                          />
                          <span>#{tag.name}</span>
                          {active && <Check className="h-3 w-3" />}
                        </button>
                      );
                    })}
                  </div>
                </div>
              )}
            </aside>
          </div>
        )}

        {/* Подвал модального окна */}
        <footer className="flex items-center justify-between border-t border-neutral-200/80 bg-white px-7 py-4 dark:border-neutral-800 dark:bg-surface-dark">
          <div className="text-xs text-neutral-400 dark:text-neutral-500">
            {task?.closed_at && task.closed_by
              ? `Закрыта: ${new Date(task.closed_at).toLocaleDateString('ru-RU')} (${task.closed_by.full_name})`
              : 'Все изменения сохраняются напрямую в базе данных'}
          </div>
          <div className="flex items-center gap-3">
            <button
              type="button"
              onClick={onClose}
              disabled={isSaving}
              className="btn-secondary min-w-[110px]"
            >
              Закрыть
            </button>
            {canSaveAnything && (
              <button
                type="button"
                onClick={handleSave}
                disabled={isSaving || isLoading}
                className="btn-primary min-w-[175px]"
              >
                <Save className="h-4 w-4" />
                <span>
                  {isSaving ? 'Сохранение...' : isCreateMode ? 'Создать задачу' : 'Сохранить изменения'}
                </span>
              </button>
            )}
          </div>
        </footer>
      </div>
    </div>
  );
};
EOF

# =============================================================================
# ЧАСТЬ 7 из 7: Frontend (Calendar, Analytics, Admin, Settings, Login, App)
# + сборка, запуск Docker Compose, миграции и seed
# =============================================================================
log "Запись финальных экранов Frontend (Calendar, Analytics, Admin, Settings, Login, App)..."

# -----------------------------------------------------------------------------
# frontend/src/pages/CalendarPage.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/pages/CalendarPage.tsx
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Calendar as CalendarIcon,
  ChevronLeft,
  ChevronRight,
  Plus,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { calendarApi } from '../api/endpoints';
import { useAuth } from '../context/AuthContext';
import type { CalendarTask } from '../types';
import { PRIORITY_CONFIG, getInitials } from '../utils/taskHelpers';

export interface CalendarPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

type CalendarViewMode = 'month' | 'week' | 'day';

const WEEKDAY_LABELS = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
const MONTH_NAMES = [
  'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь',
  'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь',
];

function toIsoDate(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, '0');
  const d = String(date.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function addDays(date: Date, days: number): Date {
  const copy = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  copy.setDate(copy.getDate() + days);
  return copy;
}

function startOfWeekMonday(date: Date): Date {
  const copy = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const dayOfWeek = (copy.getDay() + 6) % 7; // Пн = 0 ... Вс = 6
  copy.setDate(copy.getDate() - dayOfWeek);
  return copy;
}

function getMonthGridDays(anchor: Date): Date[] {
  const firstOfMonth = new Date(anchor.getFullYear(), anchor.getMonth(), 1);
  const gridStart = startOfWeekMonday(firstOfMonth);
  const days: Date[] = [];
  for (let i = 0; i < 42; i += 1) {
    days.push(addDays(gridStart, i));
  }
  return days;
}

function getWeekDays(anchor: Date): Date[] {
  const monday = startOfWeekMonday(anchor);
  return Array.from({ length: 7 }, (_, i) => addDays(monday, i));
}

export const CalendarPage: React.FC<CalendarPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { hasPermission } = useAuth();
  const canEditDeadline = hasPermission('task:edit');
  const canCreateTask = hasPermission('task:create');

  const [viewMode, setViewMode] = useState<CalendarViewMode>('month');
  const [anchorDate, setAnchorDate] = useState<Date>(() => {
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate());
  });
  const [includeClosed, setIncludeClosed] = useState(true);
  const [tasks, setTasks] = useState<CalendarTask[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  // Drag-and-drop состояние
  const [draggingTaskId, setDraggingTaskId] = useState<number | null>(null);
  const [dragOverIsoDate, setDragOverIsoDate] = useState<string | null>(null);

  const todayIso = useMemo(() => toIsoDate(new Date()), []);

  // Вычисляем видимые дни и диапазон запроса к API
  const visibleDays = useMemo<Date[]>(() => {
    if (viewMode === 'month') return getMonthGridDays(anchorDate);
    // В режимах "Неделя" и "День" показываем 7 дней текущей недели
    return getWeekDays(anchorDate);
  }, [viewMode, anchorDate]);

  const dateFrom = toIsoDate(visibleDays[0]);
  const dateTo = toIsoDate(visibleDays[visibleDays.length - 1]);

  const loadCalendar = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const data = await calendarApi.getTasks({
        date_from: dateFrom,
        date_to: dateTo,
        include_closed: includeClosed,
      });
      setTasks(data);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить задачи для календаря.'));
    } finally {
      setIsLoading(false);
    }
  }, [dateFrom, dateTo, includeClosed]);

  useEffect(() => {
    loadCalendar();
  }, [loadCalendar, refreshKey]);

  // Группировка задач строго по дате дедлайна (YYYY-MM-DD)
  const tasksByDate = useMemo(() => {
    const map = new Map<string, CalendarTask[]>();
    for (const task of tasks) {
      const list = map.get(task.deadline) ?? [];
      list.push(task);
      map.set(task.deadline, list);
    }
    return map;
  }, [tasks]);

  // Навигация по периодам
  const handlePrev = () => {
    setAnchorDate((prev) => {
      if (viewMode === 'month') {
        return new Date(prev.getFullYear(), prev.getMonth() - 1, 1);
      }
      if (viewMode === 'week') {
        return addDays(prev, -7);
      }
      return addDays(prev, -1);
    });
  };

  const handleNext = () => {
    setAnchorDate((prev) => {
      if (viewMode === 'month') {
        return new Date(prev.getFullYear(), prev.getMonth() + 1, 1);
      }
      if (viewMode === 'week') {
        return addDays(prev, 7);
      }
      return addDays(prev, 1);
    });
  };

  const handleToday = () => {
    const now = new Date();
    setAnchorDate(new Date(now.getFullYear(), now.getMonth(), now.getDate()));
  };

  const periodTitle = useMemo(() => {
    if (viewMode === 'month') {
      return `${MONTH_NAMES[anchorDate.getMonth()]} ${anchorDate.getFullYear()}`;
    }
    if (viewMode === 'week') {
      const first = visibleDays[0];
      const last = visibleDays[6];
      return `${first.toLocaleDateString('ru-RU', { day: '2-digit', month: 'short' })} — ${last.toLocaleDateString('ru-RU', { day: '2-digit', month: 'short', year: 'numeric' })}`;
    }
    return anchorDate.toLocaleDateString('ru-RU', {
      weekday: 'long',
      day: 'numeric',
      month: 'long',
      year: 'numeric',
    });
  }, [viewMode, anchorDate, visibleDays]);

  // =========================================================================
  // Drag-and-drop переноса дедлайна задачи на другую дату
  // =========================================================================
  const handleDragStart = (e: React.DragEvent, task: CalendarTask) => {
    if (!canEditDeadline) {
      e.preventDefault();
      return;
    }
    e.dataTransfer.effectAllowed = 'move';
    e.dataTransfer.setData('text/plain', String(task.id));
    setDraggingTaskId(task.id);
    setError(null);
  };

  const handleDragEnd = () => {
    setDraggingTaskId(null);
    setDragOverIsoDate(null);
  };

  const handleDragOverDate = (e: React.DragEvent, isoDate: string) => {
    if (!canEditDeadline || draggingTaskId === null) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = 'move';
    if (dragOverIsoDate !== isoDate) {
      setDragOverIsoDate(isoDate);
    }
  };

  const handleDropOnDate = async (e: React.DragEvent, targetIsoDate: string) => {
    e.preventDefault();
    const taskId = draggingTaskId;
    handleDragEnd();
    if (!canEditDeadline || taskId === null) return;
    const task = tasks.find((t) => t.id === taskId);
    if (!task || task.deadline === targetIsoDate) return;

    const previousTasks = tasks;
    setTasks((prev) =>
      prev.map((t) =>
        t.id === taskId
          ? {
              ...t,
              deadline: targetIsoDate,
              is_overdue: !t.status.is_closed && targetIsoDate < todayIso,
            }
          : t
      )
    );
    try {
      const updated = await calendarApi.quickUpdateDeadline(taskId, targetIsoDate);
      setTasks((prev) => prev.map((t) => (t.id === taskId ? updated : t)));
    } catch (err) {
      setTasks(previousTasks);
      setError(extractApiErrorMessage(err, 'Не удалось перенести дату дедлайна задачи.'));
    }
  };

  const selectedDayIso = toIsoDate(anchorDate);
  const selectedDayTasks = tasksByDate.get(selectedDayIso) ?? [];

  return (
    <div className="flex min-h-full flex-col space-y-5 pb-6">
      {/* Заголовок и кнопки */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Календарь дедлайнов
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Задачи отображаются строго по дате дедлайна.{' '}
            {canEditDeadline
              ? 'Перетащите задачу на другой день для быстрого переноса срока.'
              : 'Перенос сроков доступен пользователям с правом редактирования задач'}
          </p>
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      {/* Панель управления: Навигация + Переключатель Месяц / Неделя / День */}
      <div className="card-surface flex flex-wrap items-center justify-between gap-4 px-5 py-3.5">
        <div className="flex items-center gap-2.5">
          <button type="button" onClick={handleToday} className="btn-secondary h-10 px-4">
            Сегодня
          </button>
          <div className="flex items-center gap-1">
            <button
              type="button"
              onClick={handlePrev}
              aria-label="Предыдущий период"
              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
            >
              <ChevronLeft className="h-5 w-5" />
            </button>
            <button
              type="button"
              onClick={handleNext}
              aria-label="Следующий период"
              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
            >
              <ChevronRight className="h-5 w-5" />
            </button>
          </div>
          <h2 className="ml-2 text-lg font-semibold capitalize text-neutral-900 dark:text-white">
            {periodTitle}
          </h2>
        </div>
        <div className="flex items-center gap-4">
          <label className="flex h-10 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-3.5 text-sm font-medium text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
            <input
              type="checkbox"
              checked={includeClosed}
              onChange={(e) => setIncludeClosed(e.target.checked)}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Показывать закрытые</span>
          </label>
          {/* Сегментированный переключатель Месяц / Неделя / День */}
          <div className="flex items-center gap-1 rounded-xl bg-surface-lightMuted p-1 dark:bg-surface-darkSubtle">
            {(
              [
                { key: 'month', label: 'Месяц' },
                { key: 'week', label: 'Неделя' },
                { key: 'day', label: 'День' },
              ] as const
            ).map((item) => (
              <button
                key={item.key}
                type="button"
                onClick={() => setViewMode(item.key)}
                className={[
                  'h-9 rounded-lg px-4 text-sm font-medium transition-colors',
                  viewMode === item.key
                    ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                    : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                ].join(' ')}
              >
                {item.label}
              </button>
            ))}
          </div>
        </div>
      </div>

      {error && (
        <div className="flex items-center justify-between gap-3 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <div className="flex items-center gap-2.5">
            <AlertCircle className="h-5 w-5 shrink-0" />
            <span>{error}</span>
          </div>
          <button
            type="button"
            onClick={() => setError(null)}
            className="flex h-8 w-8 items-center justify-center rounded-lg hover:bg-red-100 dark:hover:bg-red-900/50"
          >
            <X className="h-4 w-4" />
          </button>
        </div>
      )}

      {/* Основная сетка календаря */}
      {isLoading ? (
        <div className="card-surface flex flex-1 items-center justify-center py-24 text-sm text-neutral-500 dark:text-neutral-400">
          Загрузка календаря...
        </div>
      ) : viewMode === 'month' ? (
        <div className="card-surface overflow-x-auto">
          <div className="flex min-w-[840px] flex-col">
          <div className="grid grid-cols-7 border-b border-neutral-200/80 bg-neutral-50/80 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
            {WEEKDAY_LABELS.map((dayName, idx) => (
              <div
                key={dayName}
                className={[
                  'px-3 py-2.5 text-center text-xs font-semibold uppercase tracking-wide',
                  idx >= 5
                    ? 'text-neutral-400 dark:text-neutral-500'
                    : 'text-neutral-600 dark:text-neutral-300',
                ].join(' ')}
              >
                {dayName}
              </div>
            ))}
          </div>
          <div className="grid grid-cols-7 auto-rows-[minmax(132px,auto)] divide-x divide-y divide-neutral-200/70 dark:divide-neutral-800">
            {visibleDays.map((day) => {
              const iso = toIsoDate(day);
              const isCurrentMonth = day.getMonth() === anchorDate.getMonth();
              const isToday = iso === todayIso;
              const isDropOver = dragOverIsoDate === iso;
              const dayTasks = tasksByDate.get(iso) ?? [];
              return (
                <div
                  key={iso}
                  onDragOver={(e) => handleDragOverDate(e, iso)}
                  onDrop={(e) => handleDropOnDate(e, iso)}
                  className={[
                    'flex min-h-[124px] flex-col p-2 transition-colors',
                    isDropOver
                      ? 'bg-accent/10 ring-2 ring-inset ring-accent dark:bg-accent-dark/15 dark:ring-accent-dark'
                      : isCurrentMonth
                        ? 'bg-white dark:bg-surface-dark'
                        : 'bg-neutral-50/80 dark:bg-surface-darkMuted/70',
                  ].join(' ')}
                >
                  <div className="mb-1.5 flex items-center justify-between">
                    <button
                      type="button"
                      onClick={() => {
                        setAnchorDate(day);
                        setViewMode('day');
                      }}
                      className={[
                        'flex h-7 w-7 items-center justify-center rounded-full text-xs font-semibold tabular-nums transition-colors',
                        isToday
                          ? 'bg-accent text-white dark:bg-accent-dark'
                          : isCurrentMonth
                            ? 'text-neutral-800 hover:bg-neutral-100 dark:text-neutral-200 dark:hover:bg-neutral-800'
                            : 'text-neutral-400 hover:bg-neutral-200/60 dark:text-neutral-500 dark:hover:bg-neutral-800',
                      ].join(' ')}
                    >
                      {day.getDate()}
                    </button>
                    {dayTasks.length > 0 && (
                      <span className="text-[11px] font-medium tabular-nums text-neutral-400">
                        {dayTasks.length}
                      </span>
                    )}
                  </div>
                  <div className="max-h-[120px] flex-1 space-y-1.5 overflow-y-auto">
                    {dayTasks.map((task) => (
                      <div
                        key={task.id}
                        draggable={canEditDeadline}
                        onDragStart={(e) => handleDragStart(e, task)}
                        onDragEnd={handleDragEnd}
                        onClick={() => onSelectTask(task.id)}
                        title={`${task.title} • ${task.assignee.full_name} • ${task.status.name}`}
                        className={[
                          'cursor-pointer rounded-lg border px-2 py-1.5 text-xs transition-all',
                          draggingTaskId === task.id ? 'opacity-40' : '',
                          task.status.is_closed
                            ? 'border-neutral-200/70 bg-neutral-50 text-neutral-500 line-through dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400'
                            : task.is_overdue
                              ? 'border-red-200 bg-red-50/90 text-red-800 hover:border-red-300 dark:border-red-900/70 dark:bg-red-950/40 dark:text-red-200'
                              : 'border-neutral-200/90 bg-white text-neutral-800 hover:border-neutral-300 dark:border-neutral-700/80 dark:bg-surface-darkSubtle dark:text-neutral-100',
                        ].join(' ')}
                      >
                        <div className="flex items-center gap-1.5">
                          <span
                            className="h-2 w-2 shrink-0 rounded-full"
                            style={{ backgroundColor: task.task_type.color_hex }}
                          />
                          <span className="truncate font-medium">{task.title}</span>
                        </div>
                      </div>
                    ))}
                  </div>
                </div>
              );
            })}
          </div>
          </div>
        </div>
      ) : viewMode === 'week' ? (
        <div className="card-surface overflow-x-auto">
          <div className="grid min-w-[840px] grid-cols-7 divide-x divide-neutral-200/80 dark:divide-neutral-800">
          {visibleDays.map((day, idx) => {
            const iso = toIsoDate(day);
            const isToday = iso === todayIso;
            const isDropOver = dragOverIsoDate === iso;
            const dayTasks = tasksByDate.get(iso) ?? [];
            return (
              <div
                key={iso}
                onDragOver={(e) => handleDragOverDate(e, iso)}
                onDrop={(e) => handleDropOnDate(e, iso)}
                className={[
                  'flex min-h-[520px] max-h-[72vh] flex-col transition-colors',
                  isDropOver
                    ? 'bg-accent/10 ring-2 ring-inset ring-accent dark:bg-accent-dark/15 dark:ring-accent-dark'
                    : 'bg-white dark:bg-surface-dark',
                ].join(' ')}
              >
                <button
                  type="button"
                  onClick={() => {
                    setAnchorDate(day);
                    setViewMode('day');
                  }}
                  className="flex flex-col items-center border-b border-neutral-200/80 bg-neutral-50/70 py-3.5 transition-colors hover:bg-neutral-100/70 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:hover:bg-neutral-800"
                >
                  <span className="text-xs font-semibold uppercase text-neutral-500 dark:text-neutral-400">
                    {WEEKDAY_LABELS[idx]}
                  </span>
                  <span
                    className={[
                      'mt-1.5 flex h-9 w-9 items-center justify-center rounded-full text-sm font-semibold tabular-nums',
                      isToday ? 'bg-accent text-white dark:bg-accent-dark' : 'text-neutral-900 dark:text-white',
                    ].join(' ')}
                  >
                    {day.getDate()}
                  </span>
                </button>
                <div className="flex-1 space-y-2.5 overflow-y-auto p-2.5">
                  {dayTasks.length === 0 ? (
                    <div className="py-6 text-center text-xs text-neutral-400 dark:text-neutral-500">
                      Нет задач
                    </div>
                  ) : (
                    dayTasks.map((task) => {
                      const prio = PRIORITY_CONFIG[task.priority];
                      return (
                        <div
                          key={task.id}
                          draggable={canEditDeadline}
                          onDragStart={(e) => handleDragStart(e, task)}
                          onDragEnd={handleDragEnd}
                          onClick={() => onSelectTask(task.id)}
                          className={[
                            'cursor-pointer rounded-xl border p-3 transition-all',
                            draggingTaskId === task.id ? 'opacity-40' : '',
                            task.is_overdue
                              ? 'border-red-200 bg-red-50/70 dark:border-red-900/60 dark:bg-red-950/30'
                              : 'border-neutral-200/90 bg-white hover:border-neutral-300 dark:border-neutral-700/80 dark:bg-surface-darkSubtle',
                          ].join(' ')}
                        >
                          <div className="mb-1.5 flex items-center justify-between gap-1.5">
                            <span
                              className="inline-flex max-w-[115px] items-center gap-1 truncate rounded-md px-1.5 py-0.5 text-[11px] font-medium"
                              style={{
                                backgroundColor: `${task.task_type.color_hex}18`,
                                color: task.task_type.color_hex,
                              }}
                            >
                              <span
                                className="h-1.5 w-1.5 shrink-0 rounded-full"
                                style={{ backgroundColor: task.task_type.color_hex }}
                              />
                              <span className="truncate">{task.task_type.name}</span>
                            </span>
                            <span
                              className={['h-2 w-2 shrink-0 rounded-full', prio.dotClass].join(' ')}
                              title={`Приоритет: ${prio.label}`}
                            />
                          </div>
                          <div
                            className={[
                              'mb-2 line-clamp-2 text-xs font-semibold leading-snug',
                              task.status.is_closed
                                ? 'text-neutral-500 line-through dark:text-neutral-400'
                                : 'text-neutral-900 dark:text-white',
                            ].join(' ')}
                          >
                            {task.title}
                          </div>
                          <div className="flex items-center justify-between gap-1 text-[11px] text-neutral-500 dark:text-neutral-400">
                            <span className="truncate">{task.assignee.full_name}</span>
                          </div>
                        </div>
                      );
                    })
                  )}
                </div>
              </div>
            );
          })}
          </div>
        </div>
      ) : (
        /* Режим «День»: верхняя полоса 7 дней недели (drop-цели для переноса) + подробный список дня */
        <div className="flex flex-1 flex-col space-y-4">
          <div className="card-surface grid grid-cols-7 gap-2 p-3">
            {visibleDays.map((day, idx) => {
              const iso = toIsoDate(day);
              const isSelected = iso === selectedDayIso;
              const isToday = iso === todayIso;
              const isDropOver = dragOverIsoDate === iso;
              const count = (tasksByDate.get(iso) ?? []).length;
              return (
                <button
                  key={iso}
                  type="button"
                  onClick={() => setAnchorDate(day)}
                  onDragOver={(e) => handleDragOverDate(e, iso)}
                  onDrop={(e) => handleDropOnDate(e, iso)}
                  className={[
                    'flex flex-col items-center rounded-xl border py-2.5 transition-colors',
                    isDropOver
                      ? 'border-accent bg-accent/15 ring-2 ring-accent dark:border-accent-dark dark:bg-accent-dark/20'
                      : isSelected
                        ? 'border-accent bg-accent text-white dark:border-accent-dark dark:bg-accent-dark'
                        : 'border-neutral-200/80 bg-neutral-50/70 text-neutral-800 hover:bg-neutral-100 dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800',
                  ].join(' ')}
                >
                  <span className="text-[11px] font-semibold uppercase opacity-80">
                    {WEEKDAY_LABELS[idx]}
                  </span>
                  <span className="mt-0.5 text-base font-semibold tabular-nums">
                    {day.getDate()}
                    {isToday && !isSelected ? ' •' : ''}
                  </span>
                  <span className="mt-0.5 text-[11px] opacity-80">Задач: {count}</span>
                </button>
              );
            })}
          </div>
          <div className="card-surface max-h-[65vh] min-h-[320px] overflow-y-auto p-6">
            {selectedDayTasks.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-20 text-center">
                <CalendarIcon className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
                <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
                  На этот день дедлайнов нет
                </p>
                <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
                  Выберите другой день на панели сверху или создайте новую задачу
                </p>
              </div>
            ) : (
              <div className="space-y-3">
                {selectedDayTasks.map((task) => {
                  const prio = PRIORITY_CONFIG[task.priority];
                  return (
                    <div
                      key={task.id}
                      draggable={canEditDeadline}
                      onDragStart={(e) => handleDragStart(e, task)}
                      onDragEnd={handleDragEnd}
                      onClick={() => onSelectTask(task.id)}
                      className="flex cursor-pointer items-center justify-between gap-4 rounded-2xl border border-neutral-200/90 bg-white px-5 py-4 transition-colors hover:bg-neutral-50 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:hover:bg-neutral-800/70"
                    >
                      <div className="flex min-w-0 items-center gap-3.5">
                        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                          {getInitials(task.assignee.full_name)}
                        </div>
                        <div className="min-w-0">
                          <div className="flex items-center gap-2.5">
                            <span
                              className="inline-flex shrink-0 items-center gap-1.5 rounded-md px-2 py-0.5 text-xs font-medium"
                              style={{
                                backgroundColor: `${task.task_type.color_hex}18`,
                                color: task.task_type.color_hex,
                              }}
                            >
                              <span
                                className="h-1.5 w-1.5 rounded-full"
                                style={{ backgroundColor: task.task_type.color_hex }}
                              />
                              {task.task_type.name}
                            </span>
                            <span className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                              {task.title}
                            </span>
                          </div>
                          <div className="mt-1 text-xs text-neutral-500 dark:text-neutral-400">
                            Исполнитель: {task.assignee.full_name} • Статус: {task.status.name}
                          </div>
                        </div>
                      </div>
                      <div className="flex shrink-0 items-center gap-2.5">
                        <span
                          className={[
                            'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium',
                            prio.badgeClass,
                          ].join(' ')}
                        >
                          <span className={['h-1.5 w-1.5 rounded-full', prio.dotClass].join(' ')} />
                          {prio.label}
                        </span>
                        {task.is_overdue && (
                          <span className="rounded-lg bg-red-50 px-2.5 py-1 text-xs font-semibold text-red-700 dark:bg-red-950/60 dark:text-red-300">
                            Просрочено
                          </span>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/pages/AnalyticsPage.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/pages/AnalyticsPage.tsx
import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  BarChart3,
  CheckCircle2,
  RotateCcw,
  TrendingUp,
  XCircle,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { analyticsApi } from '../api/endpoints';
import type { EmployeeAnalyticsResponse } from '../types';
import { getInitials } from '../utils/taskHelpers';

export const AnalyticsPage: React.FC = () => {
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [includeInactive, setIncludeInactive] = useState(false);
  const [data, setData] = useState<EmployeeAnalyticsResponse | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadAnalytics = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const res = await analyticsApi.getEmployeesStats({
        date_from: dateFrom || undefined,
        date_to: dateTo || undefined,
        include_inactive: includeInactive,
      });
      setData(res);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить статистику по сотрудникам.'));
    } finally {
      setIsLoading(false);
    }
  }, [dateFrom, dateTo, includeInactive]);

  useEffect(() => {
    loadAnalytics();
  }, [loadAnalytics]);

  const handleResetFilters = () => {
    setDateFrom('');
    setDateTo('');
    setIncludeInactive(false);
  };

  const hasFilters = Boolean(dateFrom || dateTo || includeInactive);

  return (
    <div className="space-y-5">
      {/* Заголовок */}
      <div>
        <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
          Аналитика
        </h1>
        <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
          Соотношение успешно закрытых и невыполненных задач по каждому сотруднику
        </p>
      </div>

      {/* Фильтры периода */}
      <div className="card-surface flex flex-wrap items-end justify-between gap-4 p-4">
        <div className="flex flex-wrap items-end gap-4">
          <div>
            <label
              htmlFor="analytics-date-from"
              className="mb-1.5 block text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400"
            >
              Дедлайн с
            </label>
            <input
              id="analytics-date-from"
              type="date"
              value={dateFrom}
              onChange={(e) => setDateFrom(e.target.value)}
              className="input-base w-[180px] tabular-nums"
            />
          </div>
          <div>
            <label
              htmlFor="analytics-date-to"
              className="mb-1.5 block text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400"
            >
              Дедлайн по
            </label>
            <input
              id="analytics-date-to"
              type="date"
              value={dateTo}
              onChange={(e) => setDateTo(e.target.value)}
              className="input-base w-[180px] tabular-nums"
            />
          </div>
          <label className="flex h-11 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-4 text-sm font-medium text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
            <input
              type="checkbox"
              checked={includeInactive}
              onChange={(e) => setIncludeInactive(e.target.checked)}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Включать отключённых</span>
          </label>
        </div>
        {hasFilters && (
          <button type="button" onClick={handleResetFilters} className="btn-secondary">
            <RotateCcw className="h-4 w-4" />
            <span>Сбросить</span>
          </button>
        )}
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {/* Сводные карточки команды */}
      {data && (
        <div className="grid grid-cols-3 gap-4">
          <div className="card-surface flex items-center justify-between px-6 py-5">
            <div>
              <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                Выполнено («Закрыта»)
              </div>
              <div className="mt-1.5 text-3xl font-semibold tabular-nums text-emerald-600 dark:text-emerald-400">
                {data.summary.total_completed}
              </div>
            </div>
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-emerald-50 text-emerald-600 dark:bg-emerald-950/50 dark:text-emerald-400">
              <CheckCircle2 className="h-6 w-6" />
            </div>
          </div>
          <div className="card-surface flex items-center justify-between px-6 py-5">
            <div>
              <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                Завалено («Задача невыполнена»)
              </div>
              <div className="mt-1.5 text-3xl font-semibold tabular-nums text-red-600 dark:text-red-400">
                {data.summary.total_failed}
              </div>
            </div>
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-red-50 text-red-600 dark:bg-red-950/50 dark:text-red-400">
              <XCircle className="h-6 w-6" />
            </div>
          </div>
          <div className="card-surface flex items-center justify-between px-6 py-5">
            <div>
              <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                Общий % успешности
              </div>
              <div className="mt-1.5 text-3xl font-semibold tabular-nums text-neutral-900 dark:text-white">
                {data.summary.total_finalized > 0
                  ? `${data.summary.completed_percent.toFixed(1)}%`
                  : '—'}
              </div>
            </div>
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-neutral-100 text-neutral-800 dark:bg-neutral-800 dark:text-neutral-100">
              <TrendingUp className="h-6 w-6" />
            </div>
          </div>
        </div>
      )}

      {/* Таблица по сотрудникам */}
      {isLoading ? (
        <div className="card-surface h-64 animate-pulse" />
      ) : !data || data.employees.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <BarChart3 className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            Нет данных за выбранный период
          </p>
        </div>
      ) : (
        <div className="card-surface overflow-hidden">
          <table className="w-full border-collapse text-left">
            <thead>
              <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                <th className="px-6 py-4">Сотрудник</th>
                <th className="px-6 py-4 text-right">Выполнено («Закрыта»)</th>
                <th className="px-6 py-4 text-right">Завалено («Задача невыполнена»)</th>
                <th className="w-[260px] px-6 py-4 text-right">% успешности</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
              {data.employees.map((row) => {
                const hasFinalized = row.total_finalized > 0;
                const pct = row.completed_percent;
                return (
                  <tr
                    key={row.user_id}
                    className="transition-colors hover:bg-neutral-50/80 dark:hover:bg-neutral-800/40"
                  >
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3.5">
                        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                          {getInitials(row.full_name)}
                        </div>
                        <div>
                          <div className="flex items-center gap-2">
                            <span className="text-sm font-semibold text-neutral-900 dark:text-white">
                              {row.full_name}
                            </span>
                            {!row.is_active && (
                              <span className="rounded-md bg-neutral-200/80 px-2 py-0.5 text-[11px] font-medium text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400">
                                Отключён
                              </span>
                            )}
                          </div>
                          <div className="text-xs text-neutral-500 dark:text-neutral-400">
                            {row.role_name} • В работе сейчас: {row.in_progress_count}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td className="px-6 py-4 text-right">
                      <span className="inline-flex min-w-[44px] justify-center rounded-lg bg-emerald-50 px-3 py-1 text-sm font-semibold tabular-nums text-emerald-700 dark:bg-emerald-950/50 dark:text-emerald-300">
                        {row.completed_count}
                      </span>
                    </td>
                    <td className="px-6 py-4 text-right">
                      <span
                        className={[
                          'inline-flex min-w-[44px] justify-center rounded-lg px-3 py-1 text-sm font-semibold tabular-nums',
                          row.failed_count > 0
                            ? 'bg-red-50 text-red-700 dark:bg-red-950/50 dark:text-red-300'
                            : 'bg-neutral-100 text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400',
                        ].join(' ')}
                      >
                        {row.failed_count}
                      </span>
                    </td>
                    <td className="px-6 py-4">
                      {hasFinalized ? (
                        <div className="flex items-center justify-end gap-3">
                          <div className="h-2.5 w-32 overflow-hidden rounded-full bg-neutral-200 dark:bg-neutral-800">
                            <div
                              className={[
                                'h-full rounded-full transition-all',
                                pct >= 80
                                  ? 'bg-emerald-500'
                                  : pct >= 50
                                    ? 'bg-amber-500'
                                    : 'bg-red-500',
                              ].join(' ')}
                              style={{ width: `${Math.min(100, Math.max(0, pct))}%` }}
                            />
                          </div>
                          <span className="w-14 text-right text-sm font-semibold tabular-nums text-neutral-900 dark:text-white">
                            {pct.toFixed(1)}%
                          </span>
                        </div>
                      ) : (
                        <div className="text-right text-sm text-neutral-400 dark:text-neutral-500">
                          Нет закрытых
                        </div>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/admin/UsersAdminTab.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/admin/UsersAdminTab.tsx
import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  KeyRound,
  Plus,
  Search,
  Trash2,
  UserCheck,
  UserX,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { usersApi } from '../../api/endpoints';
import { useAuth } from '../../context/AuthContext';
import type { RoleCode, User } from '../../types';
import { getInitials } from '../../utils/taskHelpers';

const ROLE_OPTIONS: Array<{ value: RoleCode; label: string }> = [
  { value: 'admin', label: 'Администратор' },
  { value: 'manager', label: 'Руководитель' },
  { value: 'user', label: 'Пользователь' },
];

export const UsersAdminTab: React.FC = () => {
  const { user: currentUser } = useAuth();
  const [users, setUsers] = useState<User[]>([]);
  const [search, setSearch] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  // Модалка создания пользователя
  const [isCreateOpen, setIsCreateOpen] = useState(false);
  const [newUsername, setNewUsername] = useState('');
  const [newFullName, setNewFullName] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [newRole, setNewRole] = useState<RoleCode>('user');
  const [newMustChange, setNewMustChange] = useState(true);

  // Модалка сброса пароля
  const [resetTarget, setResetTarget] = useState<User | null>(null);
  const [resetPassword, setResetPassword] = useState('');
  const [resetMustChange, setResetMustChange] = useState(true);

  const loadUsers = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const list = await usersApi.list({
        include_inactive: true,
        q: search.trim() || undefined,
      });
      setUsers(list);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить список пользователей.'));
    } finally {
      setIsLoading(false);
    }
  }, [search]);

  useEffect(() => {
    const timer = window.setTimeout(loadUsers, 200);
    return () => window.clearTimeout(timer);
  }, [loadUsers]);

  const handleCreateUser = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setNotice(null);
    if (newPassword.length < 8) {
      setError('Пароль должен содержать минимум 8 символов.');
      return;
    }
    setBusy(true);
    try {
      await usersApi.create({
        username: newUsername.trim(),
        full_name: newFullName.trim(),
        password: newPassword,
        role_code: newRole,
        must_change_password: newMustChange,
      });
      setIsCreateOpen(false);
      setNewUsername('');
      setNewFullName('');
      setNewPassword('');
      setNewRole('user');
      setNewMustChange(true);
      setNotice('Пользователь успешно создан.');
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось создать пользователя.'));
    } finally {
      setBusy(false);
    }
  };

  const handleRoleChange = async (target: User, roleCode: RoleCode) => {
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      await usersApi.update(target.id, { role_code: roleCode });
      setNotice(`Роль пользователя ${target.full_name} обновлена.`);
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось изменить роль пользователя.'));
    } finally {
      setBusy(false);
    }
  };

  const handleToggleActive = async (target: User) => {
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      await usersApi.update(target.id, { is_active: !target.is_active });
      setNotice(
        target.is_active
          ? `Учётная запись ${target.full_name} отключена.`
          : `Учётная запись ${target.full_name} активирована.`
      );
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось изменить статус активности.'));
    } finally {
      setBusy(false);
    }
  };

  const handleResetPassword = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!resetTarget) return;
    setError(null);
    setNotice(null);
    if (resetPassword.length < 8) {
      setError('Новый пароль должен содержать минимум 8 символов.');
      return;
    }
    setBusy(true);
    try {
      await usersApi.resetPassword(resetTarget.id, {
        new_password: resetPassword,
        must_change_password: resetMustChange,
      });
      setNotice(`Пароль для ${resetTarget.full_name} успешно сброшен.`);
      setResetTarget(null);
      setResetPassword('');
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сбросить пароль.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDeleteUser = async (target: User) => {
    if (
      !window.confirm(
        `Удалить пользователя «${target.full_name}» (@${target.username})? Если за ним закреплены задачи, аккаунт будет безопасно деактивирован.`
      )
    ) {
      return;
    }
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      const res = await usersApi.delete(target.id);
      setNotice(res.message);
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить пользователя.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-4">
      {/* Панель поиска + кнопка создания */}
      <div className="flex items-center justify-between gap-4">
        <div className="relative max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск по ФИО или логину..."
            className="input-base pl-10"
          />
        </div>
        <button
          type="button"
          onClick={() => {
            setError(null);
            setIsCreateOpen(true);
          }}
          className="btn-primary px-5"
        >
          <Plus className="h-5 w-5" />
          <span>Создать пользователя</span>
        </button>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-4 w-4 shrink-0" />
          <span>{error}</span>
        </div>
      )}
      {notice && (
        <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
          <CheckCircle2 className="h-4 w-4 shrink-0" />
          <span>{notice}</span>
        </div>
      )}

      {/* Таблица пользователей */}
      <div className="card-surface overflow-hidden">
        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка...</div>
        ) : (
          <table className="w-full border-collapse text-left">
            <thead>
              <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                <th className="px-6 py-3.5">Сотрудник</th>
                <th className="px-6 py-3.5">Роль</th>
                <th className="px-6 py-3.5">Статус</th>
                <th className="px-6 py-3.5 text-right">Действия</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
              {users.map((u) => {
                const isSelf = u.id === currentUser?.id;
                return (
                  <tr
                    key={u.id}
                    className="transition-colors hover:bg-neutral-50/70 dark:hover:bg-neutral-800/40"
                  >
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3">
                        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                          {getInitials(u.full_name)}
                        </div>
                        <div>
                          <div className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
                            <span>{u.full_name}</span>
                            {isSelf && (
                              <span className="rounded-md bg-accent/10 px-2 py-0.5 text-[11px] font-medium text-accent dark:bg-accent-dark/20 dark:text-accent-dark">
                                Вы
                              </span>
                            )}
                          </div>
                          <div className="text-xs text-neutral-500 dark:text-neutral-400">
                            @{u.username}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td className="px-6 py-4">
                      <select
                        value={u.role.code}
                        disabled={busy || isSelf}
                        onChange={(e) => handleRoleChange(u, e.target.value as RoleCode)}
                        className="input-base h-10 w-[180px]"
                      >
                        {ROLE_OPTIONS.map((opt) => (
                          <option key={opt.value} value={opt.value}>
                            {opt.label}
                          </option>
                        ))}
                      </select>
                    </td>
                    <td className="px-6 py-4">
                      <span
                        className={[
                          'inline-flex items-center rounded-lg px-2.5 py-1 text-xs font-semibold',
                          u.is_active
                            ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/50 dark:text-emerald-300'
                            : 'bg-neutral-200/80 text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400',
                        ].join(' ')}
                      >
                        {u.is_active ? 'Активен' : 'Отключён'}
                      </span>
                    </td>
                    <td className="px-6 py-4">
                      <div className="flex items-center justify-end gap-2">
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => {
                            setResetTarget(u);
                            setResetPassword('');
                            setResetMustChange(true);
                          }}
                          className="btn-secondary h-10 px-3.5 text-xs"
                        >
                          <KeyRound className="h-3.5 w-3.5" />
                          <span>Сбросить пароль</span>
                        </button>
                        {!isSelf && (
                          <>
                            <button
                              type="button"
                              disabled={busy}
                              onClick={() => handleToggleActive(u)}
                              title={u.is_active ? 'Отключить аккаунт' : 'Активировать аккаунт'}
                              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300 dark:hover:bg-neutral-800"
                            >
                              {u.is_active ? (
                                <UserX className="h-4 w-4" />
                              ) : (
                                <UserCheck className="h-4 w-4" />
                              )}
                            </button>
                            <button
                              type="button"
                              disabled={busy}
                              onClick={() => handleDeleteUser(u)}
                              title="Удалить пользователя"
                              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                            >
                              <Trash2 className="h-4 w-4" />
                            </button>
                          </>
                        )}
                      </div>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </div>

      {/* Модалка создания пользователя */}
      {isCreateOpen && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setIsCreateOpen(false)}
        >
          <form
            onSubmit={handleCreateUser}
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-5 flex items-center justify-between">
              <h3 className="text-lg font-semibold text-neutral-900 dark:text-white">
                Новый пользователь
              </h3>
              <button
                type="button"
                onClick={() => setIsCreateOpen(false)}
                className="flex h-9 w-9 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 dark:hover:bg-neutral-800"
              >
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-4">
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Логин (латиница, цифры, _ . -)
                </label>
                <input
                  type="text"
                  required
                  value={newUsername}
                  onChange={(e) => setNewUsername(e.target.value)}
                  placeholder="ivanov"
                  className="input-base"
                />
              </div>
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  ФИО сотрудника
                </label>
                <input
                  type="text"
                  required
                  value={newFullName}
                  onChange={(e) => setNewFullName(e.target.value)}
                  placeholder="Иванов Иван Иванович"
                  className="input-base"
                />
              </div>
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Роль
                </label>
                <select
                  value={newRole}
                  onChange={(e) => setNewRole(e.target.value as RoleCode)}
                  className="input-base"
                >
                  {ROLE_OPTIONS.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Временный пароль (минимум 8 символов)
                </label>
                <input
                  type="password"
                  required
                  minLength={8}
                  value={newPassword}
                  onChange={(e) => setNewPassword(e.target.value)}
                  placeholder="••••••••"
                  className="input-base"
                />
              </div>
              <label className="flex cursor-pointer items-center gap-2.5 text-sm text-neutral-700 dark:text-neutral-300">
                <input
                  type="checkbox"
                  checked={newMustChange}
                  onChange={(e) => setNewMustChange(e.target.checked)}
                  className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
                />
                <span>Потребовать смену пароля при первом входе</span>
              </label>
            </div>
            <div className="mt-6 flex justify-end gap-3">
              <button
                type="button"
                onClick={() => setIsCreateOpen(false)}
                disabled={busy}
                className="btn-secondary"
              >
                Отмена
              </button>
              <button type="submit" disabled={busy} className="btn-primary min-w-[140px]">
                {busy ? 'Создание...' : 'Создать'}
              </button>
            </div>
          </form>
        </div>
      )}

      {/* Модалка сброса пароля */}
      {resetTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setResetTarget(null)}
        >
          <form
            onSubmit={handleResetPassword}
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-5 flex items-center justify-between">
              <div>
                <h3 className="text-lg font-semibold text-neutral-900 dark:text-white">
                  Сброс пароля
                </h3>
                <p className="text-xs text-neutral-500 dark:text-neutral-400">
                  {resetTarget.full_name} (@{resetTarget.username})
                </p>
              </div>
              <button
                type="button"
                onClick={() => setResetTarget(null)}
                className="flex h-9 w-9 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 dark:hover:bg-neutral-800"
              >
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-4">
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Новый пароль (минимум 8 символов)
                </label>
                <input
                  type="password"
                  required
                  minLength={8}
                  autoFocus
                  value={resetPassword}
                  onChange={(e) => setResetPassword(e.target.value)}
                  placeholder="Введите новый пароль"
                  className="input-base"
                />
              </div>
              <label className="flex cursor-pointer items-center gap-2.5 text-sm text-neutral-700 dark:text-neutral-300">
                <input
                  type="checkbox"
                  checked={resetMustChange}
                  onChange={(e) => setResetMustChange(e.target.checked)}
                  className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
                />
                <span>Потребовать смену пароля при следующем входе</span>
              </label>
            </div>
            <div className="mt-6 flex justify-end gap-3">
              <button
                type="button"
                onClick={() => setResetTarget(null)}
                disabled={busy}
                className="btn-secondary"
              >
                Отмена
              </button>
              <button type="submit" disabled={busy} className="btn-primary min-w-[150px]">
                {busy ? 'Сохранение...' : 'Сбросить пароль'}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/admin/RbacAdminTab.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/admin/RbacAdminTab.tsx
import React, { useCallback, useEffect, useState } from 'react';
import { AlertCircle, CheckCircle2, Shield, UserCog } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { rbacApi, usersApi } from '../../api/endpoints';
import type {
  PermissionCode,
  RoleCode,
  RolePermissionsMatrix,
  User,
  UserPermissions,
} from '../../types';

export const RbacAdminTab: React.FC = () => {
  const [matrix, setMatrix] = useState<RolePermissionsMatrix[]>([]);
  const [users, setUsers] = useState<User[]>([]);
  const [selectedUserId, setSelectedUserId] = useState<number | ''>('');
  const [userPerms, setUserPerms] = useState<UserPermissions | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const loadInitial = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const [matrixData, usersData] = await Promise.all([
        rbacApi.getMatrix(),
        usersApi.list({ include_inactive: false }),
      ]);
      setMatrix(matrixData);
      const nonAdmins = usersData.filter((u) => u.role.code !== 'admin');
      setUsers(nonAdmins);
      if (nonAdmins.length > 0 && selectedUserId === '') {
        setSelectedUserId(nonAdmins[0].id);
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить матрицу прав доступа.'));
    } finally {
      setIsLoading(false);
    }
  }, [selectedUserId]);

  useEffect(() => {
    loadInitial();
  }, [loadInitial]);

  const loadUserPerms = useCallback(async (uid: number) => {
    try {
      const data = await rbacApi.getUserPermissions(uid);
      setUserPerms(data);
    } catch (err) {
      setError(
        extractApiErrorMessage(err, 'Не удалось загрузить индивидуальные права пользователя.')
      );
    }
  }, []);

  useEffect(() => {
    if (selectedUserId !== '') {
      loadUserPerms(selectedUserId);
    } else {
      setUserPerms(null);
    }
  }, [selectedUserId, loadUserPerms]);

  const handleToggleRolePermission = async (
    roleCode: RoleCode,
    permCode: PermissionCode,
    currentVal: boolean
  ) => {
    if (roleCode === 'admin') return;
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      const updatedRole = await rbacApi.updateRolePermissions(roleCode, {
        [permCode]: !currentVal,
      });
      setMatrix((prev) => prev.map((m) => (m.role.code === roleCode ? updatedRole : m)));
      if (selectedUserId !== '') {
        await loadUserPerms(selectedUserId);
      }
      setNotice('Права группы обновлены.');
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить права группы.'));
    } finally {
      setBusy(false);
    }
  };

  const handleSetUserOverride = async (
    permCode: PermissionCode,
    nextOverride: boolean | null
  ) => {
    if (selectedUserId === '') return;
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      const updated = await rbacApi.updateUserOverrides(selectedUserId, {
        [permCode]: nextOverride,
      });
      setUserPerms(updated);
      setNotice('Индивидуальные права пользователя обновлены.');
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить индивидуальные права.'));
    } finally {
      setBusy(false);
    }
  };

  if (isLoading) {
    return (
      <div className="card-surface p-10 text-center text-sm text-neutral-500">
        Загрузка матрицы прав...
      </div>
    );
  }

  const editableRoles = matrix.filter((m) => m.role.code !== 'admin');
  const permissionList = editableRoles[0]?.permissions ?? [];

  return (
    <div className="space-y-5">
      {error && (
        <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-4 w-4 shrink-0" />
          <span>{error}</span>
        </div>
      )}
      {notice && (
        <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
          <CheckCircle2 className="h-4 w-4 shrink-0" />
          <span>{notice}</span>
        </div>
      )}

      {/* 1. Матрица прав для групп */}
      <section className="card-surface overflow-hidden">
        <div className="flex items-center gap-3 border-b border-neutral-200/80 px-6 py-4 dark:border-neutral-800">
          <Shield className="h-5 w-5 text-accent dark:text-accent-dark" />
          <div>
            <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
              Права по умолчанию для групп (ролей)
            </h2>
            <p className="text-xs text-neutral-500 dark:text-neutral-400">
              Роль «Администратор» всегда обладает полным доступом ко всем функциям системы.
            </p>
          </div>
        </div>
        <table className="w-full border-collapse text-left">
          <thead>
            <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
              <th className="px-6 py-3.5">Право доступа</th>
              {editableRoles.map((roleBlock) => (
                <th key={roleBlock.role.code} className="w-48 px-6 py-3.5 text-center">
                  {roleBlock.role.name}
                </th>
              ))}
            </tr>
          </thead>
          <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {permissionList.map((perm) => (
              <tr
                key={perm.permission_code}
                className="transition-colors hover:bg-neutral-50/60 dark:hover:bg-neutral-800/30"
              >
                <td className="px-6 py-4">
                  <div className="text-sm font-semibold text-neutral-900 dark:text-white">
                    {perm.permission_name}
                  </div>
                  {perm.description && (
                    <div className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                      {perm.description}
                    </div>
                  )}
                </td>
                {editableRoles.map((roleBlock) => {
                  const item = roleBlock.permissions.find(
                    (p) => p.permission_code === perm.permission_code
                  );
                  const checked = Boolean(item?.is_granted);
                  return (
                    <td key={roleBlock.role.code} className="px-6 py-4 text-center">
                      <button
                        type="button"
                        role="switch"
                        aria-checked={checked}
                        disabled={busy}
                        onClick={() =>
                          handleToggleRolePermission(
                            roleBlock.role.code,
                            perm.permission_code,
                            checked
                          )
                        }
                        className={[
                          'relative inline-flex h-7 items-center rounded-full transition-colors disabled:opacity-50',
                          checked ? 'bg-accent dark:bg-accent-dark' : 'bg-neutral-300 dark:bg-neutral-700',
                        ].join(' ')}
                        style={{ width: '52px' }}
                      >
                        <span
                          className={[
                            'inline-block h-5 w-5 transform rounded-full bg-white shadow transition-transform',
                            checked ? 'translate-x-7' : 'translate-x-1',
                          ].join(' ')}
                        />
                      </button>
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {/* 2. Индивидуальные переопределения для конкретного сотрудника */}
      <section className="card-surface overflow-hidden">
        <div className="flex flex-wrap items-center justify-between gap-4 border-b border-neutral-200/80 px-6 py-4 dark:border-neutral-800">
          <div className="flex items-center gap-3">
            <UserCog className="h-5 w-5 text-accent dark:text-accent-dark" />
            <div>
              <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
                Индивидуальные права сотрудника
              </h2>
              <p className="text-xs text-neutral-500 dark:text-neutral-400">
                Индивидуальные настройки имеют приоритет выше прав группы.
              </p>
            </div>
          </div>
          <select
            value={selectedUserId}
            onChange={(e) => setSelectedUserId(e.target.value ? Number(e.target.value) : '')}
            className="input-base w-[280px]"
          >
            {users.length === 0 ? (
              <option value="">Нет пользователей (кроме Админов)</option>
            ) : (
              users.map((u) => (
                <option key={u.id} value={u.id}>
                  {u.full_name} ({u.role.name})
                </option>
              ))
            )}
          </select>
        </div>
        {!userPerms ? (
          <div className="p-10 text-center text-sm text-neutral-500">
            Выберите сотрудника для настройки индивидуальных прав.
          </div>
        ) : (
          <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {userPerms.permissions.map((item) => {
              const mode: 'role' | 'allow' | 'deny' =
                item.override_granted === null
                  ? 'role'
                  : item.override_granted
                    ? 'allow'
                    : 'deny';
              return (
                <div
                  key={item.permission_code}
                  className="flex flex-wrap items-center justify-between gap-4 px-6 py-4"
                >
                  <div className="min-w-0 flex-1">
                    <div className="flex items-center gap-2.5">
                      <span className="text-sm font-semibold text-neutral-900 dark:text-white">
                        {item.permission_name}
                      </span>
                      <span
                        className={[
                          'rounded-md px-2 py-0.5 text-[11px] font-semibold',
                          item.effective_granted
                            ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/50 dark:text-emerald-300'
                            : 'bg-neutral-100 text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400',
                        ].join(' ')}
                      >
                        Итого: {item.effective_granted ? 'Разрешено' : 'Запрещено'}
                      </span>
                    </div>
                    <div className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                      По роли «{userPerms.role.name}»: {item.role_granted ? 'разрешено' : 'запрещено'}
                    </div>
                  </div>
                  {/* Крупный 3-позиционный переключатель */}
                  <div className="flex items-center gap-1 rounded-xl bg-surface-lightMuted p-1 dark:bg-surface-darkSubtle">
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => handleSetUserOverride(item.permission_code, null)}
                      className={[
                        'h-9 rounded-lg px-3.5 text-xs font-medium transition-colors',
                        mode === 'role'
                          ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                          : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                      ].join(' ')}
                    >
                      По роли
                    </button>
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => handleSetUserOverride(item.permission_code, true)}
                      className={[
                        'h-9 rounded-lg px-3.5 text-xs font-medium transition-colors',
                        mode === 'allow'
                          ? 'bg-emerald-600 text-white shadow-sm'
                          : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                      ].join(' ')}
                    >
                      Разрешить
                    </button>
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => handleSetUserOverride(item.permission_code, false)}
                      className={[
                        'h-9 rounded-lg px-3.5 text-xs font-medium transition-colors',
                        mode === 'deny'
                          ? 'bg-red-600 text-white shadow-sm'
                          : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                      ].join(' ')}
                    >
                      Запретить
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </section>
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/components/admin/TaskTypesAdminTab.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/components/admin/TaskTypesAdminTab.tsx
import React, { useCallback, useEffect, useState } from 'react';
import { AlertCircle, Check, CheckCircle2, Pencil, Plus, Trash2 } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { taskTypesApi } from '../../api/endpoints';
import type { TaskType } from '../../types';

const COLOR_SWATCHES = [
  '#2563EB', '#7C3AED', '#0891B2', '#059669',
  '#D97706', '#DC2626', '#DB2777', '#475569',
];

export const TaskTypesAdminTab: React.FC = () => {
  const [types, setTypes] = useState<TaskType[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  // Форма создания нового типа
  const [newName, setNewName] = useState('');
  const [newColor, setNewColor] = useState('#2563EB');

  // Редактирование существующего типа
  const [editingId, setEditingId] = useState<number | null>(null);
  const [editName, setEditName] = useState('');
  const [editColor, setEditColor] = useState('#2563EB');
  const [editActive, setEditActive] = useState(true);

  const loadTypes = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const list = await taskTypesApi.list(false);
      setTypes(list);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить типы задач.'));
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    loadTypes();
  }, [loadTypes]);

  const handleCreate = async (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await taskTypesApi.create({ name: trimmed, color_hex: newColor, is_active: true });
      setNewName('');
      setNotice(`Тип задач «${trimmed}» создан.`);
      await loadTypes();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось создать тип задач.'));
    } finally {
      setBusy(false);
    }
  };

  const startEdit = (tt: TaskType) => {
    setEditingId(tt.id);
    setEditName(tt.name);
    setEditColor(tt.color_hex);
    setEditActive(tt.is_active);
    setError(null);
    setNotice(null);
  };

  const handleSaveEdit = async (id: number) => {
    const trimmed = editName.trim();
    if (!trimmed) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await taskTypesApi.update(id, {
        name: trimmed,
        color_hex: editColor,
        is_active: editActive,
      });
      setEditingId(null);
      setNotice('Тип задач обновлён.');
      await loadTypes();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить тип задач.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async (tt: TaskType) => {
    if (!window.confirm(`Удалить тип задач «${tt.name}»?`)) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await taskTypesApi.delete(tt.id);
      setNotice(`Тип задач «${tt.name}» удалён.`);
      await loadTypes();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить тип задач.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-5">
      {error && (
        <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-4 w-4 shrink-0" />
          <span>{error}</span>
        </div>
      )}
      {notice && (
        <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
          <CheckCircle2 className="h-4 w-4 shrink-0" />
          <span>{notice}</span>
        </div>
      )}

      {/* Форма создания нового типа задач */}
      <form onSubmit={handleCreate} className="card-surface p-6">
        <h3 className="mb-4 text-base font-semibold text-neutral-900 dark:text-white">
          Добавить новый тип задач
        </h3>
        <div className="flex flex-wrap items-center gap-3">
          <input
            type="text"
            value={newName}
            onChange={(e) => setNewName(e.target.value)}
            placeholder="Например: Срочные инциденты"
            className="input-base max-w-md flex-1"
            disabled={busy}
          />
          <div className="flex h-11 items-center gap-2 rounded-xl border border-neutral-200 bg-white px-3 dark:border-neutral-700 dark:bg-surface-darkSubtle">
            <input
              type="color"
              value={newColor}
              onChange={(e) => setNewColor(e.target.value.toUpperCase())}
              className="h-7 w-7 cursor-pointer rounded border-0 bg-transparent p-0"
              aria-label="Выбрать цвет"
            />
            <span className="font-mono text-xs font-medium text-neutral-600 dark:text-neutral-300">
              {newColor}
            </span>
          </div>
          <button type="submit" disabled={busy || !newName.trim()} className="btn-primary px-5">
            <Plus className="h-4 w-4" />
            <span>Добавить</span>
          </button>
        </div>
        <div className="mt-3.5 flex items-center gap-2">
          <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
            Быстрый выбор цвета:
          </span>
          {COLOR_SWATCHES.map((hex) => (
            <button
              key={hex}
              type="button"
              onClick={() => setNewColor(hex)}
              className={[
                'h-7 w-7 rounded-full border-2 transition-transform',
                newColor === hex ? 'scale-110 border-neutral-900 dark:border-white' : 'border-transparent',
              ].join(' ')}
              style={{ backgroundColor: hex }}
              aria-label={`Цвет ${hex}`}
            />
          ))}
        </div>
      </form>

      {/* Список типов задач */}
      <div className="card-surface overflow-hidden">
        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка...</div>
        ) : (
          <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {types.map((tt) => {
              const isEditing = editingId === tt.id;
              return (
                <div
                  key={tt.id}
                  className="flex flex-wrap items-center justify-between gap-4 px-6 py-4"
                >
                  {isEditing ? (
                    <div className="flex w-full flex-wrap items-center justify-between gap-3">
                      <div className="flex flex-1 flex-wrap items-center gap-3">
                        <input
                          type="text"
                          value={editName}
                          onChange={(e) => setEditName(e.target.value)}
                          className="input-base max-w-sm flex-1"
                          disabled={busy}
                        />
                        <div className="flex h-11 items-center gap-2 rounded-xl border border-neutral-200 bg-white px-3 dark:border-neutral-700 dark:bg-surface-darkSubtle">
                          <input
                            type="color"
                            value={editColor}
                            onChange={(e) => setEditColor(e.target.value.toUpperCase())}
                            className="h-7 w-7 cursor-pointer rounded border-0 bg-transparent p-0"
                          />
                          <span className="font-mono text-xs">{editColor}</span>
                        </div>
                        <label className="flex h-11 cursor-pointer items-center gap-2 rounded-xl border border-neutral-200 px-3.5 text-sm dark:border-neutral-700">
                          <input
                            type="checkbox"
                            checked={editActive}
                            onChange={(e) => setEditActive(e.target.checked)}
                            className="h-4 w-4 rounded border-neutral-300 text-accent"
                          />
                          <span>Активен</span>
                        </label>
                      </div>
                      <div className="flex items-center gap-2">
                        <button
                          type="button"
                          onClick={() => setEditingId(null)}
                          className="btn-secondary h-10"
                        >
                          Отмена
                        </button>
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => handleSaveEdit(tt.id)}
                          className="btn-primary h-10 px-4"
                        >
                          <Check className="h-4 w-4" />
                          Сохранить
                        </button>
                      </div>
                    </div>
                  ) : (
                    <>
                      <div className="flex items-center gap-3.5">
                        <span
                          className="inline-flex items-center gap-2 rounded-xl px-3.5 py-1.5 text-sm font-semibold"
                          style={{ backgroundColor: `${tt.color_hex}18`, color: tt.color_hex }}
                        >
                          <span
                            className="h-3 w-3 rounded-full"
                            style={{ backgroundColor: tt.color_hex }}
                          />
                          {tt.name}
                        </span>
                        <span className="font-mono text-xs text-neutral-400">{tt.color_hex}</span>
                        {!tt.is_active && (
                          <span className="rounded-md bg-neutral-200/80 px-2 py-0.5 text-xs font-medium text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400">
                            Скрыт для новых задач
                          </span>
                        )}
                      </div>
                      <div className="flex items-center gap-2">
                        <button
                          type="button"
                          onClick={() => startEdit(tt)}
                          className="btn-secondary h-10 px-3.5 text-xs"
                        >
                          <Pencil className="h-3.5 w-3.5" />
                          <span>Изменить</span>
                        </button>
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => handleDelete(tt)}
                          title="Удалить тип задач"
                          className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                        >
                          <Trash2 className="h-4 w-4" />
                        </button>
                      </div>
                    </>
                  )}
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/pages/SettingsPage.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/pages/SettingsPage.tsx
import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  Columns3,
  Palette,
  Save,
  Shield,
  SlidersHorizontal,
  Users,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kanbanApi } from '../api/endpoints';
import { RbacAdminTab } from '../components/admin/RbacAdminTab';
import { TaskTypesAdminTab } from '../components/admin/TaskTypesAdminTab';
import { UsersAdminTab } from '../components/admin/UsersAdminTab';
import { ColumnManagerModal } from '../components/kanban/ColumnManagerModal';
import { useAuth } from '../context/AuthContext';
import { useBranding } from '../context/BrandingContext';
import type { Column } from '../types';

type SettingsTab = 'users' | 'rbac' | 'task_types' | 'columns' | 'general';

export const SettingsPage: React.FC = () => {
  const { isAdmin, hasPermission } = useAuth();
  const { appTitle, updateAppTitle } = useBranding();
  const canManageColumns = hasPermission('kanban:manage_columns');

  const [activeTab, setActiveTab] = useState<SettingsTab>(isAdmin ? 'users' : 'columns');
  const [columns, setColumns] = useState<Column[]>([]);
  const [isColumnModalOpen, setIsColumnModalOpen] = useState(false);

  const [titleInput, setTitleInput] = useState(appTitle);
  const [titleBusy, setTitleBusy] = useState(false);
  const [titleError, setTitleError] = useState<string | null>(null);
  const [titleNotice, setTitleNotice] = useState<string | null>(null);

  useEffect(() => {
    setTitleInput(appTitle);
  }, [appTitle]);

  const loadColumns = useCallback(async () => {
    try {
      const cols = await kanbanApi.listColumns();
      setColumns(cols);
    } catch {
      // handled gracefully
    }
  }, []);

  useEffect(() => {
    if (canManageColumns) {
      loadColumns();
    }
  }, [canManageColumns, loadColumns]);

  const handleSaveAppTitle = async (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = titleInput.trim();
    setTitleError(null);
    setTitleNotice(null);
    if (!trimmed) {
      setTitleError('Название приложения не может быть пустым.');
      return;
    }
    setTitleBusy(true);
    try {
      await updateAppTitle(trimmed);
      setTitleNotice('Название приложения успешно обновлено.');
    } catch (err) {
      setTitleError(extractApiErrorMessage(err, 'Не удалось сохранить название приложения.'));
    } finally {
      setTitleBusy(false);
    }
  };

  const tabs: Array<{
    key: SettingsTab;
    label: string;
    icon: React.ComponentType<{ className?: string }>;
    visible: boolean;
  }> = [
    { key: 'users', label: 'Пользователи', icon: Users, visible: isAdmin },
    { key: 'rbac', label: 'Права доступа (RBAC)', icon: Shield, visible: isAdmin },
    { key: 'task_types', label: 'Типы задач и цвета', icon: Palette, visible: isAdmin },
    { key: 'columns', label: 'Колонки канбана', icon: Columns3, visible: canManageColumns },
    { key: 'general', label: 'Общие', icon: SlidersHorizontal, visible: isAdmin },
  ];

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
          Настройки
        </h1>
        <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
          {isAdmin
            ? 'Управление учётными записями, правами доступа, типами задач, колонками и названием системы'
            : 'Управление колонками и WIP-лимитами общей канбан-доски'}
        </p>
      </div>

      <div className="flex flex-wrap items-center gap-2 rounded-2xl border border-neutral-200/80 bg-white p-2 dark:border-neutral-800 dark:bg-surface-dark">
        {tabs
          .filter((t) => t.visible)
          .map((tab) => {
            const Icon = tab.icon;
            const selected = activeTab === tab.key;
            return (
              <button
                key={tab.key}
                type="button"
                onClick={() => setActiveTab(tab.key)}
                className={[
                  'flex h-11 items-center gap-2.5 rounded-xl px-5 text-sm font-medium transition-colors',
                  selected
                    ? 'bg-accent text-white shadow-sm dark:bg-accent-dark'
                    : 'text-neutral-700 hover:bg-neutral-100 dark:text-neutral-300 dark:hover:bg-neutral-800',
                ].join(' ')}
              >
                <Icon className="h-4 w-4" />
                <span>{tab.label}</span>
              </button>
            );
          })}
      </div>

      {activeTab === 'users' && isAdmin && <UsersAdminTab />}
      {activeTab === 'rbac' && isAdmin && <RbacAdminTab />}
      {activeTab === 'task_types' && isAdmin && <TaskTypesAdminTab />}
      {activeTab === 'columns' && canManageColumns && (
        <div className="card-surface p-6">
          <div className="mb-5 flex items-center justify-between gap-4">
            <div>
              <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
                Текущие колонки канбан-доски
              </h2>
              <p className="mt-0.5 text-sm text-neutral-500 dark:text-neutral-400">
                Настройте названия, порядок сортировки и WIP-лимиты колонок.
              </p>
            </div>
            <button
              type="button"
              onClick={() => setIsColumnModalOpen(true)}
              className="btn-primary px-5"
            >
              <Columns3 className="h-4 w-4" />
              <span>Редактировать колонки</span>
            </button>
          </div>
          <div className="grid grid-cols-3 gap-3">
            {columns.map((col) => (
              <div
                key={col.id}
                className="rounded-xl border border-neutral-200/80 bg-neutral-50/70 p-4 dark:border-neutral-800 dark:bg-surface-darkSubtle/60"
              >
                <div className="flex items-center gap-2.5">
                  <span
                    className="h-3 w-3 rounded-full"
                    style={{ backgroundColor: col.color_hex || '#64748B' }}
                  />
                  <span className="text-sm font-semibold text-neutral-900 dark:text-white">
                    {col.name}
                  </span>
                </div>
                <div className="mt-2 text-xs text-neutral-500 dark:text-neutral-400">
                  WIP-лимит: {col.wip_limit !== null ? col.wip_limit : 'без ограничений'}
                </div>
              </div>
            ))}
          </div>
          <ColumnManagerModal
            isOpen={isColumnModalOpen}
            columns={columns}
            onClose={() => setIsColumnModalOpen(false)}
            onColumnsChanged={loadColumns}
          />
        </div>
      )}
      {activeTab === 'general' && isAdmin && (
        <form onSubmit={handleSaveAppTitle} className="card-surface max-w-2xl space-y-4 p-6">
          <div>
            <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
              Название системы
            </h2>
            <p className="mt-0.5 text-sm text-neutral-500 dark:text-neutral-400">
              Отображается в верхнем левом углу интерфейса, на странице входа и во вкладке браузера.
            </p>
          </div>
          {titleError && (
            <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
              <AlertCircle className="h-4 w-4 shrink-0" />
              <span>{titleError}</span>
            </div>
          )}
          {titleNotice && (
            <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
              <CheckCircle2 className="h-4 w-4 shrink-0" />
              <span>{titleNotice}</span>
            </div>
          )}
          <div className="flex flex-wrap items-center gap-3">
            <input
              type="text"
              maxLength={80}
              required
              value={titleInput}
              onChange={(e) => setTitleInput(e.target.value)}
              placeholder="Например: Таск-менеджер"
              disabled={titleBusy}
              className="input-base max-w-md flex-1"
            />
            <button
              type="submit"
              disabled={titleBusy || !titleInput.trim()}
              className="btn-primary px-5"
            >
              <Save className="h-4 w-4" />
              <span>{titleBusy ? 'Сохранение...' : 'Сохранить'}</span>
            </button>
          </div>
        </form>
      )}
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/pages/LoginPage.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/pages/LoginPage.tsx
import React, { useState } from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { AlertCircle, Kanban, Moon, Sun } from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { useAuth } from '../context/AuthContext';
import { useBranding } from '../context/BrandingContext';
import { useTheme } from '../context/ThemeContext';

export const LoginPage: React.FC = () => {
  const { isAuthenticated, login } = useAuth();
  const { appTitle } = useBranding();
  const { isDark, toggleTheme } = useTheme();
  const location = useLocation();
  const [username, setUsername] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [isSubmitting, setIsSubmitting] = useState(false);

  const from =
    (location.state as { from?: { pathname?: string } } | null)?.from?.pathname || '/board';

  if (isAuthenticated) {
    return <Navigate to={from} replace />;
  }

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setIsSubmitting(true);
    try {
      await login({ username: username.trim(), password });
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Неверный логин или пароль.'));
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <div className="relative flex min-h-screen items-center justify-center bg-surface-lightMuted p-6 dark:bg-surface-darkMuted">
      <button
        type="button"
        onClick={toggleTheme}
        className="absolute right-5 top-5 flex h-11 items-center gap-2.5 rounded-xl border border-neutral-200 bg-white px-4 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:bg-neutral-800"
      >
        {isDark ? <Sun className="h-4 w-4" /> : <Moon className="h-4 w-4" />}
        <span>{isDark ? 'Светлая тема' : 'Темная тема'}</span>
      </button>

      <div className="card-surface w-full max-w-md p-8">
        <div className="mb-7 flex flex-col items-center text-center">
          <div className="mb-4 flex h-14 w-14 items-center justify-center rounded-2xl bg-neutral-900 text-white dark:bg-white dark:text-neutral-900">
            <Kanban className="h-7 w-7" />
          </div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            {appTitle}
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Вход в корпоративное рабочее пространство
          </p>
        </div>

        {error && (
          <div className="mb-5 flex items-start gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
            <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
            <span>{error}</span>
          </div>
        )}

        <form onSubmit={handleSubmit} className="space-y-4">
          <div>
            <label
              htmlFor="login-username"
              className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300"
            >
              Логин
            </label>
            <input
              id="login-username"
              type="text"
              required
              autoFocus
              autoComplete="username"
              value={username}
              onChange={(e) => setUsername(e.target.value)}
              placeholder="Введите ваш логин"
              className="input-base"
              disabled={isSubmitting}
            />
          </div>
          <div>
            <label
              htmlFor="login-password"
              className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300"
            >
              Пароль
            </label>
            <input
              id="login-password"
              type="password"
              required
              autoComplete="current-password"
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              placeholder="Введите пароль"
              className="input-base"
              disabled={isSubmitting}
            />
          </div>
          <button type="submit" disabled={isSubmitting} className="btn-primary mt-2 w-full">
            {isSubmitting ? 'Выполняется вход...' : 'Войти'}
          </button>
        </form>

        <p className="mt-6 text-center text-xs text-neutral-400 dark:text-neutral-500">
          Учётные записи создаёт и сбрасывает пароли только Администратор системы.
        </p>
      </div>
    </div>
  );
};
EOF

# -----------------------------------------------------------------------------
# frontend/src/App.tsx
# -----------------------------------------------------------------------------
cat << 'EOF' > frontend/src/App.tsx
import React, { useCallback, useState } from 'react';
import { Navigate, Route, Routes, useLocation } from 'react-router-dom';
import { Layout } from './components/layout/Layout';
import { TaskModal } from './components/task/TaskModal';
import { useAuth } from './context/AuthContext';
import { AnalyticsPage } from './pages/AnalyticsPage';
import { BoardPage } from './pages/BoardPage';
import { CalendarPage } from './pages/CalendarPage';
import { EmployeeTasksPage } from './pages/EmployeeTasksPage';
import { LoginPage } from './pages/LoginPage';
import { MyTasksPage } from './pages/MyTasksPage';
import { SettingsPage } from './pages/SettingsPage';

/** Защита маршрутов для авторизованных пользователей */
const RequireAuth: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { isAuthenticated, isLoading } = useAuth();
  const location = useLocation();

  if (isLoading) {
    return (
      <div className="flex min-h-screen items-center justify-center text-sm text-neutral-500 dark:text-neutral-400">
        Проверка сессии...
      </div>
    );
  }
  if (!isAuthenticated) {
    return <Navigate to="/login" state={{ from: location }} replace />;
  }
  return children;
};

/** Защита маршрута настроек / админки (Администратор, Руководитель или право управления колонками) */
const RequireSettingsAccess: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { canAccessSettings } = useAuth();
  if (!canAccessSettings) {
    return <Navigate to="/board" replace />;
  }
  return children;
};

interface TaskModalState {
  isOpen: boolean;
  taskId: number | null;
  defaultStatusId?: number;
}

export const App: React.FC = () => {
  const [modalState, setModalState] = useState<TaskModalState>({
    isOpen: false,
    taskId: null,
    defaultStatusId: undefined,
  });
  const [refreshKey, setRefreshKey] = useState(0);

  const openTask = useCallback((taskId: number) => {
    setModalState({ isOpen: true, taskId, defaultStatusId: undefined });
  }, []);

  const openCreateTask = useCallback((defaultStatusId?: number) => {
    setModalState({ isOpen: true, taskId: null, defaultStatusId });
  }, []);

  const closeModal = useCallback(() => {
    setModalState((prev) => ({ ...prev, isOpen: false }));
  }, []);

  const handleTaskSaved = useCallback(() => {
    setRefreshKey((k) => k + 1);
  }, []);

  return (
    <>
      <Routes>
        <Route path="/login" element={<LoginPage />} />
        <Route
          path="/"
          element={
            <RequireAuth>
              <Layout />
            </RequireAuth>
          }
        >
          <Route index element={<Navigate to="/board" replace />} />
          <Route
            path="board"
            element={
              <BoardPage
                onSelectTask={openTask}
                onCreateTask={openCreateTask}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="my-tasks"
            element={
              <MyTasksPage
                onSelectTask={openTask}
                onCreateTask={() => openCreateTask()}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="by-employees"
            element={
              <EmployeeTasksPage
                onSelectTask={openTask}
                onCreateTask={() => openCreateTask()}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="calendar"
            element={
              <CalendarPage
                onSelectTask={openTask}
                onCreateTask={() => openCreateTask()}
                refreshKey={refreshKey}
              />
            }
          />
          <Route path="analytics" element={<AnalyticsPage />} />
          <Route
            path="settings"
            element={
              <RequireSettingsAccess>
                <SettingsPage />
              </RequireSettingsAccess>
            }
          />
        </Route>
        <Route path="*" element={<Navigate to="/board" replace />} />
      </Routes>

      {/* Единое модальное окно задачи, доступное со всех экранов */}
      <TaskModal
        isOpen={modalState.isOpen}
        taskId={modalState.taskId}
        defaultStatusId={modalState.defaultStatusId}
        onClose={closeModal}
        onSaved={handleTaskSaved}
      />
    </>
  );
};

export default App;
EOF

# =============================================================================
# Права на вспомогательные скрипты, сборка и запуск Docker Compose
# =============================================================================
chmod +x prepare_offline.sh deploy_offline.sh
ok "Все исходные файлы проекта записаны, права на скрипты выданы."

log "Сборка и запуск контейнеров (up -d --build)..."
dc up -d --build

# Ожидание готовности контейнеров (healthcheck)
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

# Применение миграций БД и начальный seed
log "Выполнение миграций базы данных (alembic upgrade head)..."
dc exec -T backend alembic upgrade head
ok "Миграции базы данных успешно применены."

log "Запуск начальной инициализации БД (python -m app.db.seed)..."
dc exec -T backend python -m app.db.seed
ok "Инициализация БД (seed) завершена."

# Финальный вывод статуса и данных для входа
echo ""
echo "==================================================================="
ok "Тестовый проект Task Manager успешно развёрнут и запущен!"
echo "==================================================================="
dc ps
echo "==================================================================="
echo "  Директория проекта: $(pwd)"
echo "  Веб-интерфейс:      http://localhost:8080"
echo "  Swagger API Docs:   http://localhost:8080/api/docs"
echo ""
echo "  Тестовые учётные данные Администратора (из .env):"
echo "    Логин:  admin"
echo "    Пароль: AdminTestPass123"
echo "==================================================================="
