#!/usr/bin/env bash
set -euo pipefail

# Регулярный автобэкап Task-M (MySQL + том вложений attachments_data)
# Пример cron (ежедневно в 02:30):
#   30 2 * * * /opt/taskm/scripts/backup_taskm.sh >> /var/log/taskm_backup.log 2>&1

PROJECT_DIR="${PROJECT_DIR:-/opt/taskm}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/taskm}"
RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-14}"
STAMP="$(date +%Y-%m-%d_%H-%M-%S)"

cd "$PROJECT_DIR"
if [[ -f ".env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source ".env"
  set +a
fi

mkdir -p "$BACKUP_DIR"

echo "[$(date -Iseconds)] Старт резервного копирования Task-M..."

# 1. Дамп MySQL (--single-transaction + --no-tablespaces для работы без PROCESS)
DB_OUT="${BACKUP_DIR}/taskm_db_${STAMP}.sql.gz"
docker compose exec -T db sh -c   'mysqldump --single-transaction --no-tablespaces -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE"'   | gzip -9 > "$DB_OUT"
echo "[$(date -Iseconds)] Дамп БД сохранён: $DB_OUT"

# 2. Архив вложений (/data/attachments из контейнера backend)
ATT_OUT="${BACKUP_DIR}/taskm_attachments_${STAMP}.tar.gz"
docker compose exec -T backend tar -czf - -C /data attachments > "$ATT_OUT"
echo "[$(date -Iseconds)] Архив вложений сохранён: $ATT_OUT"

# 3. Ротация старых бэкапов
find "$BACKUP_DIR" -type f \( -name "taskm_db_*.sql.gz" -o -name "taskm_attachments_*.tar.gz" \) -mtime +"${RETENTION_DAYS}" -delete
echo "[$(date -Iseconds)] Ротация завершена (хранение: ${RETENTION_DAYS} дн.)."
