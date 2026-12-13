#!/bin/bash
# mpd-cron.sh — run by mpd-cron.timer every minute. Runs each project
# type's cron.sh hook; a hook decides which of its projects need work and
# starts them in the background, so this returns within a second.
set -uo pipefail

# The timer has no login shell: same PATH as the dev user's shells.
# shellcheck source=/dev/null
source /opt/mpd/assets/vm/lib/bashrc-include.sh

for hook in /opt/mpd/assets/vm/project_types/*/cron.sh; do
    [ -f "$hook" ] || continue
    /bin/bash "$hook" || echo "mpd-cron: $hook failed" >&2
done
