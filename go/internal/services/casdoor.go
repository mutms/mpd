package services

import (
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
	"github.com/mutms/mpd/go/internal/vm"
)

// casdoor — Casdoor, the open source identity server of the Casbin
// project, for SAML tests. The official image as is, configured through
// environment variables, with its SQLite database on the volume. Served
// over HTTPS at casdoor.caddy.<zone> through the frontdoor; the web UI
// logs in as built-in/admin with MPD_CASDOOR_ADMIN_PASSWORD (default
// Password1!). service-casdoor-admin adds users and service providers over
// the API. See docs/services/casdoor.md.
func init() {
	const name = "casdoor"

	// The entity ID and every endpoint are built from the public origin,
	// which is per-VM.
	origin := ""
	if n, err := net.Current(); err == nil {
		origin = "https://" + service.Service{Name: name}.CaddyDNS(n)
	}

	service.Register(service.Service{
		Name:        name,
		HostOctet:   113,
		Image:       "docker.io/casbin/casdoor:4.39.0",
		Revision:    "1",
		Port:        8000,
		TLS:         true,
		Volume:      "mpd-svc-casdoor",
		VolumePath:  "/data",
		VolumeChown: true,
		RunArgs: []string{
			"-e", "runmode=prod",
			"-e", "driverName=sqlite",
			"-e", "dataSourceName=file:/data/casdoor.db?cache=shared",
			"-e", "dbName=casdoor",
			"-e", "origin=" + origin,
			"-e", "initAdminPassword=" + envDefault("MPD_CASDOOR_ADMIN_PASSWORD", "Password1!"),
			// No LDAP or RADIUS server: LDAP cannot bind port 389 as
			// a non-root user, and neither is used.
			"-e", "ldapServerPort=0",
			"-e", "ldapsServerPort=0",
			"-e", "radiusServerPort=0",
			// Casdoor posts logout requests to mpd sites, which have
			// mpd-signed certificates; Go reads every file there.
			// Public anchor only.
			"-v", vm.TrustStorePath + ":/etc/ssl/certs/mpd-ca.pem:ro",
		},
	})
}
