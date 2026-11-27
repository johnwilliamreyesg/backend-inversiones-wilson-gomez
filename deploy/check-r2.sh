#!/usr/bin/env bash
# Checks that the R2 settings in .env work: uploads and deletes a tiny test file
# with the same code the app uses. Run as root:
#   bash /opt/inversiones/backend/deploy/check-r2.sh
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DEPLOY_DIR/config.sh"

cd "$BACKEND_DIR"
as_app node -e '
const env = require("./src/config/env");
const { R2FileStorage } = require("./src/storage/r2-file-storage");
if (env.storage.driver !== "r2") {
  console.log("STORAGE_DRIVER no es r2: las fotos se guardan en el disco del servidor.");
  process.exit(0);
}
const storage = new R2FileStorage({ ...env.storage.r2, signedUrlTtlSeconds: 60 });
const key = "connection-check.txt";
storage
  .put(key, Buffer.from("ok"), "text/plain")
  .then(() => storage.delete([key]))
  .then(() => console.log("Cloudflare R2: conexión correcta (bucket " + env.storage.r2.bucket + ")."))
  .catch((error) => {
    console.error("Cloudflare R2 NO funciona: " + error.message);
    console.error("Revise R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY y R2_BUCKET en /opt/inversiones/backend/.env");
    process.exit(1);
  });
'
