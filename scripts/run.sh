#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
APP_PATH="$REPO_ROOT/build/Leið.app"

if [ ! -d "$APP_PATH" ]; then
    echo "Application bundle not found: $APP_PATH" >&2
    echo "Run ./scripts/build.sh first." >&2
    exit 1
fi

open "$APP_PATH"
echo "Launched application: $APP_PATH"
