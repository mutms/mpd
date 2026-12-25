# Debugging problems

A growing catalogue of symptoms that have bitten real mpd setups, each
with the diagnostic that confirms it and the fix. If you hit something
not here, the general shape is: reproduce it reliably, find the resource
or limit being exhausted, then check whether it's the container, systemd
inside the container, or the host.

## A shell keeps the old environment after an asset changes

**Symptoms.** An environment change that should be live — mpd ships or
edits a `project_types/<type>/shellrc.sh`, or you edit `~/.bashrc` —
has no effect in the shell you are sitting in. The signature case is
Astro answering

```
Blocked request. This host ("<project>.<NNN>.mpd.test") is not allowed.
```

because `__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS` is missing from the
shell that started the dev server (see usage.md, "Tools available in the
VM").

**Cause.** Bash reads `~/.bashrc` once, at session start. Nothing
re-reads it, so a session that predates the change keeps the old
environment for as long as it lives — and IDE sessions live a long time.
JetBrains (PhpStorm Gateway / Remote Dev) is the one that surprises
people: it holds its own SSH session open, and a terminal opened *inside*
the IDE inherits that session's environment. Closing the terminal tab is
not enough; the session outlives it.

**Diagnose.** In the shell that is misbehaving:

```bash
echo "$__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS"   # empty → stale session
grep -c shellrc.sh ~/.bashrc                     # non-zero → the hook IS installed
```

Those two disagreeing (hook installed, variable empty) is the
confirmation.

**Fix.** Start a new session. `exec bash` is enough for a plain shell.
For JetBrains, **fully exit the IDE** and wait for its SSH session to
drop before reconnecting — the IDE terminal's environment comes from the
IDE's session, not from the tab.

Nothing needs reprovisioning: `bashrc-include.sh` is read live from
`/opt/mpd`, so the next shell already has the change.

## RDP connects, authenticates, and shows a black screen

**Symptoms.** `rdp-start` has been run, the client connects, the password
is accepted — and you get a black screen. Nothing in the xrdp logs looks
wrong, because from xrdp's point of view nothing is: it authenticated,
started an X server, and handed off.

**Diagnostic.** `mpd --vm-diag` reports it directly. By hand:

```bash
loginctl list-sessions          # is there a seat0 session for your user?
ps -eo pid,args | grep gnome-session-failed
sudo tail /var/log/xrdp-sesman.log
```

The signature is `Xorg :10` alive and healthy, and
`gnome-session-failed --allow-logout` running under the RDP session.
That process *is* the black screen — it is GNOME's "Oh no! Something has
gone wrong" handler, which paints nothing over RDP.

**Cause.** GNOME runs once per user. If a console session already holds
that user's systemd session units — someone logged in at the hypervisor
console, or gdm is configured to log in automatically — the RDP session
cannot start a second shell and launches the failure handler instead.
The two ends share one user manager, so the collision can take the
console session down as well.

**Fix.** Have one owner of the desktop, not two:

```bash
gnome-stop                      # headless: gdm never runs, RDP owns GNOME
```

`gnome-stop` is the durable answer because xrdp starts its own X server
and never involves gdm — a desktop reached over RDP does not want a
display manager at all. `loginctl terminate-session <id>` clears the
current collision but not the next one.

**Check autologin.** If `/etc/gdm3/daemon.conf` has
`AutomaticLoginEnable=True`, the console claims the desktop at every
boot, so terminating the session is never a fix — it returns after a
reboot. `mpd --vm-diag` reports this separately from the live session.

The two consistent pairs are `gnome-stop` + RDP (desktop reached
remotely) and `gnome-start` + `rdp-stop` (desktop on the hypervisor
console). Both owners at once is the broken state.

## RDP accepts the password and drops the connection at once

**Symptoms.** Right after the desktop packages are installed and `rdp-start` is run, the client
authenticates and then nothing appears — the connection closes or sits
blank. `gnome-stop` / `gnome-start` change nothing. A reboot fixes it.

**Diagnostic.**

```bash
ls -l /run/user/$(id -u)/bus            # missing → this is it
cat ~/.xsession-errors
sudo tail /var/log/xrdp-sesman.log
```

The signature is `dbus-update-activation-environment: error: unable to
connect to D-Bus: /usr/bin/dbus-launch terminated abnormally` in
`~/.xsession-errors`, and `Window manager … exited quickly (0 secs)` in
the sesman log.

**Cause.** The dev user lingers, so its `systemd --user` manager has been
running since boot. The desktop install pulls in `dbus-user-session`, which
ships the user unit `dbus.socket` — but a manager that already reached
`sockets.target` does not start a unit installed afterwards. With no
`/run/user/<uid>/bus`, Xsession falls back to `dbus-launch`, which is not
installed, and gnome-session exits immediately.

**Fix.** `rdp-start` now starts the socket itself ("Session bus" step);
re-run it. By hand:

```bash
systemctl --user daemon-reload
systemctl --user start dbus.socket
```

## RDP drops at once after xrdp was restarted

**Symptoms.** RDP worked; after `systemctl restart xrdp` the client
authenticates and the connection closes at once. The session bus is fine.

**Diagnostic.**

```bash
sudo tail /var/log/xrdp-sesman.log
ps -u "$(id -u)" -o pid,args | grep -E 'Xorg|gnome-session'
```

sesman logs `Found X server running at /tmp/.X11-unix/X10`, starts the
next display (`:11`), then `Window manager … exited quickly`. `ps` shows
an older `Xorg :10` with its own `gnome-session`.

**Cause.** Restarting `xrdp` also restarts `xrdp-sesman`, which forgets
its sessions. The old Xorg and GNOME keep running, unreachable. The next
login gets a new display, and `gnome-session` refuses a second session
for the same user.

**Fix.** `rdp-stop`, then `rdp-start`. `rdp-stop` ends every logind
session whose service is `xrdp-sesman`; `rdp-start` does the same when it
finds sesman stopped. Unsaved work in those desktops is lost. A session
already `closing` ignores `loginctl terminate-session`; it needs
`loginctl kill-session`. Do not restart xrdp to apply config: it reads
`xrdp.ini` and the certificate on every new connection.

## The pointer is a black square over RDP

**Symptoms.** In Jump Desktop on macOS the mouse pointer sits in a black
square, in GNOME, in Chromium or in both.

**Cause.** xorgxrdp sends transparent pointers with an empty mask, and the
client goes by the mask. Another pointer theme does not help, and
`new_cursors=false` in `xrdp.ini` leaves an arrow that never changes.

**Fix.** `rdp-start` sets plain black and white pointers ("Pointers" step).
Re-run it, log out of the RDP desktop and connect again. A `~/.xsession` of
your own needs `export XCURSOR_CORE=1`.

## No sound over RDP

**Symptoms.** The RDP desktop works but is silent.

**Diagnostic.** In a terminal inside the RDP desktop:

```bash
wpctl status                                    # is xrdp-sink the default (*) sink?
grep -A8 sound_process ~/.local/share/xrdp/xrdp-chansrv.*.log
```

- Only "Dummy Output": the module is not loaded. Run `rdp-start`, log out
  inside GNOME and connect again.
- `xrdp-sink` is there, but the log has no `sound_process_output_format`
  after your client connected: the client never answered the sound offer.
  The VM is fine.
  To see whether it asks for sound at all, set `LogLevel=DEBUG` in
  `/etc/xrdp/xrdp.ini`, reconnect without restarting xrdp, and run
  `sudo grep -a 'Adding channel' /var/log/xrdp.log`. xrdp needs an
  `rdpsnd` line there. Set the level back to `INFO` afterwards.

**Fix.** For a client that does not ask, turn on its sound setting and
reconnect. Jump Desktop on macOS requests only `RDPDR`, `cliprdr` and
`drdynvc` even with its sound setting on, so it stays silent and nothing in
the VM can fix it. Use Microsoft's client when you need sound.

## `https://vscode.vm.<NNN>.mpd.test/` shows a blank page

**Symptoms.** The browser opens the VS Code address without a
certificate warning, but the page is empty. curl reports `200` with no
body.

**Cause.** `vscode-start` is not running. The service certificate names
`vscode.vm.<NNN>.mpd.test`, so the apex caddy completes TLS for it even
with no site for that name, and caddy answers an unrouted request with
an empty 200.

**Diagnose.** `ls /etc/caddy/conf.d/` has no `vscode-web.caddy`, and
nothing listens on `127.0.0.1:8666` (`ss -ltn 'sport = :8666'`).

**Fix.** Run `ssh vscode.vm.<NNN>` on the Mac and open the link it prints.
The same blank 200 answers `https://rdp.vm.<NNN>.mpd.test/`; RDP is on
port 3389, not HTTPS.

## A freshly published `*.mpd.test` URL is "host not found" for minutes, then resolves on its own

**Symptoms.** You open `https://<project>.<NNN>.mpd.test/` right after
`mpd start`, the browser says the host cannot be found, and it stays that
way for a few minutes before the site appears with no further action. On the
VM the name resolves the whole time (`getent hosts …` answers).

**Cause.** The name was queried *before* `mpd start` published its record —
a browser tab opened on a first attempt, or a probe. dnsmasq returned
NXDOMAIN, and that negative answer was cached downstream (the Mac's
resolver, the gateway's dnsmasq) for the negative-cache TTL. Until it
expires the client never re-asks, so the record that now exists is never
seen.

**Diagnostic.** The VM answers while the Mac does not:

```
ssh mpd-<NNN> getent hosts <name>.<NNN>.mpd.test   # answers
dscacheutil -q host -a name <name>.<NNN>.mpd.test   # nothing
```

**Fix.** mpd's resolver config sets `neg-ttl=1`
(`go/internal/vm/dnsmasq.go`), so a negative answer expires in a second and
the next lookup finds the published record. To clear a cache that predates
this, flush the host resolver (macOS:
`sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder`) or just wait
out the second. Finishing `mpd start` before opening the URL avoids the
premature miss entirely.

## A trycloudflare tunnel works publicly but redirects to `.mpd.test`

**Symptoms.** `trycloudflare-start <project>` prints a working
`*.trycloudflare.com` URL and the site loads over it, but the browser is
immediately redirected to `https://<project>.<NNN>.mpd.test/` (which an
external device cannot reach).

**Cause.** Moodle redirects a request whose Host differs from
`$CFG->wwwroot` to the wwwroot. The redirect proves `wwwroot` is still the
`.mpd.test` value, so the tunnel override did not apply. cloudflared *does*
forward the public Host to the origin — routing works — so the miss is in
the config, not the tunnel. Either the project's `config-mpd.php` predates
the tunnel feature (no `MPD_PROJECT_NAME` define, no `require` of
`/var/lib/mpd/moodle/config-global.php`), or that global file was never
seeded. Both are written by `configure.sh`, i.e. only by `mpd start`.

**Diagnostic.** On the VM:

```
grep -n 'MPD_PROJECT_NAME\|config-global' /srv/projects/<project>/config-mpd.php
ls -l /var/lib/mpd/moodle/config-global.php
ls -l /srv/meta/<project>/tunnel.json
```

Missing lines, a missing global file, or a missing `tunnel.json` (the
tunnel is not running) each explain it.

**Fix.** Run `mpd start <project>` once to regenerate `config-mpd.php` and
seed the global override, then (re)start the tunnel so `tunnel.json` exists
while the site is served. `config-global.php` reads `tunnel.json` and sets
`$CFG->wwwroot` to the tunnel URL for its lifetime.

## `sudo cat DIR/*` fails on a root-owned 0700 directory

**Symptom.** A command that reads mpd's private state comes back with the
glob unexpanded, and no `sudo` prompt or permission error to explain it:

```
$ sudo -n cat /srv/dbs/postgres-18/pgdata/*.conf
cat: '/srv/dbs/postgres-18/pgdata/*.conf': No such file or directory
```

The variant that hurts more is silent: `sudo rm -f DIR/*` on such a
directory removes nothing and reports success.

**Cause.** The shell expands the glob *before* `sudo` runs, as the dev
user. A database engine owns its own data files, so directories under
`/srv/dbs/` are root-owned and unreadable to that user: the pattern
matches nothing and bash passes it through literally.

**Diagnose.** `sudo ls -ld <dir>` — if it is `drwx------ root root` and
you are not root, any glob you write against it in an unprivileged shell
is dead.

**Fix.** Expand inside a root shell:

```bash
sudo -n bash -c 'cat /srv/dbs/postgres-18/pgdata/*.conf'
```

Same over ssh, where the remote login shell does the expanding. Where the
file names are already known, name them instead of globbing.

## Both caddies run, nothing listens on :443

**Symptom.** `systemctl is-active caddy mpd-caddy` says `active` for
both, but `ss -lntp | grep :443` is empty and every URL — the portal and
every project — refuses the connection. No error in either journal; both
logs end with a cheerful `load complete`.

**Cause.** Caddy's admin API defaults to `localhost:2019`, and mpd runs
two caddies on the VM: `caddy.service` for the zone apex on `.1`, and
`mpd-caddy.service` for the project vhosts on `.2`. Both bind that same
admin socket — the kernel allows it — and `caddy reload` POSTs to
whichever answers. One instance's reload then loads into the other,
replacing its config wholesale. The loser ends up serving the empty
config `{}`: still running, still `active`, listening on nothing.

**Diagnose.** Two owners on one admin port, and an empty live config:

```bash
sudo ss -lntp | grep 2019          # two caddy pids on 127.0.0.1:2019
curl -s localhost:2019/config/     # {}
```

**Fix.** The project caddy takes its own endpoint: `admin localhost:2020`
in the global block of `assets/vm/caddy/templates/header.caddyfile`, and
`mpd-caddy.sh` passes `--address` to `caddy reload` so the reload reaches
the instance it belongs to. The apex keeps the default 2019.

Change one and you must change the other — a reload aimed at the wrong
endpoint is silent, and looks exactly like this symptom.

## HTTPS serves a superseded certificate after rotation

**Symptoms.** After a certificate rotation (CA change, `mpd start`
re-issuing a leaf), the browser or `curl -v` still gets the old
certificate from a project URL. The files on disk are correct:
`openssl x509 -in <certdir>/cert.pem -noout -dates` shows the new cert.

**Cause.** Caddy loads certificates into memory at config load and never
re-reads the files on its own. Rotation rewrites `cert.pem` but not the
Caddyfile, so a plain `caddy reload` (and the `--watch` mode) compares
configs, sees no change, and keeps serving the superseded cert from
memory.

**Diagnostic.** Compare what is served with what is on disk:

```bash
openssl s_client -connect <name>:443 -servername <name> </dev/null 2>/dev/null \
    | openssl x509 -noout -serial
openssl x509 -in <certdir>/cert.pem -noout -serial
```

Different serials with a correct file is the confirmation.

**Fix.** Reload with `--force`, which skips the config comparison. The
project caddy's watcher (`assets/vm/caddy/mpd-caddy.sh`) already
does this on every regeneration — do not "optimize" the flag away. For a
one-off recovery: `caddy reload --config <Caddyfile> --adapter caddyfile
--force`.

## `mpd --vm-setup` fails at "try-restart systemd-resolved"

**Symptoms.** The DNS-resolver step prints `Resolver listening…`, then
`Failed to try-restart systemd-resolved.service: Unit
systemd-resolved.service not found`, and setup aborts. Seen on a fresh
"expert" Debian install (installer without the standard system utilities
task), not on the GNOME netinst.

**Cause.** The resolver step writes a drop-in that disables LLMNR in
systemd-resolved, then `try-restart`s it. An expert install may omit
systemd-resolved entirely — dnsmasq forwards to `/etc/resolv.conf` and
does not need it — so the unit does not exist and `try-restart` fails hard
(non-zero) instead of the no-op it is on a running service.

**Diagnostic.** `systemctl show -p LoadState --value systemd-resolved` —
`not-found` means it is not installed.

**Fix.** `ConfigureDnsmasq` (`go/internal/vm/dnsmasq.go`) gates the drop-in
on `unitExists("systemd-resolved.service")`; when absent it skips both the
file and the restart. There is nothing to configure without the service.

## A managed VM loses the network after `mpd --vm-setup`

**Symptom.** After `mpd --vm-setup` the VM reaches nothing — no DNS, no
apt, no git — and the Mac no longer reaches `*.<NNN>.mpd.test`. SSH to the
VM still works. `sudo wg show` on the VM shows no `latest handshake`.

**Cause.** The VM's WireGuard key changed, so the gateway no longer knows
it. `/etc/wireguard` is a root-only `0700` directory, so an unprivileged
`[ -f /etc/wireguard/mpd.key ]` is false even when the file exists; a
check written that way mints a new key on every run. The same 0700 trap as
the glob entry above.

**Diagnose.** Compare `sudo wg show wg0 public-key` on the VM with the
VM's line in `mpd-virt gw peer list` on the Mac.

**Fix.** `EnsureWireGuard` (`go/internal/vm/wg.go`) checks with
`sudo test -s` and restarts the tunnel only when the conf changed. To
recover a VM whose key did change, run `mpd-virt start <NNN>` on the Mac:
it registers the VM's current key with the gateway and restarts the tunnel.

## The dashboard shows stale service info after a rebuild

**Symptom.** You change how a service renders (a URL, an access hint) and
`make install` succeeds, but `https://<NNN>.mpd.test/` still shows the old
value — e.g. mailpit's access stays `http://mailpit.svc…:8025/` after it
became a TLS service.

**Cause.** The status page is served by `mpd --web`, a long-running user
unit (`mpd-web.service`). `make install` rewrites `bin/mpd` but does not
restart the unit, so the portal keeps executing the old binary.

**Fix.** `systemctl --user restart mpd-web.service` (or `mpd --vm-setup`,
which restarts it as part of setup). The same applies to any long-running
mpd process after a rebuild.

## `/.well-known/…` 404s behind the frontdoor (OIDC/SAML discovery fails)

**Symptom.** A service or project returns 200 for `/.well-known/…` when hit
directly on its address, but 404 through the frontdoor
(`<name>.caddy.<zone>` / `<project>.<zone>`). Breaks OIDC discovery
(`/.well-known/openid-configuration`), SAML metadata under `.well-known`,
and ACME `http-01`. A Zitadel console can render "[object Object]"
because the SPA's discovery call fails.

**Cause.** The `deny_sensitive` snippet
(`assets/vm/caddy/templates/header.caddyfile`) denies any path with a
dot-segment (`/\.`) to hide `.git`, `.env` and friends — and `/.well-known/`
matches. caddy's `path_regexp` is RE2, which has no lookahead, so the dot
rule cannot exclude `.well-known` inline.

**Diagnose.** `curl -so /dev/null -w '%{http_code}'` the path through the
frontdoor (404) vs. straight to the backend (200) — the frontdoor is the
difference.

**Fix.** Exempt `.well-known` with a separate `not path /.well-known/*`
matcher AND'd into `@denied` (a named matcher's conditions are AND'd).
Real dotfiles (`/.git/config`, `/.env`) still 404. Restart the frontdoor
to load the new header: `sudo systemctl restart mpd-caddy.service` (the
header is read at regenerate; editing it alone triggers no inotify event).

## Zitadel console shows "[object Object]" behind the frontdoor

**Symptom.** Zitadel's health endpoints return 200 and the console HTML
loads, but the page renders "[object Object]". Its
`/ui/console/assets/environment.json` shows `"api":"http://…"` while the
page was served over https.

**Cause.** Zitadel was started with `--tlsMode disabled`, which marks the
whole deployment insecure and builds the console's `api` URL as http.
Loaded over https, that api call is mixed-content and the browser blocks
it. The correct mode when a proxy terminates TLS is `--tlsMode external`
(ZITADEL serves plain http, external URL is https). See
`go/internal/services/zitadel.go`. Also ensure `.well-known` is reachable
(entry above) or discovery-based flows fail even once the scheme is right.

## Moodle phpunit tests that download files fail or error

**Symptoms.** `core\filelib_test` fails with `'HTTP/2 200' matches PCRE
pattern "|^HTTP/1\.[01] 200 OK$|"`, `'404 '` instead of `'404 Not
Found'`, or a Cloudflare "Sorry, you have been blocked" page where `'OK'`
was expected. Or `auth_lti\auth_test`, `tool_httpsreplace` and others
error with "The data provider specified for … is invalid — Tests using
external http test files are disabled".

**Cause.** Without `TEST_EXTERNAL_FILES_HTTP_URL`, Moodle downloads its
test files from `download.moodle.org`. Its Cloudflare blocks many client
addresses and answers over HTTP/2, which has no reason phrase after the
status code. Setting the constants to `false` skips most of these tests,
but a data provider that asks for a URL cannot skip, so PHPUnit reports
it as invalid instead.

**Diagnose.** `grep TEST_EXTERNAL /srv/projects/<project>/config-mpd.php`.
`false` means `MPD_MOODLE_EXTTESTS` is empty or names no exttests
checkout (`mpd start <project>` prints a warning then). A URL that fails:
`curl -sI http://exttests.<NNN>.mpd.test/test.html` must answer
`HTTP/1.1 200 OK`.

**Fix.** Make sure the exttests project exists and runs (`mpd --vm-setup`
creates it; `mpd start exttests`), then `mpd start <project>` to rewrite
`config-mpd.php`. The plain `http://` URL is needed: the HTTPS one speaks
HTTP/2 and fails the status-line checks.

## apt fails on packages.sury.org with "Mirror sync in progress?"

**Symptoms.** `apt update`, `bootstrap/20-install-software.sh`,
`php-install` or a container image build fails with

```
E: Failed to fetch https://packages.sury.org/php/dists/trixie/main/binary-arm64/Packages.xz
   File has unexpected size (291952 != 291292). Mirror sync in progress?
```

and keeps failing for up to an hour, on every VM.

**Cause.** Sury rebuilds the whole repository often (every PHP or
extension update). Its CDN caches `InRelease` for up to an hour
(`cache-control: max-age=3600`) but serves the new `Packages.xz`, so the
sizes disagree. The repo has no `by-hash` indexes, and the CDN ignores
`Cache-Control: no-cache`, so nothing client-side gets past it.

**Diagnose.** Compare the cached `InRelease` with the live file. Check
`InRelease`, not `Release` — apt reads `InRelease`, and `Release` may
already be fresh:

```bash
u=https://packages.sury.org/php/dists/trixie
curl -s "$u/InRelease" | grep -E '^Date|[0-9a-f]{64} +[0-9]+ main/binary-arm64/Packages.xz'
curl -sI "$u/InRelease" | grep -iE '^age:|cache-control'
curl -sI "$u/main/binary-arm64/Packages.xz" | grep -i content-length
```

Sizes differ → stale `InRelease`. `3600 - age` is the seconds left.

**Fix.** Wait until the cached `InRelease` expires, then rerun.

## PHP URLs answer 502 for ~20 s after a managed VM starts

**Symptoms.** Right after `mpd-virt start`, PHP pages give HTTP 502 from
the VM, while static files on the same vhost load. `mpd-virt start`
warns that `http://exttests.<NNN>.mpd.test/` returned 502; running it again
a few seconds later passes.

**Cause.** Sury's `php-fpm` (not the CLI) looks up `telemetry.sury.org`
when it starts, and it does so again when it re-execs on reload. It then
sends its own query to Sury's DNS server and waits up to 2 s for an answer.
At boot the VM's DNS goes over `wg0` to `mpd-gw`, and nothing answers
until mpd-virt registers the tunnel. So the glibc lookup times out after
10 s. The first FPM start waits about that long. So does the reload from
`mpd --vm-start`. Meanwhile caddy is already up and gets *connection
refused* from the pool. A pin in mpd's `/etc/hosts` block does not help
at boot: the container runtime rewrites `/etc/hosts` on every start, and
mpd only puts its block back after php-fpm has started.

**Diagnose.**

```bash
sudo journalctl -b -u 'php*-fpm*' -o short-precise   # Starting → Started gap
sudo tail /var/log/php8.3-fpm.log                    # reload execvp → "ready" gap
strings /usr/sbin/php-fpm8.3 | grep telemetry.sury.org
```

**Fix.** `mpd --vm-setup` installs `mpd-php-telemetry.service`. This boot
oneshot appends `0.0.0.0 telemetry.sury.org` to `/etc/hosts` before
`network.target`, so it runs before every php-fpm. The lookup is answered
locally and FPM starts in about 0.1 s. Check with `grep sury /etc/hosts`.
