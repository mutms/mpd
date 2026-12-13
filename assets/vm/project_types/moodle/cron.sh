#!/bin/bash
# cron.sh — Moodle hook of mpd-cron.timer. Every minute it starts mdl-cron
# in the background for each started Moodle project that sets
# MPD_MOODLE_CRON=1, logging to /srv/data/<project>/moodle_cron.log.
set -uo pipefail

LOG_MAX_BYTES=$((5 * 1024 * 1024))

for dir in /srv/projects/*/; do
    project=$(basename "$dir")
    (
        cd "$dir" || exit 0
        # shellcheck source=/dev/null
        source /opt/mpd/assets/vm/project_types/moodle/scripts/mpd-env.sh || exit 0
        [ "${MPD_MOODLE_CRON:-0}" = "1" ] || exit 0
        status=$(moodle_status) || exit 0
        [ "$(jq -r '.type' <<<"$status")" = "moodle" ] || exit 0
        [ "$(jq -r '.status' <<<"$status")" = "started" ] || exit 0
        [ "$(jq -r '.configured' <<<"$status")" = "true" ] || exit 0

        log="/srv/data/${project}/moodle_cron.log"
        if [ -f "$log" ] && [ "$(stat -c %s "$log")" -gt "$LOG_MAX_BYTES" ]; then
            mv -f "$log" "${log}.1"
        fi
        setsid mdl-cron >>"$log" 2>&1 </dev/null &
    ) </dev/null
done
