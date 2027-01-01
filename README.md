# mpd — Moodle plugin development environment

The environment I use for my own daily Moodle work. Every dev tool — PHP,
Composer, Postgres/MariaDB, Node, the AI coding agent — lives inside a
Linux VM, not on your laptop. Each project gets its own
`https://<project>.<NNN>.mpd.test/` URL with trusted TLS, its own PHP
version and database, and Behat wiring. You edit in your IDE over
SSH; the host stays clean.

Design, motivation and comparisons with moodle-docker/DDEV are in
[AGENTS.md](AGENTS.md) and [docs/](docs/README.md) — or point an AI
assistant at this repo and ask.

## The mpd family

| Repo                                            | Runs                    | Does                                                                     |
|-------------------------------------------------|-------------------------|--------------------------------------------------------------------------|
| **mpd** (this repo)                             | inside the VM           | the dev stack, projects, DNS, TLS — the control plane                    |
| [mpd-virt](https://github.com/mutms/mpd-virt)   | on a Mac                | runs mpd VMs as Apple containers behind its gateway container; the CA    |
| [mudev](https://github.com/mutms/mudev)         | on the VM               | assembles Moodle trees from recipes; the plugin/recipe catalogues        |
| [mdl-demo](https://github.com/mutms/mdl-demo)   | any container host      | throwaway all-in-one Moodle demos — pick a version in its web UI         |

## Try it: Sandbox VM

A local VM with a GNOME desktop for trying mpd and
[mudev](https://github.com/mutms/mudev): one script, no host configuration.
Everything an AI agent touches stays inside the VM, and a snapshot rolls it
back.

Install **Debian Trixie (13) with GNOME** in any hypervisor (8 GB RAM,
4 CPUs, 100 GB disk). Set the hostname to **`mpd-<NNN>`** — a 3-digit id
in 100..254, e.g. `mpd-137`. Snapshot, then run inside the VM:

```bash
bash <(wget -qO- https://raw.githubusercontent.com/mutms/mpd/main/setup/mpd-sandbox-setup.sh)
```

Then open a new terminal, so that it finds the new mpd commands, and set up
your first Moodle:

```bash
mudev clone moodle/release/5.3.2 /srv/projects/m53   # assemble the tree from a recipe
cd /srv/projects/m53
mpd init                                             # register the project
mpd start                                            # configure and start it
mdl-install --agree-license --adminpass='change-me'  # install Moodle
```

Firefox and Chromium both open the mpd portal at `https://<NNN>.mpd.test/`
with your projects; the new site is `https://m53.<NNN>.mpd.test/`.

## Daily driver: mpd VM

The same mpd, headless, on an Apple-silicon Mac:
[mpd-virt](https://github.com/mutms/mpd-virt) runs each VM as an Apple
container behind a gateway container. Your own browser opens
`*.mpd.test`, your IDE connects over SSH (`ssh mpd-<NNN>` lands where the
work is).

## Documentation

- [docs/README.md](docs/README.md) — index, audience-shaped
- [docs/usage.md](docs/usage.md) — day-to-day handbook (projects, SSH into
  the VM, tools, updating)
- [docs/architecture.md](docs/architecture.md) — under the hood
- [AGENTS.md](AGENTS.md) — background, layout, and conventions, for AI
  agents and humans alike

## About

I built these tools for my own daily Moodle work — shaped by 20 years of
Moodle development, standing on my OrbStack-era
[MDC](https://github.com/skodak/mdc) and on
[moodle-docker](https://github.com/moodlehq/moodle-docker) — and I release
them because I like open source. Try them, break them, send issues or PRs.

## AI disclosure

Majority of this project was written with the help of Claude (Anthropic). Everything it
produced was reviewed, corrected where needed and accepted by a human maintainer before
being committed; the design decisions and the final state of the code are the maintainers'.

## License

Copyright (C) 2026 Petr Skoda. [GPL-3.0](LICENSE) or later.

Moodle is a registered trademark of [Moodle Pty Ltd](https://moodle.com).
