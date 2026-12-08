package service

import (
	"context"
	"io"
	"strings"
	"testing"

	"github.com/mutms/mpd/go/internal/exec"
	"github.com/mutms/mpd/go/internal/net"
	"github.com/mutms/mpd/go/internal/podman"
)

// fakePodman records every call; images exist, containers do not,
// everything else succeeds.
func fakePodman() (*podman.Client, *[][]string) {
	var calls [][]string
	c := podman.NewWith(func(ctx context.Context, args []string) (exec.Result, error) {
		calls = append(calls, args)
		if len(args) >= 2 && args[1] == "exists" && args[0] != "image" {
			return exec.Result{Code: 1}, nil
		}
		return exec.Result{Code: 0}, nil
	})
	return c, &calls
}

func TestStartRunArgs(t *testing.T) {
	s := Service{
		Name:        "idp",
		HostOctet:   net.ServiceHostFirst + 1,
		Image:       "idp:latest",
		Revision:    "1",
		Port:        8080,
		Volume:      "mpd-svc-idp-data",
		VolumePath:  "/data",
		VolumeChown: true,
		RunArgs:     []string{"-e", "A=1"},
		Args:        []string{"serve", "--flag"},
	}
	n, err := net.New(150)
	if err != nil {
		t.Fatalf("net.New: %v", err)
	}
	p, calls := fakePodman()

	if err := Start(context.Background(), io.Discard, s, n, p); err != nil {
		t.Fatalf("Start: %v", err)
	}
	var run string
	for _, call := range *calls {
		if call[0] == "run" {
			run = strings.Join(call, " ")
		}
	}
	for _, want := range []string{
		"--name mpd-svc-idp", "--network mpd-internal:ip=" + s.IP(n),
		"-v mpd-svc-idp-data:/data:U",    // a volume missing in the image is handed to the container user
		"A=1", "idp:latest serve --flag", // the command follows the image
	} {
		if !strings.Contains(run, want) {
			t.Errorf("run %q missing %q", run, want)
		}
	}

	s.VolumeChown = false
	if got := s.volumeMount(); got != "mpd-svc-idp-data:/data" {
		t.Errorf("volumeMount = %q", got)
	}
}

func TestDBName(t *testing.T) {
	if got := (Service{Name: "zitadel"}).DBName(); got != "svc_zitadel" {
		t.Errorf("DBName = %q", got)
	}
	if got := (Service{Name: "my-idp"}).DBName(); got != "svc_my_idp" {
		t.Errorf("DBName = %q", got)
	}
}
