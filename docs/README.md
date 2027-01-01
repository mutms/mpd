# mpd documentation

Index for the `docs/` tree. The top-level [`../README.md`](../README.md) is
deliberately terse — what mpd is and the sandbox quickstart; the background
(motivation, comparisons, workflow shape) lives in
[`../AGENTS.md`](../AGENTS.md).

## If you're installing or using mpd

In rough order of when you'll want them:

- [`../README.md`](../README.md) — overview + sandbox quickstart. The
  starting point.
- The bootstrap doc for your chosen mode:
  - [`../setup/mpd-sandbox-setup.sh`](../setup/mpd-sandbox-setup.sh) — Sandbox VM (any
    hypervisor; run via the wget one-liner in the top-level README)
  - [`mpd-virt`](https://github.com/mutms/mpd-virt) (separate repo) — managed mpd VMs as Apple containers on a Mac
- [`usage.md`](usage.md) — universal day-to-day handbook. Project
  lifecycle, extra services, SSH into the VM, tools list, git auth
  via agent forwarding, backups. Applies to both modes once setup
  has completed.
- [`networking.md`](networking.md) — host ↔ VM ↔ container reachability
  model: the managed VM's tunnel to the gateway, DNS, the container-subnet
  firewall, SSH config. Read when
  reachability isn't working or you're curious about the path packets take.
- [`security.md`](security.md) — trust boundaries, threat model,
  what mpd is and isn't designed to protect. Read when you're
  deciding whether to let an AI agent loose, or when something
  feels too privileged.
- [`debugging.md`](debugging.md) — catalogue of real symptoms with
  the diagnostic that confirms each and the fix. Read when the stack
  or IDE session misbehaves (lockups, thread/fork exhaustion, …).
- [`moodle-agents.md`](moodle-agents.md) — guide for AI agents doing
  Moodle project and plugin work inside the VM: which tool for which
  task, the traps around `mpd reset`, restores and test sites, how to
  test a database upgrade, git rules. Written to the agent, readable by
  people. Point your agent at it, or read it to see what the agent is told.

### Service integration guides

How to actually use and wire up an optional extra service (the details
that live nowhere else — e.g. an IdP's metadata/discovery URLs). One file
per service under [`services/`](services/):

- [`services/zitadel.md`](services/zitadel.md) — zitadel test IdP: console,
  admin login, `service-zitadel-admin`, and wiring Moodle `auth/saml2`, `auth/musaml`
  and `auth/oidc` to it.
- [`services/keycloak.md`](services/keycloak.md) — keycloak test IdP: console,
  `service-keycloak-admin`, SAML quirks, and wiring Moodle `auth/musaml` and
  `auth/saml2` to it.
- [`services/authgear.md`](services/authgear.md) — authgear minimal test IdP:
  `service-authgear-admin`, SAML differences from the portal, and wiring Moodle
  `auth/musaml` to it.
- [`services/authentik.md`](services/authentik.md) — authentik test IdP with a
  full admin UI: `service-authentik-admin`, the settings single logout needs, and
  wiring Moodle `auth/musaml` to it.
- [`services/shibboleth.md`](services/shibboleth.md) — Shibboleth IdP, the
  university one: `service-shibboleth-admin`, the test configuration, and
  wiring Moodle `auth/musaml` to it.
- [`services/simplesamlphp.md`](services/simplesamlphp.md) — SimpleSAMLphp
  IdP: `service-simplesamlphp-admin`, the test configuration, and wiring
  Moodle `auth/musaml` to it.
- [`services/cas.md`](services/cas.md) — Apereo CAS as a SAML2 IdP:
  `service-cas-admin`, the custom build, and wiring Moodle `auth/musaml` to it.
- [`services/lemonldap.md`](services/lemonldap.md) — LemonLDAP::NG as a SAML2
  IdP: `service-lemonldap-admin`, the test configuration, and wiring Moodle
  `auth/musaml` to it.
- [`services/wso2.md`](services/wso2.md) — WSO2 Identity Server as a SAML2
  IdP: `service-wso2-admin`, the test configuration, and wiring Moodle
  `auth/musaml` to it.
- [`services/casdoor.md`](services/casdoor.md) — Casdoor as a SAML2 IdP:
  `service-casdoor-admin`, the test configuration, and wiring Moodle
  `auth/musaml` to it.

## If you're working on mpd itself

Or you're an AI agent helping out:

- [`../AGENTS.md`](../AGENTS.md) — agent + contributor starting
  point. Fixed paths, code layout, mandatory privilege and
  architecture rules, verb/tool authoring contract. Read first.
- [`architecture.md`](architecture.md) — repo architecture, mode
  split, networking summary, configuration model, verb/tool
  contract in depth. The "under the hood" reference.
- [`cli-behavior.md`](cli-behavior.md) — behavioral reference for
  CLI changes, kept in sync with the implementation: update it in
  the same change that alters CLI behavior.
- [`hooks.md`](hooks.md) — typed `Event` lifecycle hooks: events,
  audiences, asset-side `hooks/<event>.d/` scripts. Read when
  adding a hook trigger or authoring a hook script.

## Shared in-VM directory model

Quick reference; full contract in [`architecture.md`](architecture.md).

- `/opt/mpd/` — code, assets, built binary (`/opt/mpd/bin/mpd`).
  Owned by the dev user.
- `/var/lib/mpd/conf/` — persistent identity: CA, service certs. PRIVATE — never bind-mounted
  into containers.
- `/var/lib/mpd/env/vm.env` — the developer's own env,
  shared across their VMs (pushed in from the Mac by mpd-virt), sourced into
  every shell.
- `/var/lib/mpd/state/` — mpd-managed operational state
  (projects.json, services.json, etc.). Wipe to reset. DNS records live in the VM's
  `/etc/hosts`, in a block mpd rewrites from this state.
- `/srv/` — Podman data volume, mounted on the VM and in every
  container at the same path (projects/, data/, meta/, dbs/, extra/,
  backups/).

Backups live in `/srv/backups/` on the data volume (the project backup
tools write there) and are expected to be copied off the VM manually with
scp before wiping.
Full contract: [`architecture.md` §10](architecture.md#10-backup-persistence).
