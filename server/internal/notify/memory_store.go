package notify

import (
	"context"
	"fmt"
	"strings"
	"sync"
)

// MemoryStore keeps dispatches and attempts in memory. Every method is safe
// for concurrent use. It stores no message body or recipient contact detail,
// only the dispatch fingerprint and attempt state.
type MemoryStore struct {
	mu         sync.Mutex
	dispatches map[string]DispatchRecord
	attempts   map[string]StoredAttempt
}

// NewMemoryStore creates an empty store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		dispatches: make(map[string]DispatchRecord),
		attempts:   make(map[string]StoredAttempt),
	}
}

func operationKey(tenant, operation string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(operation)
}

func attemptKey(tenant, providerMessageID string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(providerMessageID)
}

func (m *MemoryStore) FindDispatch(_ context.Context, tenantID, branchID, operationID string) (DispatchRecord, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	record, ok := m.dispatches[operationKey(tenantID, operationID)]
	if !ok || record.BranchID != strings.TrimSpace(branchID) {
		return DispatchRecord{}, false, nil
	}
	record.Result = cloneDispatch(record.Result)
	if record.Attempt != nil {
		attempt := cloneAttempt(*record.Attempt)
		record.Attempt = &attempt
	}
	return record, true, nil
}

func (m *MemoryStore) SaveDispatch(_ context.Context, record DispatchRecord) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	copied := record
	copied.Result = cloneDispatch(record.Result)
	if record.Attempt != nil {
		attempt := cloneAttempt(*record.Attempt)
		copied.Attempt = &attempt
	}
	m.dispatches[operationKey(record.TenantID, record.OperationID)] = copied
	if record.Attempt != nil {
		attempt := cloneAttempt(*record.Attempt)
		m.attempts[attemptKey(record.TenantID, attempt.ProviderMessageID)] = StoredAttempt{
			TenantID: strings.TrimSpace(record.TenantID),
			BranchID: strings.TrimSpace(record.BranchID),
			Month:    strings.TrimSpace(record.Month),
			Attempt:  attempt,
		}
	}
	return nil
}

func (m *MemoryStore) Spent(_ context.Context, tenantID, month string, channel Channel) (int64, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	var total int64
	for _, record := range m.attempts {
		if record.TenantID == strings.TrimSpace(tenantID) && record.Month == month && record.Channel == channel {
			total += record.CostMinor
		}
	}
	return total, nil
}

func (m *MemoryStore) GetAttempt(_ context.Context, tenantID, branchID, providerMessageID string) (StoredAttempt, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	record, ok := m.attempts[attemptKey(tenantID, providerMessageID)]
	if !ok || record.BranchID != strings.TrimSpace(branchID) {
		return StoredAttempt{}, false, nil
	}
	record.Attempt = cloneAttempt(record.Attempt)
	return record, true, nil
}

func (m *MemoryStore) UpdateAttempt(_ context.Context, tenantID, branchID, providerMessageID string, status AttemptStatus, costMinor int64) (StoredAttempt, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if costMinor < 0 {
		return StoredAttempt{}, fmt.Errorf("%w: cost must not be negative", ErrInvalid)
	}
	key := attemptKey(tenantID, providerMessageID)
	record, ok := m.attempts[key]
	if !ok || record.BranchID != strings.TrimSpace(branchID) {
		return StoredAttempt{}, fmt.Errorf("%w: %s", ErrNotFound, providerMessageID)
	}
	record.Status = status
	record.CostMinor = costMinor
	m.attempts[key] = record
	record.Attempt = cloneAttempt(record.Attempt)
	return record, nil
}

func cloneDispatch(result DispatchResult) DispatchResult {
	out := result
	out.Attempts = append([]Attempt(nil), result.Attempts...)
	return out
}

func cloneAttempt(attempt Attempt) Attempt {
	return attempt
}

var _ Store = (*MemoryStore)(nil)
