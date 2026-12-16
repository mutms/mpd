package vm

import (
	"strings"
	"testing"
)

func TestInhibitRuleBody(t *testing.T) {
	got := inhibitRuleBody("skodak")
	for _, want := range []string{`subject.user === "skodak"`, `"org.freedesktop.login1.inhibit-"`, "polkit.Result.YES"} {
		if !strings.Contains(got, want) {
			t.Errorf("rule lacks %q:\n%s", want, got)
		}
	}
}
