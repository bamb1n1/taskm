#!/usr/bin/env bash
set -euo pipefail
umask 077
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# Автобэкап Task-M (MySQL + вложения). Совместим с docker-compose 1.29 и docker compose v2.
# Cron (ежедневно в 02:30):
#   30 2 * * * /opt/taskm/scripts/backup_taskm.sh >> /var/log/taskm_backup.log 2>&1

PROJECT_DIR="${PROJECT_DIR:-/opt/taskm}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/taskm}"
RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-14}"
STAMP="$(date +%Y-%m-%d_%H-%M-%S)"

DB_OUT=""
ATT_OUT=""
cleanup_on_error() {
  echo "[$(date -Iseconds)] [ERROR] Сбой при создании бэкапа — удаление неполных архивов." >&2
  [[ -n "$DB_OUT" ]] && rm -f "$DB_OUT"
  [[ -n "$ATT_OUT" ]] && rm -f "$ATT_OUT"
  exit 1
}
trap cleanup_on_error ERR

if docker compose version >/dev/null 2>&1; then
  COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE=(docker-compose)
else
  echo "[$(date -Iseconds)] [ERROR] Не найден docker compose / docker-compose." >&2
  exit 1
fi

cd "$PROJECT_DIR"
if [[ -f ".env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source ".env"
  set +a
fi

mkdir -p "$BACKUP_DIR" && chmod 700 "$BACKUP_DIR"

DB_OUT="${BACKUP_DIR}/taskm_db_${STAMP}.sql.gz"
"${COMPOSE[@]}" exec -T db sh -c \
  'mysqldump --single-transaction --no-tablespaces -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE"' \
  | gzip -9 > "$DB_OUT"
if [[ ! -s "$DB_OUT" ]]; then echo "[ERROR] Дамп БД пуст" >&2; exit 1; fi
chmod 600 "$DB_OUT"

ATT_OUT="${BACKUP_DIR}/taskm_attachments_${STAMP}.tar.gz"
"${COMPOSE[@]}" exec -T backend tar -czf - -C /data attachments > "$ATT_OUT"
if [[ ! -s "$ATT_OUT" ]]; then echo "[ERROR] Архив вложений пуст" >&2; exit 1; fi
chmod 600 "$ATT_OUT"

trap - ERR
find "$BACKUP_DIR" -type f \( -name "taskm_db_*.sql.gz" -o -name "taskm_attachments_*.tar.gz" \) -mtime +"${RETENTION_DAYS}" -delete
echo "[$(date -Iseconds)] Бэкап завершён: $DB_OUT, $ATT_OUT (хранение: ${RETENTION_DAYS} дн.)."
