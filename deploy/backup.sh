#!/usr/bin/env bash
# Backup of the database and the client photos. Runs every night from cron
# (/etc/cron.d/inversiones-backup) and before every update. Run as root.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DEPLOY_DIR/config.sh"

umask 077
mkdir -p "$BACKUP_DIR"
stamp="$(date +%F_%H%M)"
cd /tmp

sudo -u postgres pg_dump -Fc "$DB_NAME" > "$BACKUP_DIR/db_$stamp.dump"
saved="db_$stamp.dump"
# Photos normally live in Cloudflare R2; this only covers STORAGE_DRIVER=local.
if [ -n "$(ls -A "$STORAGE_DIR" 2>/dev/null)" ]; then
  tar -czf "$BACKUP_DIR/photos_$stamp.tar.gz" -C "$(dirname "$STORAGE_DIR")" "$(basename "$STORAGE_DIR")"
  saved="$saved, photos_$stamp.tar.gz"
fi
find "$BACKUP_DIR" -type f -mtime +"$BACKUP_KEEP_DAYS" -delete

echo "$(date '+%F %T') copia OK: $saved"
