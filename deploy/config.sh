# Shared settings for the deploy scripts (sourced, not run).
DOMAIN="inversioneswilsongomez.tech"
APP_USER="inversiones"                       # Linux user that runs the API (not root)
APP_DIR="/opt/inversiones"                   # both repositories live here
BACKEND_DIR="$APP_DIR/backend"
FRONTEND_DIR="$APP_DIR/frontend"
WEB_ROOT="/var/www/inversiones"              # built frontend served by Nginx
STORAGE_DIR="/var/lib/inversiones/storage"   # client photos
BACKUP_DIR="/var/backups/inversiones"
BACKUP_KEEP_DAYS=14
DB_NAME="loan_management"
DB_USER="inversiones"
API_PORT=3000
SERVICE_NAME="inversiones-api"
NODE_MAJOR=22
FRONTEND_REPO="https://github.com/johnwilliamreyesg/frontend-inversiones-wilson-gomez.git"

# Runs a command as the app user (git and npm never run as root).
as_app() { sudo -u "$APP_USER" -H "$@"; }
step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
