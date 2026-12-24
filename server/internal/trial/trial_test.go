package trial

import (
	"errors"
	"fmt"
	"testing"
	"time"
)

var t0 = time.Date(2026, 12, 1, 9, 0, 0, 0, time.UTC)

func day(n int) time.Time { return t0.AddDate(0, 0, n) }

var seq int

// k returns a fresh idempotency key.
func k() string { seq++; return fmt.Sprintf("key-%d", seq) }

func started(t *testing.T, days int) *Trial {
	t.Helper()
	tr := New("t1", "tenant1", DefaultPolicy())
	if err := tr.Start(t0, k(), "sa", "invite accepted", days); err != nil {
		t.Fatal(err)
	}
	return tr
}

// inState builds a trial in the wanted state, at the returned time.
func inState(t *testing.T, want State) (*Trial, time.Time) {
	t.Helper()
	tr := New("t1", "tenant1", DefaultPolicy())
	now := t0
	if want == Invited {
		return tr, now
	}
	if want == Revoked {
		must(t, tr.Revoke(now, k(), "sa", "abuse"))
		return tr, now
	}
	must(t, tr.Start(now, k(), "sa", "go", 14))
	switch want {
	case Active:
	case Expiring:
		now = day(12)
	case Paused:
		now = day(2)
		must(t, tr.Pause(now, k(), "sa", "closed"))
	case Grace:
		now = day(15)
	case Locked:
		now = day(30)
	case Converted:
		now = day(2)
		must(t, tr.Convert(now, k(), "sa", "standard"))
	case PurgeScheduled:
		now = day(30)
		must(t, tr.SchedulePurge(now, k(), "sa", "retention", true))
	case Purged:
		now = day(30)
		must(t, tr.SchedulePurge(now, k(), "sa", "retention", true))
		now = day(60)
		must(t, tr.Purge(now, k(), "sa", "retention over", 24*time.Hour))
	}
	if got := tr.State(now); got != want {
		t.Fatalf("setup: got %s want %s", got, want)
	}
	return tr, now
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

var allStates = []State{Invited, Active, Expiring, Paused, Grace, Locked, Revoked, Converted, PurgeScheduled, Purged}

func TestDaysBoundsEnforced(t *testing.T) {
	for _, d := range []int{9, 16, 0, -1} {
		tr := New("t", "x", DefaultPolicy())
		if err := tr.Start(t0, k(), "sa", "r", d); !errors.Is(err, ErrDaysOutOfRange) {
			t.Errorf("days=%d should be rejected, got %v", d, err)
		}
		if len(tr.Events) != 0 || tr.State(t0) != Invited {
			t.Errorf("failed start must not change anything")
		}
	}
	for _, d := range []int{10, 14, 15} {
		tr := New("t", "x", DefaultPolicy())
		if err := tr.Start(t0, k(), "sa", "r", d); err != nil {
			t.Errorf("days=%d should be accepted: %v", d, err)
		}
	}
}

func TestGraceBoundsEnforced(t *testing.T) {
	for _, g := range []int{-1, 8} {
		p := DefaultPolicy()
		p.GraceDays = g
		if err := New("t", "x", p).Start(t0, k(), "sa", "r", 14); !errors.Is(err, ErrGraceOutOfRange) {
			t.Errorf("grace=%d: %v", g, err)
		}
	}
	for _, g := range []int{0, 3, 7} {
		p := DefaultPolicy()
		p.GraceDays = g
		if err := New("t", "x", p).Start(t0, k(), "sa", "r", 14); err != nil {
			t.Errorf("grace=%d: %v", g, err)
		}
	}
}

func TestLifecycleByTime(t *testing.T) {
	tr := started(t, 14)
	cases := []struct {
		at   time.Time
		want State
		mode Mode
	}{{day(0), Active, ReadWrite}, {day(10), Active, ReadWrite}, {day(11), Expiring, ReadWrite}, {day(13), Expiring, ReadWrite},
		{day(14), Grace, ReadOnly}, {day(16), Grace, ReadOnly}, {day(17), Locked, ReadOnly}, {day(40), Locked, ReadOnly}}
	for _, c := range cases {
		got := tr.State(c.at)
		if got != c.want || ModeFor(got) != c.mode {
			t.Errorf("at %v: got %s/%s want %s/%s", c.at, got, ModeFor(got), c.want, c.mode)
		}
	}
}

func TestModeForEveryState(t *testing.T) {
	want := map[State]Mode{Invited: ReadWrite, Active: ReadWrite, Expiring: ReadWrite, Paused: ReadWrite,
		Converted: ReadWrite, Grace: ReadOnly, Locked: ReadOnly, Revoked: ReadOnly, PurgeScheduled: ReadOnly, Purged: NoAccess}
	for _, s := range allStates {
		if ModeFor(s) != want[s] {
			t.Errorf("%s: got %s want %s", s, ModeFor(s), want[s])
		}
		if ExportAllowed(s) != (s != Purged) {
			t.Errorf("%s: export rule", s)
		}
	}
}

func TestPausedIsARealState(t *testing.T) {
	tr := started(t, 10)
	must(t, tr.Pause(day(4), k(), "sa", "school closed"))
	if tr.State(day(30)) != Paused {
		t.Fatal("State must return paused")
	}
	if d := tr.DaysLeft(day(30)); d != 6 {
		t.Fatalf("days left while paused should stay 6, got %d", d)
	}
	must(t, tr.Resume(day(14), k(), "sa", "reopened"))
	if want := day(20); !tr.EndsAt.Equal(want) {
		t.Fatalf("end should shift by paused time: got %v want %v", tr.EndsAt, want)
	}
	if tr.State(day(14)) != Active {
		t.Fatalf("resumed trial should be active, got %s", tr.State(day(14)))
	}
}

func TestExtend(t *testing.T) {
	tr := started(t, 10)
	if err := tr.Extend(day(2), k(), "sa", "", 3); !errors.Is(err, ErrReasonRequired) {
		t.Fatal("reason must be required")
	}
	for _, d := range []int{0, -1, 61} {
		if err := tr.Extend(day(2), k(), "sa", "r", d); !errors.Is(err, ErrDaysOutOfRange) {
			t.Errorf("extend %d: %v", d, err)
		}
	}
	must(t, tr.Extend(day(20), k(), "sa", "wants more time", 5)) // expired: extends from now
	if s := tr.State(day(22)); s != Active && s != Expiring {
		t.Fatalf("extend after expiry should reopen, got %s", s)
	}
	if got := tr.State(day(26)); got != Grace {
		t.Fatalf("after extended end expect grace, got %s", got)
	}
	must(t, tr.Extend(day(21), k(), "sa", "again", 60))
}

func TestForcedLockThenExtendReopens(t *testing.T) {
	tr, now := inState(t, Active)
	must(t, tr.End(now, k(), "sa", "abuse"))
	must(t, tr.Extend(day(1), k(), "sa", "sorted out", 5))
	if tr.State(day(1)) == Locked {
		t.Fatal("extend must lift a forced lock")
	}
}

func TestMutatorRequirements(t *testing.T) {
	type call func(tr *Trial, now time.Time, key, actor, reason string) error
	calls := map[string]struct {
		state State
		fn    call
	}{
		"start":    {Invited, func(tr *Trial, n time.Time, k, a, r string) error { return tr.Start(n, k, a, r, 14) }},
		"extend":   {Active, func(tr *Trial, n time.Time, k, a, r string) error { return tr.Extend(n, k, a, r, 3) }},
		"pause":    {Active, func(tr *Trial, n time.Time, k, a, r string) error { return tr.Pause(n, k, a, r) }},
		"resume":   {Paused, func(tr *Trial, n time.Time, k, a, r string) error { return tr.Resume(n, k, a, r) }},
		"end":      {Active, func(tr *Trial, n time.Time, k, a, r string) error { return tr.End(n, k, a, r) }},
		"revoke":   {Active, func(tr *Trial, n time.Time, k, a, r string) error { return tr.Revoke(n, k, a, r) }},
		"restore":  {Locked, func(tr *Trial, n time.Time, k, a, r string) error { return tr.Restore(n, k, a, r, 10) }},
		"convert":  {Active, func(tr *Trial, n time.Time, k, a, r string) error { return tr.Convert(n, k, a, r) }},
		"schedule": {Locked, func(tr *Trial, n time.Time, k, a, r string) error { return tr.SchedulePurge(n, k, a, r, true) }},
		"cancel":   {PurgeScheduled, func(tr *Trial, n time.Time, k, a, r string) error { return tr.CancelPurge(n, k, a, r) }},
		"purge": {PurgeScheduled, func(tr *Trial, n time.Time, k, a, r string) error {
			return tr.Purge(n.AddDate(0, 0, 90), k, a, r, time.Hour)
		}},
	}
	for name, c := range calls {
		for _, miss := range []struct {
			key, actor, reason string
			err                error
		}{{"", "sa", "r", ErrKeyRequired}, {"x", "", "r", ErrActorRequired}, {"x", "sa", "", ErrReasonRequired}} {
			tr, now := inState(t, c.state)
			before := len(tr.Events)
			if err := c.fn(tr, now, miss.key, miss.actor, miss.reason); !errors.Is(err, miss.err) {
				t.Errorf("%s: got %v want %v", name, err, miss.err)
			}
			if len(tr.Events) != before {
				t.Errorf("%s: failed call recorded an event", name)
			}
		}
		tr, now := inState(t, c.state)
		before := len(tr.Events)
		must(t, c.fn(tr, now, "good-key", "sa", "because"))
		if len(tr.Events) != before+1 {
			t.Errorf("%s: want exactly one event", name)
		}
		ev := tr.Events[len(tr.Events)-1]
		if ev.Actor != "sa" || ev.Reason != "because" || ev.IdempotencyKey != "good-key" {
			t.Errorf("%s: event incomplete %+v", name, ev)
		}
	}
}

func TestIdempotentReplay(t *testing.T) {
	tr := started(t, 14)
	must(t, tr.Extend(day(1), "same", "sa", "r", 5))
	end := tr.EndsAt
	n := len(tr.Events)
	for i := 0; i < 5; i++ {
		must(t, tr.Extend(day(1), "same", "sa", "r", 5))
	}
	if !tr.EndsAt.Equal(end) || len(tr.Events) != n {
		t.Fatal("replay must not extend again or log again")
	}
	// Replay stays a no-op even when the state has since moved on and the call would fail.
	must(t, tr.Revoke(day(2), "rev", "sa", "abuse"))
	must(t, tr.Extend(day(3), "same", "sa", "r", 5))
	if tr.State(day(3)) != Revoked {
		t.Fatal("replay must not change state")
	}
	// A failed call does not burn its key.
	tr2 := New("t", "x", DefaultPolicy())
	if err := tr2.Start(t0, "kk", "sa", "r", 99); err == nil {
		t.Fatal("want error")
	}
	must(t, tr2.Start(t0, "kk", "sa", "r", 14))
	// Zero-value map is tolerated.
	tr3 := &Trial{Policy: DefaultPolicy()}
	must(t, tr3.Start(t0, "z", "sa", "r", 14))
	must(t, tr3.Start(t0, "z", "sa", "r", 14))
}

// Table of every action against every state: which are legal.
func TestTransitionMatrix(t *testing.T) {
	legal := map[string][]State{
		"start":    {Invited},
		"extend":   {Active, Expiring, Grace, Locked},
		"pause":    {Active, Expiring},
		"resume":   {Paused},
		"end":      {Active, Expiring, Paused, Grace},
		"revoke":   {Invited, Active, Expiring, Paused, Grace, Locked, Converted},
		"restore":  {Locked, Revoked},
		"convert":  {Active, Expiring, Paused, Grace, Locked},
		"schedule": {Locked},
		"cancel":   {PurgeScheduled},
		"purge":    {PurgeScheduled},
	}
	apply := func(tr *Trial, now time.Time, action string) error {
		key := k()
		switch action {
		case "start":
			return tr.Start(now, key, "sa", "r", 14)
		case "extend":
			return tr.Extend(now, key, "sa", "r", 5)
		case "pause":
			return tr.Pause(now, key, "sa", "r")
		case "resume":
			return tr.Resume(now, key, "sa", "r")
		case "end":
			return tr.End(now, key, "sa", "r")
		case "revoke":
			return tr.Revoke(now, key, "sa", "r")
		case "restore":
			return tr.Restore(now, key, "sa", "r", 14)
		case "convert":
			return tr.Convert(now, key, "sa", "plan")
		case "schedule":
			return tr.SchedulePurge(now, key, "sa", "r", true)
		case "cancel":
			return tr.CancelPurge(now, key, "sa", "r")
		default: // purge: retention is long past
			return tr.Purge(now.AddDate(1, 0, 0), key, "sa", "r", time.Hour)
		}
	}
	for action, okStates := range legal {
		for _, s := range allStates {
			tr, now := inState(t, s)
			err := apply(tr, now, action)
			ok := false
			for _, o := range okStates {
				ok = ok || o == s
			}
			switch {
			case ok && err != nil:
				t.Errorf("%s from %s should be legal: %v", action, s, err)
			case !ok && s == Purged && !errors.Is(err, ErrTerminal):
				t.Errorf("%s from purged: want ErrTerminal, got %v", action, err)
			case !ok && s != Purged && !errors.Is(err, ErrBadTransition):
				t.Errorf("%s from %s should be illegal, got %v", action, s, err)
			}
		}
	}
}

func TestRevokeOnlyRestoreLeaves(t *testing.T) {
	tr, now := inState(t, Revoked)
	if err := tr.Extend(now, k(), "sa", "r", 5); !errors.Is(err, ErrBadTransition) {
		t.Fatal("extend must not leave revoked")
	}
	if err := tr.Convert(now, k(), "sa", "p"); !errors.Is(err, ErrBadTransition) {
		t.Fatal("convert must not leave revoked")
	}
	if tr.State(day(500)) != Revoked {
		t.Fatal("revoked is not time-derived")
	}
	must(t, tr.Restore(day(1), k(), "sa", "mistake", 10))
	if tr.State(day(1)) != Active {
		t.Fatalf("restore from revoked while never started should activate, got %s", tr.State(day(1)))
	}
	if err := tr.Restore(day(1), k(), "sa", "r", 9); !errors.Is(err, ErrBadTransition) {
		t.Fatal("restore from active illegal")
	}
}

func TestRestoreValidatesDays(t *testing.T) {
	tr, now := inState(t, Locked)
	if err := tr.Restore(now, k(), "sa", "r", 30); !errors.Is(err, ErrDaysOutOfRange) {
		t.Fatalf("got %v", err)
	}
	must(t, tr.Restore(now, k(), "sa", "r", 10))
	if tr.State(now) != Active {
		t.Fatal("restore must reopen")
	}
}

func TestPurgeFlow(t *testing.T) {
	tr, now := inState(t, Locked)
	if err := tr.SchedulePurge(now, k(), "sa", "r", false); !errors.Is(err, ErrExportRequired) {
		t.Fatalf("export offer required, got %v", err)
	}
	if tr.State(now) != Locked {
		t.Fatal("failed schedule must not change state")
	}
	must(t, tr.SchedulePurge(now, k(), "sa", "r", true))
	if tr.State(now) != PurgeScheduled || ModeFor(PurgeScheduled) != ReadOnly {
		t.Fatal("scheduled purge stays read-only")
	}
	if err := tr.Purge(now.Add(48*time.Hour), k(), "sa", "r", 0); !errors.Is(err, ErrRetentionRequired) {
		t.Fatalf("got %v", err)
	}
	if err := tr.Purge(now.Add(23*time.Hour), k(), "sa", "r", 24*time.Hour); !errors.Is(err, ErrRetentionNotPassed) {
		t.Fatalf("got %v", err)
	}
	must(t, tr.CancelPurge(now.Add(time.Hour), k(), "sa", "customer paid"))
	if tr.State(now) != Locked || tr.PurgeScheduledAt != nil {
		t.Fatal("cancel returns to locked")
	}
	must(t, tr.SchedulePurge(now, k(), "sa", "again", true))
	must(t, tr.Purge(now.Add(24*time.Hour), k(), "sa", "done", 24*time.Hour))
	if tr.State(now) != Purged {
		t.Fatal("want purged")
	}
	if err := tr.Extend(now.AddDate(0, 0, 41), k(), "sa", "x", 3); !errors.Is(err, ErrTerminal) {
		t.Fatal("purged is terminal")
	}
}

func TestPurgeNotFromActive(t *testing.T) {
	tr, now := inState(t, Active)
	if err := tr.SchedulePurge(now, k(), "sa", "r", true); !errors.Is(err, ErrBadTransition) {
		t.Fatal("schedule from active must fail")
	}
}

func TestConvertNeverExpires(t *testing.T) {
	tr, now := inState(t, Converted)
	if tr.State(now.AddDate(0, 0, 400)) != Converted {
		t.Fatal("converted trial never expires")
	}
	if err := tr.Extend(now, k(), "sa", "x", 3); !errors.Is(err, ErrBadTransition) {
		t.Fatal("cannot extend a converted trial")
	}
}

func TestEveryActionIsLogged(t *testing.T) {
	tr := started(t, 14)
	must(t, tr.Extend(day(1), k(), "sa", "r", 2))
	must(t, tr.Pause(day(2), k(), "sa", "r"))
	must(t, tr.Resume(day(3), k(), "sa", "r"))
	must(t, tr.Convert(day(4), k(), "sa", "p"))
	if len(tr.Events) != 5 {
		t.Fatalf("expected 5 events, got %d", len(tr.Events))
	}
	if tr.Events[4].From != Active || tr.Events[4].To != Converted {
		t.Fatalf("bad event %+v", tr.Events[4])
	}
}
