# `bootstrap/` — bring a Debian Trixie vm to the state `mpd --vm-setup` expects

Bootstrap steps, each a single self-contained script you can run straight
from GitHub:

```bash
bash <(wget -qO- https://raw.githubusercontent.com/mutms/mpd/main/bootstrap/10-passwordless-sudo.sh)
bash <(wget -qO- https://raw.githubusercontent.com/mutms/mpd/main/bootstrap/15-secure-ssh.sh)
bash <(wget -qO- https://raw.githubusercontent.com/mutms/mpd/main/bootstrap/20-install-software.sh)
bash <(wget -qO- https://raw.githubusercontent.com/mutms/mpd/main/bootstrap/30-mpd-build.sh)
```

All are idempotent — re-running everything costs one `apt-get update`,
a `dist-upgrade` that finds nothing and a `make install` that finds
nothing. There is no orchestrator; callers list the steps.

## Scripts

### 10-passwordless-sudo.sh

Interactive, may ask for root password once.

Hostname gate (`mpd-<NNN>`, or a `mpd-template[-<suffix>]` / `mpd-sandbox[-<suffix>]` staging name),
Debian Trixie gate, refuses root. No-op if `sudo -n` already works; otherwise `su -c` installs
sudo if missing and writes `/etc/sudoers.d/00-mpd-<user>`.

### 15-secure-ssh.sh

Hardens a default Debian sshd with one drop-in (`/etc/ssh/sshd_config.d/10-mpd.conf`):
root over SSH off, password + keyboard-interactive auth off, keys only.
Refuses while your `~/.ssh/authorized_keys` holds no key (`ssh-copy-id` first);
no-op without openssh-server.

### 20-install-software.sh

`apt-get update` + `dist-upgrade`, adds the Sury and PGDG apt repos,
then **the Debian package list**: build deps, networking diagnostics, everything
the control plane needs at run time (podman, dnsmasq-base, caddy, WireGuard, nftables, …),
the DB clients, agent tooling, avahi (`mpd-<NNN>.local` over mDNS),
and a minimal GNOME desktop with Chromium and chromedriver. The desktop is
only installed: the boot target is put back as it was and gdm3 is stopped
again on a VM that was headless.
No hostname gate — it also runs inside an image build.

### 30-mpd-build.sh

Creates `/opt/mpd` + `/var/lib/mpd` owned by the dev user; clones or fast-forwards
the mpd repo; `make install`; puts `/opt/mpd/bin`, `assets/vm/bin` and `~/.local/bin`
on PATH via `~/.bashrc`.

## Who runs what

- **Sandbox VM:** `setup/mpd-sandbox-setup.sh` gates the hostname and
  sudo itself, then runs 20 + 30 from GitHub, `mpd --vm-setup` and the
  sandbox extras. It skips 15: a sandbox may have no SSH key.
- **Managed VM:** mpd-virt's `mpd-vm` image runs 20 at build time (as
  root; the per-command `sudo` is a no-op) and builds mpd in from a copy of
  this repo instead of running 30. `mpd-virt create` then hands
  `/opt/mpd` to the dev user and runs `mpd --vm-setup`.
- **10 and 15** are standalone helpers for your own Linux VMs; nothing
  runs them automatically.

## Environment variables

| Var                    | Default                            | Used by | Meaning                                                                            |
|------------------------|------------------------------------|---------|------------------------------------------------------------------------------------|
| `MPD_REPO`             | `https://github.com/mutms/mpd.git` | 30      | https URL of the mpd repo (for mpd development only)                               |
| `MPD_BRANCH`           | `main`                             | 30      | branch / ref to clone (for mpd development only)                                   |
| `MPD_APT_LOCK_TIMEOUT` | `300`                              | 20      | seconds to wait for the dpkg lock (GNOME's packagekitd holds it right after login) |
| `MPD_APT_RETRIES`      | `3`                                | 20      | retries for a stalled package download                                             |
