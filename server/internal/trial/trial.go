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
	"slices"
	"strings"
	"sync"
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
	return Policy{
		DefaultDays:  14,
		MinDays:      10,
		MaxDays:      15,
		GraceDays:    3,
		ExpiringDays: 3,
		MaxStudents:  150,
		MaxBranches:  1,
		MaxDesktops:  2,
		MaxMobiles:   3,
		StorageGB:    2,
		Watermark:    true,
	}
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
	ErrMissingScheduleAt  = errors.New("purge schedule timestamp missing")
)

func (p Policy) ValidateDays(d int) error {
	minD := p.MinDays
	maxD := p.MaxDays
	if minD <= 0 || maxD < minD {
		return fmt.Errorf("%w: invalid policy bounds [%d,%d]", ErrDaysOutOfRange, minD, maxD)
	}
	if d < minD || d > maxD {
		return fmt.Errorf("%w: %d not in [%d,%d]", ErrDaysOutOfRange, d, minD, maxD)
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
	mu               sync.RWMutex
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
	return &Trial{
		ID:          strings.TrimSpace(id),
		TenantID:    strings.TrimSpace(tenant),
		Policy:      p,
		AppliedKeys: make(map[string]struct{}),
	}
}

func (t *Trial) ensureMapsLocked() {
	if t.AppliedKeys == nil {
		t.AppliedKeys = make(map[string]struct{})
	}
}

// begin runs the checks common to every mutation while holding t.mu.Lock().
// replay is true when the key already succeeded, in which case the caller must return nil immediately.
func (t *Trial) beginLocked(key, actor, reason string) (replay bool, err error) {
	t.ensureMapsLocked()
	k := strings.TrimSpace(key)
	if k == "" {
		return false, ErrKeyRequired
	}
	if _, ok := t.AppliedKeys[k]; ok {
		return true, nil
	}
	if strings.TrimSpace(actor) == "" {
		return false, ErrActorRequired
	}
	if strings.TrimSpace(reason) == "" {
		return false, ErrReasonRequired
	}
	if t.Forced == Purged {
		return false, ErrTerminal
	}
	return false, nil
}

// commit records the key and the event; call only after all validation passed under t.mu.Lock().
func (t *Trial) commitLocked(now time.Time, key, actor, action, reason string, from, to State) {
	t.ensureMapsLocked()
	k := strings.TrimSpace(key)
	t.AppliedKeys[k] = struct{}{}
	t.Events = append(t.Events, Event{
		At:             now.UTC(),
		Actor:          strings.TrimSpace(actor),
		Action:         action,
		Reason:         strings.TrimSpace(reason),
		IdempotencyKey: k,
		From:           from,
		To:             to,
	})
}

func (t *Trial) graceEndLocked() time.Time {
	return t.EndsAt.AddDate(0, 0, t.Policy.GraceDays)
}

func (t *Trial) stateLocked(now time.Time) State {
	if t.Forced != "" {
		return t.Forced
	}
	if t.StartedAt.IsZero() {
		return Invited
	}
	if t.PausedAt != nil {
		return Paused
	}
	expDays := t.Policy.ExpiringDays
	if expDays < 0 {
		expDays = 0
	}
	switch {
	case now.Before(t.EndsAt.AddDate(0, 0, -expDays)):
		return Active
	case now.Before(t.EndsAt):
		return Expiring
	case now.Before(t.graceEndLocked()):
		return Grace
	default:
		return Locked
	}
}

// State derives the current state from time and overrides.
func (t *Trial) State(now time.Time) State {
	t.mu.RLock()
	defer t.mu.RUnlock()
	return t.stateLocked(now)
}

// EventHistory returns a defensive copy of recorded lifecycle events.
func (t *Trial) EventHistory() []Event {
	t.mu.RLock()
	defer t.mu.RUnlock()
	return slices.Clone(t.Events)
}

func bad(action string, s State) error {
	return fmt.Errorf("%w: %s from %s", ErrBadTransition, action, s)
}

func isOneOf(s State, set ...State) bool {
	return slices.Contains(set, s)
}

// DaysLeft returns whole days remaining (0 when past end).
func (t *Trial) DaysLeft(now time.Time) int {
	t.mu.RLock()
	defer t.mu.RUnlock()

	ref := now
	if t.PausedAt != nil {
		ref = *t.PausedAt
	}
	d := t.EndsAt.Sub(ref)
	if d <= 0 {
		return 0
	}
	return int((d + 24*time.Hour - 1) / (24 * time.Hour))
}

// Start begins the clock. days must be inside the policy range.
func (t *Trial) Start(now time.Time, key, actor, reason string, days int) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.stateLocked(now); s != Invited {
		return bad("start", s)
	}
	if err := t.Policy.validateGrace(); err != nil {
		return err
	}
	if err := t.Policy.ValidateDays(days); err != nil {
		return err
	}

	start := now.UTC()
	t.StartedAt = start
	t.EndsAt = start.AddDate(0, 0, days)
	t.commitLocked(start, key, actor, "start", reason, Invited, Active)
	return nil
}

// Extend adds 1..60 days and reopens access from Expiring, Grace or Locked.
func (t *Trial) Extend(now time.Time, key, actor, reason string, days int) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.stateLocked(now)
	if !isOneOf(from, Active, Expiring, Grace, Locked) {
		return bad("extend", from)
	}
	if days < 1 || days > 60 {
		return fmt.Errorf("%w: extension must be 1..60 days", ErrDaysOutOfRange)
	}

	base := t.EndsAt
	if now.After(base) {
		base = now.UTC()
	}
	t.EndsAt = base.AddDate(0, 0, days)
	t.Forced = ""
	to := t.stateLocked(now)
	t.commitLocked(now, key, actor, "extend", reason, from, to)
	return nil
}

// Pause freezes the clock (e.g. school closure).
func (t *Trial) Pause(now time.Time, key, actor, reason string) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.stateLocked(now)
	if !isOneOf(from, Active, Expiring) {
		return bad("pause", from)
	}
	paused := now.UTC()
	t.PausedAt = &paused
	t.commitLocked(now, key, actor, "pause", reason, from, Paused)
	return nil
}

// Resume restarts a paused clock; paused time is not charged to the school.
func (t *Trial) Resume(now time.Time, key, actor, reason string) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.stateLocked(now); s != Paused {
		return bad("resume", s)
	}
	if t.PausedAt != nil {
		delta := now.Sub(*t.PausedAt)
		if delta > 0 {
			t.EndsAt = t.EndsAt.Add(delta)
		}
		t.PausedAt = nil
	}
	to := t.stateLocked(now)
	t.commitLocked(now, key, actor, "resume", reason, Paused, to)
	return nil
}

// End locks the trial immediately (read-only, export allowed).
func (t *Trial) End(now time.Time, key, actor, reason string) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.stateLocked(now)
	if !isOneOf(from, Active, Expiring, Paused, Grace) {
		return bad("end", from)
	}
	t.PausedAt = nil
	t.Forced = Locked
	t.commitLocked(now, key, actor, "end", reason, from, Locked)
	return nil
}

// Revoke is an abuse/security action. Only Restore leaves it.
func (t *Trial) Revoke(now time.Time, key, actor, reason string) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.stateLocked(now)
	if isOneOf(from, Revoked, PurgeScheduled, Purged) {
		return bad("revoke", from)
	}
	t.PausedAt = nil
	t.Forced = Revoked
	t.commitLocked(now, key, actor, "revoke", reason, from, Revoked)
	return nil
}

// Restore lifts a lock or revocation and gives a fresh window of days.
func (t *Trial) Restore(now time.Time, key, actor, reason string, days int) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	from := t.stateLocked(now)
	if !isOneOf(from, Locked, Revoked) {
		return bad("restore", from)
	}
	if err := t.Policy.validateGrace(); err != nil {
		return err
	}
	if err := t.Policy.ValidateDays(days); err != nil {
		return err
	}

	start := now.UTC()
	if t.StartedAt.IsZero() {
		t.StartedAt = start
	}
	t.Forced = ""
	t.PausedAt = nil
	t.PurgeScheduledAt = nil
	t.EndsAt = start.AddDate(0, 0, days)
	to := t.stateLocked(now)
	t.commitLocked(now, key, actor, "restore", reason, from, to)
	return nil
}

// Convert moves to paid: all data, devices and settings stay; entitlements change elsewhere.
func (t *Trial) Convert(now time.Time, key, actor, plan string) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, plan); replay || err != nil {
		return err
	}
	from := t.stateLocked(now)
	if !isOneOf(from, Active, Expiring, Paused, Grace, Locked) {
		return bad("convert", from)
	}
	t.PausedAt = nil
	t.Forced = Converted
	t.commitLocked(now, key, actor, "convert", plan, from, Converted)
	return nil
}

// SchedulePurge is allowed only from Locked and only after an export was offered.
func (t *Trial) SchedulePurge(now time.Time, key, actor, reason string, exportOffered bool) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.stateLocked(now); s != Locked {
		return bad("schedule purge", s)
	}
	if !exportOffered {
		return ErrExportRequired
	}
	sched := now.UTC()
	t.Forced = PurgeScheduled
	t.PurgeScheduledAt = &sched
	t.commitLocked(now, key, actor, "schedule_purge", reason, Locked, PurgeScheduled)
	return nil
}

// CancelPurge returns a scheduled purge to Locked.
func (t *Trial) CancelPurge(now time.Time, key, actor, reason string) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.stateLocked(now); s != PurgeScheduled {
		return bad("cancel purge", s)
	}
	t.Forced = Locked
	t.PurgeScheduledAt = nil
	t.commitLocked(now, key, actor, "cancel_purge", reason, PurgeScheduled, Locked)
	return nil
}

// Purge is allowed only from PurgeScheduled once the caller-supplied retention wait has
// elapsed since scheduling. The caller deletes the data; this only authorises it.
func (t *Trial) Purge(now time.Time, key, actor, reason string, retention time.Duration) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if replay, err := t.beginLocked(key, actor, reason); replay || err != nil {
		return err
	}
	if s := t.stateLocked(now); s != PurgeScheduled {
		return bad("purge", s)
	}
	if retention <= 0 {
		return ErrRetentionRequired
	}
	if t.PurgeScheduledAt == nil {
		return ErrMissingScheduleAt
	}
	if now.Before(t.PurgeScheduledAt.Add(retention)) {
		return ErrRetentionNotPassed
	}
	t.Forced = Purged
	t.commitLocked(now, key, actor, "purge", reason, PurgeScheduled, Purged)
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
