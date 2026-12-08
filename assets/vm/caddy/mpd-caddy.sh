#!/bin/bash
# mpd-caddy.sh — the project TLS frontdoor, run by mpd-caddy.service as
# the dev user (the only identity that can read the 0600 project keys
# under /srv/meta/). Renders the Caddyfile, starts caddy, and
# rebuilds-and-reloads on changes inside /srv/meta/.
#
# MPD_CADDY_BIND pins every vhost to the project address, so nothing is
# served on the VM's LAN address. The unit sets it.
set -euo pipefail

CADDYFILE="${CADDYFILE:-/run/mpd-caddy/Caddyfile}"
META_DIR="${META_DIR:-/srv/meta}"
GEN="${GEN:-/opt/mpd/assets/vm/caddy/gen-caddyfile.sh}"
# Must match `admin` in templates/header.caddyfile: reload talks to the
# admin API, and the default 2019 belongs to the apex caddy.
ADMIN="${MPD_CADDY_ADMIN:-localhost:2020}"

regenerate() {
    "$GEN" > "${CADDYFILE}.new"
    if ! caddy validate --config "${CADDYFILE}.new" --adapter caddyfile >/dev/null 2>&1; then
        echo "[mpd-caddy] generated Caddyfile failed validation; not reloading" >&2
        echo "--- generated Caddyfile (rejected) ---" >&2
        cat "${CADDYFILE}.new" >&2
        echo "--- end ---" >&2
        rm -f "${CADDYFILE}.new"
        return 1
    fi
    mv "${CADDYFILE}.new" "${CADDYFILE}"
}

# The initial render must succeed for first start. Later reload failures
# are logged and the previous Caddyfile keeps serving.
mkdir -p "$(dirname "$CADDYFILE")"
regenerate

caddy run --config "${CADDYFILE}" --adapter caddyfile --watch &
CADDY_PID=$!

# Watcher: rebuild on any change inside /srv/meta/.
mkdir -p "$META_DIR"
# A new directory is watched only after it exists, files written into it
# right away can be missed, so the creation of the directory alone triggers
# a rebuild too. Created files are reported again when written or moved.
inotifywait -m -r -e close_write,delete,moved_to,moved_from,create "$META_DIR" 2>/dev/null \
    | while read -r path event file; do
        if [[ "$event" == CREATE ]]; then
            continue
        fi
        # Coalesce bursts: a project create touches several files.
        sleep 0.5
        if regenerate; then
            # --force is required after cert rotation; see
            # docs/debugging.md "HTTPS serves a superseded certificate".
            caddy reload --config "${CADDYFILE}" --adapter caddyfile --force \
                --address "${ADMIN}" >/dev/null 2>&1 || true
        fi
    done &

# Keep the service alive on caddy.
wait "$CADDY_PID"
