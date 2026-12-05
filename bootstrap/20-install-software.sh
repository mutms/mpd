#!/bin/bash
# bootstrap/20-install-software.sh
#
# Idempotent Debian software pre-installation only, no configuration.
#
# Environment overrides:
#   MPD_APT_LOCK_TIMEOUT  seconds to wait for the dpkg lock (default 300)
#   MPD_APT_RETRIES       retries for stalled downloads (default 3)
#
#   bash <(wget -qO- https://raw.githubusercontent.com/mutms/mpd/main/bootstrap/20-install-software.sh)

set -euo pipefail

step() { printf '\n==> %s\n' "$*"; }
ok()   { printf '    ok: %s\n' "$*"; }
warn() { printf '    warn: %s\n' "$*"; }
die()  { printf 'Error: %s\n' "$*" >&2; exit 1; }

# DPkg::Lock::Timeout: apt's 120 s lock wait does not apply to apt-get,
# which gives up at once — and GNOME's packagekitd grabs the lock right
# after login. Acquire::Retries: one stalled CDN connection must not
# fail the run. force-confdef/confold: with no terminal to answer a
# conffile prompt, keep the installed version rather than hang.
MPD_APT_LOCK_TIMEOUT="${MPD_APT_LOCK_TIMEOUT:-300}"
MPD_APT_RETRIES="${MPD_APT_RETRIES:-3}"
apt_get() {
    sudo env DEBIAN_FRONTEND=noninteractive \
        apt-get -o DPkg::Lock::Timeout="${MPD_APT_LOCK_TIMEOUT}" \
                -o Acquire::Retries="${MPD_APT_RETRIES}" \
                -o Dpkg::Options::=--force-confdef \
                -o Dpkg::Options::=--force-confold \
                "$@"
}

step "OS gate"
[ -r /etc/os-release ] || die "/etc/os-release missing — cannot verify OS."
# shellcheck disable=SC1091
. /etc/os-release
[ "${ID:-}" = "debian" ] && [ "${VERSION_CODENAME:-}" = "trixie" ] \
    || die "bootstrap targets Debian Trixie (got ID=${ID:-?} VERSION_CODENAME=${VERSION_CODENAME:-?})."
ok "Debian Trixie"

step "Sudo precondition"
sudo -n true 2>/dev/null \
    || die "Passwordless sudo not configured. Run 10-passwordless-sudo.sh first."
ok "sudo -n true works"

step "apt-get update + dist-upgrade"
apt_get update -qq
apt_get dist-upgrade -y -qq
ok "operating system current"

# Sury for every PHP version Debian does not ship.
# PGDG has latest client that works with all PostgreSQL versions.
step "Third-party repositories (Sury PHP, PGDG)"
apt_get install -y -qq --no-install-recommends apt-transport-https ca-certificates curl gnupg2 lsb-release
curl -fsSL https://packages.sury.org/php/apt.gpg | sudo gpg --batch --yes --dearmor -o /usr/share/keyrings/sury-php.gpg
echo "deb [signed-by=/usr/share/keyrings/sury-php.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" \
    | sudo tee /etc/apt/sources.list.d/sury-php.list >/dev/null
curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc | sudo gpg --batch --yes --dearmor -o /usr/share/keyrings/pgdg.gpg
echo "deb [signed-by=/usr/share/keyrings/pgdg.gpg] https://apt.postgresql.org/pub/repos/apt/ $(lsb_release -sc)-pgdg main" \
    | sudo tee /etc/apt/sources.list.d/pgdg.list >/dev/null
apt_get update -qq
ok "sury-php + pgdg configured"

# Base tooling and build needs.
#
# bind9-dnsutils, not dnsutils: the latter is virtual and dpkg -s always
# reports it not-installed.
#
# libnss3-tools provides certutil for the Chromium NSS trust DB `mpd --vm-setup` writes to.
#
# locales-all, not locale-gen: Moodle needs all locales.
BASE_PKGS=(
    sudo openssl bash coreutils git wget curl ca-certificates systemd
    iproute2 iputils-ping bind9-dnsutils traceroute tcpdump lsof less psmisc
    jq build-essential pkg-config make libnss3-tools
    locales locales-all
    golang bzip2 xz-utils man-db
)

# What mpd's control plane needs at run time.
# catatonit + uidmap: podman needs them but does not pull them in under
#   --no-install-recommends. Deliberately no aardvark-dns: mpd's network
#   uses --disable-dns, and podman's resolver would take port 53 on the
#   gateway where mpd's resolver listens.
# wireguard-go: userspace fallback for kernels without WireGuard (Apple
#   containers); real VMs leave it unused.
# dnsmasq-base, not dnsmasq: the binary alone. The dnsmasq package adds a
#   second unit reading /etc/dnsmasq.conf, the sysadmin's file.
CONTROL_PKGS=(
    podman catatonit uidmap nftables
    wireguard-tools wireguard-go
    dnsmasq-base caddy
)

# The dev stack's Debian half: DB clients for every engine mpd runs, and
# inotify-tools for the project caddy's watcher. vim for convenience
STACK_PKGS=(
    postgresql-client mariadb-client default-mysql-client
    inotify-tools vim
)

# Basic PHP matrix to speed up provisioning, the rest is installed on demand.
PHP_VERSIONS="8.1 8.2 8.3 8.4 8.5"
PHP_EXTS="cli fpm curl gd intl mbstring pgsql soap xml zip mysql"
PHP_PKGS=()
for VER in $PHP_VERSIONS; do
    for EXT in $PHP_EXTS; do
        PHP_PKGS+=("php${VER}-${EXT}")
    done
done

# Tools for AI agents working on the VM.
AGENT_PKGS=(
    shellcheck shfmt ripgrep tree
    bash-completion bc file htop mc nano net-tools netcat-openbsd patch
    rsync screen socat strace time tmux unzip whois zip
)

# avahi-daemon advertises <hostname>.local over mDNS, which is how
# `ssh mpd-<NNN>` finds the VM; qemu-guest-agent shows a sandbox VM's
# address in hypervisors that ask.
GUEST_PKGS=(
    avahi-daemon qemu-guest-agent
)

# A minimal GNOME desktop and Chromium. Every VM gets them: AI agents use
# Chromium for screenshots, Behat drives it through chromium-driver, and
# the desktop shows a Behat run in a real browser (behat --profile=headed).
# Installing is all that happens here. The VM stays headless until
# `gnome-start` or `rdp-start`.
#
# gnome-session-xsession is the X11 session xrdp (`rdp-start`) needs.
# Dash to Dock, its Extensions app and dconf-cli give the desktop a dock.
# ffmpeg and the fonts make headless renders match a real desktop.
#
# --no-install-recommends below keeps the desktop from pulling in a network
# stack: the VM keeps the one it has.
DESKTOP_PKGS=(
    gnome-session gnome-session-xsession gdm3
    gnome-terminal gnome-control-center
    chromium chromium-driver xdg-utils
    gnome-shell-extension-dashtodock gnome-shell-extension-prefs dconf-cli
    ffmpeg fonts-noto-color-emoji
    fonts-liberation2 fonts-crosextra-carlito fonts-crosextra-caladea
    fonts-noto-core fonts-roboto fonts-open-sans fonts-firacode
)

# Document converters for `doc2md`: customer documents (docx, odt, xlsx,
# pdf, ...) become Markdown that agents can read. Signed Debian packages on
# purpose: agents never pip-install converters into scratch environments.
# LibreOffice (also for old binary formats) is opt-in (`office-install`, ~360 MB).
DOC_PKGS=(
    pandoc poppler-utils python3-openpyxl librsvg2-bin
)

ALL_PKGS=("${BASE_PKGS[@]}" "${CONTROL_PKGS[@]}" "${STACK_PKGS[@]}" "${PHP_PKGS[@]}" "${AGENT_PKGS[@]}" "${GUEST_PKGS[@]}" "${DESKTOP_PKGS[@]}" "${DOC_PKGS[@]}")

step "Package set (${#ALL_PKGS[@]} packages)"
missing=()
for pkg in "${ALL_PKGS[@]}"; do
    dpkg -s "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
done
if [ ${#missing[@]} -eq 0 ]; then
    ok "all installed"
else
    # Installing gdm3 makes the desktop the boot target and starts it.
    # Remember how the VM was, and put it back below.
    prev_target="$(systemctl get-default 2>/dev/null || true)"
    gdm_was_active=0
    systemctl is-active --quiet gdm3 2>/dev/null && gdm_was_active=1

    apt_get install -y -qq --no-install-recommends "${missing[@]}"
    ok "installed ${#missing[@]}: ${missing[*]}"

    now_target="$(systemctl get-default 2>/dev/null || true)"
    if [ -n "${prev_target}" ] && [ "${now_target}" != "${prev_target}" ]; then
        sudo systemctl set-default "${prev_target}" >/dev/null
        ok "boot target kept at ${prev_target} (the gdm3 install had set ${now_target})"
    fi
    if [ "${gdm_was_active}" = 0 ] && systemctl is-active --quiet gdm3 2>/dev/null; then
        sudo systemctl stop gdm3
        ok "stopped gdm3 (this VM was headless before) — 'gnome-start' brings the desktop up"
    fi
fi

# Enable always (symlinks only, works in an OCI build); start only when
# systemd is PID 1. Not fatal: without mDNS, reach the VM by its address.
step "Guest integration services"
systemd_running=0
[ -d /run/systemd/system ] && systemd_running=1

if sudo systemctl enable avahi-daemon >/dev/null 2>&1; then
    if [ "${systemd_running}" = 1 ]; then
        if sudo systemctl start avahi-daemon >/dev/null 2>&1; then
            ok "avahi-daemon active ($(hostname -s).local over mDNS)"
        else
            warn "avahi-daemon enabled but did not start — inspect: systemctl status avahi-daemon"
        fi
    else
        ok "avahi-daemon enabled (systemd not running here — starts on boot)"
    fi
else
    warn "avahi-daemon could not be enabled — mDNS discovery unavailable"
fi

# qemu-guest-agent allows some hypervisors to show VM ip.
if [ "${systemd_running}" = 1 ] && [ -e /dev/virtio-ports/org.qemu.guest_agent.0 ]; then
    if sudo systemctl start qemu-guest-agent >/dev/null 2>&1; then
        ok "qemu-guest-agent running"
    else
        warn "qemu-guest-agent did not start — inspect: systemctl status qemu-guest-agent"
    fi
else
    ok "qemu-guest-agent installed (idle — no hypervisor device on this VM)"
fi
