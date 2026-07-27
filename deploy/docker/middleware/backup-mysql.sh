#!/usr/bin/env bash
# [P0 DR] MySQL scheduled backup script: prevents "host disk failure / accidental drop = total loss"
#
# Backup now:
#   bash deploy/docker/middleware/backup-mysql.sh
# Add to cron (daily 03:00, adjust paths to your env):
#   crontab -e  ->  0 3 * * * bash "${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}/deploy/docker/middleware/backup-mysql.sh" >> "${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}/deploy/docker/middleware/backups/cron.log" 2>&1
#
# Notes:
#   - Reuse the running cloud-mysql container to run mysqldump, compress and write to ./backups/
#   - Keep only the last 7 days of backups (find -mtime +7 -delete)
#   - Demo uses root/root123 in plaintext, acceptable locally only; in prod use a dedicated backup account + encryption + offsite (object storage) copy
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="${ROOT}/backups"
mkdir -p "$BACKUP_DIR"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="${BACKUP_DIR}/cloud-mysql-${TS}.sql.gz"

echo "[$(date '+%F %T')] Starting MySQL backup -> ${OUT}"
docker exec cloud-mysql sh -c 'exec mysqldump -uroot -proot123 --single-transaction --routines --triggers --all-databases' 2>/dev/null \
  | gzip > "$OUT"

# verify output file is non-empty
if [ ! -s "$OUT" ]; then
  echo "[$(date '+%F %T')] ERROR: backup file is empty, mysqldump likely failed" >&2
  rm -f "$OUT"
  exit 1
fi

# keep only last 7 days
find "$BACKUP_DIR" -name 'cloud-mysql-*.sql.gz' -mtime +7 -delete
echo "[$(date '+%F %T')] Backup complete, files kept now:"
ls -lh "$BACKUP_DIR" | tail -n +2
