package vm

import (
	"context"
	"fmt"
	"os"
	"path/filepath"

	"github.com/mutms/mpd/go/internal/exec"
)

// CronTimerName is the user timer that runs the project-type cron hooks
// every minute.
const CronTimerName = "mpd-cron.timer"

// cronServiceName is the unit the timer starts.
const cronServiceName = "mpd-cron.service"

// CronServiceBody renders the oneshot unit run by the timer.
//
// KillMode=process: the dispatcher starts each project's run in the
// background and exits; the default control-group kill would stop them
// when the oneshot finishes. A slow project must not delay the others.
func CronServiceBody() string {
	return `[Unit]
Description=mpd per-minute project cron

[Service]
Type=oneshot
KillMode=process
ExecStart=/bin/bash /opt/mpd/assets/vm/cron/mpd-cron.sh`
}

// CronTimerBody renders the per-minute timer. AccuracySec keeps the run
// close to the minute instead of systemd's default one-minute slack.
func CronTimerBody() string {
	return `[Unit]
Description=mpd per-minute project cron

[Timer]
OnCalendar=*-*-* *:*:00
AccuracySec=5s

[Install]
WantedBy=timers.target`
}

// InstallCronTimer writes, enables and starts the timer. Idempotent.
// Always on: the dispatcher does nothing for projects that do not opt in.
func InstallCronTimer(ctx context.Context) error {
	unitDir := filepath.Join(Home(), ".config", "systemd", "user")
	if err := os.MkdirAll(unitDir, 0o755); err != nil {
		return err
	}
	for name, body := range map[string]string{
		cronServiceName: CronServiceBody(),
		CronTimerName:   CronTimerBody(),
	} {
		if err := os.WriteFile(filepath.Join(unitDir, name), []byte(body), 0o644); err != nil {
			return err
		}
	}
	for _, args := range [][]string{
		{"--user", "daemon-reload"},
		{"--user", "enable", "--now", CronTimerName},
	} {
		if code, err := exec.Run(ctx, exec.Cmd{Name: "systemctl", Args: args}); err != nil || code != 0 {
			return fmt.Errorf("systemctl %v failed.", args)
		}
	}
	return nil
}
