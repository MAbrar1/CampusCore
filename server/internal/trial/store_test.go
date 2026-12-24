package trial

import (
	"context"
	"errors"
	"testing"
	"time"
)

const (
	testTenant = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
	testAdmin  = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
	keyStart   = "key-start-000000000001"
	keyExtend  = "key-extend-00000000002"
	keyPause   = "key-pause-000000000003"
	keyResume  = "key-resume-00000000004"
	keyEnd     = "key-end-0000000000005"
	keyPurge   = "key-purge-000000000006"
	keyCancel  = "key-cancel-00000000007"
	keyPurgeGo = "key-purge-go-000000008"
)

type fixedClock struct{ at time.Time }

func (c *fixedClock) Now() time.Time { return c.at }

func newTestService(t *testing.T) (*Service, *MemoryStore, *fixedClock) {
	t.Helper()
	store := NewMemoryStore()
	store.AllowActor(testAdmin)
	clock := &fixedClock{at: time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)}
	svc, err := NewService(store, clock)
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	return svc, store, clock
}

func start(t *testing.T, svc *Service, key string, days int) Summary {
	t.Helper()
	sum, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "start", Reason: "trial granted", Key: key,
		Actor: testAdmin, Days: days,
	})
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	return sum
}

type recordingPublisher struct {
	calls []string
	days  int
	err   error
}

func (p *recordingPublisher) PublishForTrial(_ context.Context, tenantID string, days int, _ Policy) error {
	p.calls = append(p.calls, tenantID)
	p.days = days
	return p.err
}

func TestStartAndRestorePublishTheTrialEntitlement(t *testing.T) {
	svc, _, _ := newTestService(t)
	pub := &recordingPublisher{}
	svc.Entitlements = pub

	start(t, svc, keyStart, 14)
	if len(pub.calls) != 1 || pub.calls[0] != testTenant || pub.days != 14 {
		t.Fatalf("start publish: %+v days=%d", pub.calls, pub.days)
	}

	// Pause must not republish: only opening a window does.
	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "pause", Reason: "closure", Key: keyPause, Actor: testAdmin,
	}); err != nil {
		t.Fatalf("pause: %v", err)
	}
	if len(pub.calls) != 1 {
		t.Fatalf("pause republished: %+v", pub.calls)
	}
}

func TestEntitlementFailureDoesNotUndoTrial(t *testing.T) {
	svc, _, _ := newTestService(t)
	svc.Entitlements = &recordingPublisher{err: ErrBadTransition}

	sum := start(t, svc, keyStart, 14)
	if sum.State != Active || sum.Version != 1 {
		t.Fatalf("trial must stay committed: %+v", sum)
	}
	stored, err := svc.Get(context.Background(), testTenant)
	if err != nil || stored.State != Active {
		t.Fatalf("stored: %+v %v", stored, err)
	}
}

func TestStartCreatesTrialWithPolicyDays(t *testing.T) {
	svc, _, _ := newTestService(t)
	sum := start(t, svc, keyStart, 14)

	if sum.State != Active || sum.Version != 1 || sum.DaysLeft != 14 {
		t.Fatalf("summary: %+v", sum)
	}
	if sum.GraceDays != 3 || sum.Mode != ReadWrite || len(sum.Events) != 1 {
		t.Fatalf("summary: %+v", sum)
	}
	if sum.EndsAt.Sub(sum.StartedAt.UTC()) != 14*24*time.Hour {
		t.Fatalf("end: %v start: %v", sum.EndsAt, sum.StartedAt)
	}
	if sum.TrialID == "" || len(sum.Actions) == 0 {
		t.Fatalf("summary: %+v", sum)
	}
}

func TestReplayingAKeyReturnsTheOriginalOutcome(t *testing.T) {
	svc, _, clock := newTestService(t)
	first := start(t, svc, keyStart, 14)

	// The trial moves on: an extension and a later clock reading.
	clock.at = clock.at.Add(48 * time.Hour)
	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "extend", Reason: "extended", Key: keyExtend,
		Actor: testAdmin, Days: 5,
	}); err != nil {
		t.Fatalf("extend: %v", err)
	}

	replayClock := &fixedClock{at: clock.at}
	replaySvc, err := NewService(mustStore(t, svc), replayClock)
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	got, replayed, err := replaySvc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "start", Reason: "trial granted", Key: keyStart,
		Actor: testAdmin, Days: 14,
	})
	if err != nil {
		t.Fatalf("replay: %v", err)
	}
	if !replayed {
		t.Fatal("a repeated key must report replay")
	}
	if got.State != first.State || !got.EndsAt.Equal(first.EndsAt) || got.Version != 1 {
		t.Fatalf("replay must return the original outcome: got %+v want %+v", got, first)
	}
}

// mustStore exposes the store of a service for the replay test without widening the API.
func mustStore(t *testing.T, svc *Service) Store {
	t.Helper()
	s, ok := svc.store.(*MemoryStore)
	if !ok {
		t.Fatalf("unexpected store %T", svc.store)
	}
	return s
}

func TestInvalidTransitionIsRejected(t *testing.T) {
	svc, _, _ := newTestService(t)

	_, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "extend", Reason: "too early", Key: keyExtend,
		Actor: testAdmin, Days: 5,
	})
	if !errors.Is(err, ErrBadTransition) {
		t.Fatalf("extend before start: %v", err)
	}

	start(t, svc, keyStart, 14)
	// Pause is only legal while the clock is running, and pausing twice is invalid.
	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "pause", Reason: "closure", Key: keyPause, Actor: testAdmin,
	}); err != nil {
		t.Fatalf("pause: %v", err)
	}
	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "pause", Reason: "closure again", Key: keyCancel, Actor: testAdmin,
	}); !errors.Is(err, ErrBadTransition) {
		t.Fatalf("second pause: %v", err)
	}
}

func TestPauseFreezesTheCountdownAndResumeDoesNotCharge(t *testing.T) {
	svc, _, clock := newTestService(t)
	start(t, svc, keyStart, 14)

	clock.at = clock.at.Add(4 * 24 * time.Hour)
	paused, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "pause", Reason: "school closure", Key: keyPause, Actor: testAdmin,
	})
	if err != nil {
		t.Fatalf("pause: %v", err)
	}
	if paused.State != Paused || paused.DaysLeft != 10 || paused.PausedAt == nil {
		t.Fatalf("paused: %+v", paused)
	}

	// Ten days of closure must not be charged to the school.
	clock.at = clock.at.Add(10 * 24 * time.Hour)
	stillPaused, err := svc.Get(context.Background(), testTenant)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if stillPaused.DaysLeft != 10 {
		t.Fatalf("paused countdown moved: %d", stillPaused.DaysLeft)
	}

	resumed, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "resume", Reason: "school reopened", Key: keyResume, Actor: testAdmin,
	})
	if err != nil {
		t.Fatalf("resume: %v", err)
	}
	if resumed.State != Active || resumed.DaysLeft != 10 || resumed.PausedAt != nil {
		t.Fatalf("resumed: %+v", resumed)
	}
}

func TestEndThenExtendReopensAndClockDerivesGraceAndLock(t *testing.T) {
	svc, _, clock := newTestService(t)
	start(t, svc, keyStart, 14)

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "end", Reason: "ended early", Key: keyEnd, Actor: testAdmin,
	}); err != nil {
		t.Fatalf("end: %v", err)
	}
	locked, err := svc.Get(context.Background(), testTenant)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if locked.State != Locked || locked.Mode != ReadOnly {
		t.Fatalf("after end: %+v", locked)
	}

	reopened, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "extend", Reason: "reopened", Key: keyExtend,
		Actor: testAdmin, Days: 3,
	})
	if err != nil {
		t.Fatalf("extend: %v", err)
	}
	if reopened.State != Active {
		t.Fatalf("after extend: %+v", reopened)
	}

	// Time alone reaches grace and then lock; no scheduled job is needed to read it.
	clock.at = reopened.EndsAt.Add(24 * time.Hour)
	if got, _ := svc.Get(context.Background(), testTenant); got.State != Grace || got.Mode != ReadOnly {
		t.Fatalf("grace: %+v", got)
	}
	clock.at = reopened.EndsAt.Add(5 * 24 * time.Hour)
	lockedAgain, _ := svc.Get(context.Background(), testTenant)
	if lockedAgain.State != Locked || !ExportAllowed(lockedAgain.State) {
		t.Fatalf("locked: %+v", lockedAgain)
	}
}

func TestPurgeNeedsExportRetentionAndCancelRestoresAccess(t *testing.T) {
	svc, _, clock := newTestService(t)
	start(t, svc, keyStart, 14)
	clock.at = clock.at.Add(30 * 24 * time.Hour) // well past grace

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "schedule_purge", Reason: "trial over", Key: keyPurge,
		Actor: testAdmin, ExportOffered: false,
	}); !errors.Is(err, ErrExportRequired) {
		t.Fatalf("schedule without export: %v", err)
	}

	scheduled, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "schedule_purge", Reason: "trial over", Key: keyPurge,
		Actor: testAdmin, ExportOffered: true,
	})
	if err != nil {
		t.Fatalf("schedule: %v", err)
	}
	if scheduled.State != PurgeScheduled || scheduled.PurgeScheduledAt == nil {
		t.Fatalf("scheduled: %+v", scheduled)
	}

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "purge", Reason: "purge now", Key: keyPurgeGo,
		Actor: testAdmin, Retention: 7 * 24 * time.Hour,
	}); !errors.Is(err, ErrRetentionNotPassed) {
		t.Fatalf("purge before retention: %v", err)
	}

	cancelled, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "cancel_purge", Reason: "school paid", Key: keyCancel, Actor: testAdmin,
	})
	if err != nil {
		t.Fatalf("cancel: %v", err)
	}
	if cancelled.State != Locked || cancelled.PurgeScheduledAt != nil {
		t.Fatalf("cancelled: %+v", cancelled)
	}
}

func TestPurgeAfterRetentionIsTerminal(t *testing.T) {
	svc, _, clock := newTestService(t)
	start(t, svc, keyStart, 14)
	clock.at = clock.at.Add(30 * 24 * time.Hour)

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "schedule_purge", Reason: "trial over", Key: keyPurge,
		Actor: testAdmin, ExportOffered: true,
	}); err != nil {
		t.Fatalf("schedule: %v", err)
	}
	clock.at = clock.at.Add(8 * 24 * time.Hour)

	purged, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "purge", Reason: "retention elapsed", Key: keyPurgeGo,
		Actor: testAdmin, Retention: 7 * 24 * time.Hour,
	})
	if err != nil {
		t.Fatalf("purge: %v", err)
	}
	if purged.State != Purged || purged.Mode != NoAccess || ExportAllowed(purged.State) {
		t.Fatalf("purged: %+v", purged)
	}

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "revoke", Reason: "late", Key: keyEnd, Actor: testAdmin,
	}); !errors.Is(err, ErrTerminal) {
		t.Fatalf("revoke after purge: %v", err)
	}
}

func TestKeyAndActorRules(t *testing.T) {
	svc, _, _ := newTestService(t)

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "start", Reason: "granted", Key: "short", Actor: testAdmin, Days: 14,
	}); !errors.Is(err, ErrIdempotencyKey) {
		t.Fatalf("short key: %v", err)
	}

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "start", Reason: "granted", Key: keyStart,
		Actor: "unprovisioned-operator", Days: 14,
	}); !errors.Is(err, ErrActorUnknown) {
		t.Fatalf("unknown actor: %v", err)
	}

	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "resume", Reason: "nothing to resume", Key: keyEnd, Actor: testAdmin,
	}); !errors.Is(err, ErrBadTransition) {
		t.Fatalf("resume from invited: %v", err)
	}
}

func TestUnknownActionAndMissingTrial(t *testing.T) {
	svc, _, _ := newTestService(t)

	if _, err := svc.Get(context.Background(), testTenant); !errors.Is(err, ErrTrialNotFound) {
		t.Fatalf("get missing: %v", err)
	}
	if _, _, err := svc.Change(context.Background(), Change{
		TenantID: testTenant, Action: "explode", Reason: "nope", Key: keyStart, Actor: testAdmin,
	}); !errors.Is(err, ErrUnknownAction) {
		t.Fatalf("unknown action: %v", err)
	}
}

func TestConcurrentWriteIsRejectedNotSilentlyMerged(t *testing.T) {
	svc, store, _ := newTestService(t)
	start(t, svc, keyStart, 14)

	rec, err := store.Load(context.Background(), testTenant)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	// Another operator applied a change after this snapshot was read.
	before := SnapshotOf(rec.Trial, rec.Version, Active)
	if err := rec.Trial.Extend(time.Now().UTC(), keyExtend, testAdmin, "elsewhere", 2); err != nil {
		t.Fatalf("extend: %v", err)
	}
	after := SnapshotOf(rec.Trial, rec.Version+1, Active)
	if _, _, err := store.Commit(context.Background(), rec.Trial, before, after, EventRecord{
		At: time.Now().UTC(), Actor: testAdmin, Action: "extend", Reason: "elsewhere",
		IdempotencyKey: keyExtend,
	}, time.Now().UTC()); err != nil {
		t.Fatalf("first commit: %v", err)
	}

	stale := SnapshotOf(rec.Trial, rec.Version, Active)
	_, _, err = store.Commit(context.Background(), rec.Trial, stale, SnapshotOf(rec.Trial, rec.Version+1, Active), EventRecord{
		At: time.Now().UTC(), Actor: testAdmin, Action: "extend", Reason: "stale",
		IdempotencyKey: keyPause,
	}, time.Now().UTC())
	if !errors.Is(err, ErrConcurrentChange) {
		t.Fatalf("stale commit: %v", err)
	}
}
