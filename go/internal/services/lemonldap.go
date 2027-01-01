package services

import (
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
	"github.com/mutms/mpd/go/internal/vm"
)

// lemonldap — a LemonLDAP::NG portal acting as a SAML2 identity provider,
// common in French universities and public administration. The official
// image is amd64 only, so the upstream Debian packages are installed on
// Debian (assets/services/lemonldap). Users are an SQLite database on the
// volume, service providers are registered by metadata URL and kept
// current by a refresher inside the container. Served over HTTPS at
// lemonldap.caddy.<zone> through the frontdoor. See
// docs/services/lemonldap.md.
//
// There is no manager UI: service-lemonldap-admin adds users and service
// providers. The SAML key is generated on the first start and stays on the
// volume.
func init() {
	const (
		name    = "lemonldap"
		version = "2.24.0" // follows LLNG_VERSION in the Containerfile
	)

	// The entity ID and every endpoint are built from the public host name,
	// which is per-VM.
	hostname := ""
	if n, err := net.Current(); err == nil {
		hostname = service.Service{Name: name}.CaddyDNS(n)
	}

	service.Register(service.Service{
		Name:         name,
		HostOctet:    111,
		Image:        "localhost/mpd-lemonldap:" + version,
		BuildContext: "lemonldap",
		Revision:     "1",
		Port:         80,
		TLS:          true,
		Volume:       "mpd-svc-lemonldap",
		VolumePath:   "/data",
		RunArgs: []string{
			"-e", "MPD_HOSTNAME=" + hostname,
			// The portal fetches the metadata of mpd sites, which have
			// mpd-signed certificates. Public anchor only.
			"-v", vm.TrustStorePath + ":/etc/mpd-ca.crt:ro",
		},
	})
}
