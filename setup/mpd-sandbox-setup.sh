#!/bin/bash
# setup/mpd-sandbox-setup.sh
#
# Turn a fresh Debian Trixie install into a self-contained mpd SANDBOX:
# mpd built in place, a self-signed CA generated in the VM, the platform
# brought up, and a demo site one command away. Run it ON THE VM, as
# your dev user (not root). It needs the hostname set to mpd-<NNN>.
# Idempotent — safe to re-run after a partial step.
#
# WARNING: a sandbox deliberately weakens VM security (passwordless
# sudo, a self-signed CA in the system trust store, persistent host
# keys). Only on a wipe-and-rebuild VM. Snapshot first.
#
#   bash <(wget -qO- https://raw.githubusercontent.com/mutms/mpd/main/setup/mpd-sandbox-setup.sh)

set -euo pipefail

BOOTSTRAP_URL="https://raw.githubusercontent.com/mutms/mpd/main/bootstrap"

step() { printf '\n==> %s\n' "$*"; }
ok()   { printf '    ok: %s\n' "$*"; }
warn() { printf '    warn: %s\n' "$*"; }
die()  { printf 'Error: %s\n' "$*" >&2; exit 1; }

step "Hostname"
host="$(hostname -s 2>/dev/null || cut -d. -f1 /etc/hostname | tr -d '[:space:]')"
case "${host}" in
    mpd-[0-9][0-9][0-9]) ;;
    *) die "hostname is '${host}', must be mpd-<NNN> (3-digit), e.g. mpd-137.
Set it and reboot:  sudo hostnamectl set-hostname mpd-137" ;;
esac
nnn="${host#mpd-}"
id10="$((10#${nnn}))"
if [ "${id10}" -lt 100 ] || [ "${id10}" -gt 254 ]; then
    die "id ${nnn} out of range. Managed/sandbox VMs are 100..254."
fi
ok "hostname '${host}' (id ${nnn})"

step "Operating system"
[ -r /etc/os-release ] || die "/etc/os-release missing."
# shellcheck disable=SC1091
. /etc/os-release
[ "${ID:-}" = "debian" ] && [ "${VERSION_CODENAME:-}" = "trixie" ] \
    || die "mpd targets Debian Trixie (got ID=${ID:-?} ${VERSION_CODENAME:-?})."
ok "Debian Trixie"

step "Passwordless sudo for $(id -un)"
[ "$(id -u)" -ne 0 ] || die "run this as your dev user, not root."
if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    ok "already configured"
else
    user_name="$(id -un)"
    sudoers_path="/etc/sudoers.d/00-mpd-${user_name}"
    echo "    No passwordless sudo. Asking for the root password (one-time; from \`su\`)."
    echo
    if ! su - -c "
        set -e
        if ! command -v sudo >/dev/null 2>&1; then
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -qq; apt-get install -y -qq sudo
        fi
        install -d -m 0755 /etc/sudoers.d
        usermod -aG sudo '${user_name}'
        install -m 0440 -o root -g root /dev/null '${sudoers_path}'
        printf '%s ALL=(ALL) NOPASSWD:ALL\n' '${user_name}' > '${sudoers_path}'
        visudo -cf '${sudoers_path}' >/dev/null || { rm -f '${sudoers_path}'; exit 1; }
    "; then
        die "Failed to configure sudo. Wrong root password, or sudo couldn't be installed."
    fi
    ok "passwordless sudo enabled for ${user_name}"
fi

# Whatever manages the link (NetworkManager on a default GNOME install)
# stays as it is: mpd's DNS keeps its records in /etc/hosts and forwards
# through /etc/resolv.conf.
step "IPv6 off + IPv4 forwarding"
printf 'net.ipv6.conf.all.disable_ipv6 = 1\nnet.ipv6.conf.default.disable_ipv6 = 1\nnet.ipv6.conf.lo.disable_ipv6 = 1\n' \
    | sudo tee /etc/sysctl.d/99-mpd-disable-ipv6.conf >/dev/null
printf 'net.ipv4.ip_forward = 1\n' | sudo tee /etc/sysctl.d/99-mpd-forwarding.conf >/dev/null
sudo sysctl --system >/dev/null 2>&1 || true
ok "IPv6 disabled, IPv4 forwarding enabled"

# Both set the FORWARD policy to DROP, which cuts the project containers off.
if systemctl is-active --quiet firewalld || command -v dockerd >/dev/null 2>&1; then
    warn "firewalld or Docker found: either may drop forwarded traffic and cut off mpd's containers (untested setup)"
fi

iface="$(ip -4 -o route show default | awk '{print $5; exit}')"
[ -n "${iface}" ] || die "no default IPv4 route — cannot find the primary interface."

# Bootstrap steps 20 (packages) and 30 (clone + build), run locally.
# Step 15 (SSH keys-only) is deliberately skipped: a sandbox may have no
# SSH key, and its security is weakened on purpose.
step "Install mpd (packages, clone, build)"
bash <(wget -qO- "${BOOTSTRAP_URL}/20-install-software.sh")
bash <(wget -qO- "${BOOTSTRAP_URL}/30-mpd-build.sh")
export PATH="/opt/mpd/bin:${PATH}"
ok "mpd built at /opt/mpd/bin/mpd"

# No CA was pushed, so mpd generates its own and installs it in the
# system trust store.
step "mpd --vm-setup (self-signed CA, generated in this VM)"
mpd --vm-setup

step "Pre-warming postgres (best-effort)"
mpd --db-create=postgres:latest && ok "postgres ready" || warn "postgres pre-warm deferred to first use"

if [ -d /usr/share/xsessions ] || command -v gnome-shell >/dev/null 2>&1; then
    step "GNOME launcher"
    apps_dir="${HOME}/.local/share/applications"; mkdir -p "${apps_dir}"
    cat > "${apps_dir}/mpd.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=mpd
Comment=Moodle Plugin Development — project status
Exec=xdg-open https://${nnn}.mpd.test/
Icon=applications-internet
Categories=Development;
Terminal=false
EOF
    update-desktop-database "${apps_dir}" >/dev/null 2>&1 || true
    ok "launcher opens https://${nnn}.mpd.test/"
fi

vm_ip="$(ip -4 -o addr show "${iface}" | awk '{print $4}' | cut -d/ -f1 | head -1)"
cat <<EOF

================================================================
  Sandbox ready — ${host} at ${vm_ip}
================================================================

In THIS VM (if it has a desktop), open Firefox and browse to:

    https://${nnn}.mpd.test/

From your HOST browser (macOS / Windows / Linux), reach it over an
SSH SOCKS proxy — no host routing or /etc/hosts needed
(requires sshd in the VM: sudo apt-get install openssh-server):

  1. Open the tunnel (leave it running):
         ssh -D 1080 -N ${USER:-skodak}@${vm_ip}

  2. Firefox → Settings → Network Settings → Manual proxy:
         SOCKS Host: 127.0.0.1   Port: 1080   (SOCKS v5)
         [x] Proxy DNS when using SOCKS v5

  3. Trust this sandbox's CA in Firefox (Settings → Privacy &
     Security → Certificates → View Certificates → Authorities →
     Import), from:
         /var/lib/mpd/conf/caroot/rootCA.pem
     (copy it out with: scp ${USER:-skodak}@${vm_ip}:/var/lib/mpd/conf/caroot/rootCA.pem .)

  4. Browse to:  https://${nnn}.mpd.test/

Create your first Moodle site (a few minutes) — mudev assembles the
tree from a recipe, then mpd configures and starts it:

    # run 'mudev' alone to list recipes
    mudev clone moodle/release/5.0.1 /srv/projects/moodle50 && cd \$_
    mpd init                           # register the new project
    mpd start                          # configure + start
    mdl-install                        # install Moodle
    # then browse to  https://moodle50.${nnn}.mpd.test/================================================================
EOF
