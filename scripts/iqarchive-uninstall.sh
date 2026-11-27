#!/bin/bash
# Script:  iqarchive-uninstall.sh
# Purpose: Remove IQArchive, its service account and its database, and
#          nothing else on the server.
# Author:  Cayla C. Villanueva (BSIT 4A - Group 6, IQArchive)
# Usage:   sudo ./iqarchive-uninstall.sh [--help | --yes]
# AI Note: Assisted by Google Gemini and Claude.

case "$1" in
  "")    ;;
  --yes) ;;
  -h|--help)
    echo "Usage: sudo ./iqarchive-uninstall.sh [--yes]"
    echo "Removes the app, its services, web settings, database and account."
    echo "Packages, /opt/iqarchive-dist and backups are kept."
    echo "Example: sudo ./iqarchive-uninstall.sh --yes"
    exit 0 ;;
  *)     echo "[uninstall] ERROR: unknown option '$1'. Try --help."; exit 2 ;;
esac
if [ "$(id -u)" -ne 0 ]; then
  echo "[uninstall] ERROR: run this as root (use sudo)."
  exit 2
fi
if [ "$1" != "--yes" ]; then
  read -p "This deletes IQArchive and its data. Type yes to continue: " ANSWER
  if [ "$ANSWER" != "yes" ]; then
    echo "[uninstall] Cancelled. Nothing was changed."
    exit 1
  fi
fi

# 1. Stop the background services
for UNIT in iqarchive-scheduler.timer iqarchive-scheduler.service iqarchive-queue.service; do
  systemctl disable --now "$UNIT" > /dev/null 2>&1
  rm -f "/etc/systemd/system/$UNIT"
done
systemctl daemon-reload
echo "[uninstall] Services removed."

# 2. Remove only our web settings, and put nginx's default site back
rm -f /etc/nginx/sites-enabled/iqarchive /etc/nginx/sites-available/iqarchive
rm -f /etc/php/8.4/fpm/pool.d/iqarchive.conf
if [ -f /etc/nginx/sites-available/default ]; then
  ln -sfn /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default
fi
for SERVICE in php8.4-fpm nginx; do
  if systemctl is-active --quiet "$SERVICE"; then
    systemctl restart "$SERVICE" || exit 1
  fi
done
echo "[uninstall] Web server settings removed."

# 3. Remove database and users
if command -v mysql > /dev/null; then
  systemctl start mysql
  if ! mysql -u root -e "DROP DATABASE IF EXISTS iqarchive; DROP USER IF EXISTS 'iqarchive'@'localhost';"; then
    echo "[uninstall] ERROR: removing the database failed."
    exit 1
  fi
  echo "[uninstall] Database and database user removed."
fi

# 4. Remove files
rm -rf /var/www/iqarchive /var/www/IQA-docs /etc/iqarchive || exit 1
echo "[uninstall] App files and settings removed."

# 5. Remove the account
if grep -q '^iqarchive:' /etc/passwd; then
  pkill -u iqarchive && sleep 2
  userdel iqarchive || exit 1
  echo "[uninstall] Removed user 'iqarchive'."
fi
if grep -q '^iqarchive:' /etc/group; then
  groupdel iqarchive || exit 1
  echo "[uninstall] Removed group 'iqarchive'."
fi

# 6. Check that nothing is left
for LEFT in /var/www/iqarchive /var/www/IQA-docs /etc/iqarchive \
  /etc/nginx/sites-available/iqarchive /etc/php/8.4/fpm/pool.d/iqarchive.conf \
  /etc/systemd/system/iqarchive-queue.service /etc/systemd/system/iqarchive-scheduler.timer; do
  if [ -e "$LEFT" ]; then
    echo "[uninstall] FAIL: $LEFT is still there."
    exit 1
  fi
done
echo "[uninstall] PASS: IQArchive has been removed."
exit 0
