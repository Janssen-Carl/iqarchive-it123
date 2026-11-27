#!/bin/bash
# Script:  iqarchive-accounts.sh
# Purpose: Create the 'iqarchive' user and group, make the app code read-only,
#          and make only storage/ and bootstrap/cache/ writable.
# Author:  Janice B. Barbacena (BSIT 4A - Group 6, IQArchive)
# Usage:   sudo ./iqarchive-accounts.sh [--help]
# AI Note: Assisted by Google Gemini and Claude.

APP_DIR="/var/www/iqarchive"

if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
  echo "Usage: sudo ./iqarchive-accounts.sh [--help]"
  echo "Creates the iqarchive user and group and sets file permissions on $APP_DIR."
  echo "Example: sudo ./iqarchive-accounts.sh"
  exit 0
fi
if [ $# -gt 0 ]; then
  echo "[accounts] ERROR: unknown option '$1'. Try --help."
  exit 2
fi
if [ "$(id -u)" -ne 0 ]; then
  echo "[accounts] ERROR: run this as root (use sudo)."
  exit 2
fi
if [ ! -f "$APP_DIR/artisan" ]; then
  echo "[accounts] ERROR: the app is not in $APP_DIR."
  exit 2
fi

# 1. Create the group and the user only if they are missing (safe to run twice)
if grep -q '^iqarchive:' /etc/group; then
  echo "[accounts] Group 'iqarchive' already exists."
else
  groupadd --system iqarchive || exit 1
  echo "[accounts] Created group 'iqarchive'."
fi
if grep -q '^iqarchive:' /etc/passwd; then
  echo "[accounts] User 'iqarchive' already exists."
else
  useradd --system -g iqarchive -d "$APP_DIR" -M -s /usr/sbin/nologin iqarchive || exit 1
  echo "[accounts] Created user 'iqarchive'."
fi

mkdir -p "$APP_DIR/storage" "$APP_DIR/bootstrap/cache" || exit 1

# 2. Code: root owns it, the app may only read it, others get nothing.
#    The capital X keeps "run" permission only where it is already set.
chown -R root:iqarchive "$APP_DIR" || exit 1
chmod -R u=rwX,g=rX,o= "$APP_DIR" || exit 1

# nginx may pass through the app folder, but only read public/
chmod 751 "$APP_DIR" || exit 1
chmod -R u=rwX,go=rX "$APP_DIR/public" || exit 1

# 3. Only these two folders are writable by the app
for DIR in "$APP_DIR/storage" "$APP_DIR/bootstrap/cache"; do
  chown -R iqarchive:iqarchive "$DIR" || exit 1
  chmod -R u=rwX,g=rwX,o= "$DIR" || exit 1
done

# 4. The settings file stays private to the app (step 2 changed it)
if [ -f "$APP_DIR/.env" ]; then
  chown iqarchive:iqarchive "$APP_DIR/.env" || exit 1
  chmod 600 "$APP_DIR/.env" || exit 1
fi

# 5. Test as iqarchive: it can write to storage/, but not to the code
if ! su -s /bin/sh iqarchive -c "test -w $APP_DIR/storage && test -w $APP_DIR/bootstrap/cache"; then
  echo "[accounts] ERROR: iqarchive cannot write to storage/ or bootstrap/cache/."
  exit 1
fi
if su -s /bin/sh iqarchive -c "test -w $APP_DIR/artisan || test -w $APP_DIR/public"; then
  echo "[accounts] ERROR: the app code should be read-only."
  exit 1
fi

echo "[accounts] Done: permissions set and tested on $APP_DIR."
exit 0
