package ownerdraw

import (
	"context"
	"sort"
	"strings"
	"sync"
	"time"

	"campuscore/server/internal/vault"
)

// MemoryStore is a thread-safe in-memory store used by unit and HTTP tests.
type MemoryStore struct {
	mu        sync.Mutex
	requests  map[string]Request
	order     []string
	draws     map[string]Draw
	drawOrder []string
	ops       map[string]Operation
	journals  []struct {
		Journal
		ID       string
		PostedBy string
		PostedAt time.Time
	}
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		requests: make(map[string]Request),
		draws:    make(map[string]Draw),
		ops:      make(map[string]Operation),
	}
}

func key(tenant, branch, id string) string { return tenant + "|" + branch + "|" + id }

func (m *MemoryStore) GetRequest(_ context.Context, tenant, branch, id string) (Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	req, ok := m.requests[key(tenant, branch, id)]
	if !ok {
		return Request{}, ErrNotFound
	}
	return req, nil
}

func (m *MemoryStore) SaveRequest(_ context.Context, tenant, branch string, req Request, op Operation) (Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(tenant, branch, req.ID)
	if _, exists := m.requests[k]; exists {
		return Request{}, ErrConflict
	}
	req.Status = StatusPending
	m.requests[k] = req
	m.order = append(m.order, k)
	res := Operation{ID: op.ID, Kind: op.Kind, Hash: op.Hash, Result: resultJSON(RequestResult{Request: req})}
	m.ops[key(tenant, branch, op.ID)] = res
	return req, nil
}

// RequestResult is the stored create result.
type RequestResult struct {
	Request Request `json:"request"`
}

func (m *MemoryStore) Approve(_ context.Context, tenant, branch string, req Request, approver string, journal Journal, at time.Time, op Operation) (Draw, Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(tenant, branch, req.ID)
	current, ok := m.requests[k]
	if !ok {
		return Draw{}, Request{}, ErrNotFound
	}
	if current.Status != StatusPending {
		return Draw{}, Request{}, ErrConflict
	}
	if current.OwnerUserID == approver {
		return Draw{}, Request{}, rule("second_approver_required", "A second person, not the owner, must approve an owner draw.")
	}
	draw := Draw{
		ID:          newUUID(),
		BranchID:    branch,
		OwnerUserID: current.OwnerUserID,
		Direction:   current.Direction,
		AmountMinor: current.AmountMinor,
		Currency:    current.Currency,
		Purpose:     current.Purpose,
		ApprovedBy:  approver,
		VaultRef:    current.VaultRef,
		JournalID:   "owner-draw:" + current.ID,
		PostedAt:    at.UTC().Format(time.RFC3339),
	}
	current.Status = StatusApproved
	current.ApprovedBy = approver
	current.DecidedAt = at.UTC().Format(time.RFC3339)
	m.requests[k] = current
	m.draws[key(tenant, branch, draw.ID)] = draw
	m.drawOrder = append(m.drawOrder, key(tenant, branch, draw.ID))
	m.journals = append(m.journals, struct {
		Journal
		ID       string
		PostedBy string
		PostedAt time.Time
	}{Journal: journal, ID: draw.JournalID, PostedBy: approver, PostedAt: at})
	result := DecisionResult{Request: current, Draw: &draw}
	m.ops[key(tenant, branch, op.ID)] = Operation{ID: op.ID, Kind: op.Kind, Hash: op.Hash, Result: resultJSON(result)}
	return draw, current, nil
}

func (m *MemoryStore) Reject(_ context.Context, tenant, branch string, req Request, actor string, at time.Time, op Operation) (Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := key(tenant, branch, req.ID)
	current, ok := m.requests[k]
	if !ok {
		return Request{}, ErrNotFound
	}
	if current.Status != StatusPending {
		return Request{}, ErrConflict
	}
	if current.OwnerUserID == actor {
		return Request{}, rule("second_approver_required", "A second person, not the owner, must decide an owner draw.")
	}
	current.Status = StatusRejected
	current.DecidedAt = at.UTC().Format(time.RFC3339)
	m.requests[k] = current
	result := DecisionResult{Request: current}
	m.ops[key(tenant, branch, op.ID)] = Operation{ID: op.ID, Kind: op.Kind, Hash: op.Hash, Result: resultJSON(result)}
	return current, nil
}

func (m *MemoryStore) ListRequests(_ context.Context, tenant, branch string) ([]Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := []Request{}
	prefix := tenant + "|" + branch + "|"
	for _, k := range m.order {
		if req, ok := m.requests[k]; ok && strings.HasPrefix(k, prefix) {
			out = append(out, req)
		}
	}
	return out, nil
}

func (m *MemoryStore) ListDraws(_ context.Context, tenant, branch string) ([]Draw, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := []Draw{}
	prefix := tenant + "|" + branch + "|"
	for _, k := range m.drawOrder {
		if d, ok := m.draws[k]; ok && strings.HasPrefix(k, prefix) {
			out = append(out, d)
		}
	}
	return out, nil
}

func (m *MemoryStore) GetOperation(_ context.Context, tenant, branch, operationID string) (Operation, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	op, ok := m.ops[key(tenant, branch, operationID)]
	return op, ok, nil
}

// Journals returns the school journals posted by approved draws in tests.
func (m *MemoryStore) Journals() []struct {
	Journal
	ID       string
	PostedBy string
	PostedAt time.Time
} {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]struct {
		Journal
		ID       string
		PostedBy string
		PostedAt time.Time
	}, len(m.journals))
	copy(out, m.journals)
	sort.SliceStable(out, func(i, j int) bool { return out[i].PostedAt.Before(out[j].PostedAt) })
	return out
}

// MemoryVault is an in-memory ciphertext vault for tests. It mirrors the
// owner-only rule: every call is scoped by ownerUserID and stores no plaintext.
type MemoryVault struct {
	mu      sync.Mutex
	headers map[string]bool
	records map[string]vault.Record
	order   []string
}

func NewMemoryVault() *MemoryVault {
	return &MemoryVault{headers: make(map[string]bool), records: make(map[string]vault.Record)}
}

func (v *MemoryVault) UpsertHeader(_ context.Context, ownerUserID string, keyVersion int, check []byte) error {
	if ownerUserID == "" || keyVersion <= 0 || len(check) == 0 {
		return vault.ErrInvalidInput
	}
	v.mu.Lock()
	defer v.mu.Unlock()
	v.headers[ownerUserID] = true
	return nil
}

func (v *MemoryVault) Append(_ context.Context, ownerUserID string, r vault.Record) error {
	if ownerUserID == "" || r.RecordType == "" || len(r.Ciphertext) == 0 || len(r.Nonce) == 0 || r.DeviceOperationID == "" || r.KeyVersion <= 0 {
		return vault.ErrInvalidInput
	}
	v.mu.Lock()
	defer v.mu.Unlock()
	if !v.headers[ownerUserID] {
		return ErrVaultHeaderMissing
	}
	k := ownerUserID + "|" + r.DeviceOperationID
	if _, exists := v.records[k]; exists {
		return nil
	}
	r.OwnerUserID = ownerUserID
	r.ID = newUUID()
	v.records[k] = r
	v.order = append(v.order, k)
	return nil
}

func (v *MemoryVault) List(_ context.Context, ownerUserID string) ([]vault.Record, error) {
	v.mu.Lock()
	defer v.mu.Unlock()
	out := []vault.Record{}
	for _, k := range v.order {
		r, ok := v.records[k]
		if ok && r.OwnerUserID == ownerUserID {
			out = append(out, r)
		}
	}
	return out, nil
}

func (v *MemoryVault) Close() error { return nil }

var _ vault.Store = (*MemoryVault)(nil)
