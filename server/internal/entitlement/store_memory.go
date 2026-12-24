package entitlement

import (
	"context"
	"strings"
	"sync"
)

// MemoryStore holds snapshots in memory for tests and the single-process prototype.
type MemoryStore struct {
	mu       sync.Mutex
	byTenant map[string][]Snapshot
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{byTenant: map[string][]Snapshot{}}
}

func (m *MemoryStore) Latest(_ context.Context, tenantID string) (Snapshot, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rows := m.byTenant[strings.TrimSpace(tenantID)]
	if len(rows) == 0 {
		return Snapshot{}, ErrNoSnapshot
	}
	return rows[len(rows)-1], nil
}

func (m *MemoryStore) Publish(_ context.Context, tenantID string, snap Snapshot, _ []byte) (Snapshot, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := strings.TrimSpace(tenantID)
	rows := m.byTenant[key]
	// The version is assigned under the lock, exactly like the Postgres store.
	snap.Version = int64(len(rows) + 1)
	m.byTenant[key] = append(rows, snap)
	return snap, nil
}

// History returns every published snapshot, oldest first (test support).
func (m *MemoryStore) History(tenantID string) []Snapshot {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]Snapshot(nil), m.byTenant[strings.TrimSpace(tenantID)]...)
}
