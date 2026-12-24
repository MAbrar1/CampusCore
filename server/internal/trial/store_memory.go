package trial

import (
	"context"
	"strings"
	"sync"
	"time"
)

// MemoryStore keeps trials in memory for tests and the single-process prototype. It
// follows the same rules as the Postgres store: versioned writes, one event per
// successful key, and a repeated key returns the original outcome.
type MemoryStore struct {
	mu       sync.Mutex
	trials   map[string]*memoryTrial
	actors   map[string]bool
	anyActor bool
}

type memoryTrial struct {
	trial   *Trial
	version int64
	events  []EventRecord
	snap    map[string]Snapshot
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		trials: map[string]*memoryTrial{},
		actors: map[string]bool{},
	}
}

// AllowActor registers a provisioned platform operator so actor checks behave like the
// Postgres store, which resolves subjects against platform.platform_users.
func (m *MemoryStore) AllowActor(subject string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.actors[strings.TrimSpace(subject)] = true
}

// AllowAnyActor disables the actor check for tests that only exercise transitions.
func (m *MemoryStore) AllowAnyActor() {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.anyActor = true
}

// Put seeds an existing trial.
func (m *MemoryStore) Put(tr *Trial, version int64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.trials[strings.TrimSpace(tr.TenantID)] = &memoryTrial{
		trial:   cloneTrial(tr),
		version: version,
		events:  []EventRecord{},
		snap:    map[string]Snapshot{},
	}
}

func (m *MemoryStore) Load(_ context.Context, tenantID string) (Record, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rec, ok := m.trials[strings.TrimSpace(tenantID)]
	if !ok {
		return Record{}, ErrTrialNotFound
	}
	events := make([]EventRecord, len(rec.events))
	copy(events, rec.events)
	return Record{Trial: cloneTrial(rec.trial), Version: rec.version, Events: events}, nil
}

func (m *MemoryStore) Replay(_ context.Context, tenantID, key string, now time.Time) (Summary, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rec, ok := m.trials[strings.TrimSpace(tenantID)]
	if !ok {
		return Summary{}, false, nil
	}
	snap, ok := rec.snap[strings.TrimSpace(key)]
	if !ok {
		return Summary{}, false, nil
	}
	return summarizeFromSnapshot(rec.trial, snap, rec.events, now), true, nil
}

func (m *MemoryStore) Commit(_ context.Context, t *Trial, before, after Snapshot, ev EventRecord, now time.Time) (Summary, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()

	tenantID := strings.TrimSpace(t.TenantID)
	if !m.anyActor && !m.actors[strings.TrimSpace(ev.Actor)] {
		return Summary{}, false, ErrActorUnknown
	}

	rec, ok := m.trials[tenantID]
	if ok {
		if stored, exists := rec.snap[ev.IdempotencyKey]; exists {
			return summarizeFromSnapshot(t, stored, rec.events, now), true, nil
		}
		if rec.version != before.Version {
			return Summary{}, false, ErrConcurrentChange
		}
	} else if before.Version != 0 {
		return Summary{}, false, ErrConcurrentChange
	}

	// A rejected commit must leave no trace: nothing is written before every check passes.
	next := &memoryTrial{trial: cloneTrial(t), version: after.Version, snap: map[string]Snapshot{}}
	if ok {
		next.events = append(next.events, rec.events...)
		for k, v := range rec.snap {
			next.snap[k] = v
		}
	}
	next.events = append(next.events, ev)
	next.snap[ev.IdempotencyKey] = after
	m.trials[tenantID] = next
	return summarize(next.trial, next.version, next.events, now), false, nil
}

func cloneTrial(t *Trial) *Trial {
	cp := New(t.ID, t.TenantID, t.Policy)
	cp.Forced = t.Forced
	cp.StartedAt = t.StartedAt
	cp.EndsAt = t.EndsAt
	if t.PausedAt != nil {
		p := *t.PausedAt
		cp.PausedAt = &p
	}
	if t.PurgeScheduledAt != nil {
		p := *t.PurgeScheduledAt
		cp.PurgeScheduledAt = &p
	}
	cp.Events = append([]Event(nil), t.Events...)
	for k := range t.AppliedKeys {
		cp.AppliedKeys[k] = struct{}{}
	}
	return cp
}
