//go:build integration

package trial

import (
	"context"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

type pgClock struct{ at time.Time }

func (c *pgClock) Now() time.Time { return c.at }

func TestPostgresTrialLifecyclePersistsAndReplays(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	clock := &pgClock{at: time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)}
	svc, err := NewService(store, clock)
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	ctx := context.Background()

	if _, err := svc.Get(ctx, tenantID); !errors.Is(err, ErrTrialNotFound) {
		t.Fatalf("unprovisioned tenant: %v", err)
	}

	started, replayed, err := svc.Change(ctx, Change{
		TenantID: tenantID, Action: "start", Reason: "partner trial",
		Key: "pg-start-key-00000000001", Actor: operator, Days: 14,
	})
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	if replayed || started.State != Active || started.Version != 1 || started.DaysLeft != 14 {
		t.Fatalf("started: %+v replay=%v", started, replayed)
	}

	// The same key returns the original outcome after the trial has moved on.
	clock.at = clock.at.Add(48 * time.Hour)
	extended, _, err := svc.Change(ctx, Change{
		TenantID: tenantID, Action: "extend", Reason: "+5 days", Key: "pg-extend-key-000000002",
		Actor: operator, Days: 5,
	})
	if err != nil {
		t.Fatalf("extend: %v", err)
	}
	if extended.Version != 2 || extended.State != Active {
		t.Fatalf("extended: %+v", extended)
	}

	replayedStart, wasReplay, err := svc.Change(ctx, Change{
		TenantID: tenantID, Action: "start", Reason: "partner trial",
		Key: "pg-start-key-00000000001", Actor: operator, Days: 14,
	})
	if err != nil {
		t.Fatalf("replay: %v", err)
	}
	if !wasReplay || !replayedStart.EndsAt.Equal(started.EndsAt) || replayedStart.Version != 1 {
		t.Fatalf("replay returned a different outcome: %+v", replayedStart)
	}

	// A fresh store (new process) must read the same state and history.
	fresh, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("fresh store: %v", err)
	}
	defer fresh.Close()
	freshSvc, err := NewService(fresh, clock)
	if err != nil {
		t.Fatalf("fresh service: %v", err)
	}
	reloaded, err := freshSvc.Get(ctx, tenantID)
	if err != nil {
		t.Fatalf("reload: %v", err)
	}
	if reloaded.Version != 2 || len(reloaded.Events) != 2 {
		t.Fatalf("reloaded: %+v", reloaded)
	}
	if reloaded.Events[0].Action != "start" || reloaded.Events[1].Action != "extend" {
		t.Fatalf("audit order: %+v", reloaded.Events)
	}
	if reloaded.Events[0].Actor != operator {
		t.Fatalf("actor: %q", reloaded.Events[0].Actor)
	}

	// An invalid transition is rejected without writing anything.
	if _, _, err := svc.Change(ctx, Change{
		TenantID: tenantID, Action: "resume", Reason: "not paused", Key: "pg-resume-key-000000003",
		Actor: operator,
	}); !errors.Is(err, ErrBadTransition) {
		t.Fatalf("resume from active: %v", err)
	}
	after, _ := svc.Get(ctx, tenantID)
	if after.Version != 2 || len(after.Events) != 2 {
		t.Fatalf("rejected transition wrote: %+v", after)
	}

	// An unknown actor is refused before anything is written.
	if _, _, err := svc.Change(ctx, Change{
		TenantID: tenantID, Action: "extend", Reason: "ghost", Key: "pg-ghost-key-0000000004",
		Actor: testsupport.UUID(), Days: 2,
	}); !errors.Is(err, ErrActorUnknown) {
		t.Fatalf("unknown actor: %v", err)
	}
}

func TestPostgresPurgeRetentionSurvivesRestart(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	clock := &pgClock{at: time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)}
	svc, _ := NewService(store, clock)
	ctx := context.Background()

	start, _, err := svc.Change(ctx, Change{
		TenantID: tenantID, Action: "start", Reason: "trial", Key: "pg2-start-key-0000000001",
		Actor: operator, Days: 14,
	})
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	clock.at = clock.at.Add(30 * 24 * time.Hour) // past grace: the calendar alone locks it
	scheduled, _, err := svc.Change(ctx, Change{
		TenantID: tenantID, Action: "schedule_purge", Reason: "no conversion", Key: "pg2-purge-key-00000003",
		Actor: operator, ExportOffered: true,
	})
	if err != nil {
		t.Fatalf("schedule: %v", err)
	}
	if scheduled.PurgeScheduledAt == nil {
		t.Fatalf("schedule not persisted: %+v", scheduled)
	}

	// Restart: the retention clock must not restart with the process.
	fresh, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("fresh: %v", err)
	}
	defer fresh.Close()
	clock.at = clock.at.Add(24 * time.Hour)
	freshSvc, _ := NewService(fresh, clock)
	if _, _, err := freshSvc.Change(ctx, Change{
		TenantID: tenantID, Action: "purge", Reason: "attempt", Key: "pg2-purge-go-000000004",
		Actor: operator, Retention: 7 * 24 * time.Hour,
	}); !errors.Is(err, ErrRetentionNotPassed) {
		t.Fatalf("purge before retention: %v", err)
	}
	_ = start
}
