package vm

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"os"

	"github.com/mutms/mpd/go/internal/exec"
	"github.com/mutms/mpd/go/internal/ui"
)

// A managed VM (an Apple container run by mpd-virt) sends all its traffic
// through mpd-virt's gateway container over wg0; see docs/networking.md.
// mpd-virt writes GWConfigPath before running vm-setup, and its presence is
// what makes the VM managed. A sandbox has no such file and no wg0.
const (
	GWConfigPath = "/etc/mpd/gw.json"

	wgInterface = "wg0"
	wgKeyPath   = "/etc/wireguard/mpd.key"
	wgConfPath  = "/etc/wireguard/wg0.conf"
	fwdSysctl   = "/etc/sysctl.d/99-mpd-forwarding.conf"

	// The gateway's fixed addresses: its WireGuard endpoint on mpdnet and
	// its end of the tunnel, which also serves DNS.
	gwEndpoint = "10.161.254.1:51820"
	gwTunnelIP = "10.162.0.1"
)

const fwdSysctlBody = `net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 0
net.ipv6.conf.default.forwarding = 0
`

// GWConfig is what mpd-virt tells the VM about its gateway.
type GWConfig struct {
	PublicKey string `json:"public_key"`
}

// ReadGWConfig reads GWConfigPath; ok is false when the VM is not managed.
func ReadGWConfig() (cfg GWConfig, ok bool, err error) {
	b, err := os.ReadFile(GWConfigPath)
	if os.IsNotExist(err) {
		return GWConfig{}, false, nil
	}
	if err != nil {
		return GWConfig{}, false, err
	}
	if err := json.Unmarshal(b, &cfg); err != nil {
		return GWConfig{}, false, fmt.Errorf("%s: %w", GWConfigPath, err)
	}
	if k, err := base64.StdEncoding.DecodeString(cfg.PublicKey); err != nil || len(k) != 32 {
		return GWConfig{}, false, fmt.Errorf("%s: public_key is not a WireGuard key", GWConfigPath)
	}
	return cfg, true, nil
}

// wgConfBody renders wg0.conf, with the private key left as %s for the
// script that reads it from the root-only key file. AllowedIPs 0.0.0.0/0
// makes wg-quick route everything into the tunnel while the VM's own
// subnets (its link's, the bridge) stay direct, so ssh from the Mac and the
// containers keep working. PostUp points the resolver at the gateway: the
// runtime's own resolver does not serve the internal network.
func wgConfBody(octet int, gw GWConfig) string {
	return fmt.Sprintf(`[Interface]
Address = 10.162.0.%d/24
PrivateKey = %%s
PostUp = echo nameserver %s > /etc/resolv.conf

[Peer]
PublicKey = %s
Endpoint = %s
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
`, octet, gwTunnelIP, gw.PublicKey, gwEndpoint)
}

// EnsureWireGuard turns on forwarding and, on a managed VM, brings up wg0
// to the gateway: the key is generated once, the config rewritten and the
// tunnel restarted only when it changes, and wg0 enabled at boot.
func EnsureWireGuard(ctx context.Context, out io.Writer, octet int) error {
	ui.Step(out, "Gateway tunnel (%s)", wgInterface)

	// Packets arriving on wg0 for 10.163.<NNN>.x must be forwarded to the
	// bridge. IPv6 forwarding stays off: the firewall seals IPv4 subnets
	// only, and no container network has IPv6.
	if _, err := WriteRootOwnedFile(ctx, fwdSysctl, fwdSysctlBody); err != nil {
		return err
	}
	if code, err := exec.Run(ctx, exec.Cmd{Name: "bash", Args: []string{"-c",
		"sudo sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=0 net.ipv6.conf.default.forwarding=0",
	}}); err != nil || code != 0 {
		return fmt.Errorf("enabling IPv4 forwarding failed")
	}

	gw, managed, err := ReadGWConfig()
	if err != nil {
		return err
	}
	if !managed {
		ui.OK(out, "no %s: sandbox VM, no gateway tunnel", GWConfigPath)
		return nil
	}

	unit := "wg-quick@" + wgInterface
	script := fmt.Sprintf(`set -e
sudo install -d -m 700 /etc/wireguard
# /etc/wireguard is root-only, so a plain test -f always says "missing".
sudo test -s %[1]s || { umask 077; wg genkey | sudo tee %[1]s >/dev/null && sudo chmod 600 %[1]s; }
conf=$(printf '%[3]s' "$(sudo cat %[1]s)")
if [ "$conf" != "$(sudo cat %[2]s 2>/dev/null)" ]; then
  printf '%%s\n' "$conf" | sudo tee %[2]s >/dev/null
  sudo chmod 600 %[2]s
  sudo systemctl enable %[4]s >/dev/null 2>&1 || true
  sudo systemctl restart %[4]s
fi
sudo systemctl enable %[4]s >/dev/null 2>&1 || true
sudo systemctl start %[4]s
`, wgKeyPath, wgConfPath, wgConfBody(octet, gw), unit)
	if code, err := exec.Run(ctx, exec.Cmd{Name: "bash", Args: []string{"-c", script}}); err != nil || code != 0 {
		return fmt.Errorf("bringing up %s failed — check `journalctl -u %s`", wgInterface, unit)
	}

	ui.OK(out, "%s up: 10.162.0.%d → gateway %s, all traffic through the tunnel", wgInterface, octet, gwEndpoint)
	return nil
}
