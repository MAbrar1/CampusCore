package brand

import (
	"context"
	"sync"
)

// MemoryStore is an in-process store for unit tests and non-database runs.
// Versions and activations are append-only per tenant; rollback appends a new
// activation and never changes an earlier version.
type MemoryStore struct {
	mu          sync.Mutex
	versions    map[string][]Version
	activations map[string][]activation
}

type activation struct {
	version int
	action  string
	actor   string
}

// NewMemoryStore returns an empty brand store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		versions:    make(map[string][]Version),
		activations: make(map[string][]activation),
	}
}

// SaveVersion appends a version, assigns the next tenant version number and
// makes it active.
func (s *MemoryStore) SaveVersion(ctx context.Context, version Version) (Version, error) {
	if err := ctx.Err(); err != nil {
		return Version{}, err
	}
	if version.TenantID == "" {
		return Version{}, ErrInvalid
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	next := len(s.versions[version.TenantID]) + 1
	version.Version = next
	version.Active = true
	s.versions[version.TenantID] = append(s.versions[version.TenantID], version)
	s.activations[version.TenantID] = append(s.activations[version.TenantID], activation{
		version: next, action: "publish", actor: version.PublishedBy,
	})
	return version, nil
}

func (s *MemoryStore) activeVersionLocked(tenantID string) (Version, bool) {
	acts := s.activations[tenantID]
	if len(acts) == 0 {
		return Version{}, false
	}
	wanted := acts[len(acts)-1].version
	for _, version := range s.versions[tenantID] {
		if version.Version == wanted {
			return version, true
		}
	}
	return Version{}, false
}

// ListVersions returns a copy of all tenant versions with the active flag set.
func (s *MemoryStore) ListVersions(ctx context.Context, tenantID string) ([]Version, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	active, _ := s.activeVersionLocked(tenantID)
	stored := s.versions[tenantID]
	out := make([]Version, 0, len(stored))
	for _, version := range stored {
		copy := version
		copy.Active = copy.Version == active.Version
		out = append(out, copy)
	}
	return out, nil
}

// Active returns the active tenant version.
func (s *MemoryStore) Active(ctx context.Context, tenantID string) (Version, error) {
	if err := ctx.Err(); err != nil {
		return Version{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	active, ok := s.activeVersionLocked(tenantID)
	if !ok {
		return Version{}, ErrNotFound
	}
	active.Active = true
	return active, nil
}

// Rollback makes an earlier tenant version active and appends who did it.
func (s *MemoryStore) Rollback(ctx context.Context, tenantID string, versionNumber int, actor string) (Version, error) {
	if err := ctx.Err(); err != nil {
		return Version{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, version := range s.versions[tenantID] {
		if version.Version == versionNumber {
			s.activations[tenantID] = append(s.activations[tenantID], activation{
				version: versionNumber, action: "rollback", actor: actor,
			})
			copy := version
			copy.Active = true
			return copy, nil
		}
	}
	return Version{}, ErrNotFound
}
