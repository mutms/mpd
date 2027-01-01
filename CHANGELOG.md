# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `pi-install` installs the Pi coding agent, set up for mpd-llm.

## [0.4.0] - 2027-01-01

### Added

- `lemonldap` extra service, a LemonLDAP::NG 2.24 portal acting as a SAML2 IdP
  for SAML tests at `https://lemonldap.caddy.<NNN>.mpd.test/`, built from the
  upstream Debian packages, and the `service-lemonldap-admin` helper to add
  users and service providers. See `docs/services/lemonldap.md`.
- `wso2` extra service, WSO2 Identity Server 7.3 acting as a SAML2 IdP for SAML
  tests at `https://wso2.caddy.<NNN>.mpd.test/`, and the `service-wso2-admin`
  helper to add users and service providers over the REST API. See
  `docs/services/wso2.md`.
- `casdoor` extra service, Casdoor 4.39 acting as a SAML2 IdP for SAML tests at
  `https://casdoor.caddy.<NNN>.mpd.test/`, the official image with SQLite, and the
  `service-casdoor-admin` helper to add users and service providers over the API.
  See `docs/services/casdoor.md`.
- `cas` extra service, an Apereo CAS 8.0 server acting as a SAML2 IdP for SAML
  tests at `https://cas.caddy.<NNN>.mpd.test/cas/`, built from the CAS overlay
  template with the SAML IdP module, and the `service-cas-admin` helper to add
  users and service providers. See `docs/services/cas.md`.
- `simplesamlphp` extra service, a SimpleSAMLphp 2.5 IdP for SAML tests at
  `https://simplesamlphp.caddy.<NNN>.mpd.test/`, configured like the upstream
  examples, and the `service-simplesamlphp-admin` helper to add users and
  service providers. See `docs/services/simplesamlphp.md`.
- `shibboleth` extra service, a Shibboleth IdP 5.3 for SAML tests at
  `https://shibboleth.caddy.<NNN>.mpd.test/`, built on the InCommon image with
  a file based test configuration, and the `service-shibboleth-admin` helper
  to add users and service providers. See `docs/services/shibboleth.md`.
- `authentik` extra service, a test SAML/OIDC identity provider with a full
  admin UI at `https://authentik.caddy.<NNN>.mpd.test/`, and the
  `service-authentik-admin` helper to create users and SAML applications. See
  `docs/services/authentik.md`.
- `authgear` extra service, a minimal test SAML identity provider at
  `https://authgear.caddy.<NNN>.mpd.test/` with no admin portal, and the
  `service-authgear-admin` helper to create users and SAML service providers. See
  `docs/services/authgear.md`.
- `httpport` project type, for any application that serves plain HTTP on one
  port: `mpd start` publishes `https://<project>.<NNN>.mpd.test/` proxied to
  `localhost:$MPD_HTTP_PORT`. The port is required in `mpd.env`; mpd does not
  run the application.
- `junie-install` installs the JetBrains Junie CLI, like `claude-install`.
- `mpd --vm-setup` lets the dev user hold sleep/idle inhibitors without a
  password (a polkit rule): tools such as Junie no longer stall on a polkit
  prompt in their terminal.
- Managed VMs may reach the Mac's LLM proxy (mpd-virt's `mpd-llm`) at
  `10.161.0.1:11234`.
- `/srv/extra/gitcache/` for `mudev git cache`, created by `mpd --vm-setup`.
- `MPD_MOODLE_CRON=1` runs `mdl-cron` every minute for a started Moodle project,
  logging to `/srv/data/<project>/moodle_cron.log`.
- `rdp-start` adds sound over RDP.

### Changed

- The service helpers are named `service-<service>-admin`: `keycloak-admin` is now
  `service-keycloak-admin` and `zitadel-admin` is now `service-zitadel-admin`, so
  `service-` completion lists them all.
- Moodle sites no longer check moodle.org for updates.
- `mdl-cron` runs scheduled tasks, ad-hoc tasks and the tool_mulib advanced task queue,
  each only when work is due; it no longer passes options to `admin/cli/cron.php`.
- `claude-memories-backup` puts the VM name and date in the file name; `claude-memories-restore`
  takes the backup file as a required parameter.
- Updated Go dependencies.
- Updated htmx to 2.0.11.
- Mailpit is pinned to v1.35.1 instead of `latest`.
- The Adminer image is tagged with its Adminer version instead of `latest`.
- `service-keycloak-admin --saml-client` sets a SHA-256 digest for assertion encryption instead of
  SHA-1 and MGF1-SHA1.
- Updated Adminer to 6.3.4, Zitadel to v4.23.2 and Keycloak to 26.8.4.

### Fixed

- `rdp-start` sets plain pointers: Jump Desktop showed the mouse pointer as a
  black square.
- `mpd init --type=<type>` on a project that already has this type restores a
  deleted `mpd.env` instead of refusing.

## [0.3.0] - 2026-12-10

### Added

- `doc2md` document to Markdown converter.
- `office-install` for LibreOffice.
- `MPD_DB_LOCALE` for the PostgreSQL database locale.
- `vscode-start` for VS Code in the browser, managed VMs only.
- `camp-check` runs the CAMP registry code checks (phplint, phpcs) on a plugin.
- `claude-memories-backup` and `claude-memories-restore` move Claude Code memories between VMs.
- `xmllint` (libxml2-utils) is installed in new VMs.

### Changed

- `mpci` checks a plugin with the moodle-plugin-ci version its CI workflow pins, installed on first use;
  `MPCI_VERSION` overrides it and `mpci-install <version>` installs one release.
- Zitadel is one container with its database `svc_zitadel` in the shared mpd PostgreSQL,
  pod services are gone; existing VMs with Zitadel need to be recreated.
- RDP is managed VMs only, at `rdp.vm.<NNN>.mpd.test`.
- Managed VMs are found as `mpd-<NNN>.mpdvm.test` through Apple's container DNS;
  avahi and mDNS are gone. Requires mpd-virt 0.3.0.
- Switched to Go 1.27.5

### Fixed

- A new service could miss its HTTPS frontdoor until the next mpd-caddy reload.
- Zitadel failed its first start because it could not write its admin token.
- `zitadel-admin` found no token in a new Zitadel instance.
- The exttests project type answers a missing file with a typed 404, as Moodle's rsslib tests expect.

## [0.2.0] - 2026-12-04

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

## [0.1.0] - 2026-11-26

### Added

- First preview release; the last with adopted VMs on other hypervisors
  and mpd-proxy.
