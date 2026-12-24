package device

import (
	"context"
	"strings"
	"sync"
	"time"
)

// MemoryStore keeps devices, epochs and leases in memory for tests.
type MemoryStore struct {
	mu      sync.Mutex
	seq     int
	devices map[string]Device
	epochs  map[string]int64
	leases  []LeaseRecord
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		devices: map[string]Device{},
		epochs:  map[string]int64{},
	}
}

func (m *MemoryStore) Enrol(_ context.Context, d Device) (Device, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, existing := range m.devices {
		if existing.Fingerprint == d.Fingerprint {
			return Device{}, ErrExists
		}
	}
	m.seq++
	d.ID = uuidFromSeq(m.seq)
	m.devices[d.ID] = d
	return d, nil
}

func (m *MemoryStore) Get(_ context.Context, tenantID, deviceID string) (Device, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	d, ok := m.devices[strings.TrimSpace(deviceID)]
	if !ok || d.TenantID != strings.TrimSpace(tenantID) {
		return Device{}, ErrNotFound
	}
	return d, nil
}

func (m *MemoryStore) List(_ context.Context, tenantID string) ([]Device, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := []Device{}
	for _, d := range m.devices {
		if d.TenantID == strings.TrimSpace(tenantID) {
			out = append(out, d)
		}
	}
	return out, nil
}

func (m *MemoryStore) Revoke(_ context.Context, tenantID, deviceID string, now time.Time) (Device, int64, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	tenantID = strings.TrimSpace(tenantID)
	d, ok := m.devices[strings.TrimSpace(deviceID)]
	if !ok || d.TenantID != tenantID {
		return Device{}, 0, ErrNotFound
	}
	if d.Status != StatusRevoked {
		d.Status = StatusRevoked
		d.RevokedAt = now.UTC()
		m.devices[d.ID] = d
		m.epochs[tenantID]++
	}
	return d, m.epochs[tenantID], nil
}

func (m *MemoryStore) Touch(_ context.Context, tenantID, deviceID string, now time.Time) (Device, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	d, ok := m.devices[strings.TrimSpace(deviceID)]
	if !ok || d.TenantID != strings.TrimSpace(tenantID) {
		return Device{}, ErrNotFound
	}
	d.LastSeenAt = now.UTC()
	m.devices[d.ID] = d
	return d, nil
}

func (m *MemoryStore) Epoch(_ context.Context, tenantID string) (int64, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.epochs[strings.TrimSpace(tenantID)], nil
}

func (m *MemoryStore) SaveLease(_ context.Context, rec LeaseRecord) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.leases = append(m.leases, rec)
	return nil
}

// Leases returns the issued lease records (test support).
func (m *MemoryStore) Leases() []LeaseRecord {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]LeaseRecord(nil), m.leases...)
}

func uuidFromSeq(n int) string {
	digits := "00000000-0000-4000-8000-"
	for i := 0; i < 12; i++ {
		digits += string(rune('0' + (n % 10)))
		n /= 10
	}
	// Reverse the digits so sequence order reads left to right.
	runes := []rune(digits)
	for i, j := 24, len(runes)-1; i < j; i, j = i+1, j-1 {
		runes[i], runes[j] = runes[j], runes[i]
	}
	return string(runes)
}
