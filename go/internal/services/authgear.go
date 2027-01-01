package services

import (
	"github.com/mutms/mpd/go/internal/db"
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
)

// authgear — a minimal test SAML identity provider, open source and Go.
// Built from the upstream authgear-server image with a Redis server added
// (assets/services/authgear): one container, its database svc_authgear in
// the shared mpd PostgreSQL server, its configuration files on a volume.
// Served over HTTPS at authgear.caddy.<zone> through the frontdoor. See
// docs/services/authgear.md.
//
// This is a test IdP for the basics: no portal, no images server, no hooks,
// no audit or search databases. service-authgear-admin creates users and SAML
// service providers. The admin API listens on 127.0.0.1 inside the
// container only, without authentication, and the database credentials are
// the database name, as for projects: fixed dev values, not secrets.
func init() {
	const (
		name      = "authgear"
		version   = "2026-12-24.0" // follows AUTHGEAR_VERSION in the Containerfile
		dbEngine  = "postgres"
		dbVersion = "17"
		configDir = "/var/lib/authgear"
	)
	dbName := service.Service{Name: name}.DBName()

	// Authgear builds every SAML and OAuth URL from its public origin. It is
	// per-VM, so derive the zone from this host; on a non-mpd host the
	// database host stays empty and the service cannot start, which is
	// correct.
	origin := "https://authgear.caddy."
	dbHost := ""
	if n, err := net.Current(); err == nil {
		origin += n.Zone()
		dbHost = n.DB(db.ShortName(dbEngine, dbVersion))
	}
	databaseURL := "postgres://" + dbName + ":" + dbName + "@" + dbHost + ":5432/" + dbName + "?sslmode=disable"

	authgearEnv := []string{
		"-e", "MPD_PUBLIC_ORIGIN=" + origin,
		"-e", "CONFIG_SOURCE_TYPE=local_fs",
		"-e", "CONFIG_SOURCE_DIRECTORY=" + configDir,
		"-e", "DATABASE_URL=" + databaseURL,
		"-e", "DATABASE_SCHEMA=public",
		"-e", "REDIS_URL=redis://127.0.0.1:6379/0",
		"-e", "SEARCH_IMPLEMENTATION=none",
		// The frontdoor terminates TLS and forwards over plain HTTP.
		"-e", "TRUST_PROXY=true",
		"-e", "SAML_IDP_ENTITY_ID_TEMPLATE=" + origin,
		// Only the main server is published. The admin API is for
		// service-authgear-admin through `podman exec`, so it needs no token.
		"-e", "MAIN_LISTEN_ADDR=0.0.0.0:3000",
		"-e", "RESOLVER_LISTEN_ADDR=127.0.0.1:3001",
		"-e", "ADMIN_LISTEN_ADDR=127.0.0.1:3002",
		"-e", "MAIN_INTERNAL_LISTEN_ADDR=127.0.0.1:13000",
		"-e", "RESOLVER_INTERNAL_LISTEN_ADDR=127.0.0.1:13001",
		"-e", "ADMIN_INTERNAL_LISTEN_ADDR=127.0.0.1:13002",
		"-e", "ADMIN_API_AUTH=none",
	}

	service.Register(service.Service{
		Name:         name,
		HostOctet:    106,
		Image:        "localhost/mpd-authgear:" + version,
		BuildContext: "authgear",
		Revision:     "1",
		Port:         3000,
		TLS:          true,
		DB:           dbEngine + ":" + dbVersion,
		Volume:       "mpd-svc-authgear",
		VolumePath:   configDir,
		RunArgs:      authgearEnv,
	})
}
