#!/usr/bin/env bash
# Puts the latest version from GitHub online. Run as root:
#   bash /opt/inversiones/backend/deploy/update.sh
# Everything is inside main() so bash reads the whole script before
# "git pull" may change this very file.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DEPLOY_DIR/config.sh"

main() {
  [ "$(id -u)" -eq 0 ] || { echo "Ejecute este script como root."; exit 1; }

  step "Copia de seguridad antes de actualizar"
  bash "$DEPLOY_DIR/backup.sh"

  step "Backend"
  cd "$BACKEND_DIR"
  as_app git pull --ff-only
  as_app npm ci --omit=dev
  as_app npx knex migrate:latest

  step "Frontend"
  cd "$FRONTEND_DIR"
  as_app git pull --ff-only
  as_app npm ci
  as_app npm run build
  rsync -a --delete "$FRONTEND_DIR/dist/" "$WEB_ROOT/"

  step "Reiniciando la API"
  systemctl restart "$SERVICE_NAME"
  for _ in $(seq 1 20); do
    if curl -fsS "http://127.0.0.1:$API_PORT/api/health" >/dev/null 2>&1; then
      printf '\n\033[1;32mActualizado.\033[0m Backend %s, frontend %s\n' \
        "$(as_app git -C "$BACKEND_DIR" log -1 --format=%h)" "$(as_app git -C "$FRONTEND_DIR" log -1 --format=%h)"
      return 0
    fi
    sleep 1
  done
  echo "La API no responde. Revise: journalctl -u $SERVICE_NAME -n 50"
  exit 1
}

main "$@"
