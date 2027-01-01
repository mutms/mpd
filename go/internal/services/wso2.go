package services

import (
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
	"github.com/mutms/mpd/go/internal/vm"
)

// wso2 — WSO2 Identity Server, the open source identity server of many
// enterprises and governments, for SAML tests. The official image with its
// H2 databases and keystores on the volume and a signing key of its own
// (assets/services/wso2). Served over HTTPS at wso2.caddy.<zone> through
// the frontdoor; the console is at /console, admin / MPD_WSO2_ADMIN_PASSWORD
// (default Password1!). service-wso2-admin adds users and service
// providers over the REST API. See docs/services/wso2.md.
func init() {
	const (
		name    = "wso2"
		version = "7.3.0" // follows the image tag in the Containerfile
	)

	// The entity ID and every endpoint are built from the public host name,
	// which is per-VM.
	hostname := ""
	if n, err := net.Current(); err == nil {
		hostname = service.Service{Name: name}.CaddyDNS(n)
	}

	service.Register(service.Service{
		Name:         name,
		HostOctet:    112,
		Image:        "localhost/mpd-wso2:" + version,
		BuildContext: "wso2",
		Revision:     "1",
		Port:         9763,
		TLS:          true,
		Volume:       "mpd-svc-wso2",
		VolumePath:   "/data",
		VolumeChown:  true,
		RunArgs: []string{
			"-e", "MPD_HOSTNAME=" + hostname,
			"-e", "MPD_WSO2_ADMIN_PASSWORD=" + envDefault("MPD_WSO2_ADMIN_PASSWORD", "Password1!"),
			// WSO2 fetches the metadata of mpd sites, which have
			// mpd-signed certificates. Public anchor only.
			"-v", vm.TrustStorePath + ":/etc/mpd-ca.crt:ro",
		},
	})
}
