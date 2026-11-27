#!/bin/bash
# Script:  iqarchive-config.sh
# Purpose: Create the settings file and write the app's .env, readable only
#          by the 'iqarchive' account.
# Author:  Vince Mathew O. Temajo (BSIT 4A - Group 6, IQArchive)
# Usage:   sudo ./iqarchive-config.sh [--help]
# AI Note: Assisted by Google Gemini and Claude.

APP_DIR="/var/www/iqarchive"
CONF="/etc/iqarchive/iqarchive.conf"
ENV_FILE="$APP_DIR/.env"

if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
  echo "Usage: sudo ./iqarchive-config.sh [--help]"
  echo "Writes $ENV_FILE using $CONF (created if missing)."
  echo "Example: sudo ./iqarchive-config.sh"
  exit 0
fi
if [ $# -gt 0 ]; then
  echo "[config] ERROR: unknown option '$1'. Try --help."
  exit 2
fi
if [ "$(id -u)" -ne 0 ]; then
  echo "[config] ERROR: run this as root (use sudo)."
  exit 2
fi
if [ ! -f "$APP_DIR/artisan" ]; then
  echo "[config] ERROR: the app is not in $APP_DIR."
  exit 2
fi
if ! grep -q '^iqarchive:' /etc/passwd; then
  echo "[config] ERROR: user 'iqarchive' is missing. Run iqarchive-accounts.sh first."
  exit 2
fi

# Files made from here on are private to their owner
umask 077

# 1. Create the settings file once, with a random database password
if [ ! -f "$CONF" ]; then
  mkdir -p /etc/iqarchive || exit 1
  echo "# IQArchive settings. Keep this file private (root, mode 600)." > "$CONF"
  echo "DB_PASSWORD=$(openssl rand -hex 24)" >> "$CONF"
  echo "# Leave APP_URL empty to use the VM's current address." >> "$CONF"
  echo "APP_URL=" >> "$CONF"
  echo "[config] Created $CONF."
fi
if [ "$(stat -c '%U %a' "$CONF")" != "root 600" ]; then
  echo "[config] ERROR: $CONF must be owned by root with mode 600."
  exit 2
fi

# 2. Read the values. The file is only read, never run.
DB_PASSWORD=$(grep '^DB_PASSWORD=' "$CONF" | cut -d= -f2- | tr -d '\r')
if ! echo "$DB_PASSWORD" | grep -Eq '^[A-Za-z0-9_.-]{12,}$'; then
  echo "[config] ERROR: DB_PASSWORD needs 12 or more letters, numbers, _ . or -"
  exit 2
fi
APP_URL=$(grep '^APP_URL=' "$CONF" | cut -d= -f2- | tr -d '\r')
if [ -z "$APP_URL" ]; then
  IP=$(hostname -I | tr ' ' '\n' | grep '^192\.168\.56\.' | head -n 1)
  if [ -z "$IP" ]; then
    IP=$(hostname -I | cut -d' ' -f1)
  fi
  APP_URL="http://$IP"
fi

# 3. Keep the old app key, so a second run does not sign everyone out
APP_KEY=""
if [ -f "$ENV_FILE" ]; then
  APP_KEY=$(grep '^APP_KEY=' "$ENV_FILE" | cut -d= -f2-)
fi
if [ -z "$APP_KEY" ]; then
  APP_KEY="base64:$(openssl rand -base64 32)"
  echo "[config] Made a new APP_KEY."
else
  echo "[config] Keeping the existing APP_KEY."
fi

# 4. Write .env
cat > "$ENV_FILE" <<EOF
APP_NAME=IQArchive
APP_ENV=local
APP_KEY=$APP_KEY
APP_DEBUG=false
APP_URL=$APP_URL

LOG_CHANNEL=stack
LOG_STACK=single
LOG_LEVEL=info

DB_CONNECTION=mysql
DB_HOST=127.0.0.1
DB_PORT=3306
DB_DATABASE=iqarchive
DB_USERNAME=iqarchive
DB_PASSWORD=$DB_PASSWORD

SESSION_DRIVER=database
SESSION_LIFETIME=60
CACHE_STORE=database
QUEUE_CONNECTION=database
DB_QUEUE_RETRY_AFTER=3700

FILESYSTEM_DISK=local
MAIL_MAILER=log
MAIL_FROM_ADDRESS=iqarchive@localhost
MAIL_FROM_NAME=IQArchive

OCR_PYTHON=$APP_DIR/.venv/bin/python
OCR_PAGE_TIMEOUT=300
OCR_TIMEOUT=3600

FEATURE_INSTITUTIONAL_ACCREDITATION=true
EOF
if [ $? -ne 0 ]; then
  echo "[config] ERROR: could not write $ENV_FILE."
  exit 1
fi

# 5. Only the app account may read it
chown iqarchive:iqarchive "$ENV_FILE" || exit 1
chmod 600 "$ENV_FILE" || exit 1
echo "[config] Wrote $ENV_FILE for $APP_URL."

# 6. Let Laravel rebuild its package list and forget old settings
if [ -f "$APP_DIR/vendor/autoload.php" ]; then
  umask 027
  if ! su -s /bin/sh iqarchive -c "cd $APP_DIR && php artisan package:discover && php artisan config:clear"; then
    echo "[config] ERROR: Laravel could not start with the new settings."
    exit 1
  fi
fi

# 7. Test: the web server account must not be able to read it
if su -s /bin/sh www-data -c "test -r $ENV_FILE" 2>/dev/null; then
  echo "[config] ERROR: the web server account can read $ENV_FILE."
  exit 1
fi

echo "[config] Done: configuration is ready."
exit 0
