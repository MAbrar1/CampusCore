package trial

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"time"
)

var (
	ErrTrialNotFound    = errors.New("no trial exists for this tenant")
	ErrActorUnknown     = errors.New("actor is not a provisioned platform operator")
	ErrConcurrentChange = errors.New("trial changed while this action was prepared")
	ErrUnknownAction    = errors.New("unknown trial action")
	ErrIdempotencyKey   = errors.New("idempotency key must be 16..128 characters")
)

// Clock is the only source of time in this package, so tests can move a trial to any
// point in its lifecycle without sleeping and every decision uses one reading.
type Clock interface{ Now() time.Time }

type systemClock struct{}

func (systemClock) Now() time.Time { return time.Now() }

// EventRecord is one persisted lifecycle event, exactly as the audit trail reads it.
type EventRecord struct {
	At             time.Time
	Actor          string
	Action         string
	Reason         string
	IdempotencyKey string
	Days           int
	From           State
	To             State
}

// Record is a trial plus the version it was read at and its full event history.
type Record struct {
	Trial   *Trial
	Version int64
	Events  []EventRecord
}

// Store persists trials and their events. Every Commit either lands the state change and
// exactly one event or changes nothing; a repeated key returns the original outcome.
type Store interface {
	Load(ctx context.Context, tenantID string) (Record, error)
	// Replay reports the outcome of a key that already succeeded, so a retry returns the
	// original result instead of being judged against the state it produced.
	Replay(ctx context.Context, tenantID, key string, now time.Time) (Summary, bool, error)
	Commit(ctx context.Context, t *Trial, before, after Snapshot, ev EventRecord, now time.Time) (Summary, bool, error)
}

// Snapshot is the small, non-repeating shape stored in before_json/after_json so replaying
// a key can return the original outcome without nesting the event history.
type Snapshot struct {
	State            State      `json:"state"`
	StartedAt        *time.Time `json:"startsAt,omitempty"`
	EndsAt           *time.Time `json:"endsAt,omitempty"`
	PausedAt         *time.Time `json:"pausedAt,omitempty"`
	PurgeScheduledAt *time.Time `json:"purgeScheduledAt,omitempty"`
	Version          int64      `json:"version"`
}

// EventView is the JSON shape of one audit trail row.
type EventView struct {
	At     time.Time `json:"at"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Reason string    `json:"reason"`
	From   State     `json:"from"`
	To     State     `json:"to"`
}

// Summary is the OpenAPI TrialSummary (state, endsAt, graceDays, version) plus the context
// the console screen shows.
type Summary struct {
	TrialID          string      `json:"trialId"`
	TenantID         string      `json:"tenantId"`
	State            State       `json:"state"`
	Mode             Mode        `json:"mode"`
	EndsAt           time.Time   `json:"endsAt"`
	GraceDays        int         `json:"graceDays"`
	DaysLeft         int         `json:"daysLeft"`
	Version          int64       `json:"version"`
	StartedAt        *time.Time  `json:"startsAt,omitempty"`
	PausedAt         *time.Time  `json:"pausedAt,omitempty"`
	GraceEndsAt      *time.Time  `json:"graceEndsAt,omitempty"`
	PurgeScheduledAt *time.Time  `json:"purgeScheduledAt,omitempty"`
	Policy           Policy      `json:"policy"`
	Actions          []string    `json:"actions"`
	Events           []EventView `json:"events"`
}

// Change is one requested transition from the console.
type Change struct {
	TenantID      string
	Action        string
	Reason        string
	Key           string
	Actor         string
	Days          int
	ExportOffered bool
	Retention     time.Duration
}

// EntitlementPublisher publishes the snapshot that a trial grant implies. It is an
// interface here so this package does not depend on the entitlement package; a failure is
// logged, never allowed to undo a committed trial.
type EntitlementPublisher interface {
	PublishForTrial(ctx context.Context, tenantID string, days int, policy Policy) error
}

// Service applies the state machine to persisted trials.
type Service struct {
	store        Store
	clock        Clock
	Entitlements EntitlementPublisher
	Logger       *slog.Logger
}

func NewService(store Store, clock Clock) (*Service, error) {
	if store == nil {
		return nil, fmt.Errorf("trial: a store is required")
	}
	if clock == nil {
		clock = systemClock{}
	}
	return &Service{store: store, clock: clock}, nil
}

func (s *Service) Now() time.Time { return s.clock.Now().UTC() }

// Get returns the current trial, or ErrTrialNotFound when none was provisioned.
func (s *Service) Get(ctx context.Context, tenantID string) (Summary, error) {
	rec, err := s.store.Load(ctx, strings.TrimSpace(tenantID))
	if err != nil {
		return Summary{}, err
	}
	return summarize(rec.Trial, rec.Version, rec.Events, s.Now()), nil
}

// Change validates and applies one transition. It returns replayed=true when the key was
// already used, in which case the original outcome is returned and nothing is written.
func (s *Service) Change(ctx context.Context, c Change) (Summary, bool, error) {
	key := strings.TrimSpace(c.Key)
	if len(key) < 16 || len(key) > 128 {
		return Summary{}, false, ErrIdempotencyKey
	}
	now := s.Now()

	if sum, ok, err := s.store.Replay(ctx, strings.TrimSpace(c.TenantID), key, now); err != nil {
		return Summary{}, false, err
	} else if ok {
		return sum, true, nil
	}

	rec, err := s.store.Load(ctx, strings.TrimSpace(c.TenantID))
	if errors.Is(err, ErrTrialNotFound) {
		// A tenant with no trial row starts from Invited; the store creates the row in the
		// same transaction as the event.
		rec = Record{Trial: New(newID(), c.TenantID, DefaultPolicy()), Version: 0}
	} else if err != nil {
		return Summary{}, false, err
	}

	before := SnapshotOf(rec.Trial, rec.Version, rec.Trial.State(now))
	if err := apply(rec.Trial, now, c); err != nil {
		return Summary{}, false, err
	}
	after := SnapshotOf(rec.Trial, rec.Version+1, rec.Trial.State(now))

	ev := EventRecord{
		At:             now,
		Actor:          strings.TrimSpace(c.Actor),
		Action:         storedAction(c.Action),
		Reason:         strings.TrimSpace(c.Reason),
		IdempotencyKey: key,
		Days:           c.Days,
		From:           before.State,
		To:             after.State,
	}
	sum, replayed, err := s.store.Commit(ctx, rec.Trial, before, after, ev, now)
	if err != nil {
		return Summary{}, false, err
	}
	if !replayed && s.Entitlements != nil && grantsEntitlements(c.Action) {
		if perr := s.Entitlements.PublishForTrial(ctx, strings.TrimSpace(c.TenantID), c.Days, rec.Trial.Policy); perr != nil {
			s.logger().Warn("trial entitlement snapshot not published",
				"error", perr, "tenant_id", strings.TrimSpace(c.TenantID))
		}
	}
	return sum, replayed, nil
}

// grantsEntitlements reports the actions that (re)open a trial window and therefore must
// produce a matching entitlement snapshot.
func grantsEntitlements(action string) bool {
	switch strings.TrimSpace(action) {
	case "start", "restore":
		return true
	default:
		return false
	}
}

func (s *Service) logger() *slog.Logger {
	if s.Logger != nil {
		return s.Logger
	}
	return slog.Default()
}

func apply(t *Trial, now time.Time, c Change) error {
	switch strings.TrimSpace(c.Action) {
	case "start":
		return t.Start(now, c.Key, c.Actor, c.Reason, c.Days)
	case "extend":
		return t.Extend(now, c.Key, c.Actor, c.Reason, c.Days)
	case "pause":
		return t.Pause(now, c.Key, c.Actor, c.Reason)
	case "resume":
		return t.Resume(now, c.Key, c.Actor, c.Reason)
	case "end":
		return t.End(now, c.Key, c.Actor, c.Reason)
	case "revoke":
		return t.Revoke(now, c.Key, c.Actor, c.Reason)
	case "restore":
		return t.Restore(now, c.Key, c.Actor, c.Reason, c.Days)
	case "convert":
		// The conversion plan is not a separate field in the contract; the reason carries
		// the commercial detail and is recorded with the event.
		return t.Convert(now, c.Key, c.Actor, c.Reason)
	case "schedule_purge":
		return t.SchedulePurge(now, c.Key, c.Actor, c.Reason, c.ExportOffered)
	case "cancel_purge":
		return t.CancelPurge(now, c.Key, c.Actor, c.Reason)
	case "purge":
		return t.Purge(now, c.Key, c.Actor, c.Reason, c.Retention)
	default:
		return fmt.Errorf("%w: %q", ErrUnknownAction, c.Action)
	}
}

// storedAction maps the API action to the value the platform.trial_events check allows.
// "end" is recorded as "lock" and "cancel_purge" as "restore"; the before/after snapshots
// keep the precise transition.
func storedAction(action string) string {
	switch strings.TrimSpace(action) {
	case "end":
		return "lock"
	case "cancel_purge":
		return "restore"
	default:
		return strings.TrimSpace(action)
	}
}

// Actions lists what the screen may offer next. The state machine still decides; this only
// avoids presenting impossible buttons.
func Actions(s State) []string {
	switch s {
	case Invited:
		return []string{"start", "revoke"}
	case Active, Expiring:
		return []string{"extend", "pause", "end", "revoke", "convert"}
	case Paused:
		return []string{"resume", "end", "revoke", "convert"}
	case Grace, Locked:
		return []string{"extend", "restore", "revoke", "convert", "schedule_purge"}
	case Revoked:
		return []string{"restore"}
	case PurgeScheduled:
		return []string{"cancel_purge", "purge"}
	default: // converted, purged
		return []string{}
	}
}

// SnapshotOf captures the persisted part of a trial at one instant.
func SnapshotOf(t *Trial, version int64, state State) Snapshot {
	snap := Snapshot{State: state, Version: version}
	if !t.StartedAt.IsZero() {
		v := t.StartedAt.UTC()
		snap.StartedAt = &v
	}
	if !t.EndsAt.IsZero() {
		v := t.EndsAt.UTC()
		snap.EndsAt = &v
	}
	if t.PausedAt != nil {
		v := t.PausedAt.UTC()
		snap.PausedAt = &v
	}
	if t.PurgeScheduledAt != nil {
		v := t.PurgeScheduledAt.UTC()
		snap.PurgeScheduledAt = &v
	}
	return snap
}

func summarize(t *Trial, version int64, events []EventRecord, now time.Time) Summary {
	state := t.State(now)
	ends := t.EndsAt.UTC()
	sum := Summary{
		TrialID:   t.ID,
		TenantID:  t.TenantID,
		State:     state,
		Mode:      ModeFor(state),
		EndsAt:    ends,
		GraceDays: t.Policy.GraceDays,
		DaysLeft:  t.DaysLeft(now),
		Version:   version,
		Policy:    t.Policy,
		Actions:   Actions(state),
		Events:    eventViews(events),
	}
	if !t.StartedAt.IsZero() {
		started := t.StartedAt.UTC()
		sum.StartedAt = &started
	}
	if t.PausedAt != nil {
		paused := t.PausedAt.UTC()
		sum.PausedAt = &paused
	}
	if !ends.IsZero() && state != Converted {
		grace := ends.AddDate(0, 0, t.Policy.GraceDays)
		sum.GraceEndsAt = &grace
	}
	if t.PurgeScheduledAt != nil {
		sched := t.PurgeScheduledAt.UTC()
		sum.PurgeScheduledAt = &sched
	}
	return sum
}

func summarizeFromSnapshot(t *Trial, snap Snapshot, events []EventRecord, now time.Time) Summary {
	sum := summarize(t, snap.Version, events, now)
	sum.State = snap.State
	sum.Mode = ModeFor(snap.State)
	sum.EndsAt = time.Time{}
	sum.StartedAt = snap.StartedAt
	sum.PausedAt = snap.PausedAt
	sum.PurgeScheduledAt = snap.PurgeScheduledAt
	sum.GraceEndsAt = nil
	sum.DaysLeft = 0
	if snap.EndsAt != nil {
		sum.EndsAt = snap.EndsAt.UTC()
		sum.DaysLeft = daysLeft(*snap.EndsAt, snap.PausedAt, now)
		if snap.State != Converted {
			grace := snap.EndsAt.AddDate(0, 0, t.Policy.GraceDays)
			sum.GraceEndsAt = &grace
		}
	}
	sum.Actions = Actions(snap.State)
	return sum
}

func daysLeft(ends time.Time, pausedAt *time.Time, now time.Time) int {
	ref := now
	if pausedAt != nil {
		ref = *pausedAt
	}
	d := ends.Sub(ref)
	if d <= 0 {
		return 0
	}
	return int((d + 24*time.Hour - 1) / (24 * time.Hour))
}

func eventViews(events []EventRecord) []EventView {
	out := make([]EventView, 0, len(events))
	for _, e := range events {
		out = append(out, EventView{
			At: e.At.UTC(), Actor: e.Actor, Action: e.Action,
			Reason: e.Reason, From: e.From, To: e.To,
		})
	}
	return out
}

func newID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "00000000-0000-4000-8000-000000000000"
	}
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}
