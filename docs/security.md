# mpd Security Model

mpd is a local development environment for one developer, on machines
that developer controls. Every tradeoff below assumes an operator who
understands the network model and accepts it. mpd is **not** a demo or
onboarding platform for non-technical users. Do not relax or harden
anything here on their behalf.

This document describes the trust boundaries, threat model and security
properties of the in-VM `mpd` binary. Host-side topics (CA trust import,
route and DNS) are in `mpd-virt`'s own documentation.

## Non-Root Execution Policy

`mpd` is a non-root CLI. Run it as a regular user only.

- Do not run `mpd` via `sudo`.
- Do not launch `mpd` as root.
- `sudo` is used only for specific host integration commands that
  `mpd-virt` asks you to run explicitly (for example CA trust).

Rationale: prevents UID/ownership drift and reduces risk of
permission-related breakage or accidental data loss.

## What is being protected

**The workstation — not the VM.**

mpd exists to run other people's code: cloned Moodle branches, plugins
from the tracker, `composer install` post-scripts, npm lifecycle hooks,
and AI agents with a shell and passwordless sudo. That is the job. The
VM and its containers are expendable: they are where untrusted code
runs, and they are meant to take the damage when it misbehaves.

Two consequences follow:

- **Relaxed settings inside the VM are intentional.** Passwordless sudo
  for the dev user, dev-grade DB credentials, no isolation between
  containers, one shared data volume. They make work easier inside a
  boundary that is already assumed to be hostile.
- **The boundary that matters is VM → workstation.** It is one-way: the
  root CA private key never enters a VM (a VM gets its own intermediate,
  limited to its own DNS zone), SSH goes workstation → VM with no keys
  pointing back, and no container port is published on the
  workstation's network.

### Where the isolation actually comes from

Ranked, weakest first:

1. **Podman containers — no security value.** The dev user has
   passwordless sudo on the VM, and the containers that remain
   (databases, extra services) share one data volume and one network
   with no isolation between them. Containers are here for
   reproducibility and convenience, not confinement. Do not treat them
   as a security boundary. Hardening them
   would change nothing while sudo is passwordless by design.
2. **The VM — the protection.** An Apple container (each runs in its own
   lightweight VM) for a managed VM, a hypervisor VM for a sandbox. This
   is the boundary that matters. It is what separates a malicious
   `postinstall` script from the workstation's filesystem, keychain and
   SSH keys. Everything in "What is being protected" rests on this layer.

### Prior art: GitHub's self-hosted runner guidance

GitHub reached the same conclusions for the same problem: running
untrusted code on infrastructure you own. Its
[secure-use reference](https://docs.github.com/en/actions/reference/security/secure-use)
says self-hosted runners "do not have guarantees around running in
ephemeral clean virtual machines, and can be persistently compromised by
untrusted code in a workflow". It tells you to ask "what sensitive
information resides on the machine" (private SSH keys, API tokens) and
whether it "has network access to sensitive services", and concludes
that "the amount of sensitive information in this environment should be
kept to a minimum".

Three things follow for mpd, because its VM is long-lived and nothing
resets it between projects:

- **Assume persistent compromise.** A VM that ran a malicious
  postinstall keeps it. Dependencies now run as the dev user on the VM
  itself, with passwordless sudo in reach, so there is no inner layer to
  discard — if you suspect one, throw the whole VM away and create a new
  one, or roll back to a snapshot taken before. Do not back anything up
  from it unless it is truly irreplaceable — a backup carries the
  compromise with it.
- **Keep credentials out of the VM.** This is why the root CA private
  key stays on the workstation and the VM gets only a zone-limited
  intermediate. It is also why you should not put API tokens in
  `vm.env` for convenience.
- **A forwarded agent is the one live credential path in.** `ssh -A`
  opens it, and so does an IDE: VS Code Remote-SSH and PhpStorm Gateway
  both relay your keys into the VM by default. Whatever opened it,
  anything running as the dev user can then use your key while the
  connection lasts — in any session, not only the one that asked for
  it, and including a `git clone` you did not start. So the question
  is never "did this session get `-A`" but "is any connection to this
  VM carrying a key right now". See "Agent forwarding and IDE key
  relays".

## Trust boundaries

A managed VM (mpd-virt on a Mac):

```
Mac
  │  SSH (tcp/22, key only) over mpdnet → the dev shell and management
  │  route 10.163.0.0/16 + split DNS for mpd.test → via mpd-gw
  │
mpd-gw (mpd-virt's gateway container) — the VM's only way out: WireGuard
  │  endpoint on mpdnet, NAT out (internet, LAN), DNS for mpd.test
  │
VM (Debian Trixie, mpd-<NNN>)
  │  link (mpdnet): accepts SSH from the Mac only; sends only
  │                 WireGuard to mpd-gw
  │  wg0 → mpd-gw: all of the VM's own traffic, and the Mac's into the subnet
  │
  │  mpdbr0 bridge — two VM addresses
  │    10.163.<NNN>.1  dnsmasq :53 — resolver for .test (also on .2 and loopback)
  │                    caddy   :80  — redirect to :443
  │                    caddy   :443 — TLS for the zone apex → mpd --web
  │    10.163.<NNN>.2  mpd-caddy :443 — TLS for every project vhost
  │
  mpd-internal network (10.163.<NNN>.0/24) — sealed (nft firewall on the
    │                         prerouting hook, ahead of netavark's DNAT;
    │                         only the bridge and wg0 route in)
    +-- DB containers            (10.163.<NNN>.10–.99)
    +-- extra service containers (10.163.<NNN>.100–.199 — optional, plain
                                  HTTP: mailpit, adminer)

<NNN> is the VM's id, from its hostname mpd-<NNN>. Each VM owns a
distinct /24 and a distinct DNS zone (<NNN>.mpd.test) — see
docs/networking.md.
```

A **sandbox** has the same inside (bridge, sealed subnet) but no gateway
and no `wg0`: its link is whatever the hypervisor gives it, it is used
from its own desktop, and nothing on the host is set up. It runs no sshd
unless you install one.

**The container subnet is not reachable from the VM's own network.** An
in-VM nftables firewall (`mpd-firewall.service`, installed by `mpd
--vm-setup`) drops any new connection into `10.163.<NNN>.0/24` from any
interface other than the bridge and `wg0`. It runs on the prerouting hook
ahead of netavark's DNAT, so a container port published on a subnet
address is sealed too. A second rule on the forward hook drops every new
connection arriving from outside a container bridge or `wg0`, whatever
its destination, so podman's default network and any published port are
covered without naming them. Container→internet (masquerade) is not
affected. The Mac reaches the subnet through mpd-gw and `wg0`.

On a managed VM the same firewall confines the VM's link to mpdnet:

- **in:** `tcp/22` from the Mac's mpdnet address (`10.161.0.1`) only —
  pubkey-only, root login disabled. The VM runs no mDNS responder, and
  LLMNR is switched off by `mpd --vm-setup`; the Mac learns the VM's
  address from Apple's container DNS (`mpd-<NNN>.mpdvm.test`).
- **out:** WireGuard to mpd-gw (`10.161.254.1:51820`), and the Mac's
  LLM proxy (`tcp/10.161.0.1:11234`, mpd-virt's `mpd-llm`: a few
  allow-listed endpoints; an API key, if any, is added on the Mac).
  Everything else leaves through `wg0`.

Everything else — portal, project HTTPS, databases, extra services —
sits on the bridge and the sealed subnet.

**Managed-VM doors, opt-in.** On a managed VM only, two tools open a
door on the gateway address `.1`, reached from the Mac through `wg0`
and never on the VM's link. A sandbox has neither; the tools refuse to
run there.

- `rdp.vm.<NNN>.mpd.test:3389` — RDP (`rdp-start`), the one port
  protected by the dev user's **password** (xrdp authenticates through
  PAM), not a key. `rdp-start` turns SSH password authentication off
  (once a key is installed), so the password works for RDP only. See
  "Intentional compromises".
- `https://vscode.vm.<NNN>.mpd.test/` — VS Code for the browser
  (`vscode-start`). `code serve-web` runs on `127.0.0.1:8666` in the
  foreground, as the dev user, behind the apex caddy. Every request needs
  a token (in the URL once, then a cookie) that guards against other
  local users and web pages probing local ports. The token is new on
  every run; Ctrl-C or a closed terminal stops the server, removes the
  site and ends the token. Started as `ssh -A vscode.vm.<NNN>`
  (with `~/.ssh/mpd_key`, mpd-virt's ssh config forwards a separate agent
  holding only that key), the server inherits that agent, so everything in the browser
  editor, its terminals included, can sign with that key until it stops
  — see "Agent forwarding and IDE key relays".

**Who is trusted**: the developer. They have full access to everything:
SSH into the VM, read/write on all source code, admin access to all
databases, root via passwordless sudo.

**Who is not trusted**: anyone else, *and* everything the developer runs
inside a VM. Project code, dependencies and agents are untrusted guests
in a convenient environment.

## Network access control

caddy and dnsmasq bind only the VM's bridge addresses `10.163.<NNN>.1`
and `.2`. Every container address is inside `10.163.<NNN>.0/24`, which
the firewall above seals from everything but the bridge and `wg0`. So the
container subnet is reachable by the VM itself and, on a managed VM, by
the Mac through mpd-gw — never from the VM's own network.

`net.ipv4.ip_forward=1` stays on because netavark needs it for the
container→internet masquerade. The firewall blocks forwarding *into* the
subnet only. The two are independent: outbound NAT keeps working,
inbound routing is denied. An mpd VM is therefore safe even on an
untrusted network. See `docs/networking.md`.

## Portal security

The portal at `https://<NNN>.mpd.test/` is a read-only status page
rendered by `mpd --web` (`go/internal/web/`), a VM process listening on
`127.0.0.1:8099`. caddy terminates TLS in front of it. It shows
projects, databases, infra and extra services, and accepts no input.

It shows each project's **database connection details**. These are
guessable anyway: `db.CreateFor` derives user, password and database
name from the project name (see "Database credentials" below).

**Rules for portal code** (`go/internal/web/`):

- No command execution, no form handling, no request parameters that
  trigger actions
- No API endpoints, no webhook receivers, no proxy functionality
- Read state only (`state.Store`, `current.Observer`, `srv`) — never
  write
- Display information only — never mutate state

The package doc states these rules. They hold with or without
authentication: a password would change who may look, not what the page
may do. There is no authentication today. Anything that can reach the
bridge `.1` can read it: the Mac through mpd-gw, the sandbox's own
desktop, and project code running on the VM. It is not reachable from
the VM's own network.

## Test identity provider (zitadel)

The optional `zitadel` service is a **test-only** SAML/OIDC identity
provider, for exercising Moodle's `auth/saml2` and `auth/oidc`. Treat it
as disposable, not a store of real credentials. Setup is in
[`services/zitadel.md`](services/zitadel.md).

- Served browser-trusted over HTTPS at
  `https://zitadel.caddy.<NNN>.mpd.test/` through the project frontdoor
  (mpd-caddy on `.2`), with an mpd-signed cert like any project.
- Its master key and internal database password are **fixed dev
  constants** in `go/internal/services/zitadel.go`. They keep the test
  IdP deterministic; they are not secrets.
- The admin password comes from `MPD_ZITADEL_ADMIN_PASSWORD` (default
  `Password1!`), applied only on the first start (fresh DB). To change it,
  `mpd --service-purge=zitadel` then start again.
- To fetch a project's SP metadata over `*.mpd.test` HTTPS, zitadel's
  container mounts the VM's CA bundle
  (`/etc/ssl/certs/ca-certificates.crt`, read-only) via `SSL_CERT_FILE`.
  Only the public anchor enters the container; the CA **key** never does.

## TLS and the certificate authority

The root CA is generated on the host by `mpd-virt` (separate
orchestrator, separate repo) and its private key stays there. A VM
receives a **per-VM intermediate**, signed by that root and
name-constrained to the VM's own zone. The in-VM `mpd` binary uses it to
sign the per-project certs and the VM's own service cert.

Two certificates are in play inside a VM, and they are not the same
thing. The **anchor** is what the VM's trust stores trust. The
**signer** is what leaf certificates are signed with:

```
mpd Root CA                        key: workstation only, never copied
  permitted;DNS:mpd.test
  └── mpd VM 126 CA                key: on VM 126
        permitted;DNS:126.mpd.test
        └── 126.mpd.test, m45.126.mpd.test, …   signed inside the VM
```

`cert.ResolveSigner` decides which case a given VM is in:

| Provisioned by                   | Anchor                           | Signer                      | Root key in the VM? |
|----------------------------------|----------------------------------|-----------------------------|---------------------|
| `mpd-virt` (Mac)                 | `rootCA.pem`                     | zone-constrained `vmCA.pem` | **No**              |
| sandbox / no CA material         | self-signed, generated in the VM | the same certificate        | Yes — it made it    |

Only the last row has a VM holding a CA key that can sign for the whole
`mpd.test` tree, and there the VM generated that CA itself. There is no
separate root whose key could have been kept back. Anchor and signer are
one certificate, so the chain has one element and nothing extra is sent
in the handshake.

### CA properties

| Property                | Value                                                                           |
|-------------------------|---------------------------------------------------------------------------------|
| Root CA (host)          | `~/.mpd-virt/conf/caroot/rootCA.pem` + `rootCA-key.pem` (on the host)           |
| Per-VM CA (host)        | `~/.mpd-virt/<NNN>/ca/vmCA.pem` + `vmCA-key.pem`                                |
| In-VM location          | `/var/lib/mpd/conf/caroot/` — anchor `rootCA.pem`, signer `vmCA.pem`/`-key.pem` |
| Root CA private key     | Never leaves the workstation on the `mpd-virt` path (see table above)           |
| Root CA validity        | 365 days via `mpd-virt`; 10 years when generated in-VM (sandbox)                |
| Per-VM CA validity      | ≤ 397 days, capped by the root's remaining life                                 |
| Leaf cert validity      | ≤ 397 days (macOS requires < 398), capped by the signer's remaining life        |
| Root name constraints   | `permitted;DNS:mpd.test`                                                        |
| Per-VM name constraints | `permitted;DNS:<NNN>.mpd.test`, `pathlen:0`                                     |
| Key permissions         | every private key mode `0600`                                                   |
| macOS trust             | System Keychain via `security add-trusted-cert -d -r trustRoot` — root only     |

**Name constraints** limit the root to `*.mpd.test`, so even a
compromised key cannot sign for a real domain (e.g. `google.com`). RFC
5280 constraints combine down the chain, so the per-VM intermediate is
limited twice: a leaf for another VM's zone is rejected by the
intermediate's own constraint, and a leaf for a public domain by the
root's. Both the macOS Security framework and OpenSSL enforce this.

That second constraint is what makes it safe to give `*.mpd.test` names
to machines that are not development VMs. Rooting a VM lets an attacker
forge names in a zone they already control, and nothing else.

**Nothing outlives its issuer.** The per-VM CA and every leaf are capped
by the remaining life of the certificate above them. A certificate valid
past its issuer's expiry fails in a confusing way: the chain breaks on
the issuer's date while the leaf still looks valid.

**Host-only trust rule.** CAs flow host → VM only. The host trust store
only ever trusts certificates the host generated itself. `mpd-virt`
generates the CA on the Mac and pushes the VM's intermediate in at
`create`.

### Certificate types

| Certificate | SAN                                                                        | Stored at                                    | Lifetime                                    |
|-------------|----------------------------------------------------------------------------|----------------------------------------------|---------------------------------------------|
| Per-project | `<project>.<NNN>.mpd.test` (+ `behat.<project>.<NNN>.mpd.test` for moodle) | `/srv/meta/<project>/cert.pem` (data volume) | Reissued when the CA changes                |
| Service     | `<NNN>.mpd.test` (the zone apex — its single SAN)                          | `/var/lib/mpd/conf/service/`                 | Regenerated by `--vm-setup` when CA changes |

`mpd-caddy.service` on `.2` serves the per-project certs — and a `TLS`
service's frontdoor cert for `<name>.caddy.<zone>`, issued and written to
`/srv/meta/<name>/` the same way. Their keys are `0600` and dev-owned,
which is why that unit runs as the dev user. `caddy.service` on `.1`
serves the service cert for the portal. A service reached only at its raw
`<name>.svc` address (no `TLS`) has no certificate: it is plain HTTP
inside the trust boundary (see "Intentional compromises").

The CA private key **never enters any container**. Certificates are
signed by the `mpd` binary on the VM and written into the data volume.

The signing key sits behind the dev user's passwordless sudo, like
everything else on the VM, so treat it as reachable by anything that runs
there. The blast radius is small by construction: the per-VM CA is
`pathlen:0` and name-constrained to `<NNN>.mpd.test`, a zone whose content
that code already serves.

## Authentication

### SSH

One SSH endpoint, pubkey-only:

- **The VM** (`tcp/22`; on a managed VM only from the Mac) — the dev
  shell and management. Root login disabled.

`ssh mpd-<NNN>`, the alias mpd-virt writes, lands there directly: there
is no second hop, because PHP, the tools, the IDE backend and the agent
all run on the VM.

File transfer has no endpoint of its own. The data volume is mounted on
the VM at `/srv`, so `/srv/backups/` is reached over that same sshd.

A managed VM generates its host key on first boot; `mpd-virt create`
pins it in `~/.mpd-virt/<NNN>/known_hosts`, which the managed ssh-config
block points `UserKnownHostsFile` at. It is the only host key to manage.

**Lost the Mac's private key?** `container exec mpd-<NNN>` gets a root
shell without SSH; replace `~/.ssh/authorized_keys` there. There is no
network path in without a trusted key.

### Agent forwarding and IDE key relays

Forwarding is optional. It lets git on the VM authenticate with a key
that stays on the laptop. The private key never touches the VM's disk
and cannot be copied out: the VM can only ask the laptop to sign.

Three things open that path:

| Opened by               | Socket on the VM                    | Served by       | Default |
|-------------------------|-------------------------------------|-----------------|---------|
| `ssh -A`                | `/tmp/ssh-XXXXXXXXXX/agent.<pid>`   | sshd            | off     |
| VS Code Remote-SSH      | same                                | sshd            | on      |
| PhpStorm Gateway        | `/tmp/saf<uuid>`                    | the IDE backend | on      |

PhpStorm's relay is its own mechanism. The socket belongs to the IDE
backend process, not to sshd, so no `/tmp/ssh-*` directory appears and
sshd's `AllowAgentForwarding` does not govern it. Turn it off, or
restrict it, in the IDE.

**Who can use it.** Every process of the dev user, and root, for as long
as the connection is open. The socket is a file: a process does not need
to be a child of the session that created it, it only needs to find the
path. A plain `ssh mpd-<NNN>` session next to a Gateway connection does
not use the relayed key by itself, because its `SSH_AUTH_SOCK` does not
point there: that prevents accidents. It does not stop a process that
sets the variable to the socket it found, so such a session is not
keyless against code that means to use the key. Other
unprivileged accounts are kept out by file permissions, but on an mpd VM
the dev user has passwordless sudo, so that distinction buys nothing.

**What "use" means.** One signature is a login, as you, to any server
that accepts the key. From there a process can push, or add a key of its
own to `authorized_keys`, so the damage can outlast the connection even
though your key never left the laptop.

**Controls:**

- *Nothing forwarded.* The only state in which the VM can reach no
  credential at all. This is what a session with an AI agent wants, and
  it means no IDE relay on that VM at the same time.
- *Approval on every use.* Gateway asks on the laptop each time and
  names the requesting process (`git` and its PID). Use this for any
  key that reaches something you care about. The prompt shows who asks,
  not what the signature is for, and a process name proves little.
  Approve only a prompt that follows something you just did. An
  unexpected prompt means something on the VM tried your key.
- *A narrow key, approved for the session.* Gateway lets you pick the
  key when the session starts. Silent use is then limited to what that
  key opens: one internal Forgejo, or a few repositories. Do not approve
  a broad key this way.

`ssh-add -l` in a VM terminal lists what the socket in that terminal
offers. To see every agent socket on the VM, whichever session opened
it: `ls -d /tmp/ssh-* /tmp/saf*`.

### RDP (opt-in, off by default)

`rdp-start` opens `rdp.vm.<NNN>.mpd.test:3389` onto a managed VM's GNOME
desktop, for the Mac. xrdp listens on the gateway address `.1` only, so
it is reached through `wg0` and never on the VM's link; a sandbox has no
such name and the tool refuses to run. xrdp
authenticates through PAM, so this endpoint is protected by the dev
user's Unix **password**. It is the only password-authenticated endpoint
mpd ever opens, and the reason the tool prompts for one: on an mpd VM
that account normally has no password at all.

To limit the blast radius to RDP alone, `rdp-start` writes
`/etc/ssh/sshd_config.d/20-mpd-no-ssh-password.conf`
(`PasswordAuthentication no`) once it has confirmed a key is installed,
so the new password cannot be used against sshd. When there is no key
yet it warns instead of locking you out. (A VM that ran
`bootstrap/15-secure-ssh.sh` already has the stricter `10-mpd.conf`,
which also disables root over SSH. The two drop-ins agree and coexist.)

xrdp serves the VM's service certificate (the mpd-signed leaf that
names `rdp.vm.<NNN>.mpd.test`). `rdp-start` copies it and its key into
`/etc/xrdp/` (key `root:xrdp 0640`), because xrdp runs as the `xrdp`
user and cannot read `/var/lib/mpd/conf/`. Re-run `rdp-start` after
`mpd --vm-setup` reissues that certificate. A client that trusts the
mpd CA and connects by that name gets no warning.
`rdp-stop` deletes the copy.

RDP also carries sound. `rdp-start` installs `pipewire-module-xrdp`, which
adds a speaker and a **microphone** to the desktop session. If the RDP
client shares the Mac's microphone, everything that runs as the dev user,
agents included, can record from it while the client is connected. The
client decides: leave microphone sharing off there unless you need it.

`rdp-stop` disables the service and the port, and ends any RDP desktop
still running. The password stays set for
the next `rdp-start`. `sudo passwd -l <user>` clears it, on a headless VM
only: a locked password also fails at the GNOME greeter.

### Database credentials

Dev-only credentials, not designed for security:

| Engine     | Per-project                | Superuser               |
|------------|----------------------------|-------------------------|
| PostgreSQL | user/pass/db = `<project>` | `postgres` / `postgres` |
| MariaDB    | user/pass/db = `<project>` | `root` / `root`         |
| MySQL      | user/pass/db = `<project>` | `root` / `root`         |

Databases are reachable from inside containers and the VM, and from the
Mac through mpd-gw (or `ssh -L`). The firewall seals their container IPs
from the VM's own network.

## Key and credential storage

| Secret                | Location                                                                                    | Permissions        |
|-----------------------|---------------------------------------------------------------------------------------------|--------------------|
| Root CA private key   | `~/.mpd-virt/conf/caroot/rootCA-key.pem` (host only)                                        | `0600`             |
| Per-VM CA private key | `~/.mpd-virt/<NNN>/ca/vmCA-key.pem` (host) and `/var/lib/mpd/conf/caroot/vmCA-key.pem` (VM) | `0600`             |
| Per-project TLS keys  | `/srv/meta/<project>/key.pem`                                                               | Inside data volume |
| SSH authorized keys   | `/home/<user>/.ssh/authorized_keys`                                                         | `0600`, read-only to mpd |

The per-VM CA key is the one piece of CA material that is *meant* to
travel. It is constrained to that VM's zone, so its blast radius is the
VM it already lives on.

### No SSH private key on the VM

`mpd --vm-setup` creates `~/.ssh/` and an empty `authorized_keys`, and
**generates no keypair**. Leaving it out is the point, not an omission.

A passphrase-less private key in that home sits in the same place as the
project code, its dependencies and the AI agent — all of which run as the
dev user and can read it. That is a worse exposure than agent forwarding,
which this document already cautions about: forwarding lives only as long
as your session, a key on disk lives until someone deletes it.

The consequence is what matters. "The VM is the blast radius" holds only
while a compromise cannot reach off the box. Authorize one VM's key on
another machine and one bad `postinstall` reaches that machine too — a
whole test fleet is a fair trade if every VM in it is disposable, a
Forgejo is not.

If you want VM→VM access anyway, run `ssh-keygen` yourself, so it is your decision on your own reading
of what the key can reach. Prefer a key dedicated to that fleet over one
that opens anything else, and use agent forwarding (`ssh -A`) for a
one-off instead, in a session where no AI agent is running.

The same reading applies to a Forgejo. An account key on the VM hands
the whole instance to every `postinstall` script. A **deploy key**
scoped to one repository, read-only unless the VM must push there, hands
over that repository and nothing else, and is revoked in one place. If a
VM needs unattended git access, that is the shape to give it.

`mpd-virt uninstall` on the Mac deletes the VMs and the gateway, removes
the host-side state and the ssh-config block, and tells you how to remove
the CA from the Keychain. The host's `~/.mpd-virt/conf/caroot/` is kept
on purpose, so a re-setup reuses the same CA. In-VM state lives under
`/var/lib/mpd/` on the VM filesystem and is wiped when the VM itself is
deleted.

## Container isolation

All containers run under rootful Podman inside the VM. They share one
Podman network (`mpd-internal`) and one data volume (`mpd-data-volume`,
mounted at `/srv/`).

**Containers are not isolated from each other, or from the VM.** Any
container can reach any other on `mpd-internal`, they all mount the whole
data volume, and the dev user on the VM owns it outright: a process there
can read and write every project's source, dataroot and backups. This is
intentional for a single-developer environment.

Container IPs are unreachable from the VM's own network: the in-VM
firewall drops routing into `10.163.<NNN>.0/24` from every interface
except the bridge and `wg0`. The Mac reaches the whole subnet through
mpd-gw and `wg0`.

## What mpd does NOT protect against

- **Malicious code in projects, *within the VM***: a repo with a
  malicious `composer install` post-script or npm lifecycle hook runs
  with full access to `/srv/` and the network, and can reach every other
  container. mpd adds no sandbox *inside* the VM. The VM is the sandbox.
  Compared with running `composer install` directly on your workstation
  this is a large improvement. Compared with a hardened per-project jail
  it is no protection at all. Assume anything that runs on the VM owns
  the whole VM — the dev user's passwordless sudo is one command away,
  and nothing stands between a postinstall script and root.
- **Compromised database or service containers**: they have network
  access and mount the data volume, so one can reach all the others and
  all data in it.
- **Physical access to the host**: anyone with access to
  `~/.mpd-virt/conf/` can read the CA key.
- **The agent route (`/mdl-agent/` on a Moodle project's main URL)**: it
  can log a browser in as any user of that site with no password, MFA or
  auth plugin involved. That needs a single-use token, and a token can
  only be made from a shell in the VM, which already has full access to
  the site's database. The scripts are mpd's own; a project cannot add
  to them. The route is absent from the behat URL and is taken away
  while a Cloudflare quick tunnel exposes the project.
- **A running Cloudflare quick tunnel (`trycloudflare-start`)**: while it
  runs, one project is reachable from the public internet at its
  `*.trycloudflare.com` URL, deliberately bypassing the network boundary
  above. It has no access control (see "No web-server access control"),
  so anyone with the URL reaches the site. It is opt-in, foreground, and
  one project at a time; it ends on Ctrl-C. Only tunnel a site you mean
  to share, and stop it when done.

## Intentional compromises

These are deliberate tradeoffs: security relaxed in exchange for dev
ergonomics. All are safe in a single-developer local environment and
would be unacceptable in production.

| Compromise                            | Rationale                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
|---------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Passwordless `sudo` inside containers | Dev needs root for package installs, service restarts, config changes. No security boundary between the dev user and root inside a container.                                                                                                                                                                                                                                                                                                                                     |
| No web-server access control          | Every project is fully accessible through the project caddy: no auth, no IP restrictions. Access control is at the network level (the firewall seals the container subnet; only the VM itself and the Mac through mpd-gw reach it), not at the web server.                                                                                                                                                                                           |
| Extra services are plain HTTP         | mailpit and adminer serve unencrypted HTTP at their own container addresses (`http://<name>.svc.<NNN>.mpd.test:<port>/`). They are reachable only across the sealed subnet (from the Mac over the encrypted tunnel through mpd-gw), so the plaintext hop exists only inside the trust boundary.                                                                                                                                                      |
| PostgreSQL `synchronous_commit=off`   | Trades a little crash durability for speed: an unclean shutdown loses at most the last fraction of a second of commits. Bounded, and no corruption. `full_page_writes` stays ON on purpose: turning it off risks a torn page postgres cannot repair, and unclean shutdowns are routine here (an OOM'd VM never runs `mpd --vm-stop`, so the graceful-shutdown hooks never fire). Losing seconds of work is an acceptable dev tradeoff; losing the database is not.                |
| Behat uses a separate subdomain       | Behat runs on `behat.<project>.<NNN>.mpd.test` (HTTPS, same cert). Its browser is Debian's Chromium, driven by a chromedriver that listens on localhost only. The generated behat config sets `acceptInsecureCerts`, so the sessions work whether or not that Chromium trusts the mpd CA. |
| Shared data volume                    | The VM and every container see `mpd-data-volume` at `/srv/`. A process in one can read/write data belonging to another. This is the single-volume design: simplicity over isolation.                                                                                                                                                                                                                                                                           |
| SSH agent forwarding                  | `ssh -A` or an IDE relay lets git on the VM sign with a key held on the laptop. Any process running as the dev user can use it while the connection is open. Optional; see "Agent forwarding and IDE key relays" for the controls.                                                                                                                                                                                                                                                |
| RDP on `rdp.vm.<NNN>:3389` (`rdp-start`) | A third open port, and the only one authenticated by a password instead of a key (xrdp has PAM and nothing else). Managed VMs only, reached through the gateway. Off unless you run `rdp-start`, removed again by `rdp-stop`. `rdp-start` sets the dev user's password, then turns SSH password authentication off, so that password works for RDP and nothing more. The desktop behind it has the same full access to `/srv/` as any shell in the VM. |
| Dev database credentials              | User, password and database name all equal the project name. Superuser passwords are `postgres`/`root`. See "Database credentials" above.                                                                                                                                                                                                                                                                                                                                         |

## Design decisions

**Why dev credentials instead of random passwords?** mpd is a local dev
tool. Strong DB passwords add friction (copy-pasting into PhpStorm,
Adminer, config files) with no security benefit, because the DB is only
reachable from the developer's own machine. The project name as
user/pass/db makes setup trivial.

**Why a private CA instead of self-signed certs?** One CA trust
operation, then every project gets a trusted certificate
automatically. No browser warnings, no `--insecure` flags, no per-cert
trust clicks. Name constraints keep it limited to `mpd.test`.

**Why a gateway container?** The Mac needs each VM's whole container
subnet (project URLs are served at container IPs), and the VM should
reach nothing but its gateway. mpd-gw holds one WireGuard peer per VM
and forwards `<NNN>.mpd.test` to each VM's resolver, so one route and one
resolver file on the Mac cover every VM.
