package services

import (
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
	"github.com/mutms/mpd/go/internal/vm"
)

// shibboleth — a Shibboleth IdP, the SAML identity provider of most
// universities and research federations. Built from the InCommon/Internet2
// image (assets/services/shibboleth) with a test configuration: no LDAP,
// passwords in an htpasswd file and attributes in a JSON file on the
// volume, service providers as metadata files in /data/sp, every attribute
// released to every service provider. Served over HTTPS at
// shibboleth.caddy.<zone> through the frontdoor. See
// docs/services/shibboleth.md.
//
// There is no admin UI: service-shibboleth-admin adds users and service
// providers. The keys are generated on the first start and stay on the
// volume.
func init() {
	const (
		name    = "shibboleth"
		version = "5.3.0" // follows the image tag in the Containerfile
	)

	// The entity ID and every endpoint are built from the public host name,
	// which is per-VM.
	hostname := ""
	if n, err := net.Current(); err == nil {
		hostname = service.Service{Name: name}.CaddyDNS(n)
	}

	service.Register(service.Service{
		Name:         name,
		HostOctet:    108,
		Image:        "localhost/mpd-shibboleth:" + version,
		BuildContext: "shibboleth",
		Revision:     "1",
		Port:         8080,
		TLS:          true,
		Volume:       "mpd-svc-shibboleth",
		VolumePath:   "/data",
		RunArgs: []string{
			"-e", "MPD_HOSTNAME=" + hostname,
			// The IdP fetches the metadata of mpd sites, which have
			// mpd-signed certificates. Public anchor only.
			"-v", vm.TrustStorePath + ":/etc/mpd-ca.crt:ro",
			// The image asks for 3 GB, a test IdP needs far less.
			"-e", "JAVA_OPTS=-Xmx768m",
		},
	})
}
