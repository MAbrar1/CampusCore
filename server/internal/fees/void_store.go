package fees

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"
)

// MemoryVoidStore holds void requests in memory for unit tests and a service
// without a database. The production store is AuditVoidStore.
type MemoryVoidStore struct {
	mu    sync.Mutex
	items map[string]VoidRequest
}

func NewMemoryVoidStore() *MemoryVoidStore {
	return &MemoryVoidStore{items: map[string]VoidRequest{}}
}

func memoryVoidKey(tenant, branch, id string) string {
	return tenant + "|" + branch + "|" + id
}

func (m *MemoryVoidStore) Get(_ context.Context, tenantID, branchID, requestID string) (VoidRequest, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	req, ok := m.items[memoryVoidKey(strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(requestID))]
	return req, ok, nil
}

func (m *MemoryVoidStore) Create(_ context.Context, tenantID, branchID string, req VoidRequest) (VoidRequest, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := memoryVoidKey(strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(req.ID))
	if existing, ok := m.items[key]; ok {
		return existing, false, nil
	}
	m.items[key] = req
	return req, true, nil
}

func (m *MemoryVoidStore) Update(_ context.Context, tenantID, branchID string, req VoidRequest) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := memoryVoidKey(strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(req.ID))
	existing, ok := m.items[key]
	if !ok {
		return fmt.Errorf("%w: %s", ErrVoidNotFound, req.ID)
	}
	if existing.State != VoidPending {
		return ErrVoidAlreadyDecided
	}
	m.items[key] = req
	return nil
}

func (m *MemoryVoidStore) List(_ context.Context, tenantID, branchID string) ([]VoidRequest, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	prefix := strings.TrimSpace(tenantID) + "|" + strings.TrimSpace(branchID) + "|"
	out := make([]VoidRequest, 0, len(m.items))
	for key, req := range m.items {
		if strings.HasPrefix(key, prefix) {
			out = append(out, req)
		}
	}
	sortVoidRequests(out)
	return out, nil
}

// AuditVoidStore keeps the void request and decision trail in the append-only
// tenant audit chain. It needs no new table: the request and decision are two
// audit events with the same request_id, and the receipt facts come from the
// ledger row the event names.
//
// Events:
//   - fees.void.requested (actor = requester, reason = request reason)
//   - fees.void.approved or fees.void.rejected (actor = approver)
type AuditVoidStore struct {
	store *PostgresStore
}

func NewAuditVoidStore(store *PostgresStore) *AuditVoidStore {
	return &AuditVoidStore{store: store}
}

const voidActionRequested = "fees.void.requested"
const voidActionApproved = "fees.void.approved"
const voidActionRejected = "fees.void.rejected"

func (s *AuditVoidStore) db() (*sql.DB, error) {
	if s == nil || s.store == nil || s.store.db == nil {
		return nil, ErrStoreClosed
	}
	return s.store.db, nil
}

func (s *AuditVoidStore) Get(
	ctx context.Context, tenantID, branchID, requestID string,
) (VoidRequest, bool, error) {
	db, err := s.db()
	if err != nil {
		return VoidRequest{}, false, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	id := strings.TrimSpace(requestID)
	if tenant == "" || branch == "" || id == "" {
		return VoidRequest{}, false, ErrScope
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return VoidRequest{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return VoidRequest{}, false, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT request_id, coalesce(reason,''), actor_user_id::text, action,
		       target_id, created_at
		FROM school.tenant_audit_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND request_id = $3
		  AND action IN ('fees.void.requested','fees.void.approved','fees.void.rejected')
		ORDER BY seq`, tenant, branch, id)
	if err != nil {
		return VoidRequest{}, false, mapFeeSQLError(err)
	}
	defer rows.Close()
	req, found, err := scanVoidEvents(rows)
	if err != nil {
		return VoidRequest{}, false, err
	}
	if !found {
		return VoidRequest{}, false, nil
	}
	if err := attachVoidLedger(ctx, tx, tenant, branch, &req); err != nil {
		return VoidRequest{}, false, err
	}
	return req, true, tx.Commit()
}

func (s *AuditVoidStore) Create(
	ctx context.Context, tenantID, branchID string, req VoidRequest,
) (VoidRequest, bool, error) {
	db, err := s.db()
	if err != nil {
		return VoidRequest{}, false, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" || strings.TrimSpace(req.ID) == "" {
		return VoidRequest{}, false, ErrScope
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return VoidRequest{}, false, err
	}
	defer func() { _ = tx.Rollback() }()

	// Serialise creations for the same request, so two taps create one request.
	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtext('fees.void:' || $1 || ':' || $2))`,
		tenant, req.ID); err != nil {
		return VoidRequest{}, false, mapFeeSQLError(err)
	}
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return VoidRequest{}, false, err
	}

	rows, err := tx.QueryContext(ctx, `
		SELECT request_id, coalesce(reason,''), actor_user_id::text, action,
		       target_id, created_at
		FROM school.tenant_audit_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND request_id = $3
		  AND action IN ('fees.void.requested','fees.void.approved','fees.void.rejected')
		ORDER BY seq`, tenant, branch, req.ID)
	if err != nil {
		return VoidRequest{}, false, mapFeeSQLError(err)
	}
	existing, found, err := scanVoidEvents(rows)
	_ = rows.Close()
	if err != nil {
		return VoidRequest{}, false, err
	}
	if found {
		if err := attachVoidLedger(ctx, tx, tenant, branch, &existing); err != nil {
			return VoidRequest{}, false, err
		}
		return existing, false, tx.Commit()
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'fees.void.requested', 'fee_receipt', $4, $5, $6)`,
		tenant, branch, req.RequestedBy, req.ReceiptKey, req.Reason, req.ID); err != nil {
		return VoidRequest{}, false, mapFeeSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return VoidRequest{}, false, mapFeeSQLError(err)
	}
	return req, true, nil
}

func (s *AuditVoidStore) Update(
	ctx context.Context, tenantID, branchID string, req VoidRequest,
) error {
	db, err := s.db()
	if err != nil {
		return err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" || strings.TrimSpace(req.ID) == "" ||
		strings.TrimSpace(req.DecidedBy) == "" {
		return ErrScope
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtext('fees.void:' || $1 || ':' || $2))`,
		tenant, req.ID); err != nil {
		return mapFeeSQLError(err)
	}
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return err
	}

	var state string
	err = tx.QueryRowContext(ctx, `
		SELECT CASE
		  WHEN bool_or(action = 'fees.void.approved') THEN 'approved'
		  WHEN bool_or(action = 'fees.void.rejected') THEN 'rejected'
		  ELSE 'pending' END
		FROM school.tenant_audit_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND request_id = $3
		  AND action IN ('fees.void.requested','fees.void.approved','fees.void.rejected')`,
		tenant, branch, req.ID).Scan(&state)
	if err != nil {
		return mapFeeSQLError(err)
	}
	if state != VoidPending {
		return ErrVoidAlreadyDecided
	}
	action := voidActionRejected
	if req.State == VoidApproved {
		action = voidActionApproved
	}
	reason := strings.TrimSpace(req.DecisionReason)
	if reason == "" {
		reason = req.Reason
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'fee_receipt', $5, $6, $7)`,
		tenant, branch, req.DecidedBy, action, req.ReceiptKey, reason, req.ID); err != nil {
		return mapFeeSQLError(err)
	}
	return tx.Commit()
}

func (s *AuditVoidStore) List(
	ctx context.Context, tenantID, branchID string,
) ([]VoidRequest, error) {
	db, err := s.db()
	if err != nil {
		return nil, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrScope
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT request_id, coalesce(reason,''), actor_user_id::text, action,
		       target_id, created_at
		FROM school.tenant_audit_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND action IN ('fees.void.requested','fees.void.approved','fees.void.rejected')
		ORDER BY seq`, tenant, branch)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}
	defer rows.Close()

	byID := map[string]*VoidRequest{}
	order := []string{}
	for rows.Next() {
		var requestID, reason, actor, action, targetID string
		var createdAt sql.NullTime
		if err := rows.Scan(&requestID, &reason, &actor, &action, &targetID, &createdAt); err != nil {
			return nil, mapFeeSQLError(err)
		}
		req := byID[requestID]
		if req == nil {
			id := requestID
			req = &VoidRequest{
				ID: id, TenantID: tenant, BranchID: branch,
				ReceiptKey: targetID, State: VoidPending,
			}
			byID[requestID] = req
			order = append(order, requestID)
		}
		at := timeOrZero(createdAt)
		switch action {
		case voidActionRequested:
			req.Reason = reason
			req.RequestedBy = actor
			req.RequestedAt = at
			if req.ReceiptKey == "" {
				req.ReceiptKey = targetID
			}
		case voidActionApproved:
			req.State = VoidApproved
			req.DecidedBy = actor
			req.DecisionReason = reason
			req.DecidedAt = at
		case voidActionRejected:
			req.State = VoidRejected
			req.DecidedBy = actor
			req.DecisionReason = reason
			req.DecidedAt = at
		}
	}
	if err := rows.Err(); err != nil {
		return nil, mapFeeSQLError(err)
	}
	out := make([]VoidRequest, 0, len(order))
	for _, id := range order {
		req := *byID[id]
		if err := attachVoidLedger(ctx, tx, tenant, branch, &req); err != nil {
			return nil, err
		}
		out = append(out, req)
	}
	sortVoidRequests(out)
	return out, tx.Commit()
}

func timeOrZero(v sql.NullTime) time.Time {
	if v.Valid {
		return v.Time.UTC()
	}
	return time.Time{}
}

func scanVoidEvents(rows *sql.Rows) (VoidRequest, bool, error) {
	defer rows.Close()
	var req VoidRequest
	found := false
	for rows.Next() {
		var requestID, reason, actor, action, targetID string
		var createdAt sql.NullTime
		if err := rows.Scan(&requestID, &reason, &actor, &action, &targetID, &createdAt); err != nil {
			return VoidRequest{}, false, mapFeeSQLError(err)
		}
		if !found {
			found = true
			req = VoidRequest{ID: requestID, ReceiptKey: targetID, State: VoidPending}
		}
		at := timeOrZero(createdAt)
		switch action {
		case voidActionRequested:
			req.Reason = reason
			req.RequestedBy = actor
			req.RequestedAt = at
		case voidActionApproved:
			req.State = VoidApproved
			req.DecidedBy = actor
			req.DecisionReason = reason
			req.DecidedAt = at
		case voidActionRejected:
			req.State = VoidRejected
			req.DecidedBy = actor
			req.DecisionReason = reason
			req.DecidedAt = at
		}
	}
	if err := rows.Err(); err != nil {
		return VoidRequest{}, false, mapFeeSQLError(err)
	}
	return req, found, nil
}

func attachVoidLedger(
	ctx context.Context, tx *sql.Tx, tenant, branch string, req *VoidRequest,
) error {
	if req == nil || strings.TrimSpace(req.ReceiptKey) == "" {
		return nil
	}
	var student, currency string
	var amount int64
	err := tx.QueryRowContext(ctx, `
		SELECT student_id::text, amount_minor, currency
		FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND idempotency_key = $3`,
		tenant, branch, req.ReceiptKey).Scan(&student, &amount, &currency)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return mapFeeSQLError(err)
	}
	req.StudentID = student
	req.AmountMinor = amount
	req.Currency = strings.TrimSpace(currency)
	req.ReversalKey = ReversalKey(req.ReceiptKey)
	var reversalID string
	err = tx.QueryRowContext(ctx, `
		SELECT id::text FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND idempotency_key = $3`,
		tenant, branch, req.ReversalKey).Scan(&reversalID)
	if err == nil {
		req.ReversalID = reversalID
	} else if !errors.Is(err, sql.ErrNoRows) {
		return mapFeeSQLError(err)
	}
	return nil
}
