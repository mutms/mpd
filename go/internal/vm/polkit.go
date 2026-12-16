package vm

import (
	"context"
	"fmt"
	"io"
	"strconv"

	"github.com/mutms/mpd/go/internal/ui"
)

const inhibitRulePath = "/etc/polkit-1/rules.d/50-mpd-inhibit.rules"

// inhibitRuleBody lets the dev user take logind's inhibitors (sleep, idle,
// shutdown) without authenticating. Tools such as Junie take a sleep
// inhibitor for each task; over ssh polkit wants an admin password for it,
// and pkttyagent prompts on the tool's own terminal — a password the dev
// user does not have — until it fails 25 s later.
func inhibitRuleBody(user string) string {
	return fmt.Sprintf(`// Managed by mpd vm-setup: the dev user may hold login1 inhibitors
// without a password prompt (see go/internal/vm/polkit.go).
polkit.addRule(function (action, subject) {
    if (action.id.indexOf("org.freedesktop.login1.inhibit-") === 0 && subject.user === %s) {
        return polkit.Result.YES;
    }
});
`, strconv.Quote(user))
}

// AllowInhibitors installs the polkit rule; polkitd picks it up at once.
func AllowInhibitors(ctx context.Context, out io.Writer, user string) error {
	changed, err := WriteRootOwnedFile(ctx, inhibitRulePath, inhibitRuleBody(user))
	if err != nil {
		return err
	}
	if changed {
		ui.OK(out, "%s may hold sleep/idle inhibitors without a password (%s).", user, inhibitRulePath)
	}
	return nil
}
