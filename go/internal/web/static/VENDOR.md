# Vendored front-end assets

Committed rather than fetched, and served from the mpd binary itself
(`go:embed`), for the same reason nothing else here reaches a CDN: the
portal has to render on a VM with no internet, and a status page that
depends on a third party being up is not a status page.

Pinned to a version like the other third-party artefacts mpd ships —
see `assets/services/adminer/Containerfile` (`ADMINER_VERSION`) and the
service images in `go/internal/services/`.

| File          | Version | Source                                                        | License |
|---------------|---------|---------------------------------------------------------------|---------|
| `htmx.min.js` | 2.0.11  | `https://cdn.jsdelivr.net/npm/htmx.org@2.0.11/dist/htmx.min.js` | 0BSD    |

```
sha256  d6fdc75f204e6bdefa99b69bf1e6d4ac69b8a364f77929f45c13476b4000f717
size    52182
```

0BSD imposes no conditions, so there is nothing to reproduce in mpd's
own GPL-3 distribution; this file records provenance, not obligation.

## Updating

```sh
cd go/internal/web/static
curl -fsSL -o htmx.min.js https://cdn.jsdelivr.net/npm/htmx.org@<version>/dist/htmx.min.js
sha256sum htmx.min.js          # update the table above
```

Then re-check the page: htmx is the only thing driving partial refresh,
so a bad upgrade shows up as sections that stop updating rather than as
a build failure.
