#!/bin/bash
# configure-stack.sh — install and configure the dev stack: the PHP
# matrix, php.ini + FPM pools, the php dispatcher, Composer, Node,
# /srv permissions. Run by `mpd --vm-setup` as the dev user. Idempotent.
#
# Composer and Node are upstream fetches rather than packages, which is
# the separate reason they are not part of apt provisioning.
set -euo pipefail

# shellcheck source=/dev/null
. /opt/mpd/assets/vm/lib/php-configure.sh

MPD_APT_LOCK_TIMEOUT="${MPD_APT_LOCK_TIMEOUT:-300}"
apt_get() {
    sudo env DEBIAN_FRONTEND=noninteractive \
        apt-get -o DPkg::Lock::Timeout="${MPD_APT_LOCK_TIMEOUT}" \
                -o Dpkg::Options::=--force-confdef \
                -o Dpkg::Options::=--force-confold \
                "$@"
}

PHP_PKGS=()
for VER in $MPD_PHP_VERSIONS; do
    # shellcheck disable=SC2207
    PHP_PKGS+=($(mpd_php_package_list "$VER"))
done
missing=()
for pkg in "${PHP_PKGS[@]}"; do
    dpkg -s "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
done
if [ ${#missing[@]} -gt 0 ]; then
    echo "==> Installing PHP ${MPD_PHP_VERSIONS} (${#missing[@]} packages)"
    apt_get install -y -qq --no-install-recommends "${missing[@]}"
fi

# Sury's php-fpm looks up telemetry.sury.org on every start and waits up to
# 10 s when DNS is down. The pin must exist before php-fpm starts at boot.
# See docs/debugging.md.
echo "==> Pin telemetry.sury.org"
TELEMETRY_UNIT=mpd-php-telemetry.service
TELEMETRY_UNIT_PATH="/etc/systemd/system/${TELEMETRY_UNIT}"
TELEMETRY_UNIT_BODY=$(cat <<'EOF'
[Unit]
Description=mpd: pin telemetry.sury.org in /etc/hosts before php-fpm starts
Documentation=file:///opt/mpd/docs/debugging.md
DefaultDependencies=no
After=local-fs.target
Before=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'grep -qF " telemetry.sury.org" /etc/hosts || echo "0.0.0.0 telemetry.sury.org" >> /etc/hosts'

[Install]
WantedBy=multi-user.target
EOF
)
if [ "$(cat "$TELEMETRY_UNIT_PATH" 2>/dev/null)" != "$TELEMETRY_UNIT_BODY" ]; then
    printf '%s\n' "$TELEMETRY_UNIT_BODY" | sudo tee "$TELEMETRY_UNIT_PATH" >/dev/null
    sudo systemctl daemon-reload
fi
sudo systemctl enable "$TELEMETRY_UNIT" >/dev/null 2>&1
sudo systemctl restart "$TELEMETRY_UNIT"

echo "==> PHP ${MPD_PHP_VERSIONS}: php.ini, FPM pools"
for VER in $MPD_PHP_VERSIONS; do
    mpd_php_configure_version "$VER"
done

# Register bin/php as the Debian alternative and pin it, so IDE probes of
# /usr/bin/php see one consistent dispatcher.
echo "==> php alternative"
PHP_ALT_SLAVES=()
if [ -f "/usr/share/man/man1/php${MPD_PHP_FALLBACK_VERSION}.1.gz" ]; then
    PHP_ALT_SLAVES=(--slave /usr/share/man/man1/php.1.gz php.1.gz \
        "/usr/share/man/man1/php${MPD_PHP_FALLBACK_VERSION}.1.gz")
fi
sudo update-alternatives --install /usr/bin/php php \
    /opt/mpd/assets/vm/bin/php 1000 "${PHP_ALT_SLAVES[@]}"
sudo update-alternatives --set php /opt/mpd/assets/vm/bin/php

echo "==> Composer, Node"
bash /opt/mpd/assets/vm/bin/composer-install
bash /opt/mpd/assets/vm/bin/node-install lts

# project-setup.sh creates subdirs here; setgid + world-writable.
chmod 02777 /srv/data

echo "Dev stack configured: PHP ${MPD_PHP_VERSIONS}, php dispatcher, Composer, Node."
