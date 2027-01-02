package offlineplatform

import (
	"context"
	"strings"
	"sync"
	"time"
)

// MemoryAudit is one audit event kept by the in-memory test store.
type MemoryAudit struct {
	TenantID string
	BranchID string
	ActorID  string
	Action   string
	TargetID string
	Reason   string
	RequestID string
}

// MemoryStore is the unit-test store. It applies the same append-only and
// idempotency rules as PostgresStore and stores no data across tenants.
type MemoryStore struct {
	mu           sync.Mutex
	Entitlements map[string]Entitlement
	Branches     map[string]map[string]bool
	Audit        []MemoryAudit
	Now          func() time.Time

	ocr      map[string]OCRConfirmation
	ocrOrder []string
	self     map[string]SelfTestReport
	selfOrder []string
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		Entitlements: map[string]Entitlement{},
		Branches:     map[string]map[string]bool{},
		ocr:          map[string]OCRConfirmation{},
		self:         map[string]SelfTestReport{},
	}
}

func opKey(tenant, op string) string { return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(op) }

func (m *MemoryStore) now() time.Time {
	if m.Now != nil {
		return m.Now().UTC()
	}
	return time.Now().UTC()
}

func (m *MemoryStore) Entitlement(_ context.Context, tenantID, _ string) (Entitlement, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.Entitlements == nil {
		return Entitlement{}, nil
	}
	return m.Entitlements[strings.TrimSpace(tenantID)], nil
}

func (m *MemoryStore) BranchBelongs(_ context.Context, tenantID, branchID string) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	branches := m.Branches[strings.TrimSpace(tenantID)]
	if branches == nil {
		return false, nil
	}
	return branches[strings.TrimSpace(branchID)], nil
}

func (m *MemoryStore) AppendOCRConfirmation(_ context.Context, tenantID, actorID string, record OCRConfirmation) (OCRConfirmation, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := opKey(tenantID, record.OperationID)
	if existing, ok := m.ocr[key]; ok {
		if existing.Hash != record.Hash {
			return OCRConfirmation{}, false, ErrOperationConflict
		}
		return existing, false, nil
	}
	record.ID = newID()
	record.ActorID = actorID
	record.CreatedAt = stamp(m.now())
	record.Fields = append([]OCRField(nil), record.Fields...)
	m.ocr[key] = record
	m.ocrOrder = append(m.ocrOrder, key)
	m.Audit = append(m.Audit, MemoryAudit{
		TenantID: tenantID, BranchID: record.BranchID, ActorID: actorID,
		Action: "offline.ocr.confirmed", TargetID: record.ID,
		Reason: "document=" + record.DocumentKind, RequestID: record.OperationID,
	})
	return record, true, nil
}

func (m *MemoryStore) ListOCRConfirmations(_ context.Context, tenantID, branchID string) ([]OCRConfirmation, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]OCRConfirmation, 0)
	for _, key := range m.ocrOrder {
		record := m.ocr[key]
		if strings.HasPrefix(key, strings.TrimSpace(tenantID)+"|") && record.BranchID == strings.TrimSpace(branchID) {
			out = append(out, record)
		}
	}
	return out, nil
}

func (m *MemoryStore) AppendSelfTest(_ context.Context, tenantID, actorID string, record SelfTestReport) (SelfTestReport, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := opKey(tenantID, record.OperationID)
	if existing, ok := m.self[key]; ok {
		if existing.Hash != record.Hash {
			return SelfTestReport{}, false, ErrOperationConflict
		}
		return existing, false, nil
	}
	record.ID = newID()
	record.ActorID = actorID
	record.CreatedAt = stamp(m.now())
	record.Checks = append([]ProbeCheck(nil), record.Checks...)
	m.self[key] = record
	m.selfOrder = append(m.selfOrder, key)
	m.Audit = append(m.Audit, MemoryAudit{
		TenantID: tenantID, BranchID: record.BranchID, ActorID: actorID,
		Action: "offline.self_test.recorded", TargetID: record.ID,
		Reason: "healthy=" + boolText(record.Healthy), RequestID: record.OperationID,
	})
	return record, true, nil
}

func (m *MemoryStore) LatestSelfTest(_ context.Context, tenantID, branchID string) (*SelfTestReport, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := len(m.selfOrder) - 1; i >= 0; i-- {
		key := m.selfOrder[i]
		record := m.self[key]
		if strings.HasPrefix(key, strings.TrimSpace(tenantID)+"|") && record.BranchID == strings.TrimSpace(branchID) {
			copyRecord := record
			return &copyRecord, nil
		}
	}
	return nil, nil
}

func boolText(value bool) string {
	if value {
		return "true"
	}
	return "false"
}
