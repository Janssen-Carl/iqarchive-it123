#!/bin/bash
# Script:  build-bundle.sh
# Purpose: Build iqarchive-app.tar.gz on the laptop (not one of the six VM
#          scripts). Run it in Git Bash after changing the app.
# Author:  Janssen Carl M. Marfil (BSIT 4A - Group 6, IQArchive)
# Usage:   ./tools/build-bundle.sh [path to the iqarchive folder]
# Needs:   git, composer and npm, with vendor/ and node_modules/ already installed.
# AI Note: Written with the help of Claude.

set -euo pipefail

HERE=$(cd "$(dirname "$0")/.." && pwd)
# The app lives in its own repository, by default in a folder next to this one
ROOT=$(cd "${1:-$HERE/../iqarchive}" && pwd)
SRC="$ROOT/v2/src"
DIST="$HERE/dist"
BUNDLE="$DIST/iqarchive-app.tar.gz"

die() { echo "[bundle] ERROR: $1" >&2; exit 1; }

[ -d "$SRC/vendor" ] || die "Run 'composer install' in v2/src first."
[ -d "$SRC/node_modules" ] || die "Run 'npm ci' in v2/src first."

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/iqarchive"
mkdir -p "$APP" "$DIST"

echo "[bundle] Building the frontend"
(cd "$SRC" && npm run build >/dev/null) || die "npm run build failed."

# Only files that git tracks are copied, so .env, databases, uploads and logs
# on this laptop can never end up in the bundle
echo "[bundle] Copying the app"
(cd "$SRC" && git ls-files -z -- app bootstrap config database public resources routes storage \
  artisan composer.json composer.lock .env.example \
  | tar --null -T - -cf -) | tar -xf - -C "$APP"
cp -r "$SRC/public/build" "$APP/public/build"

# A copy of vendor/ without the developer packages. Nothing is downloaded,
# and your own vendor/ is not touched.
echo "[bundle] Preparing vendor/ without developer packages"
cp -r "$SRC/vendor" "$APP/vendor"
(cd "$APP" && COMPOSER_DISABLE_NETWORK=1 composer install --no-dev --optimize-autoloader \
  --no-scripts --no-interaction --quiet) || die "composer install failed."
rm -f "$APP"/bootstrap/cache/*.php

cp -r "$ROOT/v2/IQA-docs" "$STAGE/IQA-docs"

for file in artisan vendor/autoload.php public/build/manifest.json; do
  [ -f "$APP/$file" ] || die "Missing $file."
done

echo "[bundle] Packing"
tar -czf "$BUNDLE" -C "$STAGE" iqarchive IQA-docs
gzip -t "$BUNDLE" || die "The archive is damaged."

echo "[bundle] Done: $BUNDLE ($(du -h "$BUNDLE" | cut -f1))"
