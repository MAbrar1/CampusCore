package crashreport

import (
	"context"
	"errors"
	"strings"
	"sync"
)

// ErrPolicyStore is returned when no policy store is configured.
var ErrPolicyStore = errors.New("crashreport: policy store is not configured")

// PolicyStore stores the per-tenant crash-reporting opt-out. A tenant with no
// row defaults to allowed. A stored false value forces reporting off.
type PolicyStore interface {
	Allowed(ctx context.Context, tenantID string) (bool, error)
	SetAllowed(ctx context.Context, tenantID string, allowed bool) error
}

// MemoryPolicyStore is an in-memory PolicyStore for tests and local handlers.
type MemoryPolicyStore struct {
	mu      sync.RWMutex
	allowed map[string]bool
}

// NewMemoryPolicyStore returns an empty store where every tenant is allowed.
func NewMemoryPolicyStore() *MemoryPolicyStore {
	return &MemoryPolicyStore{allowed: map[string]bool{}}
}

// Allowed returns the stored value, or true when the tenant has no row.
func (m *MemoryPolicyStore) Allowed(_ context.Context, tenantID string) (bool, error) {
	if m == nil {
		return false, ErrPolicyStore
	}
	key := strings.TrimSpace(tenantID)
	m.mu.RLock()
	defer m.mu.RUnlock()
	allowed, ok := m.allowed[key]
	if !ok {
		return true, nil
	}
	return allowed, nil
}

// SetAllowed stores one tenant decision.
func (m *MemoryPolicyStore) SetAllowed(_ context.Context, tenantID string, allowed bool) error {
	if m == nil {
		return ErrPolicyStore
	}
	key := strings.TrimSpace(tenantID)
	if key == "" {
		return ErrTenant
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.allowed == nil {
		m.allowed = map[string]bool{}
	}
	m.allowed[key] = allowed
	return nil
}
