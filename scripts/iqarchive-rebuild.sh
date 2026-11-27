#!/bin/bash
# Script:  iqarchive-rebuild.sh
# Purpose: Rebuild IQArchive on a blank server by running the other scripts
#          in order, then confirm that it works.
# Author:  Cayla C. Villanueva (BSIT 4A - Group 6, IQArchive)
# Usage:   sudo ./iqarchive-rebuild.sh [--help]
# AI Note: Assisted by Google Gemini and Claude.

if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
  echo "Usage: sudo ./iqarchive-rebuild.sh [--help]"
  echo "Runs install, accounts, config and db-seed in order, then checks the app."
  echo "Example: sudo ./iqarchive-rebuild.sh"
  exit 0
fi
if [ $# -gt 0 ]; then
  echo "[rebuild] ERROR: unknown option '$1'. Try --help."
  exit 2
fi
if [ "$(id -u)" -ne 0 ]; then
  echo "[rebuild] ERROR: run this as root (use sudo)."
  exit 2
fi
# Find the other scripts next to this one
cd "$(dirname "$0")" || exit 1

# Check that every script is here before changing anything
for NAME in install accounts config db-seed; do
  if [ ! -f "iqarchive-$NAME.sh" ]; then
    echo "[rebuild] ERROR: iqarchive-$NAME.sh is missing."
    exit 2
  fi
done

# SECONDS is a Bash variable that counts the seconds since it was set
SECONDS=0

echo "[rebuild] Step 1 of 6: packages and app files"
bash iqarchive-install.sh --files-only || { echo "[rebuild] FAIL at step 1."; exit 1; }
echo "[rebuild] Step 2 of 6: accounts and permissions"
bash iqarchive-accounts.sh || { echo "[rebuild] FAIL at step 2."; exit 1; }
echo "[rebuild] Step 3 of 6: configuration"
bash iqarchive-config.sh || { echo "[rebuild] FAIL at step 3."; exit 1; }
echo "[rebuild] Step 4 of 6: database"
bash iqarchive-db-seed.sh || { echo "[rebuild] FAIL at step 4."; exit 1; }
echo "[rebuild] Step 5 of 6: web server and services"
bash iqarchive-install.sh --web-only || { echo "[rebuild] FAIL at step 5."; exit 1; }

echo "[rebuild] Step 6 of 6: final checks"
for TRY in 1 2 3 4 5 6 7 8 9 10; do
  HEALTH=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1/up)
  LOGIN=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1/login)
  DEMO=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1/dev/login/sysadmin)
  QUEUE=$(systemctl is-active iqarchive-queue.service)
  TIMER=$(systemctl is-active iqarchive-scheduler.timer)
  RESULT="health=$HEALTH login=$LOGIN demo=$DEMO queue=$QUEUE scheduler=$TIMER"
  if [ "$RESULT" = "health=200 login=200 demo=302 queue=active scheduler=active" ]; then
    echo "[rebuild]   $RESULT"
    echo "[rebuild] PASS: rebuilt in $((SECONDS / 60)) min $((SECONDS % 60)) sec."
    echo "[rebuild] Open $(grep '^APP_URL=' /var/www/iqarchive/.env | cut -d= -f2-)/dev/login/sysadmin"
    exit 0
  fi
  sleep 3
done
echo "[rebuild] FAIL after $SECONDS seconds: $RESULT"
exit 1
