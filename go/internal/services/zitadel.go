package services

import (
	"github.com/mutms/mpd/go/internal/db"
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
)

// zitadel — a test identity provider (SAML/OIDC), Go and container-native.
// Its database svc_zitadel lives in the shared mpd PostgreSQL server, like
// a project database. Served over HTTPS at zitadel.caddy.<zone>; the
// frontdoor reaches it over h2c because zitadel's gRPC needs HTTP/2. See
// docs/services/zitadel.md.
//
// This is a test IdP: the master key and the database credentials (the
// database name, as for projects) are fixed dev values (not secrets). The first admin password comes from
// MPD_ZITADEL_ADMIN_PASSWORD (default "Password1!", which meets zitadel's
// complexity policy). zitadel derives the admin login name from the
// external domain: service-zitadel-admin@zitadel.<ExternalDomain>, e.g.
// service-zitadel-admin@zitadel.zitadel.caddy.<zone>.
func init() {
	const (
		name      = "zitadel"
		image     = "ghcr.io/zitadel/zitadel:v4.23.2"
		dbEngine  = "postgres"
		dbVersion = "17"
		masterKey = "MpdZitadelDevMasterKey0123456789" // exactly 32 chars
	)
	dbName := service.Service{Name: name}.DBName()

	// zitadel must know its external URL at start. It is per-VM, so derive
	// the zone from this host; on a non-mpd host this stays empty and the
	// service simply cannot start, which is correct.
	externalDomain := "zitadel.caddy."
	dbHost := ""
	if n, err := net.Current(); err == nil {
		externalDomain = "zitadel.caddy." + n.Zone()
		dbHost = n.DB(db.ShortName(dbEngine, dbVersion))
	}

	adminPassword := envDefault("MPD_ZITADEL_ADMIN_PASSWORD", "Password1!")

	// zitadel must trust the mpd CA to fetch a project's SP metadata over
	// https://<project>.<zone> (SAML app import by URL). The VM host's CA
	// bundle carries the mpd anchor; mount it in and point Go's TLS at it
	// via SSL_CERT_FILE. Public anchor only — the CA key never enters.
	caTrust := []string{
		"-v", "/etc/ssl/certs/ca-certificates.crt:/etc/ssl/certs/mpd-ca-bundle.crt:ro",
		"-e", "SSL_CERT_FILE=/etc/ssl/certs/mpd-ca-bundle.crt",
	}

	zitadelEnv := []string{
		"-e", "ZITADEL_PORT=8080",
		"-e", "ZITADEL_EXTERNALDOMAIN=" + externalDomain,
		"-e", "ZITADEL_EXTERNALPORT=443",
		"-e", "ZITADEL_EXTERNALSECURE=true",
		"-e", "ZITADEL_TLS_ENABLED=false",
		// Embedded login (v1); no separate login-UI container, so the
		// frontdoor needs no path split.
		"-e", "ZITADEL_DEFAULTINSTANCE_FEATURES_LOGINV2_REQUIRED=false",
		"-e", "ZITADEL_DATABASE_POSTGRES_HOST=" + dbHost,
		"-e", "ZITADEL_DATABASE_POSTGRES_PORT=5432",
		"-e", "ZITADEL_DATABASE_POSTGRES_DATABASE=" + dbName,
		"-e", "ZITADEL_DATABASE_POSTGRES_USER_USERNAME=" + dbName,
		"-e", "ZITADEL_DATABASE_POSTGRES_USER_PASSWORD=" + dbName,
		"-e", "ZITADEL_DATABASE_POSTGRES_USER_SSLMODE=disable",
		// The database and user exist already, the admin is the same
		// user, so zitadel creates nothing outside its own database.
		"-e", "ZITADEL_DATABASE_POSTGRES_ADMIN_USERNAME=" + dbName,
		"-e", "ZITADEL_DATABASE_POSTGRES_ADMIN_PASSWORD=" + dbName,
		"-e", "ZITADEL_DATABASE_POSTGRES_ADMIN_SSLMODE=disable",
		"-e", "ZITADEL_FIRSTINSTANCE_ORG_HUMAN_PASSWORD=" + adminPassword,
		"-e", "ZITADEL_FIRSTINSTANCE_ORG_HUMAN_PASSWORDCHANGEREQUIRED=false",
		// A machine user with a token written to a volume, so service-zitadel-admin
		// can drive the API without a click in the console. First init only,
		// an instance created before this existed keeps using a stored token.
		"-e", "ZITADEL_FIRSTINSTANCE_ORG_MACHINE_MACHINE_USERNAME=mpd-admin",
		"-e", "ZITADEL_FIRSTINSTANCE_ORG_MACHINE_MACHINE_NAME=mpd-admin",
		"-e", "ZITADEL_FIRSTINSTANCE_ORG_MACHINE_PAT_EXPIRATIONDATE=2100-01-01T00:00:00Z",
		"-e", "ZITADEL_FIRSTINSTANCE_PATPATH=/pat/zitadel.pat",
	}

	service.Register(service.Service{
		Name:         name,
		HostOctet:    104,
		Image:        image,
		Revision:     "7",
		Port:         8080,
		TLS:          true,
		FrontdoorH2C: true,
		DB:           dbEngine + ":" + dbVersion,
		Volume:       "mpd-svc-zitadel-pat",
		VolumePath:   "/pat",
		// /pat is not in the image, zitadel runs as non-root and must
		// write the first-init token there.
		VolumeChown: true,
		Args:        []string{"start-from-init", "--masterkey", masterKey, "--tlsMode", "external"},
		RunArgs:     concat(zitadelEnv, caTrust),
	})
}
