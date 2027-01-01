# mpd setup — bootstrap platforms

Each script under `setup/` is a self-contained, single-file bootstrap
that gets a VM to the point where `mpd --vm-setup` can run. From there,
the mpd flow is identical regardless of which path you took.

The brand for the VM-mode product is **mpd VM**; this directory
holds the scripts that get someone *into* an mpd VM. Day-to-day usage
once inside lives in [`docs/usage.md`](../docs/usage.md); architecture
detail in [`docs/architecture.md`](../docs/architecture.md).

## Pick the path that matches your situation

If you're new and don't know which to pick — start with **sandbox**.

| Platform | Path | What it gives you                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
|---|---|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| **Sandbox** (any hypervisor — UTM, Parallels, Hyper-V, VirtualBox, VMware, virt-manager, …) | [`mpd-sandbox-setup.sh`](mpd-sandbox-setup.sh) | Install Debian Trixie with the GNOME desktop in your hypervisor, set the hostname to `mpd-<NNN>` (a 3-digit id in 100..254), snapshot, run the script inside the VM (wget one-liner in the top-level README). mpd lives entirely inside the VM; the host gets zero DNS/route/trust changes. The hypervisor owns VM lifecycle from its own GUI.                                                                                                                                                                                                         |
| **Managed VM on a Mac** | [`mpd-virt`](https://github.com/mutms/mpd-virt) (separate repo) | Runs mpd VMs as Apple containers behind its gateway container. |

**Sandbox** is the lowest-friction path: one bash script, runs inside
the VM, no host configuration, works on any hypervisor that boots a
Debian Trixie desktop; you work from the VM's own desktop. Pick
`mpd-virt` on an Apple-silicon Mac when you want the Mac's own browser
and IDE to reach `*.mpd.test` directly.

## Automatic updates

Leave them on. A sandbox browses the web and runs AI agents, it needs the security
updates Debian installs on its own. They cannot break a bootstrap:
`bootstrap/20-install-software.sh` runs every `apt-get` with `DPkg::Lock::Timeout=300`
(override with `MPD_APT_LOCK_TIMEOUT`) and `Acquire::Retries=3`, so an update that holds
the dpkg lock only makes the run wait. An mpd VM from mpd-virt has no
`unattended-upgrades`, its timers only refresh the package lists.

Do not `systemctl mask packagekit` to silence GNOME Software. PackageKit is D-Bus
activated and never starts on its own; masking it makes GNOME Software, GNOME Settings and
the codec install prompt fail with `Unit packagekit.service is masked`.

## What's not here

- **Cloud-provider-specific tooling** (Hetzner Cloud images, AWS AMIs,
  GCP, Azure) — none planned at the moment. The sandbox path on a
  cloud Debian instance with GNOME is the closest current option.
- **Docker Desktop / OrbStack** — mpd uses rootful Podman inside a
  real VM (or an Apple container, via mpd-virt).

## Each script is self-contained

**Hard rule:** every script under `setup/` is a *single* file, published
as a raw URL for `wget | bash` distribution, and must run on a fresh VM
with nothing else from this repo present:

- A script may **only** reference standard guest tooling (`bash`,
  `curl`, `wget`, `apt`, `systemctl`, …) and what it pulls down at
  runtime (`git clone <mpd-repo-url>` is fine; that brings the rest of
  the repo with it).
- Do **not** reach into `assets/`, `docs/`, `bin/`, `bootstrap/`, etc.
  from the pre-clone stage. If two scripts need the same helper,
  duplicate it (small shells) rather than introducing a dependency.
- "Bootstrap" stage = before `git clone`. Once the script has cloned
  the repo to `/opt/mpd`, anything goes — that's mpd's normal
  build/setup flow, and the user has the full repo.

`mpd-sandbox-setup.sh` takes a fresh desktop VM over. Managed VMs
need no in-VM script: they are Apple containers that `mpd-virt` runs.

**Note for AI agents working in this repo:** keep these scripts
single-file — no relative paths into other parts of the repo, no
symlinks, no shared `lib/`.
