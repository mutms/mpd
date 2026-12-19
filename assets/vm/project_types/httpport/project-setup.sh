#!/bin/bash
# project-setup.sh <project-name>
# Run by `mpd start <project>` for an httpport project. Prints guidance
# only: mpd publishes the front door (configure.sh) and does not build
# or run the application.
set -euo pipefail

PROJECT_NAME="$1"
EFFECTIVE_FILE="/srv/meta/${PROJECT_NAME}/effective.json"

if [ ! -f "$EFFECTIVE_FILE" ]; then
    echo "Error: ${EFFECTIVE_FILE} missing — run mpd start ${PROJECT_NAME} first" >&2
    exit 1
fi

# Exports MPD_ZONE for the message below.
# shellcheck source=/dev/null
source /opt/mpd/assets/vm/lib/source-mpd-env.sh

PORT=$(jq -r '.port' "$EFFECTIVE_FILE")

echo ""
echo "https://${PROJECT_NAME}.${MPD_ZONE}/ is wired up: caddy terminates TLS and"
echo "proxies to localhost:${PORT}. It answers once your application listens there."
