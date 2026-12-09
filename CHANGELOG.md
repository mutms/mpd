# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Added

- `doc2md` document to Markdown converter.
- `office-install` for LibreOffice.
- `MPD_DB_LOCALE` for the PostgreSQL database locale.
- `vscode-start` for VS Code in the browser, managed VMs only.

### Changed

- `mpci` checks a plugin with the moodle-plugin-ci version its CI workflow pins, installed on first use;
  `MPCI_VERSION` overrides it and `mpci-install <version>` installs one release.
- Zitadel is one container with its database `svc_zitadel` in the shared mpd PostgreSQL,
  pod services are gone; existing VMs with Zitadel need to be recreated.
- RDP is managed VMs only, at `rdp.vm.<NNN>.mpd.test`.

### Fixed

- A new service could miss its HTTPS frontdoor until the next mpd-caddy reload.
- Zitadel failed its first start because it could not write its admin token.
- `zitadel-admin` found no token in a new Zitadel instance.

## v0.2.0

### Changed

- Two modes only: managed VMs that mpd-virt runs as Apple containers, with
  all traffic over WireGuard through its gateway container
  (`/etc/mpd/gw.json`), and the sandbox (`setup/mpd-sandbox-setup.sh`) in
  any Debian Trixie VM.
- The sandbox setup no longer converts the network stack or reboots.
- Managed VMs dial mpd-gw at `10.161.254.1` and accept ssh from the Mac at
  `10.161.0.1` (mpd-virt's `/16` networks).
- Postgres containers get a 1G `/dev/shm` (podman's 64M broke parallel
  queries).

### Removed

- `bootstrap/00-reset-vm-clone.sh` and `setup/mpd-prepare-adopt.sh`
  (VM adoption is gone from mpd-virt), and mpd-proxy support.
- `libvirt-install`, the `lan-hosts` DNS records, the legacy runtime
  container check, and the `mpd-template`/`mpd-sandbox` hostnames in
  bootstrap: every VM is `mpd-<NNN>`.
- Signing with the root CA's key on a VM (VMs from before per-VM CAs):
  the root key never leaves the Mac.

## v0.1

- First preview release; the last with adopted VMs on other hypervisors
  and mpd-proxy.
