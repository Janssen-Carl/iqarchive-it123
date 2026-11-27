#!/bin/bash
# Script:  iqarchive-install.sh
# Purpose: Turn a blank Ubuntu Server into a working IQArchive server without internet.
# Author:  Janssen Carl M. Marfil (BSIT 4A - Group 6, IQArchive)
# Usage:   sudo ./iqarchive-install.sh [--help | --files-only | --web-only]
# AI Note: Assisted by Google Gemini and Claude.

APP_DIR="/var/www/iqarchive"
DIST_DIR="/opt/iqarchive-dist"
BUNDLE="$DIST_DIR/iqarchive-app.tar.gz"
PACKAGES="nginx mysql-server php8.4-fpm php8.4-cli php8.4-mysql php8.4-mbstring
  php8.4-xml php8.4-curl php8.4-zip php8.4-gd php8.4-intl php8.4-bcmath
  python3-venv libgl1 libglib2.0-0t64 curl openssl"
MODE="all"

case "$1" in
  "")           ;;
  -h|--help)
    echo "Usage: sudo ./iqarchive-install.sh [OPTION]"
    echo "  --files-only   Only install packages and copy the app files"
    echo "  --web-only     Only set up the web server and services, then check"
    echo "Example: sudo ./iqarchive-install.sh"
    exit 0 ;;
  --files-only) MODE="files" ;;
  --web-only)   MODE="web" ;;
  *)            echo "[install] ERROR: unknown option '$1'. Try --help."; exit 2 ;;
esac
if [ $# -gt 1 ]; then
  echo "[install] ERROR: use one option only."
  exit 2
fi
if [ "$(id -u)" -ne 0 ]; then
  echo "[install] ERROR: run this as root (use sudo)."
  exit 2
fi
# Find the other scripts next to this one
cd "$(dirname "$0")" || exit 1

if [ "$MODE" != "web" ]; then
  # 1. Check the server and the app bundle
  DISK=$(df -Pm /var | tail -n 1 | tr -s ' ' | cut -d' ' -f4)
  MEMORY=$(free -m | grep '^Mem:' | tr -s ' ' | cut -d' ' -f2)
  if [ "$DISK" -lt 3000 ] || [ "$MEMORY" -lt 1500 ]; then
    echo "[install] ERROR: need 3000 MB free disk and 1500 MB memory (have $DISK and $MEMORY)."
    exit 2
  fi
  if [ ! -f "$BUNDLE" ]; then
    echo "[install] ERROR: app bundle not found: $BUNDLE"
    exit 2
  fi
  for NEEDED in iqarchive/artisan iqarchive/vendor/autoload.php iqarchive/public/build/manifest.json; do
    if ! tar -tzf "$BUNDLE" | grep -qx "$NEEDED"; then
      echo "[install] ERROR: the bundle is damaged or has no $NEEDED."
      exit 1
    fi
  done
  echo "[install] Checks passed ($DISK MB disk, $MEMORY MB memory)."

  # 2. Install only the missing packages
  MISSING=""
  for PACKAGE in $PACKAGES; do
    if ! dpkg -s "$PACKAGE" 2>/dev/null | grep -q 'Status: install ok installed'; then
      MISSING="$MISSING $PACKAGE"
    fi
  done
  if [ -z "$MISSING" ]; then
    echo "[install] All packages are already installed."
  else
    echo "[install] Installing:$MISSING"
    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y --no-download $MISSING; then
      echo "[install] ERROR: package install failed. Were they downloaded beforehand?"
      exit 1
    fi
  fi
  if ! systemctl enable --now mysql; then
    echo "[install] ERROR: MySQL did not start."
    exit 1
  fi

  # 3. Copy the app. A second run keeps .env, storage/ and .venv.
  WORK=$(mktemp -d) || exit 1
  if ! tar -xzf "$BUNDLE" -C "$WORK" --no-same-owner; then
    echo "[install] ERROR: unpacking the bundle failed."
    rm -rf "$WORK"
    exit 1
  fi
  mkdir -p "$APP_DIR" || exit 1
  # Remove the old code first
  rm -rf /var/www/iqarchive/app /var/www/iqarchive/bootstrap /var/www/iqarchive/config \
    /var/www/iqarchive/database /var/www/iqarchive/public /var/www/iqarchive/resources \
    /var/www/iqarchive/routes /var/www/iqarchive/vendor
  for ITEM in app bootstrap config database public resources routes vendor \
    artisan composer.json composer.lock .env.example; do
    cp -r "$WORK/iqarchive/$ITEM" "$APP_DIR/" || exit 1
  done
  if [ ! -d "$APP_DIR/storage" ]; then
    cp -r "$WORK/iqarchive/storage" "$APP_DIR/" || exit 1
  fi

  rm -rf /var/www/IQA-docs
  cp -r "$WORK/IQA-docs" /var/www/IQA-docs || exit 1
  chmod -R u=rwX,go=rX /var/www/IQA-docs
  rm -rf "$WORK"
  echo "[install] App files copied to $APP_DIR."

  if [ ! -d "$DIST_DIR/wheels" ]; then
    echo "[install] WARNING: no $DIST_DIR/wheels folder, so OCR was skipped."
  elif python3 -m venv "$APP_DIR/.venv" && "$APP_DIR/.venv/bin/pip" install --quiet --no-index \
    --find-links "$DIST_DIR/wheels" -r "$APP_DIR/resources/ocr/requirements.txt"; then
    echo "[install] OCR installed."
  else
    echo "[install] WARNING: OCR could not be installed. The rest still works."
  fi
fi

if [ "$MODE" = "files" ]; then
  echo "[install] Done: packages and files are in place."
  exit 0
fi

# 4 to 6. A full install runs the other three scripts
if [ "$MODE" = "all" ]; then
  for STEP in accounts config db-seed; do
    if ! bash "iqarchive-$STEP.sh"; then
      echo "[install] ERROR: iqarchive-$STEP.sh failed."
      exit 1
    fi
  done
fi
if [ ! -f "$APP_DIR/.env" ]; then
  echo "[install] ERROR: no .env yet. Run accounts, config and db-seed first."
  exit 2
fi

# 7. PHP-FPM runs as iqarchive. nginx passes PHP requests to it.
cat > /etc/php/8.4/fpm/pool.d/iqarchive.conf <<EOF || exit 1
[iqarchive]
user = iqarchive
group = iqarchive
listen = /run/php/iqarchive.sock
listen.owner = www-data
listen.group = www-data
listen.mode = 0660
pm = ondemand
pm.max_children = 10
php_admin_value[upload_max_filesize] = 64M
php_admin_value[post_max_size] = 64M
php_admin_value[memory_limit] = 512M
EOF

cat > /etc/nginx/sites-available/iqarchive <<EOF || exit 1
server {
  listen 80 default_server;
  listen [::]:80 default_server;
  server_name _;
  root $APP_DIR/public;
  index index.php;
  client_max_body_size 64M;

  location / {
    try_files \$uri \$uri/ /index.php?\$query_string;
  }
  location = /index.php {
    include snippets/fastcgi-php.conf;
    fastcgi_pass unix:/run/php/iqarchive.sock;
  }
  location ~ \.php\$ { return 404; }
  location ~ /\. { deny all; }
}
EOF
ln -sfn /etc/nginx/sites-available/iqarchive /etc/nginx/sites-enabled/iqarchive || exit 1
rm -f /etc/nginx/sites-enabled/default

cat > /etc/systemd/system/iqarchive-queue.service <<EOF || exit 1
[Unit]
Description=IQArchive queue worker
After=network.target mysql.service

[Service]
User=iqarchive
Group=iqarchive
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/php artisan queue:work --sleep=3 --tries=3 --timeout=3650
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/iqarchive-scheduler.service <<EOF || exit 1
[Unit]
Description=IQArchive scheduled tasks

[Service]
Type=oneshot
User=iqarchive
Group=iqarchive
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/php artisan schedule:run
EOF
cat > /etc/systemd/system/iqarchive-scheduler.timer <<EOF || exit 1
[Unit]
Description=Run IQArchive scheduled tasks every minute

[Timer]
OnCalendar=minutely
AccuracySec=1s

[Install]
WantedBy=timers.target
EOF

if ! nginx -t; then
  echo "[install] ERROR: the nginx settings have an error."
  exit 1
fi
systemctl daemon-reload || exit 1
for SERVICE in mysql php8.4-fpm nginx iqarchive-queue.service iqarchive-scheduler.timer; do
  if ! systemctl enable "$SERVICE" || ! systemctl restart "$SERVICE"; then
    echo "[install] ERROR: could not start $SERVICE."
    exit 1
  fi
done
echo "[install] Web server and background services are running."

for TRY in 1 2 3 4 5 6 7 8 9 10; do
  CODE=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1/login)
  if [ "$CODE" = "200" ]; then
    echo "[install] PASS: IQArchive responds at $(grep '^APP_URL=' "$APP_DIR/.env" | cut -d= -f2-)"
    exit 0
  fi
  sleep 3
done
echo "[install] FAIL: the sign-in page answered $CODE. See $APP_DIR/storage/logs/laravel.log"
exit 1
