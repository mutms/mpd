package services

import (
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
	"github.com/mutms/mpd/go/internal/vm"
)

// cas — an Apereo CAS server acting as a SAML2 identity provider, common at
// universities that started with the CAS protocol. The official image has
// no SAML module, so the war is built from the CAS overlay template
// (assets/services/cas) with the saml-idp, JSON service registry and JSON
// user modules. Users and service providers are JSON files on the volume,
// service providers fetch-by-URL metadata. Served over HTTPS at
// cas.caddy.<zone>/cas through the frontdoor. See docs/services/cas.md.
//
// There is no admin UI: service-cas-admin adds users and service
// providers. The SAML keys are generated on the first start and stay on
// the volume.
func init() {
	const (
		name    = "cas"
		version = "8.0.7" // follows CAS_VERSION in the Containerfile
	)

	// The entity ID and every endpoint are built from the public host name,
	// which is per-VM.
	hostname := ""
	if n, err := net.Current(); err == nil {
		hostname = service.Service{Name: name}.CaddyDNS(n)
	}

	service.Register(service.Service{
		Name:         name,
		HostOctet:    110,
		Image:        "localhost/mpd-cas:" + version,
		BuildContext: "cas",
		Revision:     "1",
		Port:         8080,
		TLS:          true,
		Volume:       "mpd-svc-cas",
		VolumePath:   "/data",
		RunArgs: []string{
			"-e", "MPD_HOSTNAME=" + hostname,
			// CAS fetches the metadata of mpd sites, which have
			// mpd-signed certificates. Public anchor only.
			"-v", vm.TrustStorePath + ":/etc/mpd-ca.crt:ro",
			"-e", "JAVA_OPTS=-Xmx1g",
		},
	})
}
