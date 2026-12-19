#!/bin/bash
# configure.sh <project-name>
# Idempotent configure step for an httpport project, run by `mpd start`.
# Publishes the front door only: https://<project>.<zone>/ reverse-proxied
# to localhost:$MPD_HTTP_PORT on the VM. The port is required; there is no
# default. See docs/usage.md (httpport). effective.json marks the project
# configured; its empty database fields mean no DB.
set -euo pipefail

PROJECT_NAME="$1"
PROJECT_DIR="/srv/projects/${PROJECT_NAME}"
TYPE_DIR="/opt/mpd/assets/vm/project_types/httpport"

if [ ! -d "$PROJECT_DIR" ]; then
    echo "Error: ${PROJECT_DIR} does not exist — run mpd init ${PROJECT_NAME} first" >&2
    exit 1
fi

# Re-apply template/ first so mpd.env exists for source-mpd-env.sh
# below and older projects pick up new template files.
# shellcheck source=/dev/null
. /opt/mpd/assets/vm/lib/project-template.sh
apply_project_template "$PROJECT_NAME" "$TYPE_DIR"

# Provides MPD_ZONE (and fails loudly without it).
# shellcheck source=/dev/null
source /opt/mpd/assets/vm/lib/source-mpd-env.sh

PORT="${MPD_HTTP_PORT:-}"
if [ -z "$PORT" ]; then
    echo "Error: MPD_HTTP_PORT is not set — an httpport project must name the port its application listens on." >&2
    echo "Set it in ${PROJECT_DIR}/mpd.env, or run: mpd start ${PROJECT_NAME} MPD_HTTP_PORT=<port>" >&2
    exit 1
fi
# Ports below 1024 are refused: they need root, and 80/443 are caddy's own,
# so proxying there would loop.
if ! [[ "$PORT" =~ ^[1-9][0-9]{3,4}$ ]] || [ "$PORT" -lt 1024 ] || [ "$PORT" -gt 65535 ]; then
    echo "Error: MPD_HTTP_PORT='${PORT}' is not a port number from 1024 to 65535 (${PROJECT_DIR}/mpd.env)." >&2
    exit 1
fi

# /srv/meta is dev-owned, so a plain mkdir works.
mkdir -p "/srv/meta/${PROJECT_NAME}"

# caddy terminates TLS and reverse-proxies to the application. The upstream
# is the name localhost, not an IP, so caddy and an application told to
# listen on "localhost" resolve it the same way.
cat > "/srv/meta/${PROJECT_NAME}/urls.json" <<JSON
[
  {
    "label": "main",
    "kind": "web",
    "url": "https://${PROJECT_NAME}.${MPD_ZONE}/",
    "backend": {
      "type": "reverse-proxy",
      "upstream": "http://localhost:${PORT}"
    }
  }
]
JSON

# Empty dbTag keeps mpd from provisioning a database. "port" lets mpd warn
# when another project claims the same upstream port.
cat > "/srv/meta/${PROJECT_NAME}/effective.json" <<JSON
{
  "port": ${PORT},
  "dbTag": "",
  "dbEngine": "",
  "dbVersion": "",
  "databaseId": ""
}
JSON

echo "Done: '${PROJECT_NAME}' configured (httpport — https://${PROJECT_NAME}.${MPD_ZONE}/ → localhost:${PORT})."
