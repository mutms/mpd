# mpd Architecture

Purpose: describe how `mpd` is structured, what is currently in scope, and where contributors should make changes.

## 1) Modes and Release Scope

`mpd` is a single Linux binary that runs inside a Debian Trixie VM
(under rootful Podman). Two user-facing modes share this binary:

- **managed VM**: an Apple container run on a Mac by the separate
  `mpd-virt` (own repo), from its `mpd-vm` image. Headless by default,
  GNOME toggleable on demand. Primary target.
- **sandbox**: any Debian Trixie VM with a GNOME desktop, set up in-VM via
  `setup/mpd-sandbox-setup.sh`; the host stays untouched. The standalone
  way to try mpd/mudev — or to let an AI agent do Moodle development with
  the VM as its safety boundary.

Current scope:

- The Go control plane is the same for both modes — setup,
  lifecycle (`--vm-setup/--vm-start/--vm-stop/--vm-restart`, `--vm-status`,
  `mpd list`), project orchestration, extra-service reconciliation.
- Identity is derived from the hostname `mpd-<NNN>` (`net.Current`). The
  modes differ only at setup: a managed VM has `/etc/mpd/gw.json` (written
  by mpd-virt), which brings up the `wg0` tunnel to mpd-virt's gateway and
  locks down the VM's link, and a CA pushed by mpd-virt; a sandbox has neither and
  generates its own CA.
- Outstanding work is project-type coverage under
  `assets/vm/project_types/` — not control-plane
  functionality.

## 2) Core Execution Model

High-level CLI flow:

1. CLI entry parses args and routes command type.
2. Preflight validates environment constraints.
3. Command dispatch selects project/service/global action.
4. Environment orchestration executes.
5. Persisted state is updated through state-owner APIs.

Control-plane lifecycle commands:

- `--vm-setup`
- `--vm-start`
- `--vm-stop`
- `--vm-restart`

These should remain stable even as implementation details evolve.

## 3) Mandatory Constraint: Host Command Boundary

This is a required architecture rule.

- Direct host OS command execution is allowed only in
  `go/internal/exec`. It is the only package that imports `os/exec`.
- All other packages (`cli`, `project`, `service`, `vm`) must not
  execute host commands directly.
- Container operations must go through `go/internal/podman` only.

Allowed exception:

- `internal/podman` acts as the single shared command gateway for
  container management. It is itself a client of `internal/exec`.

### Binaries ownership rules

`internal/exec` holds an allow-list mapping each permitted command name
to an **absolute** path (`binaries` in `exec.go`). Commands are never
resolved through `PATH`: mpd runs privileged operations, and a pinned
path cannot be redirected by PATH manipulation. Adding an entry widens
what mpd can execute and is a deliberate act.
- Non-exec packages must not introduce new host-binary calls; they
  request Podman or `internal/vm` actions.

### Review/enforcement checklist

Any PR that adds command execution must answer:

1. Is this host command issued from `go/internal/exec`?
2. If not, can it be routed through `internal/podman` or moved into
   `internal/vm`?
3. Is the binary on the `internal/exec` allow-list, by absolute path?

### Sister rule: privilege model

A second mandatory rule governs **how** shell code runs on the mpd VM
and in its containers: scripts always run as
the dev user; `sudo` is for individual privileged commands; whole
scripts are never wrapped in `sudo`; identity-switching to a non-root
user (`sudo -u <user>`, `runuser`, `su - <user>`) is forbidden. Full
text in [`AGENTS.md` §"Mandatory privilege rule"](../AGENTS.md), with
the in-depth tool-level explanation in §7 below. Enforced in review;
`make lint-shell` (shellcheck) is the automated shell gate.

### Sister rule: no host-side shell in this repo

Nothing under `setup/` runs on the developer's host. The script
there — `mpd-sandbox-setup.sh` — runs *inside*
the VM, so there is no host-side bootstrap to fence: the sandbox script
enables passwordless sudo on the VM as part of taking it over (the
hostname gate is the user's deliberate consent), then sudo's individual
privileged commands per the in-VM rule above.

The host side — VM creation, power, the root CA at
`~/.mpd-virt/conf/caroot/`, routes, resolver and trust — is the separate
`mpd-virt` repo (Go, not shell), on macOS and Linux hosts alike. One
discipline from it matters here because mpd's CA reuse check
(`go/internal/cli/setup.go`) is the other end of it: **CAs flow host →
VM only.** The host trust store only ever trusts certificates the host
generated itself; nothing pulls a CA off a VM and imports it, which
would invert the trust direction by accepting a certificate of unknown
provenance from inside an SSH session. A VM with no CA pushed in (a
sandbox) generates its own and trusts it only inside that VM.

Inside the VM the privilege model above applies unchanged: per-command
`sudo`, no whole-script elevation.

## 4) Repository Directory Contract

Fixed source checkout path: `/opt/mpd`

Directory ownership split:

- `bin/` — the built binary (`bin/mpd`) plus committed VM tools (`claude-install`, `gnome-start`/`gnome-stop`, `rdp-start`/`rdp-stop`), on PATH via `bootstrap/30-mpd-build.sh`.
- `/var/lib/mpd/conf/` — persistent local trust/network material:
  - `caroot/` — the trust anchor (`rootCA.pem`; public only, on a
    `mpd-virt`-provisioned VM) plus the CA this VM signs leaves with
    (`vmCA.pem`/`vmCA-key.pem`, constrained to its own zone)
  - `service/` — service TLS cert/key (the VM's zone apex, `<NNN>.mpd.test`)
  - `temp/` — short-lived cert operation files
- `/var/lib/mpd/` (other subdirs) — state/cache (machine metadata, project state, transient files)

Project backups live inside the data volume at `/srv/backups/`, not on the
host filesystem (see §10).

Cleanup contract:

- The in-VM `mpd` has no `--uninstall` verb; the VM itself is the
  unit of removal (drop it via `mpd-virt` on the host).
- Manual cleanup of the VM's `/var/lib/mpd/` is just `rm -rf` — state and
  cache are designed to be safe to remove and rebuild.

## 5) State Model and Mutation Points

Primary persisted state domains:

- Persisted intent (`go/internal/state/`)
- Observed state (`go/internal/current/`)

State mutation convention:

- Persisted state writes should happen only in dedicated state-owner APIs.
- Command/orchestration code should request state changes via those APIs, not write JSON/files directly.
- Naming for mutators should be explicit (`upsert*`, `delete*`, `set*`, `mark*`).

Goal: keep state transitions auditable and prevent inconsistent partial writes.

### Lifecycle intent and the single Status

A project's lifecycle is one persisted boolean, `state.Project.Autostart`:
true after `mpd start`, false after `mpd stop`. There is deliberately no
second, stored "observed" state for a project to disagree with — the old
`requested`/`current` split showed two columns whose divergence was more
confusing than useful. What a project reports is a single word,
`state.Project.Status()`:

- **not initialised** — scaffolded by `mpd init` (or emptied by `mpd
  reset`) but never configured: no database and no URLs. A project only
  gains `Configured` once `mpd start` has run its type's `configure.sh`.
- **started** / **stopped** — the `Autostart` intent for a configured
  project.

`mpd start` and `mpd stop` are **idempotent** — each always tries to start
or stop everything — and `start` is **fail-safe**: it sets `Autostart` to
true only after every step succeeds, and back to false if any step fails.
Recording a limping project as stopped is harmless; the reverse would hide
a broken site behind a green status, so the flag is only ever wrong in the
safe direction.

Databases carry the same `Autostart` boolean
(`state.Database.Autostart`), set by `mpd --db-start` / `--db-stop`, so an
explicitly-started engine is **sticky** across a reboot even when no
project needs it. A project starting a database it needs does *not* touch
that flag — the project's own `Autostart` is what brings the database back.
The rest of a database's record (running/stopped `Status`) is a cache
rebuilt from podman; `db.RebuildStateCache` carries the `Autostart` flag
forward across rebuilds, since it is the one thing podman cannot report.

Extra services keep their own intent field:
`state.Service.Autostart` (`/var/lib/mpd/state/services.json` — presence
means installed, `Autostart` is the sticky boot intent set by
`--service-start`/`--service-stop`; absence means uninstalled). A service a
project merely needs is started on demand from that project's
`MPD_REQUIRE_SERVICES` without setting the flag, exactly as its database is
ensured — so the config a project renders from that declaration (Moodle's
mailpit `smtphosts`) is decided per project, not from VM-wide state.

Reconciliation: `mpd --vm-start` starts the databases
that should autostart (those a `--db-start` marked sticky, plus those an
autostart project needs), then restores every project whose `Autostart`
is set; `mpd --gc` (planned) does the opposite trim.

`go/internal/current/` still computes a live observation from podman
(`running`/`stopped`/`missing`), used to write
`/var/lib/mpd/state/current-state.json` (`current.Snapshot`) for
out-of-process consumers that have no podman access, and to show the live
running/stopped state of database, service and infra containers on the
portal. It is **not** joined into a project's Status. Nothing
under `/var/lib/mpd/state/` is mounted into containers; what they get
instead is this VM's addressing at `/srv/meta/vm.json` on the data
volume.

## 6) Assets and Extension Contract

`assets/` is the extension surface for VM/project-type behavior.

- The dev stack's definition: `assets/vm/...` (`configure-stack.sh`,
  `home/`, `bin/`, `lib/`, `caddy/`)
- Project-type behavior: `assets/vm/project_types/<type>/...`
  (current types: `moodle`, `astro`, `mdl-demo`, `httpport`, `html`,
  `exttests`)
- Type detection: `mpd init` without `--type` matches the tree against
  each type's `detect.files` in `configuration.json`. A type marked
  `"detect": {"fallback": true}` (`html`) wins only when no other type
  matches. `httpport` has no `detect.files`, so it always needs `--type`.
  Two or more remaining matches stop `init` and ask for
  `--type`. An empty tree falls back to a type named like the project,
  then `moodle`.
- Project-type files placed in the project directory: `template/` and
  `generated/` (see below)
- VM / project-type tools: single executable per file under
  corresponding `tools/` (see §7). Verbs are Go, not assets.
- Project-type lifecycle scripts: `project-create.sh`,
  `scripts/configure.sh`, `project-setup.sh` (run by `start`),
  `project-stop.sh` (run by `stop`, optional and best-effort),
  `project-delete.sh`. A type is free to make any of them purely
  informational — Astro's setup/stop scripts only print how to drive
  `astro dev`, because that server is the developer's.
- Project-type shell hook: an optional
  `assets/vm/project_types/<type>/shellrc.sh`, sourced by the
  dev user's `~/.bashrc` alongside the tool dirs. For putting something in
  the environment that a type's *upstream* tooling reads on its own —
  Astro's is one `export` that lets a plain `npm run dev` accept the Host
  caddy proxies. Not a place for logic: it runs on every
  `ssh mpd-<NNN> <cmd>` too.
- Project-type cron hook: an optional
  `assets/vm/project_types/<type>/cron.sh`, run every minute by the
  `mpd-cron.timer` user unit (through `assets/vm/cron/mpd-cron.sh`). The
  hook picks its own projects and starts their work in the background;
  it must return quickly. Moodle's runs `mdl-cron` for started projects
  with `MPD_MOODLE_CRON=1`.
- Service config/templates: `assets/services/...`

### Project-type `template/` and `generated/`

The files a project type puts *into the project directory* are declared by
dropping them in one of two directories under
`assets/vm/project_types/<type>/`, each mirroring the project directory
structure. Adding a default project file is a drop-a-file operation — no shell
edit, no Go edit.

| Directory    | Copied into the project? | For                                                     |
|--------------|--------------------------|---------------------------------------------------------|
| `template/`  | yes, create-if-missing   | static files (`mpd.env`, Moodle's `config.php`, `.editorconfig`, `.phpstorm.meta.php/dml.php`) |
| `generated/` | no                       | files the type's `scripts/configure.sh` renders itself, because they need substitution or conditional logic (Moodle's `config-mpd.php`) |

`assets/vm/lib/project-template.sh` defines the single implementation,
`apply_project_template <project> <type-dir>`. Both `project-create.sh` and
`scripts/configure.sh` call it, so a file added to `template/` later also
reaches projects that already exist. It:

- copies each `template/` file to `/srv/projects/<n>/<rel>`, creating parent
  directories, and **never overwrites** — an upstream-tracked or
  developer-edited file is left alone (this is what keeps a seeded `mpd.env`
  sacred). Mode is normalised to 0644, or 0755 when the source is executable.
- appends `/<rel>` for every `template/` *and* `generated/` file to the
  project's `.git/info/exclude`, if not already listed. Entries are per file,
  never directory patterns: a template file may sit in a directory whose other
  contents are tracked upstream — Moodle's `.phpstorm.meta.php/` is exactly
  that case.

A source path under `generated/` is the same relative path as its output, which
is what lets the exclude list be derived rather than declared twice.

Contributor rule:

- Prefer additive asset changes for project-type customization.
- Reserve Go changes for control-plane, state, networking, and orchestration behavior.

## 7) Verbs and tools

`mpd` exposes two kinds of executables, with deliberately different
homes and audiences.

**Verbs** are run by the `mpd` binary as the control plane. They handle
work only the control plane can do — provisioning DB containers, writing
project metadata, DNS records and certs, podman lifecycle. Surface:
`mpd <verb> <project>`. Lifetime: one invocation per CLI call.

**Tools** are run by a developer in an SSH session, by an AI agent in
that same session, by a verb, or by another tool. They handle
project-type work that needs no control-plane privilege: running
phpunit, doing a Moodle install, fetching a binary. Surface: any
executable on PATH. Lifetime: ad-hoc.

The rule that decides which a thing should be:

> A capability is a **verb** if and only if it does work the control
> plane must do for itself. Otherwise it's a **tool**.

Don't duplicate. If a tool covers a capability, the verb is redundant.
Verbs that would only shell out to a tool should not exist: the tool is
already on PATH in the same shell the verb would be typed in, so
`mpd cron` buys nothing over `mdl-cron`.

### Implementation: Go by default

Verbs are **Go**: cobra commands in `go/cmd/mpd/main.go`, handlers in
`go/internal/cli/project.go`. The verb set is fixed and small —
`init`, `start`, `stop`, `reset`, `run`, `delete`,
`status`, `help` — all
control-plane code with direct access to `internal/podman` and the state
APIs. `start` both configures and starts a project (there is no separate
`configure` verb). There is no asset-shipped-verb
mechanism: project-type-specific operations are **tools** on PATH, not
verbs.

Rule: if a verb's body would be one call to a tool, write only the tool.

Tools are **shell** under `assets/.../bin/`. They run as the dev user,
so anything you'd naturally write in bash (with optional `sudo` — see
"Privilege model" below) is the right shape.

### Asset layout

Tools ship as scripts under `assets/`, in two tiers chosen by scope:

```
assets/vm/bin/                    # VM-wide: any project
assets/vm/project_types/<type>/bin/
                                       # type-only: for projects of that type
```

Both tiers are read straight out of the assets tree, which is
read straight out of `/opt/mpd`. Nothing is copied and nothing is
symlinked. PATH precedence across the two tiers is documented below.

### Lineage

The tool concept is inherited from MDC
([github.com/skodak/mdc](https://github.com/skodak/mdc/tree/main/bin)),
which had a single `bin/` directory mixing what `mpd` now calls verbs
(`mdc-start`, `mdc-stop`, `mdc-backup`, …) and tools (`phpunit`,
`behat`, `grunt`, `site-install`, …). `mpd` splits them by which side
of the control-plane boundary they sit on. Tools that match MDC's bare names and
upstream package names are kept verbatim (`phpunit`, `behat`, etc.);
operations whose bare name would be too generic or collide with
system commands take an `mdl-` prefix.

### PATH precedence

PATH is set so type tools win over VM tools win over system binaries:

```
/opt/mpd/assets/vm/project_types/*/bin/     ← type tools first
/opt/mpd/assets/vm/bin/                     ← VM tools second
[normal system PATH]                             ← system fallback
```

PATH is set by `assets/vm/lib/bashrc-include.sh`, sourced from the dev
user's `~/.bashrc` by one managed line bootstrap injects. It prepends
`vm/bin/` and then each project type's. Each prepends, so the last added
ranks highest. The type tier is self-extending — a new project type with
a `bin/` directory is picked up with no edit.

The tree is read in place — nothing is copied and nothing is symlinked
into `/srv` — so changing a tool takes effect in the next shell.

**Root has none of the mpd tool dirs on PATH** — `sudo composer install`
returns "command not found" by design (see AGENTS.md "Mandatory
privilege rule"). Tools that need root sudo individual operations; whole
tools never run under sudo.

This means a tool named `php` overrides the system `php` when invoked
as the dev user. The same holds for
`composer`, `node`, etc. A wrapper tool `exec`s the upstream binary by
absolute path (e.g. `exec /usr/bin/php8.4 "$@"`) to avoid recursing into
itself.

### Privilege model

Tools run as the dev user, who has **passwordless `sudo`** by design
(see [`security.md`](security.md)).

**Tools `sudo` internally; the dev/AI invokes them bare.** The right
shape is:

```bash
# In the tool: most work as the calling user, sudo only what needs root.
sudo install -m 755 "$TMPDIR/binary" /usr/local/bin/binary
sudo systemctl restart php8.4-fpm
```

```bash
# In an SSH session: just type the tool name.
$ composer-install
$ node-install
```

Not `sudo composer-install`. There are two reasons:

1. **`sudo`'s `secure_path` doesn't include the mpd tool dirs** — sudo
   resets PATH to a locked-down default, so `sudo composer-install`
   would fail with "command not found" even though the dev's PATH has
   it. Internal sudo sidesteps this entirely.
2. **Least privilege** — the script runs as the dev user, only the
   operations that genuinely need root run elevated. Easier to audit,
   easier to reason about.

When a verb needs root inside a database or service container it uses
`podman exec --user 0:0`. On the VM the equivalent is plain `sudo`
inside the tool.

**Forbidden shapes (mandatory rule, see
[`AGENTS.md` §"Mandatory privilege rule"](../AGENTS.md)).** Three shapes
are banned anywhere in mpd shell code, with no exceptions:

1. Wrapping a whole script in `sudo` — `sudo bash <whatever>.sh`.
   If a script needs many privileged ops, it runs as the dev user
   and `sudo`s each one. Only `50-user.sh` is invoked as root, by
   the orchestrator, as the named bootstrap exception.
2. Identity-switching to a non-root user — `sudo -u <user>`,
   `runuser -u <user>`, `runuser <user>`, `su - <user>`,
   `su <user> -c …`. If you need a script to run as the dev user,
   the caller (ssh, systemd's `User=`, podman's `-u`) sets that
   identity at exec time.
3. Re-execing the script as another identity from inside itself
   (any flavor of the above). Same root cause: identity belongs to
   the orchestrator, not the script.

No exception applies: the dev user is created by the VM's own installer
before any mpd code runs, so nothing mpd ships needs a root-context
script. Shapes (1) and (2) are enforced in review.

### How a tool learns about its project

`mpd status <project> --json` (`cli.ShowProjectJSON`,
`go/internal/cli/projectstatus.go`) is the one interface a tool uses to
ask about a project: whether it is configured, its type and state, its
directory and data directory, its zone, its URLs, the settings the
project type resolved, and its database — engine, version, and the
`host` / `name` / `user` needed to connect.

Tools must not read `/srv/meta/<project>/*.json` directly, and must not
compose derived values such as `<databaseId>.db.<zone>`. Those are
mpd's, and a shell copy of them is a schema duplicated where nothing can
check it. The rule exists because those files are mpd's: a shell copy of their
schema is a duplicate written where nothing can check it.

Two exceptions, both running inside the command that produces the
answer: a project type's `configure.sh` and `project-setup.sh`, which
write `effective.json` and so read it, and the caddy watcher, which
reacts to `/srv/meta` changing through inotify.

The document is additive-only — fields may be added, never renamed or
removed, because tools read them by name.

### Naming conventions

**Bare names** are used for tools whose name matches a well-known
upstream package or whose meaning is clear from the bare word:
`composer`, `php`, `node`, `phpunit`, `behat`, `grunt`, `mpci`,
`camp-check`.

**`mdl-` prefix** for Moodle-project-type tools whose bare name would
be too generic or collide with system commands: `mdl-install`,
`mdl-cache-purge`, `mdl-cron`, `mdl-upgrade`, `mdl-agent-login`,
`mdl-agent-php`, `mdl-agent-sql`, `mdl-agent-screenshot`, `mdl-agent-log`,
`mdl-agent-downgrade`, `mdl-lang-check`, `mdl-lang-normalise`,
`mdl-lang-backport`, `mdl-lang-dupes`,
`mdl-data-backup`,
`mdl-data-restore` (bare `mdl-backup` would read as Moodle's own course
backup, which is a different thing entirely). The prefix is also a
usability cue — when an AI agent
or a human sees `mdl-cron` on PATH, it's unambiguously the
mpd-installed Moodle cron, not the system cron daemon.

**Suffixes**:

- `-install` — fetches/installs a tool into the VM's filesystem
  (typically `/usr/local/bin/`). VM-wide, one-shot. Examples:
  `composer-install`, `node-install`, `mpci-install`. `mpci-install` is
  the exception that installs to `/srv/extra/mpci/`: nothing re-runs it
  after a rebuild the way `build.sh` re-runs `composer-install`, so the
  phar lives on the data volume instead of the container overlay.
  `mpci-install <version>` adds one release next to the latest; `mpci`
  calls it for the version a plugin's CI workflow pins.
- `-init` — readies a tool's state for the *current* project
  (cwd-walks to find the project root, does whatever's needed).
  Project-scoped. May include some installation as a side effect (npm
  packages, composer deps, test DB), but the operation is "ready this
  project for the tool," not "fetch the tool." Examples: `phpunit-init`,
  `behat-init`.

The bare name (no suffix) is the wrapper that does the work on demand:
`phpunit`, `composer`, `php`, `node`. Suffixed tools sort adjacent to
their bare-name companion in directory listings and share a
tab-completion stem.

### Idempotency

Both `-install` and `-init` tools must be **idempotent** — safe to
call when their target is already present / already initialized,
exiting 0 with no changes. This lets orchestrator tools (e.g.
`mdl-install` calling `composer-install` and `mpci-install` to satisfy
prerequisites) invoke dependencies blindly without guard-checking
first.

### Composition

Tools may freely invoke other tools through PATH. The typical pattern:
project-type tools (`mdl-install`, `mdl-upgrade`) orchestrate by
calling VM-level setup tools (`composer-install`, `mpci-install`)
as prerequisites, then doing project-specific work. VM-level
tools are typically the leaves of the call graph; they don't depend on
project-level state.

For practical authoring guidance (file templates, `$PWD` walking,
testing checklist), see [`AGENTS.md`](../AGENTS.md) §"Authoring verbs
and tools".

## 8) Configuration model: mpd.env

`mpd.env` files carry per-project configuration the user is meant to edit:
DB tag, PHP version, Moodle install defaults, headless-Behat toggle, etc.
Three parsed layers compose a project's config, plus a seed used once at
`init`. All are `MPD_*`-only and go through the whitelist parser (they can
carry values from a cloned project repo):

| File               | Path                                                                                      | Owner                                                                                         | Purpose                                                              |
|--------------------|-------------------------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------|----------------------------------------------------------------------|
| Developer defaults | `/opt/mpd/assets/vm/mpd-defaults.env` (optional; overlaid from `~/.mpd-virt/assets/vm/mpd-defaults.env`) | developer, on the Mac | VM-wide defaults, *if the developer wants any*; sourced 1st (normally absent) |
| Type defaults      | `assets/vm/project_types/<type>/mpd-defaults.env`                                    | project type, in repo (read-only)                                                             | type-specific defaults; sourced 2nd          |
| Per-project        | `/srv/projects/<n>/mpd.env`                                                               | seeded from the type's `template/`, mutated by `mpd start <project> KEY=VALUE` and manual edit | project-scoped truth; sourced 3rd, wins |
| Per-type seed      | `assets/vm/project_types/<type>/template/mpd.env`                                    | project type, in repo (read-only)                                                             | NOT sourced — copied to `/srv/projects/<n>/mpd.env` by the template mechanism |

**`vm.env` is NOT a layer here.** It is the developer's own
general-purpose environment file — `~/.mpd-virt/vm.env`, pushed to
`/var/lib/mpd/env/vm.env` and sourced into every shell from `~/.bashrc`.
Plain-sourced (the developer's own trusted file, never from git), so it
may export non-`MPD_` variables too. It sets the *ambient* environment a
shell starts with; the composition below then runs per project command
and overrides the keys it manages. So a variable in `vm.env` reaches, say,
`mdl-install` as an ordinary environment variable
(`MPD_MOODLE_ADMINPASS`), and survives unless one of the layers below
reassigns that key.

**Seeding**: `mpd.env` is one of the files a project type ships in its
`template/` directory (see §6 "Project-type `template/` and `generated/`"), so
it is copied to the project *only if absent* — a pre-existing mpd.env (from a
clone or hand-staged) is sacred. The seed file is not the source of defaults;
it's a starting point for the user's own per-project overrides, with commented
hints for discoverability.

**Sourcing order** (in
`assets/vm/lib/source-mpd-env.sh`, all parsed):

1. developer defaults (optional `/opt/mpd/assets/vm/mpd-defaults.env`)
2. type defaults (`mpd-defaults.env`)
3. project `mpd.env`

The project's type is read from `/srv/meta/<n>/project.json` (written
by `project.WriteMeta`) using `jq`. Bash "last assignment wins" gives
the right semantics — each layer overrides earlier ones (and the ambient
value `vm.env` may have set), and explicit `KEY=""` blocks fall-through.
There is no shipped VM-wide defaults file: a key set in no layer keeps
whatever the ambient environment had, and where a default still matters — the
PHP version — it is `MPD_PHP_FALLBACK_VERSION` in `lib/php-configure.sh` (also
the `php` dispatcher's fallback):

| layer-1 (dev)         | layer-2 (type)        | layer-3 (project)     | result                        |
|-----------------------|-----------------------|-----------------------|-------------------------------|
| (absent)              | (absent)              | (absent)              | `8.3` (code fallback)         |
| `MPD_PHP_VERSION=8.1` | (absent)              | (absent)              | `8.1` (developer default)     |
| `MPD_PHP_VERSION=8.1` | (absent)              | `MPD_PHP_VERSION=8.5` | `8.5` (project wins)          |

`MPD_DB` follows the same last-wins rule: a project type that doesn't use a DB
ships `MPD_DB=""` in its `template/mpd.env` (astro) so the seeded project file
blocks any `MPD_DB=...` reaching it from the ambient environment; types that do
use a DB set it in their type defaults (`MPD_DB=postgres:17` and
`MPD_PHP_VERSION=8.3` for moodle, mirroring the mdl-demo demo image so site
backups transfer between the two — bump both together). The moodle
`template/mpd.env` leaves `MPD_DB` commented so that type default applies.

**Why the developer's file is scoped to the *developer*, not the VM:** a
developer routinely runs several VMs that should share one set of values. So
the authoritative copy lives on the Mac (`~/.mpd-virt/vm.env`) and mpd-virt
pushes it into every VM on create, start and update. The Mac is the source of truth:
an edit inside the VM survives only until the next push. A VM with no
mpd-virt behind it (a sandbox) simply hand-writes the file it wants; nothing
is seeded, and `mpd --vm-setup` only ensures `/var/lib/mpd/env/` exists.
An edit is seen by the next shell that sources it; no restart.

**Naming convention:**

- `MPD_<TYPE>_<KEY>` — project-type-specific knobs
  (`MPD_MOODLE_BEHAT`). A knob earns its place only when mpd is the
  side that acts on it: astro's dev-server port is not one, because the
  server is Astro's own and reads `server.port` from `astro.config.mjs`.
- `MPD_<KEY>` — everything else: VM-wide knobs (`MPD_XDEBUG_MODE`).
  Names carry no machine segment; there is one machine, so it never
  distinguished anything. The one
  apparent exception is the `MPD_PHP_*` family (`MPD_PHP_VERSION`,
  `MPD_PHP_FORCE_VERSION`, `MPD_PHP_FALLBACK_VERSION`) — there `PHP`
  names the interpreter those keys select, not a machine they belong
  to. (The former `MPD_DNS_UPSTREAM` is gone — dnsmasq forwards to
  whatever the VM's own `/etc/resolv.conf` lists and follows it as it
  changes.)
- **Reserved keys:** `MPD_DB` is owned by `db.ParseTag`
  (engine whitelist + version regex); other reserved keys get strict
  validators in `project.ParseMutations` (`go/internal/project/env.go`)
  as they're added.

**CLI surface for editing:** `mpd start <project> KEY=VALUE [...]`
parses positional pairs matching `^MPD_[A-Z0-9_]+=.*$`, sanitises in Go
(reserved-key map for strict validators, otherwise a generic safe-charset
check that blocks shell metacharacters), and rewrites the corresponding line
in `/srv/projects/<n>/mpd.env` via
`project.SetEnvKey` (`go/internal/project/setenv.go`), which edits in
place: an existing setting is rewritten where it stands, a commented
example for that key becomes the setting, and only a key found nowhere is
appended. Position is load-bearing in these files — every key sits under
the comment block that explains it. An empty value comments the line out
rather than removing it, which unsets the key (a commented line is not a
setting) while keeping it in place for the next time it is set.

`/srv` is bind-mounted by `srv.mount`, so mpd edits `mpd.env` as an
ordinary file through `srv.Write`. This was a shell tool until the
in-place rules grew past what was worth writing — or testing — in shell.
After mutations are applied, the project type's `configure.sh` sources the
layered env, generates config files, and emits resolved values into
`/srv/meta/<n>/effective.json` (where mpd reads `dbTag` to provision the
DB container).

## 9) Identity: the hostname

A VM's identity is derived from its **hostname**, `mpd-<NNN>`, by
`net.Current()` — the id `NNN`, the zone `<NNN>.mpd.test`,
the container subnet `10.163.<NNN>.0/24`, and every name keyed on it. The
VM's own address is read live off the interface (`vm.PrimaryIP()`), not
recorded. The hostname is the single source of truth: mpd-virt sets it
from the container name, a sandbox gets it at install, and it is what the
user sees in their prompt.

The modes share every code path; they differ only in what setup finds.
`mpd --vm-setup` uses the name-constrained per-VM CA that mpd-virt pushed
(managed), or generates a self-signed CA in the VM when none was pushed
(sandbox); `/etc/mpd/gw.json` decides whether `wg0` comes up (see
[`networking.md`](networking.md)).

`/var/lib/mpd/conf/` remains the durable-config dir (CA under `caroot/`,
service certs under `service/`) — it survives state wipes; the rest
of `/var/lib/mpd/` is state cache.

## 10) Backup persistence

Goal: Moodle-style project backups (dataroot tar + DB dump produced by a
shell script) have one well-defined path off the data volume, identical
across modes.

`/srv/backups` is a subdirectory of the `mpd-data-volume` data volume.
Every container that mounts the volume sees the same content there, and
so does the VM: `srv.mount` bind-mounts the volume onto `/srv`, so the
path is identical on both sides.

Read/write contract:

- **Project backup tools write here.** `mdl-data-backup` /
  `mdl-data-restore` (under
  `assets/vm/project_types/moodle/bin/`) pack the dataroot, a DB dump and
  the code tree's recipe into `/srv/backups/<name>.mdb` (the default name
  leads with the project, e.g. `moodle45-20260910-220650Z.mdb`).
  The `.mdb` format is **shared with the mdl-demo tool** (a gzipped tar of
  `meta.json`, `recipe.yaml`, `db.sql`, `dataroot/`; `meta.json` first and
  carrying a format `revision` and the source `<engine>:<version>`), so a
  bundle moves between an mpd project and an mdl-demo container in either
  direction. mpd backs up any engine it runs; mdl-demo restores only
  PostgreSQL 17 or older (its container's engine), and mpd restore refuses a
  bundle from a different engine or a newer version than the target project.
  Every project's backups share that one directory, so a bundle can be
  restored into any project (`meta.recipe` records where it came from). Backup
  is a Moodle-only concern: the dataroot ↔ DB coupling makes "snapshot the
  project" a real unit, while other project types keep their state in the
  source tree (so `git` is their backup mechanism). They are tools rather than
  verbs because they need no control-plane privilege — tar `/srv`, dump over
  the network to `<databaseId>.db.<zone>` — and neither one touches VM state.

  There is no separate backup of the dev environment. The home directory
  now lives on the VM, which nothing short of deleting the VM destroys;
  a VM snapshot is what protects it.
- **The VM is the exit/entry point.** From the Mac:
  `scp <vm>:/srv/backups/<file> .` pulls a backup off; reverse direction
  stages a restore. No dedicated endpoint and no extra host key — this
  is the same SSH connection the developer already uses to reach the
  `mpd` CLI, so it needs no tunnel.

Wipe contract:

- `podman volume rm mpd-data-volume` (or anything that wipes the Podman
  whole VM) deletes `/srv/backups/` along with everything else on the volume.
- Before wiping, copy anything you want to keep off the VM.
- This is intentional: `/srv/backups/` is the single transit point, so
  there's exactly one place to remember.

## 11) Networking, DNS, and TLS (Summary)

- Mac ↔ VM transport: on a **managed VM** (an mpd-virt Apple container,
  `/etc/mpd/gw.json` present) `wg0` dials mpd-virt's gateway container at
  `10.161.254.1:51820` and carries all the VM's traffic; the gateway routes
  each VM's `10.163.<NNN>.0/24` back into its tunnel, so the Mac reaches
  project URLs, databases and service containers at their own addresses,
  several VMs at once. A **sandbox VM** has no tunnel and is used from its
  own desktop. An in-VM nft firewall lets only the bridge and `wg0` route
  into the subnet; on a managed VM it also confines the VM's link to ssh from the
  Mac and the tunnel.
- Addressing is per-VM: `<NNN>` is the VM's id (from its hostname
  `mpd-<NNN>`), used as both the
  third octet of the subnet and the first label of the DNS zone, so
  several VMs are reachable from one workstation at once. Fixed host
  octets: `.1` gateway/VM, `.2` the VM's project frontdoor, `.10–.99`
  databases, `.100–.199` extra service containers. `.1` and `.2` are both
  the VM: two addresses on the bridge, so project traffic never reaches
  the infra ports. The `net` package
  (`go/internal/net/net.go`) is the single source of truth; nothing else should
  contain `10.163.` or `mpd.test` as a literal.
- DNS records are one managed block in the VM's `/etc/hosts`
  (`# BEGIN mpd` … `# END mpd`), rewritten from state on every change. The
  VM resolves its own names from that file through glibc; dnsmasq runs
  **on the VM** (not in a container), reads the same file, is
  authoritative for `.test`, and is bound to the gateway `.1` for
  containers and the Mac. The Mac reaches it through the gateway, which
  forwards `<NNN>.mpd.test` to `10.163.<NNN>.1`. Podman's own DNS is disabled on the
  network so nothing else holds port 53 on the gateway, and containers are
  created with `--hosts-file=none` so they never snapshot the VM's file.
- TLS certs are signed by the local `mpd` CA: per-project certs (served by
  the project caddy on `.2`) and the VM's own service cert, whose single
  SAN is the zone apex — the only name the apex caddy on `.1` serves.
  Extra services are plain HTTP and have no certs.

Always-on infra (`vm.InfraServices()`, `go/internal/vm/infra.go` —
deliberately distinct from the optional extra *services* below):

- `dnsmasq` — not a container: Debian's `dnsmasq-base` on the VM as the
  system unit `mpd-dnsmasq.service`, listening on the bridge gateway.
  Authoritative for `.test`; records are mpd's block in `/etc/hosts`,
  re-read on `systemctl reload` (SIGHUP) after every change. See
  docs/networking.md
- the **portal** is not a container: `mpd --web` runs on the VM as the
  user unit `mpd-web.service`, listening on `127.0.0.1:8099`, with
  Debian's caddy (`caddy.service`) in front of it on the bridge gateway
  terminating TLS for the zone apex — the only name that caddy serves.
  `--vm-setup` installs caddy, renders `/etc/caddy/Caddyfile` and restarts
  the unit, so editing a template needs only `make install && mpd --vm-setup`.
- the **project frontdoor**, `mpd-caddy.service`: a second caddy, bound to
  `.2`, serving every project vhost. It runs **as the dev user** (the only
  identity that can read the 0600 dev-owned project keys under
  `/srv/meta/<project>/`). `assets/vm/caddy/mpd-caddy.sh` renders
  `/run/mpd-caddy/Caddyfile` from every project's
  `/srv/meta/<project>/urls.json`, watches `/srv/meta` by inotify, and
  validates + force-reloads on change.

  Two caddies, not one, because the two jobs have different exposure: the
  apex is mpd's own status page on the gateway, project vhosts are
  untrusted code on an address of their own. Each pins its listener with
  `bind`, so neither is reachable on the VM's own address, and each takes
  its own admin endpoint — the apex keeps caddy's default `localhost:2019`,
  the project frontdoor declares `admin localhost:2020`. Sharing one would
  let a reload load into the wrong instance; see
  [`debugging.md`](debugging.md).
- Project URLs are project-type-driven (via `configure.sh` writing
  `urls.json`, each URL carrying a `kind` and a backend: php-fpm,
  reverse-proxy, redirect) — the control-plane Go code never hard-codes
  URL shapes.

Optional extra services (`go/internal/service/` — nothing installed by
default; reached through the gateway tunnel). Each answers directly at
`<name>.svc.<NNN>.mpd.test` on its own static address over plain HTTP (and
any raw port it opens — SMTP, LDAP). A service that sets `TLS` *also* gets
a sibling frontdoor name `<name>.caddy.<NNN>.mpd.test` at `.2`, where
mpd-caddy terminates browser-trusted TLS with an mpd-signed cert and
reverse-proxies to the service's HTTP port — the same frontdoor and cert
pipeline projects use. `.svc` stays the direct route for non-HTTP
protocols; `.caddy` is the pretty HTTPS front. Service addresses are
static, so every `.svc` (and every TLS service's `.caddy`) name is
published from the registry in advance, install state aside:

- `mailpit` — `.100`, web UI over HTTPS at
  `https://mailpit.caddy.<NNN>.mpd.test/` (a `TLS` service); SMTP stays
  direct at `mailpit.svc.<NNN>.mpd.test:1025`, where projects send. One
  shared inbox; a mailpit-enabled project publishes an informational
  "mail" link to the frontdoor filtered to it (`?q=<project>.<zone>`).
  Mail data lives on the `mpd-svc-mailpit` volume, which survives
  uninstall.
- `adminer` — `.102`, `http://adminer.svc.<NNN>.mpd.test:8080/`.
- `zitadel` — `.104`, HTTPS at `https://zitadel.caddy.<NNN>.mpd.test/`. A
  test SAML/OIDC identity provider (Go), its database `svc_zitadel` in the
  shared mpd PostgreSQL, the first `FrontdoorH2C` service (its
  gRPC needs HTTP/2, so the frontdoor reaches it over h2c). Admin password
  from `MPD_ZITADEL_ADMIN_PASSWORD`. Wiring it to Moodle `auth/saml2` and
  `auth/oidc` — including the SAML IdP metadata URL that the zitadel UI does
  not surface — is in [`services/zitadel.md`](services/zitadel.md).

- `keycloak` — `.105`, HTTPS at `https://keycloak.caddy.<NNN>.mpd.test/`. A
  test SAML/OIDC identity provider (Java), one container in development mode
  with the bundled H2 database on a volume. The start verb travels as a
  podman `--entrypoint` override. Admin password from `MPD_KEYCLOAK_ADMIN_PASSWORD`. Wiring it
  to Moodle, the SAML quirks it has, and the `service-keycloak-admin` helper are in
  [`services/keycloak.md`](services/keycloak.md).

- `authgear` — `.106`, HTTPS at `https://authgear.caddy.<NNN>.mpd.test/`. A
  minimal test SAML identity provider (Go), its database `svc_authgear` in the
  shared mpd PostgreSQL and a Redis inside the same container. The
  configuration is in files on the volume, created on first start by the
  image's entrypoint; there is no admin portal. The `service-authgear-admin` helper is
  in [`services/authgear.md`](services/authgear.md).

- `authentik` — `.107`, HTTPS at `https://authentik.caddy.<NNN>.mpd.test/`. A
  test SAML/OIDC identity provider (Python and Go) with a full admin UI, the
  upstream image in its `allinone` mode, which runs the server and the worker
  in one container. Its database `svc_authentik` is in the shared mpd
  PostgreSQL, media on a volume. The first admin and an API token come from
  bootstrap variables; the `service-authentik-admin` helper is in
  [`services/authentik.md`](services/authentik.md).

- `shibboleth` — `.108`, HTTPS at `https://shibboleth.caddy.<NNN>.mpd.test/`.
  A Shibboleth IdP (Java, Tomcat), built from the InCommon/Internet2 image
  with a test configuration in `assets/services/shibboleth`: no LDAP and no
  database, users and service providers are files on the volume, keys are
  generated on first start. The `service-shibboleth-admin` helper is in
  [`services/shibboleth.md`](services/shibboleth.md).

- `simplesamlphp` — `.109`, HTTPS at
  `https://simplesamlphp.caddy.<NNN>.mpd.test/`. A SimpleSAMLphp IdP, the
  release tarball on the official PHP Apache image with a test configuration
  in `assets/services/simplesamlphp`. No database, users and service
  providers are files on the volume. The `service-simplesamlphp-admin` helper
  is in [`services/simplesamlphp.md`](services/simplesamlphp.md).

- `cas` — `.110`, HTTPS at `https://cas.caddy.<NNN>.mpd.test/cas/`. An
  Apereo CAS server acting as a SAML2 IdP (Java, embedded Tomcat). The
  official image has no SAML module, so `assets/services/cas` builds the war
  from the CAS overlay template with Gradle; the first build takes several
  minutes. No database, users and service providers are JSON files on the
  volume. The `service-cas-admin` helper is in
  [`services/cas.md`](services/cas.md).

- `lemonldap` — `.111`, HTTPS at `https://lemonldap.caddy.<NNN>.mpd.test/`. A
  LemonLDAP::NG portal acting as a SAML2 IdP (Perl, nginx). The official image
  is amd64 only, so `assets/services/lemonldap` installs the upstream Debian
  packages. No database server: users are SQLite, service providers are in
  the LemonLDAP::NG configuration on the volume, refreshed from their metadata
  URLs every second. The `service-lemonldap-admin` helper is in
  [`services/lemonldap.md`](services/lemonldap.md).

- `wso2` — `.112`, HTTPS at `https://wso2.caddy.<NNN>.mpd.test/`. WSO2
  Identity Server acting as a SAML2 IdP (Java), the official image with its
  H2 databases and keystores moved to the volume and a signing key made on
  first start. The console is at `/console`. The `service-wso2-admin` helper
  is in [`services/wso2.md`](services/wso2.md).

- `casdoor` — `.113`, HTTPS at `https://casdoor.caddy.<NNN>.mpd.test/`.
  Casdoor acting as a SAML2 IdP (Go), the official image configured by
  environment variables, with its SQLite database on the volume. The
  `service-casdoor-admin` helper is in [`services/casdoor.md`](services/casdoor.md).

A service is one container. A service that needs a database sets `DB` to an
engine tag (`postgres:17`): on start, `cli` brings up that shared database
server and creates the database and user `svc_<name>`, as `mpd start` does for
a project (`ensureServiceDB` in `go/internal/cli/service.go`). The user may also
create databases: zitadel runs CREATE DATABASE on every start, even when its
database exists.
Project names cannot contain an underscore, so the name never collides with a
project database. Uninstall keeps the database, `--service-purge` drops it
with the volume.

A service that sets `TLS` opts into the frontdoor: on start, `cli` issues an
mpd-signed leaf for `<name>.caddy.<zone>` and writes
`/srv/meta/<name>/{cert.pem,key.pem,cert.sans,urls.json}` — exactly the
per-project cert-on-host + `urls.json` reverse-proxy shape mpd-caddy already
consumes (`ensureServiceTLS` in `go/internal/cli/service.go`); uninstall drops
that directory. The cert lives on the VM host, never in a container. `caddy`
joins `svc`, `db` and `vm` as a reserved project name (`reservedNames`), so a
project can never shadow a service's frontdoor label. A service that also
needs cleartext HTTP/2 to the backend (gRPC — zitadel) sets `FrontdoorH2C`,
and the frontdoor reaches it with `reverse_proxy h2c://…`.

Lifecycle mirrors databases. A project declares the services it needs in
`MPD_REQUIRE_SERVICES`; on `mpd start` mpd ensures each is running (on demand,
no sticky flag), the way it ensures the project's database. Independently,
`--service-start` starts a service and makes it autostart (`--restart always`
+ a reconcile in `--vm-start`/`--vm-setup`); `--service-stop` stops it and
clears the autostart intent (a project that requires it starts it again on its
next `mpd start`); `--service-uninstall` removes the container but keeps its
data volume; `--service-purge` removes the volume too. The sticky autostart
intent persists in `/var/lib/mpd/state/services.json` (see §5).

### Mac-side DNS

The Mac has one `/etc/resolver/mpd.test` pointing at the gateway
(`10.160.254.1`), whose dnsmasq forwards each `<NNN>.mpd.test` to that VM's
dnsmasq through the tunnel. mpd-virt prints the commands; see
[`networking.md`](networking.md).

See detailed docs:

- [`networking.md`](networking.md), [`security.md`](security.md)

## 12) Repository Layer Map

- `go/cmd/mpd/` — CLI entry: flag set, project verbs, dispatch
- `go/internal/cli/` — command implementations, listing and status
  rendering, setup orchestration, completion
- `go/internal/vm/` — VM-host operations (paths, identity, CA trust
  stores, the resolver unit, the cloud-init drop-in, motd, shutdown unit)
  and the VM-integral infra registry (dnsmasq + portal, `vm.InfraServices`)
- `go/internal/project/`, `go/internal/db/` — orchestration and records
- `go/internal/service/` — the optional extra service containers
  (mailpit, adminer, zitadel, keycloak): registry and lifecycle
- `go/internal/hooks/` — typed `Event` lifecycle hooks
- `go/internal/state/`, `go/internal/current/` — persisted intent and
  observed state
- `go/internal/podman/`, `go/internal/exec/` — the two command gateways
- `go/internal/net/`, `go/internal/dnsmasq/`, `go/internal/cert/` —
  addressing; the DNS record block in `/etc/hosts` and its reconciliation
  (`dnsmasq.Manager.Reconcile`, service records passed in by the cli
  layer); TLS
- `assets/` — VM/type/service scripts/config/templates + `vm/home/`
- `bootstrap/` — VM bring-up steps 10–30 (passwordless sudo, ssh hardening, OS upgrade + packages, clone + build); the sandbox script runs 20 + 30, the `mpd-vm` image 20 + `make install`
- `setup/` — the in-VM sandbox take-over script (the host side lives in the `mpd-virt` repo)
- `docs/` — behavioral and architecture contracts

## 13) Contributor Change Map

If you change:

- CLI behavior: update `docs/cli-behavior.md`
- VM/project behavior: update `assets/vm/...` and matching docs
- Networking/TLS/DNS behavior: update networking/security docs for affected mode
- State shape or mutation behavior: update this file and relevant state docs/comments

## 14) Non-Goals (Current)

- Multi-tenant isolation or production hardening
- Binary distribution via git repository

## 15) Related Docs

- `docs/README.md` — documentation index
- `docs/cli-behavior.md` — CLI behavioral reference
- `docs/hooks.md` — typed lifecycle hooks
- `AGENTS.md` — practical authoring guidance for verbs and tools (§"Authoring verbs and tools")
