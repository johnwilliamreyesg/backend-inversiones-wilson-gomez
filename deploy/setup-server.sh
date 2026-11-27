#!/usr/bin/env bash
# One-time server setup on Ubuntu 24.04. Run as root:
#   bash /opt/inversiones/backend/deploy/setup-server.sh
# Safe to run again: what is already done (database, .env, Nginx site) is kept.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DEPLOY_DIR/config.sh"

main() {
  [ "$(id -u)" -eq 0 ] || { echo "Ejecute este script como root."; exit 1; }
  local env_file="$BACKEND_DIR/.env"
  local first_install=false
  [ -f "$env_file" ] || first_install=true

  # Asked first, so the rest runs without stopping.
  if $first_install; then ask_admin; ask_r2; fi

  step "Zona horaria: America/Bogota"
  timedatectl set-timezone America/Bogota

  step "Paquetes del sistema (tarda unos minutos)"
  export DEBIAN_FRONTEND=noninteractive
  # Keep the server's own config files if a package asks (no questions mid-script).
  local keep_config=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
  apt-get update
  apt-get -y "${keep_config[@]}" upgrade
  apt-get install -y "${keep_config[@]}" sudo ca-certificates curl git rsync openssl nginx postgresql ufw fail2ban certbot python3-certbot-nginx

  step "Node.js $NODE_MAJOR"
  if ! command -v node >/dev/null || [ "$(node -p 'process.versions.node.split(".")[0]')" != "$NODE_MAJOR" ]; then
    curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | bash -
    apt-get install -y nodejs
  fi
  echo "Node $(node --version)"

  step "Usuario del sistema \"$APP_USER\" y carpetas"
  id "$APP_USER" >/dev/null 2>&1 || useradd --system --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"
  mkdir -p "$APP_DIR" "$STORAGE_DIR" "$WEB_ROOT" "$BACKUP_DIR"
  chown -R "$APP_USER:$APP_USER" "$APP_DIR" "$(dirname "$STORAGE_DIR")"
  chmod 700 "$BACKUP_DIR" "$(dirname "$STORAGE_DIR")"
  [ -d "$FRONTEND_DIR/.git" ] || as_app git clone "$FRONTEND_REPO" "$FRONTEND_DIR"

  if $first_install; then create_database_and_env "$env_file"; fi

  step "Backend: dependencias y migraciones"
  cd "$BACKEND_DIR"
  as_app npm ci --omit=dev
  as_app npx knex migrate:latest
  # Seeds are idempotent; the admin is created only on the first install.
  sudo --preserve-env=ADMIN_FULL_NAME,ADMIN_EMAIL,ADMIN_PASSWORD -u "$APP_USER" -H npx knex seed:run
  unset ADMIN_PASSWORD

  step "Frontend: compilar"
  cd "$FRONTEND_DIR"
  as_app npm ci
  as_app npm run build
  rsync -a --delete "$FRONTEND_DIR/dist/" "$WEB_ROOT/"

  step "Servicio de la API ($SERVICE_NAME)"
  install -m 644 "$DEPLOY_DIR/inversiones-api.service" "/etc/systemd/system/$SERVICE_NAME.service"
  systemctl daemon-reload
  systemctl enable "$SERVICE_NAME"
  systemctl restart "$SERVICE_NAME"

  step "Nginx"
  # Not overwritten on later runs: Certbot adds the HTTPS lines to this file.
  [ -f /etc/nginx/sites-available/inversiones ] || install -m 644 "$DEPLOY_DIR/nginx.conf" /etc/nginx/sites-available/inversiones
  ln -sf /etc/nginx/sites-available/inversiones /etc/nginx/sites-enabled/inversiones
  rm -f /etc/nginx/sites-enabled/default
  nginx -t
  systemctl reload nginx

  step "Firewall (solo SSH, HTTP y HTTPS) y fail2ban"
  ufw allow OpenSSH
  ufw allow 'Nginx Full'
  ufw --force enable
  # Extra protection against password guessing on SSH; the app works without it.
  systemctl enable --now fail2ban || echo "Aviso: fail2ban no arrancó (la app funciona igual)."

  step "Copia de seguridad diaria (2:30 a. m.)"
  echo "30 2 * * * root bash $DEPLOY_DIR/backup.sh >> /var/log/inversiones-backup.log 2>&1" > /etc/cron.d/inversiones-backup

  step "Comprobando la API"
  wait_for_api

  step "Comprobando Cloudflare R2 (fotos)"
  bash "$DEPLOY_DIR/check-r2.sh" || echo "Corrija el .env (nano $env_file), reinicie con: systemctl restart $SERVICE_NAME, y pruebe de nuevo: bash $DEPLOY_DIR/check-r2.sh"

  printf '\n\033[1;32mListo.\033[0m Falta el HTTPS (paso siguiente de la guía):\n'
  echo "  certbot --nginx -d $DOMAIN -d www.$DOMAIN"
}

ask_admin() {
  step "Datos del administrador de la app"
  read -rp "Nombre completo: " ADMIN_FULL_NAME
  read -rp "Correo (para entrar a la app): " ADMIN_EMAIL
  while true; do
    read -rsp "Contraseña (mínimo 8, con letras y números): " ADMIN_PASSWORD; echo
    read -rsp "Repítala: " repeated; echo
    if [ "$ADMIN_PASSWORD" != "$repeated" ]; then echo "No coinciden, intente de nuevo."
    elif [ ${#ADMIN_PASSWORD} -lt 8 ] || ! [[ "$ADMIN_PASSWORD" =~ [A-Za-z] && "$ADMIN_PASSWORD" =~ [0-9] ]]; then
      echo "Debe tener al menos 8 caracteres, letras y números."
    else break; fi
  done
  export ADMIN_FULL_NAME ADMIN_EMAIL ADMIN_PASSWORD
}

# Client photos go to a private Cloudflare R2 bucket (see the guide to create it).
ask_r2() {
  step "Datos de Cloudflare R2 (fotos de los clientes)"
  echo "Están en el panel de Cloudflare > R2 (ver la guía)."
  R2_ACCOUNT_ID="$(ask_required "Account ID: ")"
  R2_BUCKET="$(ask_required "Nombre del bucket: ")"
  R2_ACCESS_KEY_ID="$(ask_required "Access Key ID: ")"
  R2_SECRET_ACCESS_KEY="$(ask_required "Secret Access Key (no se ve al escribir): " -s)"
}

# Prompts until the answer is not empty. Pass -s to hide what is typed.
ask_required() {
  local prompt="$1" hidden="${2:-}" value=""
  while [ -z "$value" ]; do
    read -r $hidden -p "$prompt" value
    [ -n "$hidden" ] && echo >&2
    value="$(echo "$value" | tr -d '[:space:]')"
  done
  echo "$value"
}

create_database_and_env() {
  local env_file="$1"
  step "Base de datos y archivo .env (claves generadas al azar)"
  local db_password jwt_secret
  db_password="$(openssl rand -hex 24)"
  jwt_secret="$(openssl rand -hex 48)"
  cd /tmp
  if sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = '$DB_USER'" | grep -q 1; then
    sudo -u postgres psql -q -c "ALTER ROLE $DB_USER WITH LOGIN PASSWORD '$db_password'"
  else
    sudo -u postgres psql -q -c "CREATE ROLE $DB_USER WITH LOGIN PASSWORD '$db_password'"
  fi
  sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname = '$DB_NAME'" | grep -q 1 \
    || sudo -u postgres createdb -O "$DB_USER" "$DB_NAME"

  # The admin's password is NOT written here: the seed reads it from the environment.
  (umask 077; cat > "$env_file" <<EOF
NODE_ENV=production
APP_TIME_ZONE=America/Bogota
LOAN_ROUNDING_UNIT=1
BIWEEKLY_DUE_DATES=every_15_days
PORT=$API_PORT
CORS_ORIGINS=https://$DOMAIN
DB_HOST=localhost
DB_PORT=5432
DB_NAME=$DB_NAME
DB_USER=$DB_USER
DB_PASSWORD=$db_password
DB_SSL=false
JWT_SECRET=$jwt_secret
JWT_EXPIRES_IN=12h
STORAGE_DRIVER=r2
SIGNED_URL_TTL_SECONDS=3600
R2_ACCOUNT_ID=$R2_ACCOUNT_ID
R2_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID
R2_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY
R2_BUCKET=$R2_BUCKET
# Only used if STORAGE_DRIVER=local (photos on this server's disk).
LOCAL_STORAGE_DIR=$STORAGE_DIR
PUBLIC_API_URL=https://$DOMAIN
EOF
  )
  chown "$APP_USER:$APP_USER" "$env_file"
}

wait_for_api() {
  for _ in $(seq 1 20); do
    if curl -fsS "http://127.0.0.1:$API_PORT/api/health" >/dev/null 2>&1; then
      echo "La API responde."
      return 0
    fi
    sleep 1
  done
  echo "La API no responde. Revise: journalctl -u $SERVICE_NAME -n 50"
  return 1
}

main "$@"
