package release

import (
	"context"
	"sort"
	"strings"
	"sync"
	"time"
)

type MemoryStore struct {
	mu       sync.Mutex
	seq      int
	releases []Release
	rollouts map[string]int // releaseID|tenantID -> percent
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{rollouts: map[string]int{}}
}

func (m *MemoryStore) Publish(_ context.Context, r Release) (Release, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, existing := range m.releases {
		if existing.Component == r.Component && existing.Version == r.Version {
			return Release{}, ErrDuplicate
		}
	}
	m.seq++
	r.ID = memoryID(m.seq)
	if r.PublishedAt.IsZero() {
		r.PublishedAt = time.Now().UTC()
	}
	m.releases = append(m.releases, r)
	return r, nil
}

func (m *MemoryStore) Get(_ context.Context, id string) (Release, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, r := range m.releases {
		if r.ID == strings.TrimSpace(id) {
			return r, nil
		}
	}
	return Release{}, ErrNotFound
}

func (m *MemoryStore) List(_ context.Context, component Component, channel Channel) ([]Release, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := []Release{}
	for _, r := range m.releases {
		if r.Component == component && r.Channel == channel {
			out = append(out, r)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].PublishedAt.After(out[j].PublishedAt) })
	return out, nil
}

func (m *MemoryStore) Kill(_ context.Context, id string, now time.Time) (Release, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := range m.releases {
		if m.releases[i].ID == strings.TrimSpace(id) {
			m.releases[i].Killed = true
			return m.releases[i], nil
		}
	}
	return Release{}, ErrNotFound
}

func (m *MemoryStore) SetRollout(_ context.Context, releaseID, tenantID string, percent int) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.rollouts[strings.TrimSpace(releaseID)+"|"+strings.TrimSpace(tenantID)] = percent
	return nil
}

func (m *MemoryStore) GetRollout(_ context.Context, releaseID, tenantID string) (int, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v, ok := m.rollouts[strings.TrimSpace(releaseID)+"|"+strings.TrimSpace(tenantID)]
	return v, ok, nil
}

func memoryID(n int) string {
	return "00000000-0000-4000-9000-" + pad12(n)
}
func pad12(n int) string {
	digits := make([]byte, 12)
	for i := 11; i >= 0; i-- {
		digits[i] = byte('0' + n%10)
		n /= 10
	}
	return string(digits)
}
