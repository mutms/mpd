package vm

import (
	"strings"
	"testing"
)

func TestCronServiceBody(t *testing.T) {
	body := CronServiceBody()
	for _, want := range []string{
		"Type=oneshot",
		"KillMode=process",
		"ExecStart=/bin/bash /opt/mpd/assets/vm/cron/mpd-cron.sh",
	} {
		if !strings.Contains(body, want) {
			t.Errorf("service body missing %q", want)
		}
	}
}

func TestCronTimerBody(t *testing.T) {
	body := CronTimerBody()
	for _, want := range []string{
		"OnCalendar=*-*-* *:*:00",
		"WantedBy=timers.target",
	} {
		if !strings.Contains(body, want) {
			t.Errorf("timer body missing %q", want)
		}
	}
}
