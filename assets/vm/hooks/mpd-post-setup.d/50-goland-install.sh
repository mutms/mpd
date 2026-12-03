#!/bin/bash
# Hook: install the GoLand backend from a seeded installer tarball if present.
set -euo pipefail

exec /opt/mpd/assets/vm/bin/goland-install-app
