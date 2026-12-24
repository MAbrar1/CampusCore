package admissions

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"sync"
)

// MemoryStore is the reference in-memory store for admissions tests.
type MemoryStore struct {
	mu          sync.Mutex
	enquiries   map[string]Enquiry
	families    map[string]Family
	stages      map[string][]StageEvent
	scores      map[string][]ScoreEntry
	feePlans    []FeePlan
	packConfigs map[string]PackConfig
	rules       map[string]RulesState
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		enquiries:   map[string]Enquiry{},
		families:    map[string]Family{},
		stages:      map[string][]StageEvent{},
		scores:      map[string][]ScoreEntry{},
		packConfigs: map[string]PackConfig{},
		rules:       map[string]RulesState{},
	}
}

func key(tenant, branch, id string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch) + "|" + strings.TrimSpace(id)
}

func classKey(tenant, branch, class string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch) + "|" + strings.TrimSpace(class)
}

func cloneEnquiry(e Enquiry) Enquiry { return e }

func cloneFamily(f Family) Family {
	f.Guardians = append([]FamilyGuardian(nil), f.Guardians...)
	return f
}

// AddFeePlan seeds a fee plan for tests or a local host.
func (m *MemoryStore) AddFeePlan(tenant, branch string, p FeePlan) {
	m.mu.Lock()
	defer m.mu.Unlock()
	p.TenantID = strings.TrimSpace(tenant)
	p.BranchID = strings.TrimSpace(branch)
	if p.ID == "" {
		p.ID = newID()
	}
	if p.Currency == "" {
		p.Currency = "PKR"
	}
	m.feePlans = append(m.feePlans, p)
}

// CaptureEnquiry writes a root family and its first enquiry as one unit, or a
// sibling enquiry linked to an existing family. It re-checks duplicate phones
// under the store lock so two concurrent captures cannot both create a root
// family, and it writes the family only after every enquiry check has passed.
func (m *MemoryStore) CaptureEnquiry(_ context.Context, tenantID, branchID string, e Enquiry, newFamily *Family) (Enquiry, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, existing := range m.enquiries {
		if existing.TenantID != strings.TrimSpace(tenantID) || existing.BranchID != strings.TrimSpace(branchID) {
			continue
		}
		if e.OperationID != "" && existing.OperationID == e.OperationID {
			if existing.OperationHash != e.OperationHash {
				return Enquiry{}, false, ErrOperationConflict
			}
			return cloneEnquiry(existing), true, nil
		}
		if existing.Reference == e.Reference {
			return Enquiry{}, false, fmt.Errorf("%w: reference already exists", ErrConflict)
		}
	}
	if newFamily != nil {
		if e.FamilyID != newFamily.ID {
			return Enquiry{}, false, fmt.Errorf("%w: family id mismatch", ErrInvalid)
		}
		if existing := m.duplicatePhoneLocked(tenantID, branchID, e.GuardianPhone, ""); len(existing) > 0 {
			return Enquiry{}, false, &DuplicatePhoneError{Phone: e.GuardianPhone, Existing: existing}
		}
	} else if e.FamilyID == "" {
		return Enquiry{}, false, fmt.Errorf("%w: family is required", ErrFamily)
	} else if _, ok := m.families[key(tenantID, branchID, e.FamilyID)]; !ok {
		return Enquiry{}, false, fmt.Errorf("%w: family does not exist in this branch", ErrFamily)
	}
	// No error path remains below this point, so the family and enquiry are
	// stored together.
	if newFamily != nil {
		m.families[key(tenantID, branchID, newFamily.ID)] = cloneFamily(*newFamily)
	}
	m.enquiries[key(tenantID, branchID, e.ID)] = cloneEnquiry(e)
	return cloneEnquiry(e), false, nil
}

func (m *MemoryStore) GetEnquiry(_ context.Context, tenantID, branchID, enquiryID string) (Enquiry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	e, ok := m.enquiries[key(tenantID, branchID, enquiryID)]
	if !ok {
		return Enquiry{}, fmt.Errorf("%w: %s", ErrNotFound, enquiryID)
	}
	return cloneEnquiry(e), nil
}

func (m *MemoryStore) FindEnquiryByOperation(_ context.Context, tenantID, branchID, operationID string) (Enquiry, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, e := range m.enquiries {
		if e.TenantID == strings.TrimSpace(tenantID) && e.BranchID == strings.TrimSpace(branchID) &&
			e.OperationID != "" && e.OperationID == operationID {
			return cloneEnquiry(e), true, nil
		}
	}
	return Enquiry{}, false, nil
}

func (m *MemoryStore) DuplicatePhoneEnquiries(_ context.Context, tenantID, branchID, phone, exceptID string) ([]Enquiry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.duplicatePhoneLocked(tenantID, branchID, phone, exceptID), nil
}

func (m *MemoryStore) duplicatePhoneLocked(tenantID, branchID, phone, exceptID string) []Enquiry {
	out := make([]Enquiry, 0)
	for _, e := range m.enquiries {
		if e.TenantID != strings.TrimSpace(tenantID) || e.BranchID != strings.TrimSpace(branchID) {
			continue
		}
		if e.ID == exceptID || e.Stage == StageLost {
			continue
		}
		if e.GuardianPhone == strings.TrimSpace(phone) {
			out = append(out, cloneEnquiry(e))
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Reference < out[j].Reference })
	return out
}

func (m *MemoryStore) ListEnquiries(_ context.Context, tenantID, branchID, query string) ([]Enquiry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	needle := strings.ToLower(strings.TrimSpace(query))
	out := make([]Enquiry, 0)
	for _, e := range m.enquiries {
		if e.TenantID != strings.TrimSpace(tenantID) || e.BranchID != strings.TrimSpace(branchID) {
			continue
		}
		if needle != "" &&
			!strings.Contains(strings.ToLower(e.ChildName), needle) &&
			!strings.Contains(strings.ToLower(e.ChildNameUrdu), needle) &&
			!strings.Contains(strings.ToLower(e.GuardianName), needle) &&
			!strings.Contains(strings.ToLower(e.GuardianPhone), needle) &&
			!strings.Contains(strings.ToLower(e.Reference), needle) &&
			!strings.Contains(strings.ToLower(e.ClassLabel), needle) {
			continue
		}
		out = append(out, cloneEnquiry(e))
	}
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].CreatedAt.After(out[j].CreatedAt)
		}
		return out[i].Reference < out[j].Reference
	})
	if len(out) > 200 {
		out = out[:200]
	}
	return out, nil
}

func (m *MemoryStore) UpdateEnquiryStage(_ context.Context, tenantID, branchID string, e Enquiry, expectedRevision int64, ev StageEvent) (Enquiry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(tenantID, branchID, e.ID)
	existing, ok := m.enquiries[k]
	if !ok {
		return Enquiry{}, fmt.Errorf("%w: %s", ErrNotFound, e.ID)
	}
	if existing.Revision != expectedRevision {
		return Enquiry{}, ErrConflict
	}
	m.enquiries[k] = cloneEnquiry(e)
	m.stages[key(tenantID, branchID, e.ID)] = append(m.stages[key(tenantID, branchID, e.ID)], ev)
	return cloneEnquiry(e), nil
}

func (m *MemoryStore) ListStageEvents(_ context.Context, tenantID, branchID, enquiryID string) ([]StageEvent, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.enquiries[key(tenantID, branchID, enquiryID)]; !ok {
		return nil, fmt.Errorf("%w: %s", ErrNotFound, enquiryID)
	}
	out := append([]StageEvent(nil), m.stages[key(tenantID, branchID, enquiryID)]...)
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].OccurredAt.Equal(out[j].OccurredAt) {
			return out[i].OccurredAt.After(out[j].OccurredAt)
		}
		return out[i].ID > out[j].ID
	})
	return out, nil
}

func (m *MemoryStore) AddScore(_ context.Context, tenantID, branchID string, s ScoreEntry) (ScoreEntry, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.enquiries[key(tenantID, branchID, s.EnquiryID)]; !ok {
		return ScoreEntry{}, false, fmt.Errorf("%w: %s", ErrNotFound, s.EnquiryID)
	}
	sk := key(tenantID, branchID, s.EnquiryID)
	if s.OperationID != "" {
		for _, existing := range m.scores[sk] {
			if existing.OperationID == s.OperationID {
				if existing.Kind != s.Kind || existing.ScoreX100 != s.ScoreX100 {
					return ScoreEntry{}, false, ErrOperationConflict
				}
				return existing, true, nil
			}
		}
	}
	m.scores[sk] = append(m.scores[sk], s)
	return s, false, nil
}

func (m *MemoryStore) FindScoreByOperation(_ context.Context, tenantID, branchID, operationID string) (ScoreEntry, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	prefix := strings.TrimSpace(tenantID) + "|" + strings.TrimSpace(branchID) + "|"
	for entryKey, list := range m.scores {
		if !strings.HasPrefix(entryKey, prefix) {
			continue
		}
		for _, s := range list {
			if s.OperationID != "" && s.OperationID == operationID {
				return s, true, nil
			}
		}
	}
	return ScoreEntry{}, false, nil
}

func (m *MemoryStore) ListScores(_ context.Context, tenantID, branchID, enquiryID string) ([]ScoreEntry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.enquiries[key(tenantID, branchID, enquiryID)]; !ok {
		return nil, fmt.Errorf("%w: %s", ErrNotFound, enquiryID)
	}
	sk := key(tenantID, branchID, enquiryID)
	out := make([]ScoreEntry, 0, len(m.scores[sk]))
	for _, s := range m.scores[sk] {
		if s.EnquiryID == enquiryID {
			out = append(out, s)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].EnteredAt.Equal(out[j].EnteredAt) {
			return out[i].EnteredAt.After(out[j].EnteredAt)
		}
		return out[i].ID > out[j].ID
	})
	return out, nil
}

func (m *MemoryStore) CreateFamily(_ context.Context, tenantID, branchID string, f Family) (Family, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(tenantID, branchID, f.ID)
	if _, exists := m.families[k]; exists {
		return Family{}, fmt.Errorf("%w: family already exists", ErrConflict)
	}
	m.families[k] = cloneFamily(f)
	return cloneFamily(f), nil
}

func (m *MemoryStore) GetFamily(_ context.Context, tenantID, branchID, familyID string) (Family, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	f, ok := m.families[key(tenantID, branchID, familyID)]
	if !ok {
		return Family{}, fmt.Errorf("%w: %s", ErrNotFound, familyID)
	}
	return cloneFamily(f), nil
}

func (m *MemoryStore) ListFamilies(_ context.Context, tenantID, branchID string) ([]Family, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Family, 0)
	for _, f := range m.families {
		if f.TenantID == strings.TrimSpace(tenantID) && f.BranchID == strings.TrimSpace(branchID) {
			out = append(out, cloneFamily(f))
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out, nil
}

func (m *MemoryStore) ListFeePlans(_ context.Context, tenantID, branchID, classLabel string) ([]FeePlan, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	classLabel = strings.TrimSpace(classLabel)
	out := make([]FeePlan, 0)
	for _, p := range m.feePlans {
		if p.TenantID != strings.TrimSpace(tenantID) || p.BranchID != strings.TrimSpace(branchID) {
			continue
		}
		label := strings.TrimSpace(p.ClassLabel)
		if label != "" && label != classLabel {
			continue
		}
		if label == "" && strings.TrimSpace(p.Name) != classLabel {
			continue
		}
		out = append(out, p)
	}
	return out, nil
}

func (m *MemoryStore) GetPackConfig(_ context.Context, tenantID, branchID, classLabel string) (PackConfig, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	c, ok := m.packConfigs[classKey(tenantID, branchID, classLabel)]
	if !ok {
		return PackConfig{}, fmt.Errorf("%w: %s", ErrNotFound, classLabel)
	}
	c.Books = append([]PackItem(nil), c.Books...)
	c.Uniforms = append([]PackItem(nil), c.Uniforms...)
	return c, nil
}

func (m *MemoryStore) SavePackConfig(_ context.Context, tenantID, branchID string, c PackConfig) (PackConfig, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	c.Books = append([]PackItem(nil), c.Books...)
	c.Uniforms = append([]PackItem(nil), c.Uniforms...)
	m.packConfigs[classKey(tenantID, branchID, c.ClassLabel)] = c
	return c, nil
}

func (m *MemoryStore) UpdateFollowUp(_ context.Context, tenantID, branchID string, e Enquiry, expectedRevision int64) (Enquiry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(tenantID, branchID, e.ID)
	existing, ok := m.enquiries[k]
	if !ok {
		return Enquiry{}, fmt.Errorf("%w: %s", ErrNotFound, e.ID)
	}
	if existing.Revision != expectedRevision {
		return Enquiry{}, ErrConflict
	}
	m.enquiries[k] = cloneEnquiry(e)
	return cloneEnquiry(e), nil
}

func (m *MemoryStore) FindEnquiryByReturnToken(_ context.Context, tenantID, branchID, token string) (Enquiry, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, e := range m.enquiries {
		if e.TenantID == strings.TrimSpace(tenantID) && e.BranchID == strings.TrimSpace(branchID) &&
			token != "" && e.ReturnToken == token {
			return cloneEnquiry(e), true, nil
		}
	}
	return Enquiry{}, false, nil
}
