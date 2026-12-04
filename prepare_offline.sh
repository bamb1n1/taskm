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

# 1.5. Запуск преддеплойных автотестов (пропустить: SKIP_TESTS=1 ./prepare_offline.sh)
if [[ "${SKIP_TESTS:-0}" != "1" ]] && [[ -x "${SCRIPT_DIR}/scripts/run_predeploy_tests.sh" ]]; then
  log "Запуск преддеплойных автотестов перед упаковкой офлайн-пакета..."
  "${SCRIPT_DIR}/scripts/run_predeploy_tests.sh" || fail "Преддеплойные автотесты не пройдены! Сборка пакета отменена."
fi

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
      ATTACHMENTS_MAX_TOTAL_MB: ${ATTACHMENTS_MAX_TOTAL_MB:-10240}
      ALLOW_DB_RESET: ${ALLOW_DB_RESET:-false}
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
if [[ -f "scripts/backup_taskm.sh" ]]; then cp scripts/backup_taskm.sh "${BUNDLE_DIR}/backup_taskm.sh" && chmod +x "${BUNDLE_DIR}/backup_taskm.sh"; fi

if [[ -f "docs/offline-deploy-guide.md" ]]; then
  cp docs/offline-deploy-guide.md "${BUNDLE_DIR}/README_DEPLOY.md"
fi

# 6. Генерация контрольных сумм SHA-256 для проверки целостности после переноса на флешке
log "Вычисление контрольных сумм SHA-256..."
(
  cd "$BUNDLE_DIR"
  if command -v sha256sum >/dev/null 2>&1; then
    SUM_FILES=("${ARCHIVE_NAME}" docker-compose.yml .env.example deploy_offline.sh)
    [[ -f "backup_taskm.sh" ]] && SUM_FILES+=(backup_taskm.sh)
    sha256sum "${SUM_FILES[@]}" > SHA256SUMS
  elif command -v shasum >/dev/null 2>&1; then
    SUM_FILES=("${ARCHIVE_NAME}" docker-compose.yml .env.example deploy_offline.sh)
    [[ -f "backup_taskm.sh" ]] && SUM_FILES+=(backup_taskm.sh)
    shasum -a 256 "${SUM_FILES[@]}" > SHA256SUMS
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
