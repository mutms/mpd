package services

import (
	"github.com/mutms/mpd/go/internal/db"
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
)

// authentik — a test identity provider (SAML/OIDC) with a complete admin UI,
// open source (MIT core). The upstream image in its "allinone" mode, which
// runs the server and the worker in one container; its database
// svc_authentik in the shared mpd PostgreSQL server, media on a volume.
// Served over HTTPS at authentik.caddy.<zone> through the frontdoor. See
// docs/services/authentik.md.
//
// The first admin is akadmin, its password comes from
// MPD_AUTHENTIK_ADMIN_PASSWORD (default "Password1!") and its API token
// from MPD_AUTHENTIK_API_TOKEN, used by service-authentik-admin and by tests. The
// secret key and the database credentials are fixed dev values, not secrets.
func init() {
	const (
		name      = "authentik"
		image     = "ghcr.io/goauthentik/server:2026.11.1"
		dbEngine  = "postgres"
		dbVersion = "17"
	)
	dbName := service.Service{Name: name}.DBName()

	// authentik refuses to start without the URL the browser uses, it builds
	// SAML endpoints and the issuer from it. It is per-VM, so derive the
	// zone from this host.
	baseURL := "https://authentik.caddy."
	dbHost := ""
	if n, err := net.Current(); err == nil {
		baseURL += n.Zone()
		dbHost = n.DB(db.ShortName(dbEngine, dbVersion))
	}

	adminPassword := envDefault("MPD_AUTHENTIK_ADMIN_PASSWORD", "Password1!")
	apiToken := envDefault("MPD_AUTHENTIK_API_TOKEN", "mpd-authentik-api-token")

	authentikEnv := []string{
		"-e", "AUTHENTIK_POSTGRESQL__HOST=" + dbHost,
		"-e", "AUTHENTIK_POSTGRESQL__NAME=" + dbName,
		"-e", "AUTHENTIK_POSTGRESQL__USER=" + dbName,
		"-e", "AUTHENTIK_POSTGRESQL__PASSWORD=" + dbName,
		"-e", "AUTHENTIK_WEB__BASE_URL=" + baseURL,
		"-e", "AUTHENTIK_SECRET_KEY=mpd-authentik-test-only-secret-key-not-for-production",
		"-e", "AUTHENTIK_BOOTSTRAP_PASSWORD=" + adminPassword,
		"-e", "AUTHENTIK_BOOTSTRAP_TOKEN=" + apiToken,
		"-e", "AUTHENTIK_BOOTSTRAP_EMAIL=akadmin@example.com",
		"-e", "AUTHENTIK_ERROR_REPORTING__ENABLED=false",
		"-e", "AUTHENTIK_DISABLE_UPDATE_CHECK=true",
		"-e", "AUTHENTIK_DISABLE_STARTUP_ANALYTICS=true",
		// TMPDIR is /dev/shm in the image, upstream compose gives it 512 MB.
		"--shm-size=512m",
	}

	service.Register(service.Service{
		Name:       name,
		HostOctet:  107,
		Image:      image,
		Revision:   "1",
		Port:       9000,
		TLS:        true,
		DB:         dbEngine + ":" + dbVersion,
		Volume:     "mpd-svc-authentik",
		VolumePath: "/data",
		RunArgs:    authentikEnv,
		Args:       []string{"allinone"},
	})
}
