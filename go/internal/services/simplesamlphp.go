package services

import (
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
	"github.com/mutms/mpd/go/internal/vm"
)

// simplesamlphp — a SimpleSAMLphp IdP, the PHP identity provider many schools
// and smaller federations run. Built from the release tarball on the
// official PHP Apache image (assets/services/simplesamlphp) with a test
// configuration close to the upstream examples: users and their attributes
// in a JSON file on the volume, service providers as metadata files in
// /data/sp, urn:oid attribute names. Served over HTTPS at
// simplesamlphp.caddy.<zone> through the frontdoor. See
// docs/services/simplesamlphp.md.
//
// The admin pages at /simplesaml/admin take the password from
// MPD_SIMPLESAMLPHP_ADMIN_PASSWORD, default "Password1!". Users and service
// providers come from service-simplesamlphp-admin.
func init() {
	const (
		name    = "simplesamlphp"
		version = "2.5.6" // follows SSP_VERSION in the Containerfile
	)

	// The entity ID and every endpoint are built from the public host name,
	// which is per-VM.
	hostname := ""
	if n, err := net.Current(); err == nil {
		hostname = service.Service{Name: name}.CaddyDNS(n)
	}

	service.Register(service.Service{
		Name:         name,
		HostOctet:    109,
		Image:        "localhost/mpd-simplesamlphp:" + version,
		BuildContext: "simplesamlphp",
		Revision:     "1",
		Port:         80,
		TLS:          true,
		Volume:       "mpd-svc-simplesamlphp",
		VolumePath:   "/data",
		RunArgs: []string{
			"-e", "MPD_HOSTNAME=" + hostname,
			// The IdP fetches the metadata of mpd sites, which have
			// mpd-signed certificates. Public anchor only.
			"-v", vm.TrustStorePath + ":/etc/mpd-ca.crt:ro",
			"-e", "MPD_SIMPLESAMLPHP_ADMIN_PASSWORD=" + envDefault("MPD_SIMPLESAMLPHP_ADMIN_PASSWORD", "Password1!"),
		},
	})
}
