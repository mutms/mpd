package cli

import (
	"testing"

	"github.com/mutms/mpd/go/internal/net"
)

// Every registered service's .svc name resolves straight to its own
// address, published in advance regardless of install state; a TLS
// service additionally gets a .caddy sibling at the frontdoor (.2).
func TestServiceDNSRecordsTLS(t *testing.T) {
	n, err := net.New(222)
	if err != nil {
		t.Fatalf("net.New: %v", err)
	}

	got := map[string]string{}
	for _, r := range ServiceDNSRecords(n) {
		got[r.Names[0]] = r.IP
	}

	want := map[string]string{
		"zitadel.svc.222.mpd.test":   "10.163.222.104",       // pod, direct
		"zitadel.caddy.222.mpd.test": n.IP(net.HostProjects), // frontdoor (TLS)
		"mailpit.svc.222.mpd.test":   "10.163.222.100",       // pod, direct (SMTP)
		"mailpit.caddy.222.mpd.test": n.IP(net.HostProjects), // frontdoor (TLS)
		"adminer.svc.222.mpd.test":   "10.163.222.102",       // pod, direct
	}
	for name, ip := range want {
		if got[name] != ip {
			t.Errorf("%s = %q, want %q", name, got[name], ip)
		}
	}
	// A plain-HTTP service (adminer) has no frontdoor name.
	if _, ok := got["adminer.caddy.222.mpd.test"]; ok {
		t.Error("plain-HTTP service must not get a .caddy record")
	}
}

// The managed-VM doors resolve to the gateway; a sandbox publishes none.
func TestGatewayDoorRecords(t *testing.T) {
	n, err := net.New(222)
	if err != nil {
		t.Fatalf("net.New: %v", err)
	}
	if got := GatewayDoorRecords(n, false); len(got) != 0 {
		t.Errorf("sandbox got door records: %+v", got)
	}
	got := GatewayDoorRecords(n, true)
	if len(got) != 1 || got[0].IP != "10.163.222.1" ||
		len(got[0].Names) != 2 ||
		got[0].Names[0] != "vscode.vm.222.mpd.test" ||
		got[0].Names[1] != "rdp.vm.222.mpd.test" {
		t.Errorf("managed door records wrong: %+v", got)
	}
}
