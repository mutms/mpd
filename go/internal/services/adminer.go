package services

import (
	"fmt"
	"net/url"

	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/service"
)

// adminer — database administration web UI. Built from Debian, not
// pulled: the upstream Alpine image's libpq on musl cannot resolve the
// multi-label hostnames mpd publishes ("could not translate host name").
func init() {
	service.Register(service.Service{
		Name:         "adminer",
		HostOctet:    102,
		Image:        "localhost/mpd-adminer:6.3.4", // tag follows ADMINER_VERSION in the Containerfile
		BuildContext: "adminer",
		Revision:     "10",
		Port:         8080,
		LinkFn:       adminerProjectLinks,
	})
}

// adminerProjectLinks builds a prefilled Adminer link for a project's
// database. Adminer takes the driver as the parameter name: postgres is
// `?pgsql=<host>`, MySQL and MariaDB are `?server=<host>`.
func adminerProjectLinks(s service.Service, n net.Net, info service.ProjectInfo) []service.Link {
	if info.DBHost == "" {
		return nil
	}
	driver := "server"
	if info.DBEngine == "postgres" {
		driver = "pgsql"
	}
	q := url.Values{}
	q.Set(driver, info.DBHost)
	q.Set("username", info.DBUser)
	if info.DBName != "" {
		q.Set("db", info.DBName)
	}
	return []service.Link{{
		Label: "Adminer",
		URL:   fmt.Sprintf("http://%s:%d/?%s", s.DNS(n), s.Port, q.Encode()),
	}}
}
