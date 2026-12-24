package support

import (
	"context"
	"strings"
	"sync"
	"time"
)

// MemoryStore is the test store. It mirrors the Postgres rules: only active operators can
// receive a grant, and only the tenant's current Admin can be checked as such.
type MemoryStore struct {
	mu        sync.Mutex
	seq       int
	sessions  []Session
	admins    map[string]string // tenant -> admin subject
	operators map[string]bool   // subject -> active
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{admins: map[string]string{}, operators: map[string]bool{}}
}

// AddAdmin registers the tenant's current Tenant Admin subject.
func (m *MemoryStore) AddAdmin(tenantID, subject string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.admins[strings.TrimSpace(tenantID)] = strings.TrimSpace(subject)
}

// AddOperator registers an active platform support operator.
func (m *MemoryStore) AddOperator(subject string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.operators[strings.TrimSpace(subject)] = true
}

func (m *MemoryStore) IsTenantAdmin(_ context.Context, tenantID, subject string) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.admins[strings.TrimSpace(tenantID)] == strings.TrimSpace(subject), nil
}

func (m *MemoryStore) Create(_ context.Context, s Session) (Session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.operators[strings.TrimSpace(s.OperatorSubject)] {
		return Session{}, ErrUnknownOperator
	}
	m.seq++
	s.ID = sessionID(m.seq)
	m.sessions = append(m.sessions, s)
	return s, nil
}

func (m *MemoryStore) Get(_ context.Context, tenantID, id string) (Session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, s := range m.sessions {
		if s.ID == strings.TrimSpace(id) && s.TenantID == strings.TrimSpace(tenantID) {
			return s, nil
		}
	}
	return Session{}, ErrNotFound
}

func (m *MemoryStore) List(_ context.Context, tenantID string) ([]Session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := []Session{}
	for i := len(m.sessions) - 1; i >= 0; i-- {
		if m.sessions[i].TenantID == strings.TrimSpace(tenantID) {
			out = append(out, m.sessions[i])
		}
	}
	return out, nil
}

func (m *MemoryStore) Revoke(_ context.Context, tenantID, id string, now time.Time) (Session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := range m.sessions {
		if m.sessions[i].ID == strings.TrimSpace(id) && m.sessions[i].TenantID == strings.TrimSpace(tenantID) {
			if m.sessions[i].RevokedAt == nil {
				at := now.UTC()
				m.sessions[i].RevokedAt = &at
			}
			return m.sessions[i], nil
		}
	}
	return Session{}, ErrNotFound
}

func (m *MemoryStore) Active(_ context.Context, operatorSubject, tenantID string, now time.Time) (Session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	var best Session
	found := false
	for _, s := range m.sessions {
		if s.TenantID != strings.TrimSpace(tenantID) || s.OperatorSubject != strings.TrimSpace(operatorSubject) {
			continue
		}
		if !s.Active(now.UTC()) {
			continue
		}
		if !found || s.GrantedAt.After(best.GrantedAt) {
			best = s
			found = true
		}
	}
	if !found {
		return Session{}, ErrNoGrant
	}
	return best, nil
}

func sessionID(n int) string {
	return "00000000-0000-4000-8000-" + pad12(n)
}

func pad12(n int) string {
	digits := make([]byte, 12)
	for i := 11; i >= 0; i-- {
		digits[i] = byte('0' + n%10)
		n /= 10
	}
	return string(digits)
}
