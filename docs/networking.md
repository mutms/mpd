# Machine Networking (mpd VM)

How a VM's container subnet is laid out, and how the developer reaches it.

mpd runs in two modes:

- **Managed VM** — an Apple container run by
  [mpd-virt](https://github.com/mutms/mpd-virt) on a Mac. mpd-virt writes
  `/etc/mpd/gw.json` (the gateway's WireGuard key) before `mpd --vm-setup`;
  that file is what makes the VM managed.
- **Sandbox VM** — any Debian Trixie VM set up with
  `setup/mpd-sandbox-setup.sh`. No `gw.json`, no tunnel; you use it from
  its own desktop.

The host side (the gateway container, the Mac's route and resolvers, CA
trust) belongs to mpd-virt; this document covers the VM.

The Mac finds a managed VM's SSH address by name, `mpd-<NNN>.mpdvm.test`,
through Apple's container DNS; mpd-virt sets the domain up. The VM runs
no mDNS responder, and a sandbox VM has no published name at all.

## Topology

```text
Mac
  │  route 10.163.0.0/16 via 10.160.254.1, /etc/resolver/mpd.test → 10.160.254.1
  │  mpd-<NNN>.mpdvm.test → the VM's mpdnet address (Apple container DNS)
  │
mpd-gw  (mpd-virt's gateway container)
  │  mpdgw 10.160.254.1   NAT out (internet, LAN); DNS for the Mac
  │  mpdnet 10.161.254.1  WireGuard endpoint :51820
  │  wg0 10.162.0.1       dnsmasq; NNN.mpd.test → 10.163.NNN.1,
  │                       LAN names from `mpd-virt gw server add`
  │
VM mpd-<NNN>  (managed)
  │  link on mpdnet 10.161.0.0/16: ssh from the Mac (.0.1), WireGuard to .254.1
  │  wg0 10.162.0.<NNN>: every other packet, both ways
  │
  │  Static bridge mpdbr0
  │    10.163.<NNN>.1   dnsmasq   :53  — DNS for *.test (also on .2 and loopback)
  │                     caddy     :80  — redirect to :443
  │                     caddy     :443 — the zone apex only (the portal)
  │                     xrdp      :3389 — rdp.vm.<NNN> (managed, opt-in, rdp-start)
  │    10.163.<NNN>.2   mpd-caddy :443 — every project vhost
  │                     mpd-caddy :80  — plain-HTTP vhosts (only exttests)
  │
  `mpd-internal` Podman network    10.163.<NNN>.0/24  (podman DNS disabled)
    │   only mpdbr0 and wg0 may route in (mpd-firewall.service)
    +-- DB containers            10.163.<NNN>.10–.99
    +-- extra service containers 10.163.<NNN>.100–.199  (direct at
                                 <name>.svc: mailpit .100, adminer .102,
                                 zitadel .104, keycloak .105,
                                 authgear .106, authentik .107,
                                 shibboleth .108, simplesamlphp .109,
                                 cas .110, lemonldap .111,
                                 wso2 .112, casdoor .113;
                                 a TLS service
                                 also fronts HTTPS at <name>.caddy → .2)
```

The bridge has a fixed name, `mpdbr0`, rather than podman's
`podman0`/`podman1` counter: dnsmasq names the interface in its config, and
a name that drifts silently stops resolving.

## The gateway tunnel (managed VMs)

`mpd --vm-setup` brings up `wg0` (`wg-quick@wg0`) from
`/etc/wireguard/wg0.conf`:

- address `10.162.0.<NNN>/24`, key in `/etc/wireguard/mpd.key` (made once;
  mpd-virt creates it before vm-setup so it can register the VM with the
  gateway first);
- one peer, the gateway, at `10.161.254.1:51820`, `AllowedIPs = 0.0.0.0/0`,
  keepalive 25 s. wg-quick routes everything into the tunnel; the VM's own
  subnets stay direct;
- `/etc/resolv.conf` → `10.162.0.1`, the gateway's dnsmasq.

The VM dials out and the gateway holds no endpoint for it, so a VM that
changes address keeps working. The gateway routes `10.163.<NNN>.0/24` into
the tunnel and forwards `<NNN>.mpd.test` to `10.163.<NNN>.1`; the Mac
routes `10.163.0.0/16` to the gateway and resolves `mpd.test` there. So the
Mac reaches every VM's whole container subnet — project HTTPS on `.2`,
databases, service containers, the portal on `.1` — and several VMs at once.

At boot the VM has no internet until `mpd-virt start` registers it with
the gateway again: `wg0` is up, but the gateway passes nothing, so outside
DNS times out. `mpd --vm-start` runs inside that window and warns that it
cannot resolve `deb.debian.org`. A boot step that needs the internet fails
or waits there; see
[debugging.md](debugging.md#php-urls-answer-502-for-20-s-after-a-managed-vm-starts)
for a case that made PHP pages fail with 502.

A sandbox VM gets no `wg0`; `mpd --vm-setup` only enables IPv4 forwarding
(netavark needs it for the container masquerade).

## Not reaching in: the VM's own desktop

The other way is to move the browser instead: run Chromium in the VM's
desktop, where `.test` resolves through the VM's dnsmasq and the mpd CA is
already trusted. That is how a sandbox VM is used. A managed VM can also
show its desktop on the Mac over RDP (`rdp-start`), at
`rdp.vm.<NNN>.mpd.test`; see the managed-VM doors below and
[`usage.md`](usage.md#the-vms-desktop-and-reaching-it-over-rdp).

## The container-subnet firewall

`mpd --vm-setup` installs `mpd-firewall.service`, an nftables table of its
own (`inet mpd_firewall`, so netavark never flushes it):

- **prerouting** (priority -150, ahead of netavark's DNAT at -100) drops NEW
  connections to `10.163.<NNN>.0/24` arriving on anything but `mpdbr0`,
  `wg0` and `lo`. That covers routed traffic to containers, the VM's own
  `.1`/`.2` (which Linux's weak host model would otherwise accept on any
  interface), and ports published on subnet addresses.
- **forward** drops NEW connections arriving on anything but a container
  bridge (`mpdbr0`, `podman*`) or `wg0`, whatever the destination: podman's
  default `10.88.0.0/16`, any network a script creates, any published port.
- **managed VMs only**, input and output on the VM's link to mpdnet — any
  interface but `lo`, `wg0` and the bridges, since its name is the
  runtime's: in, only ssh from the Mac (`10.161.0.1`) and ICMP; out,
  only WireGuard to `10.161.254.1`, the Mac's LLM proxy
  (`10.161.0.1:11234`, mpd-virt's `mpd-llm`) and ICMP. Everything else goes
  through `wg0`.

Established traffic and the container→internet masquerade are untouched.
IPv6 forwarding is pinned off (`/etc/sysctl.d/99-mpd-forwarding.conf`): the
rules are IPv4 only and no container network carries IPv6. caddy and
dnsmasq bind only `.1` and `.2`, never the VM's own address.

## Per-VM addressing

`<NNN>` above is the VM's id, taken from its hostname `mpd-<NNN>`
(`net.Current()`; ids run 100..254). It is the discriminator in
**both** halves of the addressing (and, on a managed VM, the tunnel
address `10.162.0.<NNN>`): the third octet of the container subnet, and the first
label of the DNS zone. Nothing else varies: the project frontdoor is
always `.2`, databases take `.10–.99`, extra service containers
`.100–.199` (each service pins its own octet: mailpit `.100`, adminer
`.102`, zitadel `.104`, keycloak `.105`, authgear `.106`, authentik `.107`, shibboleth `.108`,
simplesamlphp `.109`, cas `.110`, lemonldap `.111`, wso2 `.112`, casdoor `.113`), and the resolver and the status page answer on
the gateway `.1`. Both `.1` and `.2` are the VM itself — the container
IPAM range starts at `.10` so netavark can never hand either out.

```
VM 150:  10.163.150.0/24   zone 150.mpd.test   moodle45.150.mpd.test
VM 180:  10.163.180.0/24   zone 180.mpd.test   moodle45.180.mpd.test
```

Name patterns under the zone follow the addressing (`go/internal/net/`
composes them all):

| Name                          | Points at                                     |
| ----------------------------- | --------------------------------------------- |
| `<NNN>.mpd.test` (apex)       | `.1` — the portal, via the VM's caddy         |
| `<project>.<NNN>.mpd.test`    | `.2` — the project caddy serves the project   |
| `<name>.db.<NNN>.mpd.test`    | `.10–.99` — a database container              |
| `<name>.svc.<NNN>.mpd.test`   | `.100–.199` — an extra service container (direct) |
| `<name>.caddy.<NNN>.mpd.test` | `.2` — a TLS service's HTTPS frontdoor        |
| `vm.<NNN>.mpd.test`           | the VM's own address (diagnostic — see below) |
| `vscode.vm.<NNN>.mpd.test`, `rdp.vm.<NNN>.mpd.test` | `.1` — managed-VM doors (see below) |

(`svc` and `vm` are reserved project names so a project can never shadow
these records.)

This is what makes **several VMs reachable at the same time**: disjoint
/24s and disjoint zones, so the gateway routes and forwards each to its VM.

The bare `mpd.test` apex does **not** resolve, deliberately: with two
VMs up it could only mean one of them, and mpd prefers a name that fails
to a name that silently picks. `<NNN>.mpd.test` is the apex, and it
resolves to that VM's gateway address, where caddy terminates TLS and
proxies to `mpd --web` on loopback.

One CA covers every VM — its name constraint (`permitted;DNS.0 =
.mpd.test`) already permits arbitrary depth beneath the root domain, so
adding a VM needs no new trust operation.

Changing an existing VM's ID is not a supported operation: the Podman
network's subnet is fixed at create time, so `mpd --vm-setup` refuses when
it finds a network that disagrees with the VM's id and prints the
teardown/recreate steps.

## One record store: `/etc/hosts`

Every name mpd publishes is a line in one managed block in the VM's
`/etc/hosts`:

```
# BEGIN mpd
# DNS records for 200.mpd.test, managed by mpd. Edits are overwritten.
10.163.200.1 200.mpd.test
10.161.0.17 vm.200.mpd.test
10.163.200.100 mailpit.svc.200.mpd.test
10.163.200.2 docs.200.mpd.test
10.163.200.2 m45.200.mpd.test
10.163.200.11 postgres-18.db.200.mpd.test
# END mpd
```

The block is recomputed from state — `projects.json`, `services.json`,
and the database containers' pinned addresses — on every change
(`mpd init/start/reset/delete`, database and service verbs, `--vm-start`,
`--vm-setup`) and rewritten only when it differs. Nothing outside the fences is mpd's; the distro's lines and
anything you add by hand stay as they are.

Two readers, one file:

- **The VM itself** reads it through glibc — `files` leads the `hosts:`
  line of `nsswitch.conf` on every Debian install — so the VM resolves its
  own zone without any resolver in the path. No systemd-resolved routing,
  no search domain, nothing to race at boot.
- **dnsmasq** reads the same file (its default) and serves it to everyone
  else.

That is what fixed names failing for minutes after a VM start: a chain of
resolvers with negative caches was asked about a name before it existed.
Now the name is in a file, and a service that is not up yet answers
*connection refused* rather than a cached NXDOMAIN.

On a managed VM the container runtime rewrites `/etc/hosts` on every
start, which drops the block. `mpd --vm-start` (the `mpd.service` user
unit) writes it back early in boot, but system units that start before it
see no records. A line that must be there before those units start needs
its own boot unit, as `mpd-php-telemetry.service` does.

## One resolver, on the VM

dnsmasq runs **on the VM** — Debian's `dnsmasq-base` package under mpd's
own `mpd-dnsmasq.service`, configured from `/var/lib/mpd/conf/dnsmasq.conf`
(rendered by `mpd --vm-setup`; edits are overwritten). It is not a
container, and there is no second resolver anywhere in the path.

Everyone but the VM asks it at the same address, `10.163.<NNN>.1`:

| Client | How it gets there |
| --- | --- |
| Containers | `--dns 10.163.<NNN>.1` at create time, one nameserver, no fallback, `--hosts-file=none` |
| The VM | not through dnsmasq at all — glibc reads `/etc/hosts` |
| The Mac | its resolver → the gateway's dnsmasq → `10.163.<NNN>.1` |

Podman's own DNS is **off** (`--disable-dns` on the network). Otherwise
aardvark-dns would hold port 53 on the gateway, which is where dnsmasq
listens — and it answered nothing mpd asks for, since every mpd name is
fully qualified and served here.

Containers get exactly one nameserver on purpose. Left to itself podman
copies the VM's resolv.conf, which lists the upstream link resolver as a
fallback — so a `.test` name would quietly escape to public DNS whenever
the local resolver blinked, and answer NXDOMAIN instead of failing
visibly. They also get `timeout:1 attempts:2`, because glibc's stock
`timeout:5 attempts:2` turns any momentary gap into a ten-second stall.
And they get **no base hosts file** (`--hosts-file=none`): podman would
otherwise seed a container's `/etc/hosts` from the VM's, and since the
VM's now carries mpd's records, every container would start with a
snapshot that glibc's `files` lookup keeps answering from long after the
records moved. A container's `/etc/hosts` holds only podman's own
entries; everything mpd publishes comes from dnsmasq.

### Authoritative for `.test`, forwarding for everything else

`local=/test/` makes dnsmasq authoritative for the whole reserved TLD, not
just `mpd.test`: `.test` is RFC 6761 reserved and must never reach a public
resolver. Unknown names under it return NXDOMAIN immediately, and AAAA
queries on names with only A records return NoData. That is what avoids
the multi-second `getaddrinfo` stalls that happen when AAAA queries for
a `.test` name leak to public DNS. A VM has exactly one resolver and
no business answering for another VM's zone, so NXDOMAIN for a foreign
zone is the correct in-VM answer.

Everything else is forwarded to whatever the VM's own `/etc/resolv.conf`
lists — the gateway (`10.162.0.1`) on a managed VM, NetworkManager's choice
on a sandbox. dnsmasq polls the file, so a change needs no restart. Where the file names systemd-resolved's `127.0.0.53` stub, that
cannot loop: `local=/test/` means a `.test` name is never forwarded at
all, and nothing routes `.test` back to dnsmasq.

There is no `MPD_DNS_UPSTREAM` to configure and no hardcoded public DNS in
the path.

### Changing a record reloads, never restarts

After the block changes, mpd sends dnsmasq a SIGHUP (`systemctl reload
mpd-dnsmasq`). dnsmasq re-reads `/etc/hosts` and `/etc/resolv.conf` and
clears its cache; queries in flight are answered, not dropped.

Records are kept in `/etc/hosts` and not as `address=/host/ip` fragments
in a `conf-dir=`, because dnsmasq reads config files only at startup —
not even SIGHUP re-reads them — so every record change would restart the
resolver. The restart takes 0.2s, but a client whose query is in flight
pays glibc's full timeout: **10 seconds** of `Temporary failure in name
resolution` for every other project on the VM, per record change. Hosts
lines also answer only the exact name written; `address=/x/ip` answers
for every name beneath `x` too.

### Binding the bridge

The resolver binds only `10.163.<NNN>.1`, never the VM's own address.

`mpdbr0` is a **static bridge**: a small systemd oneshot
(`mpd-bridge.service`, ordered before the resolver) creates it at boot
with the gateway address, rather than leaving it to netavark, which
would create the bridge only when the first container attaches. So
`10.163.<NNN>.1` exists before any container: the resolver binds it at
boot, caddy binds the gateway without racing, and netavark simply
attaches container veths to the existing bridge.

The resolver still uses `bind-dynamic` with `interface=mpdbr0` — it
tolerates dnsmasq racing the bridge unit and rebinds if the bridge is
ever recreated. The `interface=` line is what makes that work: with
`listen-address=` alone dnsmasq binds nothing when the address shows up
later, stays `active` with no listener, and every name in the zone
fails until something restarts it.

Belt and braces: both `mpd --vm-setup` and `mpd --vm-start` check that
the resolver *answers*, not merely that the unit is active, and restart
it once if it does not (`vm.EnsureDnsmasqResolving`). If it still does
not answer the command fails loudly rather than reporting a green setup
over a VM that resolves nothing.

To recognise it by hand: `sudo ss -lnup | grep dnsmasq` should show *two*
listeners, `127.0.0.1:53` and `10.163.<NNN>.1:53`. Only the first means
you have hit this; `sudo systemctl restart mpd-dnsmasq` fixes it
immediately.

## Diagnostic record: `vm.<NNN>.mpd.test`

The block also carries `vm.<NNN>.mpd.test` → the VM's own address (on a
managed VM its `mpdnet` address; "vm" is a reserved project name for
this). It is read live off the interface on every reconcile
(`vm.PrimaryIP()`, never recorded) and skipped while the VM has no address.
Querying it through a resolver shows which VM's dnsmasq answered.

## Managed-VM doors: `vscode.vm` and `rdp.vm`

On a managed VM only, the block also carries `vscode.vm.<NNN>.mpd.test`
and `rdp.vm.<NNN>.mpd.test` → `.1`, and the service certificate names
both. They are opt-in doors for the Mac: `vscode-start` serves VS Code
for the browser there on 443 through the apex caddy (a site file in
`/etc/caddy/conf.d/`, which the generated Caddyfile imports), and
`rdp-start` binds xrdp to `.1:3389`. Both arrive through `wg0`, which the
firewall accepts; nothing listens for them on the VM's link. A sandbox
publishes neither name, and both tools refuse to run when it does not
resolve. sshd also answers on `.1`, so `ssh vscode.vm.<NNN>.mpd.test`
reaches the VM through the tunnel; mpd-virt's ssh config shortens it to
`ssh vscode.vm.<NNN>`.

## SSH access

From the Mac, straight to the VM's sshd — PHP, the tools, the IDE backend
and the AI agent all run on the VM, so there is no second hop. mpd-virt
writes the `~/.ssh/config` entry (`ssh mpd-<NNN>`); IDEs (PhpStorm Gateway,
VS Code Remote-SSH) use the same name.

### Jumping to other hosts

A host reachable only through a jump host gets one entry in the VM's
`~/.ssh/config`:

```
ssh-jump-add jump.example.com target.example.com
ssh target.example.com
ssh-jump-remove target.example.com
```

The target name is resolved on the jump host, not in the VM. The VM
holds no key, so both hops sign with your Mac's agent: connect with
`ssh -A` (see [Pushing to git from the VM](usage.md#pushing-to-git-from-the-vm)).

mpd assumes your Mac user and VM user share the same name (mpd-virt's
default).

See also: [README.md](README.md), [security.md](security.md)
