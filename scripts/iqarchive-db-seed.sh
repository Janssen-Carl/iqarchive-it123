#!/bin/bash
# Script:  iqarchive-db-seed.sh
# Purpose: Create the IQArchive database and load starting data, make a backup, or restore one.
# Author:  Carl Justine O. Tuazon (BSIT 4A - Group 6, IQArchive)
# Usage:   sudo ./iqarchive-db-seed.sh [--export | --restore FILE | --reset] [--yes]
# AI Note: Assisted by Google Gemini and Claude.

APP_DIR="/var/www/iqarchive"
CONF="/etc/iqarchive/iqarchive.conf"
BACKUP_DIR="/var/backups/iqarchive"
SEED_FLAG="$APP_DIR/storage/.seeding"
ARTISAN="cd $APP_DIR && php artisan"

if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
  echo "Usage: sudo ./iqarchive-db-seed.sh [OPTION] [--yes]"
  echo "  (no option)       Create the database and load starting data if empty"
  echo "  --export          Back up the database and uploaded files"
  echo "  --restore FILE    Replace the data with a backup"
  echo "  --reset           Erase all data and load the starting data again"
  echo "  --yes             Do not ask before --restore or --reset"
  echo "Example: sudo ./iqarchive-db-seed.sh --export"
  exit 0
fi

# 1. Read the options
MODE="seed"
FILE=""
YES=""
case "$1" in
  "")        ;;
  --export)  MODE="export" ;;
  --reset)   MODE="reset"; YES="$2" ;;
  --restore) MODE="restore"; FILE="$2"; YES="$3" ;;
  *)         echo "[db-seed] ERROR: unknown option '$1'. Try --help."; exit 2 ;;
esac

# 2. Check everything before changing anything
if [ "$(id -u)" -ne 0 ]; then
  echo "[db-seed] ERROR: run this as root (use sudo)."
  exit 2
fi
if [ ! -f "$APP_DIR/.env" ]; then
  echo "[db-seed] ERROR: the app or its .env is missing. Run install or rebuild first."
  exit 2
fi
DB_PASSWORD=$(grep '^DB_PASSWORD=' "$CONF" | cut -d= -f2- | tr -d '\r')
if [ -z "$DB_PASSWORD" ]; then
  echo "[db-seed] ERROR: no DB_PASSWORD in $CONF. Run iqarchive-config.sh first."
  exit 2
fi

if ! mysql -u root -e "SELECT 1" > /dev/null; then
  echo "[db-seed] ERROR: MySQL is not running."
  exit 1
fi

if [ "$MODE" = "restore" ]; then
  if [ ! -f "$FILE" ]; then
    echo "[db-seed] ERROR: give a backup file that exists, after --restore."
    exit 2
  fi
  if ! gzip -t "$FILE" 2>/dev/null; then
    echo "[db-seed] ERROR: '$FILE' is damaged or not a .gz file."
    exit 1
  fi
  if ! tar -tzf "$FILE" | grep -qx 'database.sql' || ! tar -tzf "$FILE" | grep -q '^private/'; then
    echo "[db-seed] ERROR: '$FILE' is not an IQArchive backup."
    exit 1
  fi
  if tar -tzf "$FILE" | grep -Eq '^/|\.\./' || tar -tvzf "$FILE" | grep -q '^[lh]'; then
    echo "[db-seed] ERROR: '$FILE' has unsafe contents."
    exit 1
  fi
fi

# Ask before anything that deletes data
if [ "$MODE" = "restore" ] || [ "$MODE" = "reset" ]; then
  if [ "$YES" != "--yes" ]; then
    read -p "This replaces all current data. Type yes to continue: " ANSWER
    if [ "$ANSWER" != "yes" ]; then
      echo "[db-seed] Cancelled. Nothing was changed."
      exit 1
    fi
  fi
fi

# 3. Backup
if [ "$MODE" = "export" ]; then
  umask 077
  mkdir -p "$BACKUP_DIR" || exit 1
  WORK=$(mktemp -d) || exit 1
  OUT="$BACKUP_DIR/iqarchive-$(date +%Y%m%d-%H%M%S).tar.gz"
  if ! mysqldump -u root --single-transaction --no-tablespaces iqarchive > "$WORK/database.sql"; then
    echo "[db-seed] ERROR: the database dump failed."
    rm -rf "$WORK"
    exit 1
  fi
  tar -czf "$OUT" -C "$WORK" database.sql -C "$APP_DIR/storage/app" private
  RESULT=$?
  rm -rf "$WORK"
  if [ $RESULT -ne 0 ] || ! gzip -t "$OUT"; then
    echo "[db-seed] ERROR: writing the backup failed."
    exit 1
  fi
  echo "[db-seed] Backup saved and checked: $OUT"
  exit 0
fi

# 4. Create the database and its user
if [ "$MODE" = "restore" ] || [ "$MODE" = "reset" ]; then
  mysql -u root -e "DROP DATABASE IF EXISTS iqarchive" || exit 1
fi

mysql -u root <<EOF
CREATE DATABASE IF NOT EXISTS iqarchive CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'iqarchive'@'localhost' IDENTIFIED BY '$DB_PASSWORD';
ALTER USER 'iqarchive'@'localhost' IDENTIFIED BY '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON iqarchive.* TO 'iqarchive'@'localhost';
EOF
if [ $? -ne 0 ]; then
  echo "[db-seed] ERROR: creating the database failed."
  exit 1
fi
echo "[db-seed] Database and database user are ready."

# 5. Restore
if [ "$MODE" = "restore" ]; then
  umask 077
  WORK=$(mktemp -d) || exit 1
  if ! tar -xzf "$FILE" -C "$WORK" --no-same-owner || ! mysql -u root iqarchive < "$WORK/database.sql"; then
    echo "[db-seed] ERROR: loading the backup failed."
    rm -rf "$WORK"
    exit 1
  fi

  rm -rf /var/www/iqarchive/storage/app/private
  mv "$WORK/private" /var/www/iqarchive/storage/app/private || exit 1
  rm -rf "$WORK"
  chown -R iqarchive:iqarchive /var/www/iqarchive/storage/app/private || exit 1
  chmod -R u=rwX,g=rwX,o= /var/www/iqarchive/storage/app/private || exit 1
  rm -f "$SEED_FLAG"

  if ! su -s /bin/sh iqarchive -c "$ARTISAN migrate --force"; then
    echo "[db-seed] ERROR: updating the tables failed."
    exit 1
  fi
  echo "[db-seed] Restored from $FILE."
  exit 0
fi

# 6. Seed
if [ "$MODE" = "reset" ]; then
  rm -rf /var/www/iqarchive/storage/app/private/*
  rm -f "$SEED_FLAG"
fi
if [ -f "$SEED_FLAG" ]; then
  echo "[db-seed] ERROR: the last seeding stopped halfway. Run again with --reset."
  exit 1
fi
if ! su -s /bin/sh iqarchive -c "$ARTISAN migrate --force"; then
  echo "[db-seed] ERROR: creating the tables failed."
  exit 1
fi
USERS=$(mysql -u root -N -B -e "SELECT COUNT(*) FROM users" iqarchive) || exit 1
if [ "$USERS" -gt 0 ]; then
  echo "[db-seed] The database already has $USERS users, so no data was added."
  exit 0
fi
touch "$SEED_FLAG"
echo "[db-seed] Loading starting data. This can take a few minutes."
if ! su -s /bin/sh iqarchive -c "$ARTISAN db:seed --force && php artisan db:seed --class=DemoDataSeeder --force"; then
  echo "[db-seed] ERROR: loading the data failed."
  exit 1
fi
rm -f "$SEED_FLAG"
echo "[db-seed] Starting data loaded."
exit 0
