// Package trial implements the free-trial lifecycle controlled by the Super Admin.
//
// Canonical states: invited, active, expiring, paused, grace, locked, revoked, converted,
// purge_scheduled, purged. Active/expiring/grace/locked derive from time; Super Admin
// actions force the others. Every mutating method needs an idempotency key, an actor and
// a reason, and records exactly one Event. Replaying a key that already succeeded returns
// nil and changes nothing. Data is never deleted silently: Purge needs a prior
// SchedulePurge, an export offer and a caller-supplied retention wait.
package trial

import (
	"errors"
	"fmt"
	"time"
)

type State string

const (
	Invited        State = "invited"
	Active         State = "active"
	Expiring       State = "expiring"
	Paused         State = "paused"
	Grace          State = "grace"
	Locked         State = "locked"
	Revoked        State = "revoked"
	Converted      State = "converted"
	PurgeScheduled State = "purge_scheduled"
	Purged         State = "purged"
)

// Policy bounds are set by the platform; Super Admin picks a value inside them per invite.
type Policy struct {
	DefaultDays   int // recommended 14
	MinDays       int // 10
	MaxDays       int // 15
	GraceDays     int // recommended 3, range 0..7
	ExpiringDays  int // banner turns amber when this many days remain (3)
	MaxStudents   int
	MaxBranches   int
	MaxDesktops   int
	MaxMobiles    int
	StorageGB     int
	MessagingOn   bool
	LivePayments  bool
	Watermark     bool
	CostCeilingPK int // currency minor units, 0 = unset
}

func DefaultPolicy() Policy {
	return Policy{DefaultDays: 14, MinDays: 10, MaxDays: 15, GraceDays: 3, ExpiringDays: 3,
		MaxStudents: 150, MaxBranches: 1, MaxDesktops: 2, MaxMobiles: 3, StorageGB: 2, Watermark: true}
}

var (
	ErrDaysOutOfRange     = errors.New("trial length outside policy range")
	ErrGraceOutOfRange    = errors.New("grace days outside 0..7")
	ErrReasonRequired     = errors.New("a reason is required for this action")
	ErrActorRequired      = errors.New("an actor is required for this action")
	ErrKeyRequired        = errors.New("an idempotency key is required for this action")
	ErrBadTransition      = errors.New("transition not allowed from current state")
	ErrTerminal           = errors.New("trial data purged; cannot change")
	ErrExportRequired     = errors.New("export must be offered before purge is scheduled")
	ErrRetentionRequired  = errors.New("a positive retention wait is required")
	ErrRetentionNotPassed = errors.New("retention wait has not elapsed")
)

func (p Policy) ValidateDays(d int) error {
	if d < p.MinDays || d > p.MaxDays {
		return fmt.Errorf("%w: %d not in [%d,%d]", ErrDaysOutOfRange, d, p.MinDays, p.MaxDays)
	}
	return nil
}

func (p Policy) validateGrace() error {
	if p.GraceDays < 0 || p.GraceDays > 7 {
		return fmt.Errorf("%w: %d", ErrGraceOutOfRange, p.GraceDays)
	}
	return nil
}

type Event struct {
	At             time.Time
	Actor          string // "system" or super admin id
	Action         string
	Reason         string
	IdempotencyKey string
	From           State
	To             State
}

type Trial struct {
	ID               string
	TenantID         string
	Policy           Policy
	Forced           State // Locked, Revoked, Converted, PurgeScheduled or Purged; empty = time-derived
	StartedAt        time.Time
	EndsAt           time.Time
	PausedAt         *time.Time
	PurgeScheduledAt *time.Time
	Events           []Event
	AppliedKeys      map[string]struct{} // idempotency keys of successful mutations
}

// New creates a trial in Invited state; Start activates it.
func New(id, tenant string, p Policy) *Trial {
	return &Trial{ID: id, TenantID: tenant, Policy: p, AppliedKeys: map[string]struct{}{}}
}

// begin runs the checks common to every mutation. replay is true when the key already
// succeeded, in which case the caller must return nil immediately.
func (t *Trial) begin(key, actor, reason string) (replay bool, err error) {
	if key == "" {
		return false, ErrKeyRequired
	}
	if _, ok := t.AppliedKeys[key]; ok {
		return true, nil
	}
	if actor == "" {
		return false, ErrActorRequired
	}
	if reason == "" {
		return false, ErrReasonRequired
	}
	if t.Forced == Purged {
		return false, ErrTerminal
	}
	return false, nil
}

// commit records the key and the event; call only after all validation passed.
func (t *Trial) commit(now time.Time, key, actor, action, reason string, from, to State) {
	if t.AppliedKeys == nil {
		t.AppliedKeys = map[string]struct{}{}
	}
	t.AppliedKeys[key] = struct{}{}
	t.Events = append(t.Events, Event{now, actor, action, reason, key, from, to})
}

func (t *Trial) graceEnd() time.Time { return t.EndsAt.AddDate(0, 0, t.Policy.GraceDays) }

// State derives the current state from time and overrides.
func (t *Trial) State(now time.Time) State {
	if t.Forced != "" {
		return t.Forced
	}
	if t.StartedAt.IsZero() {
		return Invited
	}
	if t.PausedAt != nil {
		return Paused
	}
	switch {
	case now.Before(t.EndsAt.AddDate(0, 0, -t.Policy.ExpiringDays)):
		return Active
	case now.Before(t.EndsAt):
		return Expiring
	case now.Before(t.graceEnd()):
		return Grace
	default:
		return Locked
	}
}

func bad(action string, s State) error {
	return fmt.Errorf("%w: %s from %s", ErrBadTransition, action, s)
}

func isOneOf(s State, set ...State) bool {
	for _, x := range set {
		if s == x {
			return true
		}
	}
	return false
}

// DaysLeft returns whole days remaining (0 when past end).
func (t *Trial) DaysLeft(now time.Time) int {
	if t.PausedAt != nil {
		now = *t.PausedAt
	}
	d := t.EndsAt.Sub(now)
	if d <= 0 {
		return 0
	}
	return int((d + 24*time.Hour - 1) / (24 * time.Hour))
}

// Start begins the clock. days must be inside the policy range.
func (t *Trial) Start(now time.Time, key, actor, reason string, days int) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.State(now); s != Invited {
		return bad("start", s)
	}
	if err := t.Policy.validateGrace(); err != nil {
		return err
	}
	if err := t.Policy.ValidateDays(days); err != nil {
		return err
	}
	t.StartedAt = now
	t.EndsAt = now.AddDate(0, 0, days)
	t.commit(now, key, actor, "start", reason, Invited, Active)
	return nil
}

// Extend adds 1..60 days and reopens access from Expiring, Grace or Locked.
func (t *Trial) Extend(now time.Time, key, actor, reason string, days int) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.State(now)
	if !isOneOf(from, Active, Expiring, Grace, Locked) {
		return bad("extend", from)
	}
	if days < 1 || days > 60 {
		return fmt.Errorf("%w: extension must be 1..60 days", ErrDaysOutOfRange)
	}
	base := t.EndsAt
	if now.After(base) { // already expired: extend from now
		base = now
	}
	t.EndsAt = base.AddDate(0, 0, days)
	t.Forced = ""
	t.commit(now, key, actor, "extend", reason, from, t.State(now))
	return nil
}

// Pause freezes the clock (e.g. school closure).
func (t *Trial) Pause(now time.Time, key, actor, reason string) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.State(now)
	if !isOneOf(from, Active, Expiring) {
		return bad("pause", from)
	}
	t.PausedAt = &now
	t.commit(now, key, actor, "pause", reason, from, Paused)
	return nil
}

// Resume restarts a paused clock; paused time is not charged to the school.
func (t *Trial) Resume(now time.Time, key, actor, reason string) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.State(now); s != Paused {
		return bad("resume", s)
	}
	t.EndsAt = t.EndsAt.Add(now.Sub(*t.PausedAt))
	t.PausedAt = nil
	t.commit(now, key, actor, "resume", reason, Paused, t.State(now))
	return nil
}

// End locks the trial immediately (read-only, export allowed).
func (t *Trial) End(now time.Time, key, actor, reason string) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.State(now)
	if !isOneOf(from, Active, Expiring, Paused, Grace) {
		return bad("end", from)
	}
	t.PausedAt = nil
	t.Forced = Locked
	t.commit(now, key, actor, "end", reason, from, Locked)
	return nil
}

// Revoke is an abuse/security action. Only Restore leaves it.
func (t *Trial) Revoke(now time.Time, key, actor, reason string) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.State(now)
	if isOneOf(from, Revoked, PurgeScheduled, Purged) {
		return bad("revoke", from)
	}
	t.PausedAt = nil
	t.Forced = Revoked
	t.commit(now, key, actor, "revoke", reason, from, Revoked)
	return nil
}

// Restore lifts a lock or revocation and gives a fresh window of days.
func (t *Trial) Restore(now time.Time, key, actor, reason string, days int) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.State(now)
	if !isOneOf(from, Locked, Revoked) {
		return bad("restore", from)
	}
	if err := t.Policy.ValidateDays(days); err != nil {
		return err
	}
	if t.StartedAt.IsZero() { // revoked while still invited: clock starts now
		t.StartedAt = now
	}
	t.Forced = ""
	t.PausedAt = nil
	t.EndsAt = now.AddDate(0, 0, days)
	t.commit(now, key, actor, "restore", reason, from, t.State(now))
	return nil
}

// Convert moves to paid: all data, devices and settings stay; entitlements change elsewhere.
func (t *Trial) Convert(now time.Time, key, actor, plan string) error {
	if replay, err := t.begin(key, actor, plan); replay || err != nil {
		return err
	}
	from := t.State(now)
	if !isOneOf(from, Active, Expiring, Paused, Grace, Locked) {
		return bad("convert", from)
	}
	t.PausedAt = nil
	t.Forced = Converted
	t.commit(now, key, actor, "convert", plan, from, Converted)
	return nil
}

// SchedulePurge is allowed only from Locked and only after an export was offered.
func (t *Trial) SchedulePurge(now time.Time, key, actor, reason string, exportOffered bool) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.State(now); s != Locked {
		return bad("schedule purge", s)
	}
	if !exportOffered {
		return ErrExportRequired
	}
	t.Forced = PurgeScheduled
	at := now
	t.PurgeScheduledAt = &at
	t.commit(now, key, actor, "schedule_purge", reason, Locked, PurgeScheduled)
	return nil
}

// CancelPurge returns a scheduled purge to Locked.
func (t *Trial) CancelPurge(now time.Time, key, actor, reason string) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.State(now); s != PurgeScheduled {
		return bad("cancel purge", s)
	}
	t.Forced = Locked
	t.PurgeScheduledAt = nil
	t.commit(now, key, actor, "cancel_purge", reason, PurgeScheduled, Locked)
	return nil
}

// Purge is allowed only from PurgeScheduled once the caller-supplied retention wait has
// elapsed since scheduling. The caller deletes the data; this only authorises it.
func (t *Trial) Purge(now time.Time, key, actor, reason string, retention time.Duration) error {
	if replay, err := t.begin(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.State(now); s != PurgeScheduled {
		return bad("purge", s)
	}
	if retention <= 0 {
		return ErrRetentionRequired
	}
	if now.Before(t.PurgeScheduledAt.Add(retention)) {
		return ErrRetentionNotPassed
	}
	t.Forced = Purged
	t.commit(now, key, actor, "purge", reason, PurgeScheduled, Purged)
	return nil
}

// Mode is what the client may do in this state.
type Mode string

const (
	ReadWrite Mode = "read_write"
	ReadOnly  Mode = "read_only"
	NoAccess  Mode = "no_access"
)

// ModeFor never silently removes access to data: every non-purged restricted state stays
// readable.
func ModeFor(s State) Mode {
	switch s {
	case Invited, Active, Expiring, Paused, Converted:
		return ReadWrite
	case Purged:
		return NoAccess
	default: // Grace, Locked, Revoked, PurgeScheduled
		return ReadOnly
	}
}

// ExportAllowed is true in every state where data still exists.
func ExportAllowed(s State) bool { return s != Purged }
