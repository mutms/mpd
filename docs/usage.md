# Usage

Operational handbook for `mpd`: bootstrap, first project, day-to-day.
Applies to **both Sandbox VM and mpd VM modes** — the CLI surface is
identical once `mpd --vm-setup` has run. Mode-specific notes are called
out where they matter.

## Bootstrap (one-time)

Two ways to get a Debian Trixie VM with `mpd` built:

- **Managed VM (Apple-silicon Mac)** —
  [`mpd-virt`](https://github.com/mutms/mpd-virt) (separate repo).
  `mpd-virt create <NNN>` runs the VM as an Apple container from its
  `mpd-vm` image, registers it with the gateway container (`mpd-gw`),
  pushes the CA and runs `mpd --vm-setup`. Day to day:
  `mpd-virt start|stop|update|remove|list <NNN>`.
- **Sandbox (graphical, any hypervisor)** —
  [`setup/mpd-sandbox-setup.sh`](../setup/mpd-sandbox-setup.sh).
  Install Debian Trixie with the GNOME desktop, set the hostname to
  `mpd-<NNN>`, snapshot, and run the script inside the VM (wget
  one-liner in the top-level README). mpd lives entirely inside the
  VM; the host gets no DNS/route/trust changes.

## `mpd --vm-setup`

Both setups run it for you: `mpd-virt create` and the sandbox script. Inside
the VM it is safe to re-run any time:

```bash
mpd --vm-setup
```

It walks through:

- using the CA pushed by mpd-virt, or generating one in a sandbox, at
  `/var/lib/mpd/conf/caroot/`
- installing the CA into the VM's system trust store + Firefox + NSS DB
- quieting the kernel console to warnings and errors
  (`/etc/sysctl.d/99-mpd-printk.conf`)
- raising the inotify watch limit to 1048576, so an IDE backend can watch
  a large tree (`/etc/sysctl.d/99-mpd-inotify.conf`)
- creating the Podman network and data volume
- mounting the data volume on the VM at `/srv`
- installing and configuring the apex caddy, which serves the portal at
  `https://<NNN>.mpd.test/` on the gateway `.1`
- starting `mpd --web`, the portal backend
- writing the DNS records into `/etc/hosts`, bringing up the infra units
  (dnsmasq, the portal) and reconciling any enabled extra services (none
  by default — see
  [Extra services](#extra-services-mailpit-adminer))
- **installing and configuring the dev stack** — the PHP matrix and its
  FPM pools, the `php` dispatcher, Composer, Node
- **starting the project frontdoor** `mpd-caddy.service`, which serves
  every project vhost on `10.163.<NNN>.2` — see
  [networking.md](networking.md)
- cloning and starting the `exttests` project, once — the files Moodle's
  phpunit tests download (see "Project-type-level (exttests)" below)
- a final DNS sanity check

(VM-side apt installs, the `mpd` build, and `/opt/mpd/bin/` on PATH all
happen earlier in the `bootstrap/20..30` steps and don't re-run here —
setup only verifies the packages are present and names
`bootstrap/20-install-software.sh` when one is missing; the hostname is
set before setup runs. See `bootstrap/README.md`.)

On a managed VM (`/etc/mpd/gw.json` present) setup also brings up `wg0`
to the gateway and routes all of the VM's traffic through it.

## Hooking up your Mac (managed VMs only)

The container subnet is sealed from the VM's own network; the Mac reaches
it through mpd-virt's gateway container. `mpd-virt` prints the host
commands to run once with sudo: a route for `10.163.0.0/16` via the
gateway, `/etc/resolver/mpd.test` pointing at the gateway's DNS, and
trusting the root CA in the System Keychain. Then every app on the Mac
resolves and trusts `*.<NNN>.mpd.test`, for every VM at once. Details in
[networking.md](networking.md).

A **sandbox has no host side**: open the browser inside the VM and go to
`https://<NNN>.mpd.test/`.

## The VM's desktop, and reaching it over RDP

An mpd VM boots headless. The desktop is there for the times a browser
has to run *inside* the VM — watching a Behat run (`behat --profile=headed`), or a GUI you
cannot drive over SSH.

Every VM has the desktop installed: provisioning
(`bootstrap/20-install-software.sh`) puts GNOME Shell, GDM, a terminal,
Chromium with its WebDriver, and the fonts a web page expects on it.
Installing starts nothing, and the boot target stays as it was.
`mpd --vm-setup` adds two defaults you can change in the desktop: an
always-visible dock on the left (Dash to Dock) with Settings, Terminal
and Chromium pinned, and this VM's portal as Chromium's home page.

```bash
gnome-start      # switch to the desktop now, and at every reboot
gnome-stop       # back to headless, now and at every reboot
```

**Over RDP, from the Mac (managed VMs only):**

```bash
rdp-start        # installs xrdp, sets a login password if none, opens rdp.vm.<NNN>.mpd.test:3389
rdp-stop         # closes it again, now and at boot
```

`rdp-start` prompts for a password the first time because it needs one: xrdp
authenticates through PAM, and the dev user of an mpd VM normally has no
password at all (SSH is pubkey-only, sudo is NOPASSWD). Once a password is
set it never asks again — change it with `passwd`. Having set it, the
tool turns SSH password authentication off — with a key already installed
— so the password buys RDP and nothing else. Connect to
`rdp.vm.<NNN>.mpd.test:3389` as your usual username. xrdp listens only on
the VM's gateway address `10.163.<NNN>.1`, so the Mac reaches it through
the mpd-virt gateway and nothing on any other network does. The
certificate names that host and is signed by the mpd CA, so a Mac that
trusts the CA shows no warning.

A sandbox has no RDP: `rdp-start` refuses there. Use its own desktop.

**Client tips.** Microsoft's Remote Desktop client (the "Windows App")
works well:

- Turn on **touch mode** in the in-session toolbar — a tap clicks where
  you touch, tap-and-hold is a right click, two fingers scroll. Without
  it your finger drives a trackpad instead, which is what people mean
  when they say the mouse feels wrong.
- **Set a screen size** in the connection's settings rather than
  accepting the display's native resolution. xorgxrdp creates whatever
  mode the client asks for, so the desktop arrives at a size you can
  actually use.
- **Sessions survive disconnection.** xrdp reattaches to the existing X
  server, so the Mac can sleep or change network and you come back to
  the same desktop. To end one, log out inside GNOME — closing the app
  only detaches.

- **Sound** plays on the Mac when the client's sound setting allows it.
  After `rdp-start` first installs the sound packages, log out inside GNOME
  and connect again. Jump Desktop has no sound yet; see
  [debugging.md](debugging.md#no-sound-over-rdp). Leave microphone sharing
  off unless you need it ([security.md](security.md#rdp-opt-in-off-by-default)).

Two things to know:

- **Log out of the console first.** GNOME does not run twice for the same
  user, so a session on the VM's console and an RDP session collide.
  `gnome-stop` is the tidy way.
- **This is the one mpd port held by a password**, not a key. Run
  `rdp-stop` when you are done. [security.md](security.md) has the full
  reasoning.

## First project — Moodle

The tree comes from [mudev](https://github.com/mutms/mudev): it assembles a
Moodle branch plus a plugin set plus config from a recipe. Recipes resolve
from `/srv/extra/mdl-recipes/` by identifier (e.g. `moodle/release/4.5.12`)
or read from a path; run `mudev` with no arguments to list what is present
on this VM. Once the tree is in place, `mpd init` registers it as a project,
`mpd start` configures and brings it up, and `mdl-install` installs Moodle
itself.

On a new VM, run `mudev git cache` once first (or `mudev git cache
git@git.example.org:` to fill it from a GitHub mirror). It fills
`/srv/extra/gitcache/` with bare repositories of Moodle and the MuTMS
plugins, so every later clone downloads only what the cache does not have.

Inside the VM:

```bash
# 1. Get the source. /srv is mounted on the VM, so this is ordinary shell —
#    a mudev recipe, or any git clone you like.
mudev clone moodle/release/5.1.5 /srv/projects/moodle51 && cd $_
#    or: git clone -b MOODLE_501_STABLE https://github.com/moodle/moodle.git /srv/projects/moodle51

# 2. Scaffold (seeds mpd.env from the type's template; no DB yet).
#    No project name needed — it comes from the directory you are in.
mpd init --type=moodle

# 3. (optional) override defaults before the first start. Pass them to
#    start as KEY=VALUE, or edit /srv/projects/moodle51/mpd.env directly:
#      mpd start moodle51 MPD_DB=postgres:18
#      mpd start moodle51 MPD_PHP_VERSION=8.4
#    A legacy PHP an old branch needs (e.g. MPD_PHP_VERSION=7.4) is
#    fetched on demand at start — no extra step.

# 4. Start — one verb configures and brings it up: provisions the DB
#    container, creates the DB, writes config.php, publishes the URL.
#    (Install Moodle itself with `mdl-install`.)
mpd start moodle51
```

From your laptop, open `https://moodle51.<NNN>.mpd.test/`. Real cert (signed
by the local CA), no warnings.

**Outbound mail** is off by default — the generated config carries
`$CFG->noemailever = true` until this project declares it needs
[Mailpit](#extra-services-mailpit-adminer) in its `mpd.env`:

```bash
mpd start moodle51 MPD_REQUIRE_SERVICES=mailpit
```

That one command records the requirement, starts the Mailpit container the way
a database is ensured, and regenerates `config-mpd.php` with
`$CFG->smtphosts` pointing at it. Mail routing is thus a property of the
project (tracked in git), and `noemailever` stays the safe default for any
project that has not opted in. The project also publishes an informational
"mail" link — `http://mailpit.svc.<NNN>.mpd.test:8025/?q=moodle51.<NNN>.mpd.test`,
the shared Mailpit inbox pre-filtered to this project.

**Behat** is on by default: `mpd start` wires
`https://behat.moodle51.<NNN>.mpd.test/` automatically. A project that
does not want it sets `MPD_MOODLE_BEHAT=0` in its `mpd.env`.

Tests run in headless Chromium. The `behat` tool starts one chromedriver
for the whole VM the first time a run needs it and leaves it running; it
serves every project and every Behat site at once. Headless browsers do
not compete for window focus, so parallel runs do not disturb each other.

To watch a test in a real browser window, add `--profile=headed`:

```
behat --profile=headed --name="bulk allocate" path/to/some.feature
```

That needs a desktop you are logged in to: `rdp-start` for a remote
desktop or `gnome-start` for the VM console. It works from a terminal inside the
desktop and from an SSH or IDE terminal alike; the browser opens on the
desktop either way. Only scenarios tagged `@javascript` open a browser.
Use it for one run at a time: visible windows compete for focus, and a
window without focus gets no focus events.

A project has **four independent Behat sites**, so a long suite can run
in one while you write a new test against another, or several
components are tested side by side:

| URL                                        | Tools                                  |
|--------------------------------------------|----------------------------------------|
| `https://behat.<project>.<NNN>.mpd.test/`  | `behat-init`, `behat`, `behat-util`    |
| `https://behat1.<project>.<NNN>.mpd.test/` | `behat1-init`, `behat1`, `behat1-util` |
| `https://behat2.<project>.<NNN>.mpd.test/` | `behat2-init`, `behat2`, `behat2-util` |
| `https://behat3.<project>.<NNN>.mpd.test/` | `behat3-init`, `behat3`, `behat3-util` |

By convention `behat` is yours. AI agents take the highest free
numbered site — `behat3` first, then `behat2`, then `behat1` — and leave
`behat` alone unless you tell them otherwise. `behat-status` shows which
sites are initialised and which are busy with a run:

```
behat   https://behat.moodle51.<NNN>.mpd.test/   free
behat1  https://behat1.moodle51.<NNN>.mpd.test/  not initialised (run behat1-init)
behat2  https://behat2.moodle51.<NNN>.mpd.test/  free
behat3  https://behat3.moodle51.<NNN>.mpd.test/  BUSY for 12:40 (pid 516990): --tags=@tool_muprog
```

```bash
behat-init && behat2-init                 # each site is initialised on its own
behat1 --tags=@tool_muprog &              # a long run in one site ...
behat path/to/new.feature                 # ... while another tries a new test
```

Each site has its own tables (`bht_`, `bh1_`, `bh2_`, `bh3_`), dataroot
(`dataroot_behat`, `dataroot_behat1`, …), failure dumps
(`behat_faildump`, `behat_faildump1`, …) and log (`behat_error.log`,
`behat1_error.log`, …) under `/srv/data/<project>/`.

**Watching a run.** `behat` prints where its site's log is before it
starts. Follow that file to see a long run as it happens:

```bash
tail -f /srv/data/<project>/behat_error.log
```

The log gets a line when each feature and scenario starts and ends
(passed or FAILED), a line for each failed step with its message, and
every PHP error — those of the Behat runner and those of the site's
own web requests, which therefore stay out of the development site's
`php_error.log`. Read together they say which scenario an error
belongs to. The lines come from a Behat context that ships with mpd
(`assets/vm/project_types/moodle/behat/behat_mpd_log.php`) and is added
through `$CFG->behat_config`; nothing is put into the Moodle tree. The
file only grows: empty it when it gets long.

**A new feature file** is unknown to a site until its configuration is
rebuilt, and Behat then says "No specifications found". `behat-util
--enable` (or `behat1-util`, `behat2-util`, `behat3-util`) does that in a few seconds
and keeps the site's data; a full `-init` is not needed for it.
Initialising, breaking or re-initialising one does not touch the
others. They are ordinary single Behat sites: Moodle's own parallel
runner (`init.php --parallel`) is not used, and would put its `behatrunN`
symlinks into the checkout. All four share the project's code, so a
change to `version.php` or `db/` makes every one of them outdated.

Your own environment — a Moodle admin password `mdl-install` reads,
`MPD_MOODLE_AGREE_LICENSE`, an API token — lives in
`/var/lib/mpd/env/vm.env` *inside the VM*, sourced into every shell:
write it once and the next command sees it. (This is ambient environment,
not an `mpd.env` layer — for a key a project type already defaults, like
`MPD_MOODLE_BEHAT`, override it per project in that project's `mpd.env`;
see [`architecture.md` §8](architecture.md).) On a managed VM the
file you actually edit is `~/.mpd-virt/vm.env` on the Mac, which mpd-virt
pushes into every VM you run, so a setting made once follows you across
all of them; the in-VM copy is a mirror and is replaced on the next
`mpd-virt create`/`start`/`update`. A sandbox VM has no Mac behind it, so there you
edit the in-VM file directly.
The full layered
configuration model — file paths, sourcing order, reserved keys — is
documented in
[`architecture.md` §8](architecture.md#8-configuration-model-mpdenv).

## Extra services (mailpit, adminer)

No extra service is installed by default. The usual way one
comes up is a project declaring it in `MPD_REQUIRE_SERVICES` (above): mpd then
starts it on demand, the way it ensures a project's database. The flags below
are for driving a service directly — one you want up on its own, independent of
any project:

```bash
mpd --service-start=mailpit       # start it + keep it autostarting on boot
mpd --service-stop=mailpit        # stop it + clear autostart (a project that needs it restarts it)
mpd --service-uninstall=mailpit   # remove the container, KEEP its data volume
mpd --service-purge=mailpit       # remove the container AND the volume
mpd list services                 # the three extras with their status
```

Lifecycle mirrors databases: a service a project requires is started when that
project starts (no sticky flag), while `--service-start`/`--service-stop` set a
sticky autostart intent that `mpd --vm-start` reconciles at boot. A
`--service-stop` cannot hold down a service a running project requires — the
next `mpd start` ensures it again, just like a stopped database.

The services and where they answer, reached like everything else (from
the Mac through the gateway, or from the sandbox's own desktop). Each answers directly at
`<name>.svc.<NNN>` over plain HTTP (and any raw port it opens); a TLS
service such as zitadel also fronts browser-trusted HTTPS at
`<name>.caddy.<NNN>` through the project frontdoor:

| Service    | URL                                        | Notes                                                                                                                                                                                                                                   |
|------------|--------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `mailpit`  | `https://mailpit.caddy.<NNN>.mpd.test/`    | Shared mail catch-all; web UI over HTTPS via the frontdoor. SMTP stays direct at `mailpit.svc.<NNN>.mpd.test:1025` (where projects send). Data volume survives uninstall.                                                               |
| `zitadel`  | `https://zitadel.caddy.<NNN>.mpd.test/`    | Test SAML/OIDC IdP for `auth/saml2` + `auth/oidc`, browser-trusted HTTPS via the frontdoor. Admin password `MPD_ZITADEL_ADMIN_PASSWORD` (default `Password1!`). Full wiring in [services/zitadel.md](services/zitadel.md).              |
| `keycloak` | `https://keycloak.caddy.<NNN>.mpd.test/`   | Test SAML/OIDC IdP, the one most sites self-host. Admin `admin`, password `MPD_KEYCLOAK_ADMIN_PASSWORD` (default `Password1!`). Driven from the CLI with `service-keycloak-admin`. Full wiring in [services/keycloak.md](services/keycloak.md). |
| `authgear` | `https://authgear.caddy.<NNN>.mpd.test/`   | Minimal test SAML IdP, no admin portal. Driven from the CLI with `service-authgear-admin`. Full wiring in [services/authgear.md](services/authgear.md). |
| `authentik` | `https://authentik.caddy.<NNN>.mpd.test/` | Test SAML/OIDC IdP with a full admin UI. Admin `akadmin`, password `MPD_AUTHENTIK_ADMIN_PASSWORD` (default `Password1!`). Driven from the CLI with `service-authentik-admin`. Full wiring in [services/authentik.md](services/authentik.md). |
| `shibboleth` | `https://shibboleth.caddy.<NNN>.mpd.test/` | Shibboleth IdP, the SAML IdP of most universities. No admin UI: users and service providers are added with `service-shibboleth-admin`. Full wiring in [services/shibboleth.md](services/shibboleth.md). |
| `simplesamlphp` | `https://simplesamlphp.caddy.<NNN>.mpd.test/` | SimpleSAMLphp IdP. Admin pages at `/simplesaml/admin/`, password `MPD_SIMPLESAMLPHP_ADMIN_PASSWORD` (default `Password1!`). Users and service providers are added with `service-simplesamlphp-admin`. Full wiring in [services/simplesamlphp.md](services/simplesamlphp.md). |
| `cas` | `https://cas.caddy.<NNN>.mpd.test/cas/` | Apereo CAS acting as a SAML2 IdP. No admin UI: users and service providers are added with `service-cas-admin`. The first start builds the image, several minutes. Full wiring in [services/cas.md](services/cas.md). |
| `lemonldap` | `https://lemonldap.caddy.<NNN>.mpd.test/` | LemonLDAP::NG portal acting as a SAML2 IdP. No Manager: users and service providers are added with `service-lemonldap-admin`. Full wiring in [services/lemonldap.md](services/lemonldap.md). |
| `wso2` | `https://wso2.caddy.<NNN>.mpd.test/` | WSO2 Identity Server acting as a SAML2 IdP. Console at `/console`, admin / `Password1!`; users and service providers also with `service-wso2-admin`. Full wiring in [services/wso2.md](services/wso2.md). |
| `casdoor` | `https://casdoor.caddy.<NNN>.mpd.test/` | Casdoor acting as a SAML2 IdP. Web UI as `admin` / `Password1!`; users and service providers also with `service-casdoor-admin`. Full wiring in [services/casdoor.md](services/casdoor.md). |
| `adminer`  | `http://adminer.svc.<NNN>.mpd.test:8080/`  | DB web UI; the portal offers pre-filled per-project links.                                                                                                                                                                              |

Autostart services survive reboots (`mpd --vm-start` reconciles them);
required services come back when their project starts. Because a project's
config is rendered from its own `MPD_REQUIRE_SERVICES`, changing that list
takes effect on the next `mpd start <project>`.

## SSH into the VM

This is where the AI-friendly part comes alive. From your laptop, use the
alias `mpd-virt` wrote:

```bash
ssh mpd-<NNN>
```

It goes straight to the VM's sshd — no jump host.
Add `-A` only when you need your SSH agent on the VM, and never while an
AI agent works there — see [security.md](security.md).

You land as the dev user, with passwordless sudo, every tool on PATH and
the project tree at `/srv/projects/<project>/`. From there:

- **VS Code Remote-SSH** → connect to `mpd-<NNN>`, open
  `/srv/projects/<project>/`. Language server, debugger and terminals all
  run on the VM.
- **PHPStorm Gateway** → same endpoint, same shape. Git runs on the VM
  here too; Gateway relays your key to it and asks you to approve.
- **Claude Code over SSH** → `ssh mpd-<NNN>` (no `-A`). The agent
  reads/writes files and runs composer / phpunit / behat. It has no key
  of its own, so a `git push` there fails. A key relayed by an IDE
  connected at the same time is not picked up by accident, but a process
  that looks for it can use it (see
  [Pushing to git](#pushing-to-git-from-the-vm)).

Anything you write *outside* mpd-virt's `# >>> mpd-<NNN> ... >>>` markers
in `~/.ssh/config` is preserved across re-runs; anything inside them is
regenerated.

The prompt gains a `🔑 ` prefix when the session has an agent socket set,
so whether `git push` in this terminal can reach a key is something you
see rather than something you remember about the `ssh` command you typed
(see [Pushing to git](#pushing-to-git-from-the-vm)). It describes this
terminal only. A prompt without it does not mean the VM is keyless:
another connection may have a socket open.


### Pushing to git from the VM

The VM doesn't carry your private SSH key, and remote IDEs do not change
where git runs: with VS Code Remote-SSH or PhpStorm Gateway, `git push`
still executes on the VM. Something has to lend it a key, or the push
has to happen elsewhere. Three ways, safest first:

1. **Push from the laptop.** Keep a clone (or a bare repository) on the
   laptop and bring commits over with
   `git fetch mpd-<NNN>:/srv/projects/<project>`. The laptop pulls
   through the SSH access it already has; the VM never sees a key.
   Signing tags belongs here too: a signature requested from the VM is
   made on data a VM process chose.
2. **PhpStorm Gateway with approval on every use.** Convenient, and each
   signature needs a click on the laptop.
3. **`ssh -A`**, for a session where you type yourself and nothing else
   runs on the VM:

```bash
ssh-add ~/.ssh/id_ed25519           # load the key into your laptop's agent
                                    # (once per laptop session)
ssh -A mpd-<NNN>                    # -A forwards the agent socket in
cd /srv/projects/moodle51
git push origin main                # forwarded agent signs; the remote
                                    # sees your laptop's key
```

A session with a forwarded agent shows a `🔑 ` on the prompt, so you
never have to reconstruct whether you passed `-A` — and `ssh-add -l`
inside the session is the live check of which keys it offers.

**IDEs forward by default.** VSCode Remote-SSH forwards the agent
silently (`remote.ssh.enableAgentForwarding`). PHPStorm Gateway runs a
relay of its own: you pick a key when the session starts, and choose
between approving every use and approving once for the session.

- Approve every use for a key that matters (your GitHub key). The prompt
  names the requesting process; approve only what you just triggered.
- Approve for the session only a key that opens little, such as one for
  an internal Forgejo.

**The key is lent to the VM, not to one terminal.** Only the session
that opened the socket has `SSH_AUTH_SOCK` pointing at it, so a separate
plain `ssh` session does not use the key by itself: `git push` there
fails as if there were none. That stops accidents, not intent. The
socket is a file any process of the dev user can find, and one that sets
`SSH_AUTH_SOCK` to it pushes as you — silently, if the relay is approved
for the session. An AI agent launched inside an `-A` session needs no
such step; it has the socket from the start. So do not start an agent in
an `-A` session, and do not rely on a separate session to keep a
silently approved key away from code you do not trust.

The private key **never leaves the laptop**. The VM can request
signatures only while the connection that lent the key is open —
there's no way to extract it. Close the connection, auth goes away.
Wipe or compromise the VM, your key is unaffected. What a signature was
used for while the connection was open is another matter: see
[security.md](security.md), "Agent forwarding and IDE key relays".

**One more guard.** Agent forwarding lets the AI push commits *under
your identity* — so the consequence-blocking moves to the remote, not
the VM. Minimum recommended: **block force-pushes on protected
branches** (`main`, release branches) under *GitHub Settings →
Branches*. Every change the AI makes lands as an append-only commit
you can audit. Stricter shops also require PRs for `main`.

### Tools available in the VM

An AI agent working on a Moodle project should start from
[`moodle-agents.md`](moodle-agents.md): the same tools ordered by task,
plus the traps.

The following tools are on PATH — project-aware (cwd-walk to find the
current project) and ready for either a human or an AI agent to invoke
directly. Full taxonomy in
[`architecture.md` §7](architecture.md).

**VM tools (`assets/vm/bin/`)** — available in any project.
Stack-independent ones first:

| Tool                            | What it does                                                                                                                                                                                                                                                                                                                               |
|---------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `claude-install`                | Idempotent install of Claude Code (Anthropic's CLI) to `~/.local/bin/claude` via the upstream `curl \| bash` installer. Re-runs no-op.                                                                                                                                                                                                     |
| `junie-install`                 | Idempotent install of JetBrains Junie CLI to `~/.local/bin/junie` via the upstream `curl \| bash` installer. Re-runs no-op.                                                                                                                                                                                                     |
| `pi-install`                    | Installs the Pi coding agent to `~/.local/bin/pi` with the upstream installer (skipped when `pi` is on PATH), then writes the `mpd-llm` provider into `~/.pi/agent/models.json`: every model mpd-virt's `mpd-llm` offers that can chat and call tools. Re-run it after loading new models on the Mac. Managed VMs only; `MPD_LLM_URL` points it at another OpenAI-compatible server. |
| `claude-memories-backup`        | Save Claude Code's memories of every project (`~/.claude/projects/*/memory/`) to `/srv/backups/claude-memories-mpd-<NNN>-<YYYY-MM-DD>.tgz`; a second run on the same day replaces that day's file. |
| `claude-memories-restore <file>` | Unpack a memories backup into `~/.claude/projects/` on this VM. For a new VM, `scp` the file into `/srv/backups/` first. Same-named memory files are replaced; others stay. |
| `node-install`                  | Idempotent install of nvm + Node.js (LTS by default) into `$HOME/.nvm/` (upstream-standard). After install, `nvm`/`node`/`npm` are on PATH for new login shells; `nvm install <ver>` then works without sudo. Re-runs no-op.                                                                                                               |
| `doc2md <file>...`              | Convert documents to Markdown next to the input (`--out=<dir>`, `--force`): docx, odt, rtf, html and epub through pandoc (images in `<name>_media/`), xlsx as one table per sheet, pdf as page text. Inputs are untrusted: pandoc runs with `--sandbox`, Python with `-I`. The converters are Debian packages from bootstrap (`DOC_PKGS`); doc2md never installs anything. |
| `office-install`                | Idempotent install of LibreOffice from Debian (Writer, Calc, Impress with GTK3 for the GNOME session; about 360 MB); `doc2md` also uses it headless to convert doc, xls and ods. Opt-in, re-runs no-op. |
| `vscode-install`                | Idempotent install of Visual Studio Code from Microsoft's own Debian repository (`packages.microsoft.com/repos/code`, signed key in its own keyring), added to the GNOME dash, with the Marp extension for writing Markdown slide decks. `--no-extensions` for the editor alone.  |
| `phpstorm-archive-app`          | Pack this VM's Toolbox-installed PhpStorm backend into `/opt/mpd/assets/installers/phpstorm.tgz`, and print the `scp` line that seeds it into every future VM through `~/.mpd-virt/installers/` on your Mac.                                                                                                                                               |
| `phpstorm-install-app`          | Unpack `/opt/mpd/assets/installers/phpstorm.tgz` (or `~/install/phpstorm.tgz`) into the Toolbox apps directory, so a fresh VM skips the three-gigabyte backend download. No-ops when PhpStorm is already there or neither tarball is.                                                                                                      |
| `trycloudflare-install`         | Idempotent install of `cloudflared` from Cloudflare's apt repo. Re-runs no-op.                                                                                                                                                                                                                                                             |
| `trycloudflare-start <project>` | Expose one project on a public `https://<h>.trycloudflare.com` quick tunnel; runs in the foreground, Ctrl-C to stop. The tunnel URL becomes the site's single URL for its lifetime (Moodle redirects `.mpd.test` visitors to it) and reverts on stop. One tunnel per VM. **Exposes a dev site publicly — see [security.md](security.md).** |
| `ssh-jump-add <jump> <target>`  | Make `ssh <target>` go through the jump host `<jump>` (`ProxyJump`). Writes one marked block per target into `~/.ssh/config` and keeps everything else in the file. Re-run to change the jump host. Both hops need your key: connect to the VM with `ssh -A`.                                                                              |
| `ssh-jump-remove <target>`      | Remove the block `ssh-jump-add` wrote for `<target>`. No-op when there is none.                                                                                                                                                                                                                                                            |

**Same directory, the PHP stack:**

| Tool               | What it does                                                                                                                                                                                                                                         |
|--------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `php`              | Project-aware PHP wrapper, registered as the Debian `php` alternative (so `/usr/bin/php` is it) — picks the project's `MPD_PHP_VERSION`, falls back to 8.3 outside a project tree.                                                                   |
| `php-install`      | Install one PHP version on demand: `php-install 7.4`. `--vm-setup` installs 8.1–8.5; legacy EOL ones (7.4, 8.0) are not. `mpd start` calls this for you when a project's `MPD_PHP_VERSION` is not present, so you rarely run it by hand. Idempotent. |
| `composer`         | The Composer phar; installed at `/usr/local/bin/composer` by `composer-install` at provision time.                                                                                                                                                   |
| `composer-install` | Idempotent install of Composer to `/usr/local/bin/`. Re-runs no-op.                                                                                                                                                                                  |
| `composer-upgrade` | Force-reinstalls Composer (bypass idempotency). Use instead of `composer self-update` — the phar is root-owned and self-update can't write to it.                                                                                                    |
| `mudev`            | Assembles a Moodle tree from a recipe. Built at `/opt/mudev`. Its catalogues and git cache live in `/srv/extra/`.                                                                                                                                             |

**Project-type-level (Moodle — `assets/vm/project_types/moodle/bin/`):**

| Tool                                        | What it does                                                                                                                                                                                                                                                                                                                                                |
|---------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `mdl-install`                               | Run `admin/cli/install_database.php` for the current project, with composer install + sensible defaults from `mpd.env`. Refuses if the project is unconfigured or already installed — checked before composer runs.                                                                                                                                         |
| `mdl-cache-purge`                           | Run `admin/cli/purge_caches.php` for the current project.                                                                                                                                                                                                                                                                                                   |
| `mdl-agent-login`                           | Print a single-use URL that logs a browser in to the current project's site as `admin` (or `mdl-agent-login <username>`, `--path=/local/path` to choose the landing page). Good for two minutes and one request. For AI agents driving a headless browser, and for you: nobody has to know or change a password. See [Agent route](#agent-route-mdl-agent). |
| `mdl-agent-php`                             | Run PHP inside the current project's Moodle: `mdl-agent-php 'echo $CFG->release;'`, a `.php` file with arguments, or `-` for stdin. `config.php` is loaded as a CLI script first; `--user=<username>` runs as that user.                                                                                                                                    |
| `mdl-agent-sql`                             | Run one SQL statement through Moodle's database layer, tables in braces: `mdl-agent-sql 'SELECT id, username FROM {user}'`. `--json` / `--tsv`, `--limit=<n>` (default 100). A statement that changes data needs `--write`. `EXPLAIN` and `SHOW` run exactly as written: `mdl-agent-sql --limit=0 'EXPLAIN (ANALYZE, BUFFERS) SELECT …'`.                   |
| `mdl-agent-screenshot`                      | Save a PNG of one page as a given user: `mdl-agent-screenshot [--user=<username>] [--size=1280x1024] /local/path`. Logs in with a single-use link and renders with headless Chromium. Prints the file's path under `/srv/data/<project>/agent/screenshots/`.                                                                        |
| `mdl-agent-downgrade`                       | Lower the version a plugin is recorded as installed at, so the next `mdl-upgrade` runs its upgrade steps again: `mdl-agent-downgrade tool_muprog 2026100553`. Sets the plugin's version and clears Moodle's all-versions hash; tables and data are not touched.                                                                                             |
| `mdl-agent-log`                             | Show the latest `mdl-agent-*` calls made in the current project — time, caller, tool and arguments: `mdl-agent-log [n]`, `--json` for the stored lines. Every `mdl-agent-*` tool logs itself to `/srv/data/<project>/agent/log.jsonl`.                                                                                                                      |
| `mdl-lang-check`                            | Check the language packs a plugin ships in `lang/<lang>/` against `lang/en`, on any plugin and branch. English variants like `en_us` may override only some strings. Moodle is not needed. A plugin dir is a directory or a path relative to dirroot (`admin/tool/muprog`, `public/` is found automatically), a missing directory is an error. `--terms=<file>` also reports forbidden terms, the file has one `<lang> /pattern/ note` per line. `--all` instead of plugin dirs takes every plugin of the project that ships translations, the other `mdl-lang-*` tools accept it too. |
| `mdl-lang-normalise`                        | Sort the strings of a plugin's language files and write them with `var_export`, keeping the header: `mdl-lang-normalise [--lang=<code>] [--check] [--header] <plugin dir>...`. `--header` also rebuilds the header of translations from the licence lines of `lang/en` and one standard PHPDoc block, keeping their `@copyright` lines and an AI translation note. Plugin dirs as in `mdl-lang-check`. `--reviewed` does the same and removes the AI translation note, for packs reviewed by a native speaker. |
| `mdl-lang-backport`                         | Copy translations from another checkout into the current project, only where the English text is the same: `mdl-lang-backport [--changed] [--update] [--dry-run] /srv/projects/<source> <plugin path>...`. `--changed` also copies strings whose English differs and lists them for review. Translated strings that exist only in the target are counted, `--target-only` lists them. A `SHARED` line tells that the changed plugin branch is checked out in other projects next to this one, commit and pull there. |
| `mdl-lang-dupes`                            | List English strings that are translated in more than one way across the given plugins: `mdl-lang-dupes [--lang=<code>] [--min=<chars>] <plugin dir>...`. Texts shorter than `--min` (25) are skipped, short labels often differ on purpose. A report for review, not a check. |
| `mdl-cron`                                  | Run due Moodle work once for the current project: scheduled tasks, then ad-hoc tasks, then the advanced task queue when tool_mulib is installed. A step runs only when it has due work, `--force` runs all of them. With `MPD_MOODLE_CRON=1` in `mpd.env` it runs every minute while the project is started, logging to `/srv/data/<project>/moodle_cron.log`. |
| `mdl-upgrade`                               | Run `admin/cli/upgrade.php --non-interactive` for the current project. Use after a git pull that updates code.                                                                                                                                                                                                                                              |
| `mdl-data-backup` / `mdl-data-restore`      | Save and restore the current project's database + dataroot + code recipe as one `.mdb` in the shared `/srv/backups/` pile (restorable into any project, and into an mdl-demo container). `mdl-data-restore --list` shows what is there. See [Backups](#backups).                                                                                            |
| `phpunit` / `phpunit-init` / `phpunit-util` | Run, initialize, and inspect Moodle's PHPUnit suite.                                                                                                                                                                                                                                                                                                        |
| `mdl-mirror`                                | Copy a development project into a mirror project with another database, and keep it updated: `mdl-mirror <source> <mirror> [KEY=VALUE ...]`. See [Mirror projects](#mirror-projects-testing-on-other-databases). |
| `behat-status`                              | List the project's four Behat sites with their URLs: not initialised, free, or busy with a run (how long, which arguments).                                                                                                                                                                                                                                 |
| `behat` / `behat-init` / `behat-util`       | Run, initialize, and inspect Moodle's Behat suite. `behat1…`, `behat2…` and `behat3…` do the same for the project's three further Behat sites; all four are independent of each other.                                                                                                                                                                      |
| `grunt`                                     | Wraps `npm install` + `grunt` for the current project's Moodle JS build. Selects the Node version from the project's `.nvmrc` first, installing it with nvm when it is missing.                                                                                                                                                                             |
| `mpci` / `mpci-install`                     | Moodle Plugin CI runner and installer. The phars live at `/srv/extra/mpci/`, on the data volume. `mpci` checks a plugin with the version its CI workflow pins and installs it on first use; otherwise it uses the latest release, `MPCI_VERSION=<version>\|latest` overrides. `rm moodle-plugin-ci.phar` and re-run `mpci-install` to pick up a newer latest release.                                                                                                                                                                                              |
| `camp-check`                                | Run the code checks of the CAMP registry on plugins: phplint and `phpcs --standard=moodle` with the latest moodlehq/moodle-cs, as CAMP release pages compute their chips. `camp-check [--update] [--summary] [<plugin dir>...]`; without a plugin dir the current directory is checked, plugin dirs as in `mdl-lang-check`. moodle-cs is installed with composer into `/srv/extra/camp-check/` on first use, `--update` follows new releases. Checks git tracked and new unignored files, `tests/` included, skips `thirdpartylibs.xml` locations. Exit code is 1 on lint failures or phpcs errors. |

The `mdl-` prefix marks Moodle-specific operations whose bare name
would otherwise collide with system commands or be too generic
(`mdl-cron` vs system `cron`). Bare names match upstream tools
(`phpunit`, `behat`, `grunt`).

To throw a project's data away and start it again, there is no tool —
use the verb, [`mpd reset`](#starting-over-without-re-cloning-mpd-reset).
Unlike a tool it can also stop the project first, drop its DNS record,
and mark it unconfigured.

**Project-type-level (html):** none, and nothing to run.

A `html` project is a directory of files served over HTTPS:

```bash
mpd init mysite --type=html      # scaffolds mpd.env only
mpd start mysite                 # https://mysite.<zone>/ answers at once
```

caddy serves the files where they are, so there is no server to start,
no build step and nothing to reload — edit a file and refresh the page.
It is the quickest way to open something that a browser refuses to load
from a `file://` URL, such as a page using ES modules.

Set `MPD_DOCROOT` in the project's `mpd.env` to publish a subdirectory
(`MPD_DOCROOT="dist"`), then run `mpd start <project>` again. The usual
protections apply: `mpd.env`, `.git/`, `node_modules/` and friends
answer 404.

**Project-type-level (Astro):** none, deliberately.

Astro ships its own commands and its own docs for them, so mpd adds
nothing: run `npm run dev`, `npm run build`, `npx @astrojs/upgrade`
exactly as astro.build describes. mpd does not run the dev server
either — `mpd start <project>` publishes the vhost, certificate and
DNS, and the URL starts answering the moment you start the server
yourself:

```bash
ssh mpd-<NNN>
cd /srv/projects/<project>
npm run dev                       # https://<project>.<NNN>.mpd.test/ is live
```

Astro 7.2+ can also run detached, which is usually what you want when
the terminal is doing something else:

```bash
npx astro dev --background        # same URL, no terminal held
npx astro dev status              # is one running, and where
npx astro dev logs --follow       # tail it
npx astro dev stop                # stop it
```

`astro preview` takes the same four. Astro selects background mode on
its own when it detects an AI agent driving the CLI — which on an mpd VM
is the common case.

`mpd start <project>` and `mpd stop <project>` print this rather than
doing it: they report whether a server is up (via `astro dev status`)
and which command you want. Neither starts or stops one, so an mpd verb
can never fight the server you started yourself.

caddy terminates TLS and reverse-proxies to `localhost:<port>`, where
`<port>` is `server.port` from `astro.config.mjs` (default 4321).
Change it there and re-run `mpd start <project>` so caddy follows.

Two details make the plain command work, both handled for you:

- The upstream is the name `localhost`, not `127.0.0.1`: a default
  `astro dev` listens on `[::1]` only, while `astro dev --host` listens
  on IPv4 only. A name lets either answer.
- `assets/vm/project_types/astro/shellrc.sh` exports
  `__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS=.mpd.test`, without which
  Vite rejects the proxied `Host` header with "Blocked request. This
  host is not allowed."

**Project-type-level (mdl-demo): none either.**

An `mdl-demo` project is the source tree of
[mdl-demo](https://github.com/mutms/mdl-demo), the throwaway-Moodle
container. mpd publishes its front door and nothing more: `mpd start
<project>` writes two reverse-proxy URLs, `https://<project>.<NNN>.mpd.test`
(the management console) and `https://site.<project>.<NNN>.mpd.test` (the
demo site), with the certificate and DNS records to match. Both point at
fixed ports on the VM — 6381 and 6382 — which is where the project's own
`make run` puts its test container:

```bash
ssh mpd-<NNN>
cd /srv/projects/<project>
make image                        # build the image
make run                          # start mpd-test-mdl-demo on 6381/6382
```

`make run` also tells the container its public URLs, so the console's
install form suggests the `site.` address. The container's ports are
bound to the VM's bridge address `10.163.<NNN>.1`, not its own IP; reach
the console at `http://10.163.<NNN>.1:6381/` (from the Mac through the
gateway, or from the sandbox desktop). One test container per VM — `make run` replaces the previous one.

For trying mdl-demo's macOS launcher (or any other script written for
Apple `container`) on the VM, `/opt/mpd/assets/vm/bin/container` is a podman-backed
stand-in covering the everyday verbs (`run`, `start`, `stop`, `rm`,
`inspect`, `exec`, `logs`, `ls`).

**Project-type-level (httpport):** none.

An `httpport` project is any application that serves plain HTTP on one port
of the VM. mpd publishes its front door and nothing more: `mpd start
<project>` writes one reverse-proxy URL, `https://<project>.<NNN>.mpd.test/`,
with the certificate and DNS records to match. Nothing in a source tree
identifies this type, so name it explicitly:

```bash
mpd init myapp --type=httpport
mpd start myapp MPD_HTTP_PORT=8090   # saved in the project's mpd.env
```

`MPD_HTTP_PORT` (1024-65535) is required and has no default: `mpd start`
fails until it is set. It only tells caddy where to send requests. You
build and run the application yourself, listening on the same port; until
then the URL answers 502. Give each project its own port — `mpd start` warns
when two share one.

The upstream is `localhost:<port>`: have the application listen on
`localhost` or `127.0.0.1`. An mpd VM normally resolves `localhost` to IPv4
only, so one bound to just `[::1]` is not reached. It receives the original `Host` header,
`<project>.<NNN>.mpd.test`, and must accept it. The project has no database
(`MPD_DB=""`).

**Project-type-level (exttests):** none.

An `exttests` project is a checkout of
[moodle-exttests](https://github.com/moodlehq/moodle-exttests): the files
and small PHP scripts that some Moodle phpunit tests download, such as
`test.html` and `test_redir.php`. `mpd --vm-setup` clones it into
`/srv/projects/exttests` and starts it once. It serves both
`http://exttests.<NNN>.mpd.test/` and `https://exttests.<NNN>.mpd.test/`:
the tests check HTTP/1.1 status lines on the plain URL, and the HTTPS one
speaks HTTP/2. It has no database. As an ordinary project it is also a
quick check that PHP-FPM, caddy, DNS and TLS work before any Moodle
project depends on them: its start page, a seeded `index.php` kept out of
git, shows the protocol, HTTPS and PHP version of the request.

Every Moodle project points its `TEST_EXTERNAL_FILES_HTTP_URL` and
`TEST_EXTERNAL_FILES_HTTPS_URL` at the project named by
`MPD_MOODLE_EXTTESTS` (default `exttests`) in `config-mpd.php`. To test
against an older branch of the files, clone it into another project; the
type is detected by `downloadtests.md5`:

```bash
git clone -b <branch> https://github.com/moodlehq/moodle-exttests.git /srv/projects/exttests405
mpd init exttests405 && mpd start exttests405
mpd start <moodle-project> MPD_MOODLE_EXTTESTS=exttests405
```

Writing `MPD_MOODLE_EXTTESTS=""` into the Moodle project's `mpd.env`
defines both constants as `false`, which skips those tests — except the
ones that ask for a URL in a data provider, which fail with "The data
provider … is invalid".

### Agent route (`/mdl-agent/`)

Every Moodle project's main URL also serves a small set of scripts that
ship with mpd, under `/mdl-agent/`. They exist so that an AI agent — or
you — can do something through the web server without touching the
project's code or its data.

```bash
mdl-agent-login                      # log in as admin
mdl-agent-login student1             # ... or as any other user
mdl-agent-login admin --path=/admin/index.php
```

`mdl-agent-login` prints a URL. Opening it logs that browser in and
redirects to the site. The URL works for one request and expires after
two minutes, so print a new one each time. No password is read or
changed.

How it is put together:

- **Scripts** live in mpd, at
  `assets/vm/project_types/moodle/agent/web/mdl-agent/`. The frontdoor
  serves that directory and nothing else under `/mdl-agent/`; a path
  with no script behind it answers 404.
- **State** lives in `/srv/data/<project>/agent/`. It is never served,
  is outside the dataroot so `mdl-data-backup` does not carry it, and
  goes away with `mpd reset`. Agents may keep their own files there.
- **Every script consumes a single-use token** issued by a CLI tool
  before it does anything (`agent/lib.php`). Only the token's hash is
  stored. Reaching the route therefore takes shell access to the VM.
- The behat URL does not have the route, and it is removed from a
  project for as long as `trycloudflare-start` exposes it.

A project gets the route the next time `mpd start <project>` runs.

The other `mdl-agent-*` tools need no route. They are for looking at a
site, or changing it, without a throwaway script:

```bash
mdl-agent-php 'echo $CFG->release, "\n";'
mdl-agent-php --user=admin 'var_dump(is_siteadmin());'
mdl-agent-php path/to/script.php arg1 arg2

mdl-agent-sql 'SELECT id, username, suspended FROM {user} ORDER BY id'
mdl-agent-sql --json 'SELECT * FROM {config} WHERE name LIKE '"'"'%release%'"'"''
mdl-agent-sql --write 'UPDATE {user} SET suspended = 0 WHERE id = 3'

mdl-agent-screenshot /admin/index.php
mdl-agent-screenshot --user=student1 --size=1280x2400 /my/

mdl-agent-downgrade tool_muprog 2026100553 && mdl-upgrade
```

- `mdl-agent-php` and `mdl-agent-sql --write` act on the real site
  database. Nothing is rolled back, and SQL writes do not purge
  Moodle's caches (`mdl-cache-purge` does).
- `mdl-agent-sql` refuses a statement that changes data unless
  `--write` is given, including `EXPLAIN ANALYZE` of one, which runs it. That guards against slips; it is not a security
  boundary.
- Every `mdl-agent-*` call is appended to
  `/srv/data/<project>/agent/log.jsonl` with its time, arguments,
  working directory and caller (the agent's name and session id when
  it can be told, `shell` for a person). `mdl-agent-log` prints the
  latest ones, so a new session can see what earlier ones did to the
  site. Arguments are logged, output is not; a login token never
  appears in it. Another agent names itself with `MDL_AGENT_NAME` and
  `MDL_AGENT_SESSION`.
- `mdl-agent-downgrade` is for an upgrade block that is still being
  written: it makes `mdl-upgrade` run the plugin's steps above the given
  version once more. Only the recorded version changes. The database
  keeps what the earlier upgrade did, so a step that checks first
  (`field_exists()` and the like) repeats safely, and a step that
  migrates data once does not: restore a backup taken before the
  upgrade for that.
- `mdl-agent-screenshot` shows a page as it loads. It cannot click, so
  a dialog or a later step of a form needs Behat or a browser.

## Backups

**Project backups** are `mdl-data-backup` / `mdl-data-restore`, two
Moodle tools you run from the project directory:

```bash
ssh mpd-<NNN>
cd /srv/projects/moodle45
mdl-data-backup before-upgrade     # or no name: <project>-<UTC timestamp>
mdl-data-restore --list
mdl-data-restore before-upgrade
```

One `.mdb` per backup in `/srv/backups/`, holding the database,
the dataroot, the code tree's recipe (`mudev recipe export`), and a
`meta.json` recording the source database as `<engine>:<version>`. This is
the **same `.mdb` format mdl-demo uses**, so a bundle made here restores into
an mdl-demo container and vice versa. Every project's backups share that one
directory, so a bundle can be restored into any project — name yours to tell
them apart, and `mdl-data-restore --list` shows the recipe and database each
came from. It skips the source tree (the recipe rebuilds it; that is git's
job), the PHPUnit and Behat dataroots (`phpunit-init` / `behat-init` rebuild
them), and Moodle's caches, sessions and trash.

Backups work for any engine the project runs (PostgreSQL, MariaDB, MySQL).
An mdl-demo container ships PostgreSQL 17 only, so `mdl-data-backup` prints a
note when the bundle is not PostgreSQL 17 or older — it will not restore
there.

The site stays up throughout. Both tools write Moodle's CLI maintenance
file (`climaintenance.html`) into the dataroot for the duration, which
`lib/setup.php` checks before it opens a database connection — so the web
interface returns 503 while the dump or reload runs, and a maintenance
mode you set yourself is left alone. This is a development snapshot, not
a production backup: neither tool stops the project, and an `mdl-cron`
you start yourself can still write underneath it.

**Restore only ever writes**, so the project has to be empty first —
which is what [`mpd reset`](#starting-over-without-re-cloning-mpd-reset)
is for:

```bash
mpd reset          # drops the database, wipes the dataroot
mpd start      # makes an empty database to restore into
mdl-data-restore before-upgrade
```

Restoring over a project that still holds data is refused, with that
same recipe in the message. Destroying data belongs to `mpd reset`,
which also stops the project, tears down what the project type built and
drops the DNS record — none of which a tool can
reach. It is the same reason there is no `mdl-data-purge`.

Restore also refuses a bundle taken on a different database engine — a
PostgreSQL dump cannot load into MariaDB — and one taken on a newer engine
version than the project runs (a plain dump only loads forward, into an
equal-or-newer server); it tells you which `MPD_DB` value to set and retry.
These same checks make a cross-project restore safe: it is just a restore
whose bundle happens to come from another project.

From your laptop, scp a bundle off the VM — `/srv` is mounted there:

```bash
scp mpd-<NNN>:/srv/backups/<name>.mdb ~/Downloads/
```

Your dev environment needs no backup of its own. The home directory
lives on the VM, so nothing short of deleting the VM destroys it, and a
hypervisor snapshot protects it — installed tools and IDE backends
included.

`/srv/backups/` is wiped when the data volume is wiped (`podman volume
rm`, VM reset, etc.). Always pull off before destructive ops you
care about.

## Starting over without re-cloning: `mpd reset`

`mpd reset <project>` throws away everything a project generated and puts
it back in the state `mpd init` left it in, **keeping the source tree**.
Two things it is for:

```bash
# The database is corrupted, or the data is not worth keeping.
mpd reset moodle45
mpd start moodle45            # reconfigures + starts: fresh, empty database
# then install Moodle again: ssh mpd-<NNN>, mdl-install

# Switch database engine on an existing site.
mpd reset moodle45
vi /srv/projects/moodle45/mpd.env  # MPD_DB=postgres:18
mpd start moodle45            # config-mpd.php regenerated for the new engine, then started

# Change the PostgreSQL locale (sorting, case folding) of an existing site.
mpd reset moodle45
vi /srv/projects/moodle45/mpd.env  # MPD_DB_LOCALE=cs-CZ
mpd start moodle45            # database recreated with the ICU locale
```

**Kept:** `/srv/projects/<project>/` — the code, git history, `mpd.env`
and `config.php`. That is the point: nothing is re-cloned and no
hand-edited settings are lost. `config.php` is written only when missing,
while `config-mpd.php` (wwwroot, dataroot, DB credentials) is regenerated
on every `mpd start` — which is what lets the database change underneath
an unchanged `config.php`.

**Destroyed:** the project's database, everything inside
`/srv/data/<project>/` (dataroot plus the behat and phpunit ones), the
generated metadata in `/srv/meta/<project>/` including its TLS
certificate, and the project's DNS record.

**Left not configured.** Afterwards the project has no database, no
dataroot and marked unconfigured — the next `mpd start` reconfigures it
from `mpd.env` before bringing it up. That is also what makes the engine
switch work, since `start`'s configure step reads the new `MPD_DB`.

The database *engine container* keeps running. It is shared by every
project on that `engine:version`, so stopping it would reach outside this
project, and an idle engine costs nothing.

Both `reset` and `delete` ask you to **type the project name** rather than
answering `y/N` — `y` is the same keystroke whichever project the prompt is
about, so a mistyped name plus a reflexive `y` is a plausible way to lose
the wrong site. `--yes` skips the question for scripted use.

## Mirror projects: testing on other databases

A plugin must pass its tests on PostgreSQL, MariaDB and MySQL, usually
before you commit. Switching one project between databases is slow. Instead,
keep a mirror project per extra database and run the tests in all of them
at once.

```sh
# Create the mirrors once. Settings go to `mpd start`; Behat is off unless
# you set MPD_MOODLE_BEHAT.
mdl-mirror mutms53 mutms53ma MPD_DB=mariadb:11.4
mdl-mirror mutms53 mutms53my MPD_DB=mysql:8.4

# After you change code in mutms53, update a mirror. Either form works.
mdl-mirror mutms53 mutms53ma
cd /srv/projects/mutms53my && mdl-mirror --phpunit-init

# Run PHPUnit in all three at once.
for p in mutms53 mutms53ma mutms53my; do
    (cd /srv/projects/$p && phpunit --testsuite tool_muprog_testsuite > /tmp/$p.log 2>&1) &
done; wait
```

Rules:

- The source is a development project: it has `.mudev.json`. A mirror has
  `.mpd-sync.json` instead, and is only ever a target. A mirror cannot be a
  source.
- The copy is `rsync --delete`, uncommitted changes included. It never
  copies `.git`, `.mudev.json`, `mpd.env`, `config.php`, `config-mpd.php`,
  `phpunit.xml`, `.phpunit.cache` or the `.idea` IDE settings at the project
  root. `vendor/` and `node_modules/` are copied.
- A new mirror starts with a copy of the source's `config.php`. After that
  the mirror's `config.php` is its own; edit it there.
- `mdl-mirror` refuses a target that is not empty and not a mirror of the
  same source, and a target that contains `.git` anywhere.
- It never touches databases or dataroots. Do not edit code in a mirror:
  the next update overwrites it.

Each update compares the checkouts with the last update (from
`mudev list --format=json`) and lists the ones that changed. When a Moodle
or plugin version changed, it tells you to run `phpunit-init` in the mirror,
or runs it with `--phpunit-init`.

To turn an existing hand-made copy into a mirror, remove any `.git` from it,
then record its source and update it:

```sh
echo '{"source": "mutms53"}' > /srv/projects/mutms53ma/.mpd-sync.json
mdl-mirror mutms53 mutms53ma --phpunit-init
```

## Day-to-day commands

```bash
mpd                              # status (a bare mpd falls through to --vm-status)
mpd --vm-status                     # text status of services + projects
mpd --vm-diag                       # read-only health sweep; non-zero exit if anything failed

mpd --vm-upgrade                    # pull + rebuild mpd, then re-run --vm-setup (see below);
                                 # records the version it landed on, shown by --vm-diag
mpd --vm-start                      # reconcile current → requested (projects with state=running, enabled services)
mpd --vm-stop                       # graceful DB shutdown via EventMpdPreStop, then sudo systemctl poweroff
mpd --vm-restart                    # graceful stop, then sudo systemctl reboot; mpd auto-starts on boot

mpd list                         # list all projects (default)
mpd list services                # the optional extra services (mailpit, adminer, …)
mpd list infra                   # infra: dnsmasq, the portal, the project frontdoor
mpd list dbs                     # list DB containers
mpd list network                 # this VM's addressing: id, zone, subnet, gateway

mpd status <project>             # show project info
mpd init <project> [...]         # scaffold a new project
mpd start <project> [K=V]        # apply mpd.env, configure + start (K=V, e.g. MPD_DB=postgres:18)
mpd stop <project>               # halt the project
mpd reset <project>              # destroy DB + data, keep the code (type the name to confirm)
mpd delete <project>             # remove the project entirely (type the name to confirm)
mpd help <project>               # all verbs for this project type

mpd --service-start=<name>       # start an extra service + keep it autostarting on boot
mpd --service-stop=<name>        # stop it + clear autostart (a project that needs it restarts it)
mpd --service-uninstall=<name>   # remove the container, keep its data volume
mpd --service-purge=<name>       # remove the container AND the volume

mpd --help                       # full flag reference
```

VM-side tools, not `mpd` verbs — they act on the VM itself, not on a
project (see "The VM's desktop, and reaching it over RDP"):

```bash
gnome-start / gnome-stop         # desktop on / off, persistent across reboots
rdp-start / rdp-stop             # open / close RDP on rdp.vm.<NNN>.mpd.test:3389 (managed VMs, password-authenticated)
vscode-start                     # VS Code in the browser at https://vscode.vm.<NNN>.mpd.test/ until Ctrl-C (managed VMs)
claude-install                   # Claude Code on the VM
junie-install                    # JetBrains Junie CLI on the VM
pi-install                       # Pi coding agent, set up for mpd-llm on the Mac (managed VMs)
doc2md <file>...                 # docx, odt, xlsx, pdf, ... to Markdown next to the input
office-install                   # LibreOffice for the desktop and doc2md's old formats (doc, xls, ods)
goland-archive-app               # pack this VM's Toolbox GoLand into /opt/mpd/assets/installers/goland.tgz
goland-install-app               # unpack that tarball on a new VM instead of downloading GoLand
```

`goland-archive-app` / `goland-install-app` are the fast path for the
in-VM IDE. Archive once on a VM that has GoLand, copy the tarball to
`~/.mpd-virt/installers/arm64/` on your workstation — the archive tool
prints the exact `scp` — and mpd-virt pushes it on create and update,
landing at
`/opt/mpd/assets/installers/goland.tgz`. `goland-install-app` unpacks it
in seconds. The archive is read where it lands; it is never copied into a
home. Both no-op when there is nothing to do.

The split by architecture is not optional: an IDE backend is a native
binary, and an amd64 tarball on an arm64 VM installs without complaint
and fails at launch.

## Updating mpd

```bash
mpd --vm-upgrade
```

Pulls the `/opt/mpd` checkout forward, rebuilds the binary, updates the
mudev checkout and the `/srv/extra` catalogues, then re-runs
`mpd --vm-setup` with the new binary — the steps a bare
`git pull && make install` would miss, since asset scripts, systemd
units and the resolver's config only reach the VM through setup.
Refuses if `/opt/mpd`
has uncommitted changes (commit, stash or discard first). Idempotent —
an up-to-date VM just gets a rebuild and a fresh setup pass. A checkout
you have re-pointed at your own remote is left alone and reported.

It does not touch apt. To bring the operating system and the package
set forward too, run the bootstrap install step first — it is
idempotent, and `mpd-virt update <NNN>` runs exactly this pair:

```bash
bash /opt/mpd/bootstrap/20-install-software.sh   # apt dist-upgrade + the package set
mpd --vm-upgrade
```

Neither `--vm-upgrade` nor `--vm-setup` migrates a VM across a change in
mpd's own in-VM layout. After such a change, create new VMs.

## When you want to start over

A few flavors, increasing severity:

```bash
# Re-converge the dev stack. Re-installs anything missing from the PHP
# matrix, rewrites the FPM pools and the caddy unit, and re-applies the
# php dispatcher. Safe at any time.
mpd --vm-setup

# Container-layer reset. The first thing to try after upgrading mpd across
# changes that alter container shape — new mounts, labels, images, or a
# service that moved out of a container entirely. Everything mpd creates is
# rebuilt from scratch; nothing you made is touched, because projects, DB
# data and mpd state live outside the containers.
sudo podman rm -af               # every mpd container, running or not
sudo podman network rm mpd-internal

mpd --vm-setup                   # network + infra + units, from scratch,
                                 # including any enabled extra services
mpd start <project>              # per project still missing. Recreates the
                                 # project's DB container on demand; its data
                                 # survived in /srv/dbs/<id>/, so the databases
                                 # come back with the container

# Manual in-VM reset (no --uninstall verb on mpd):
rm -rf /var/lib/mpd                    # blow away state + identity in the VM

# Delete the VM itself: on a Mac, `mpd-virt remove <NNN>` and
# `mpd-virt create <NNN>` again; a sandbox reverts to its pre-setup
# snapshot, then re-runs the setup script.
```

## Reference

- [README.md](README.md) — documentation index (audience-shaped)
- [../README.md](../README.md) — top-level pitch + mode picker + first bootstrap
- [networking.md](networking.md) — host ↔ VM ↔ container routing
- [security.md](security.md) — trust boundaries
