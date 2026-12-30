package ownerdraw

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists owner draw requests, posted draws, school journals,
// audit events and idempotent operations. Approval posts the journal and the
// owner_draws row in one transaction, so the school cannot see half a bridge.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrScope)
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(8)
	db.SetMaxIdleConns(4)
	db.SetConnMaxLifetime(5 * time.Minute)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("ownerdraw: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func (s *PostgresStore) ready() error {
	if s == nil || s.db == nil {
		return ErrStore
	}
	return nil
}

func setTenantContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true),
		       set_config('app.permissions', 'owner_draw.read,owner_draw.post', true)`, tenant, branch)
	return err
}

func (s *PostgresStore) insertOperation(ctx context.Context, tx *sql.Tx, tenant, branch string, op Operation) error {
	var result any
	if len(op.Result) > 0 {
		result = string(op.Result)
	}
	_, err := tx.ExecContext(ctx, `
		INSERT INTO school.owner_draw_operations
		  (tenant_id, branch_id, operation_id, kind, hash, result)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6::jsonb)`,
		tenant, branch, op.ID, op.Kind, op.Hash, result)
	return err
}

func (s *PostgresStore) GetOperation(ctx context.Context, tenant, branch, operationID string) (Operation, bool, error) {
	if err := s.ready(); err != nil {
		return Operation{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Operation{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Operation{}, false, err
	}
	var op Operation
	var result []byte
	err = tx.QueryRowContext(ctx, `
		SELECT operation_id, kind, hash, result
		FROM school.owner_draw_operations
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
		tenant, branch, operationID).Scan(&op.ID, &op.Kind, &op.Hash, &result)
	if errors.Is(err, sql.ErrNoRows) {
		return Operation{}, false, nil
	}
	if err != nil {
		return Operation{}, false, err
	}
	op.Result = result
	return op, true, nil
}

const requestColumns = `id::text, branch_id::text, requested_by::text, owner_user_id::text,
	direction, amount_minor, currency, purpose, vault_ref::text, status,
	coalesce(approved_by::text, ''), decided_at, created_at`

func scanRequest(scan func(dest ...any) error) (Request, error) {
	var req Request
	var decided sql.NullTime
	var created time.Time
	if err := scan(&req.ID, &req.BranchID, &req.RequestedBy, &req.OwnerUserID,
		&req.Direction, &req.AmountMinor, &req.Currency, &req.Purpose, &req.VaultRef, &req.Status,
		&req.ApprovedBy, &decided, &created); err != nil {
		return Request{}, err
	}
	if decided.Valid {
		req.DecidedAt = decided.Time.UTC().Format(time.RFC3339)
	}
	req.CreatedAt = created.UTC().Format(time.RFC3339)
	return req, nil
}

const drawColumns = `id::text, branch_id::text, owner_user_id::text, direction, amount_minor,
	currency, purpose, approved_by::text, vault_ref::text, idempotency_key, posted_at`

func scanDraw(scan func(dest ...any) error) (Draw, error) {
	var d Draw
	var idempotency string
	var posted time.Time
	if err := scan(&d.ID, &d.BranchID, &d.OwnerUserID, &d.Direction, &d.AmountMinor,
		&d.Currency, &d.Purpose, &d.ApprovedBy, &d.VaultRef, &idempotency, &posted); err != nil {
		return Draw{}, err
	}
	// The ledger journal idempotency key is "owner-draw:<requestId>".
	d.JournalID = "owner-draw:" + idempotency
	d.PostedAt = posted.UTC().Format(time.RFC3339)
	return d, nil
}

func (s *PostgresStore) GetRequest(ctx context.Context, tenant, branch, id string) (Request, error) {
	if err := s.ready(); err != nil {
		return Request{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Request{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Request{}, err
	}
	row := tx.QueryRowContext(ctx, `SELECT `+requestColumns+`
		FROM school.owner_draw_requests
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`, tenant, branch, id)
	req, err := scanRequest(row.Scan)
	if errors.Is(err, sql.ErrNoRows) {
		return Request{}, ErrNotFound
	}
	return req, err
}

func (s *PostgresStore) SaveRequest(ctx context.Context, tenant, branch string, req Request, op Operation) (Request, error) {
	if err := s.ready(); err != nil {
		return Request{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Request{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Request{}, err
	}
	row := tx.QueryRowContext(ctx, `
		INSERT INTO school.owner_draw_requests
		  (tenant_id, branch_id, id, owner_user_id, requested_by, direction, amount_minor,
		   currency, purpose, vault_ref, status, created_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, $6, $7, $8, $9, $10::uuid, 'pending', $11::timestamptz)
		RETURNING `+requestColumns,
		tenant, branch, req.ID, req.OwnerUserID, req.RequestedBy, req.Direction, req.AmountMinor,
		req.Currency, req.Purpose, req.VaultRef, req.CreatedAt)
	saved, err := scanRequest(row.Scan)
	if err != nil {
		return Request{}, mapWriteError(err)
	}
	op.Result = resultJSON(RequestResult{Request: saved})
	if err := s.insertOperation(ctx, tx, tenant, branch, op); err != nil {
		return Request{}, mapWriteError(err)
	}
	if err := tx.Commit(); err != nil {
		return Request{}, mapWriteError(err)
	}
	return saved, nil
}

func ensureAccount(ctx context.Context, tx *sql.Tx, tenant, code, name, kind string) (string, error) {
	var id string
	err := tx.QueryRowContext(ctx, `
		INSERT INTO school.ledger_accounts (tenant_id, code, name, kind)
		VALUES ($1::uuid, $2, $3, $4)
		ON CONFLICT (tenant_id, code) DO UPDATE SET name = EXCLUDED.name
		RETURNING id::text`, tenant, code, name, kind).Scan(&id)
	return id, err
}

func (s *PostgresStore) loadRequestForUpdate(ctx context.Context, tx *sql.Tx, tenant, branch, id string) (Request, error) {
	row := tx.QueryRowContext(ctx, `SELECT `+requestColumns+`
		FROM school.owner_draw_requests
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		FOR UPDATE`, tenant, branch, id)
	req, err := scanRequest(row.Scan)
	if errors.Is(err, sql.ErrNoRows) {
		return Request{}, ErrNotFound
	}
	return req, err
}

func (s *PostgresStore) Approve(ctx context.Context, tenant, branch string, req Request, approver string, journal Journal, at time.Time, op Operation) (Draw, Request, error) {
	if err := s.ready(); err != nil {
		return Draw{}, Request{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Draw{}, Request{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Draw{}, Request{}, err
	}
	current, err := s.loadRequestForUpdate(ctx, tx, tenant, branch, req.ID)
	if err != nil {
		return Draw{}, Request{}, err
	}
	if current.Status != StatusPending {
		return Draw{}, Request{}, rule("request_already_decided", "This owner draw request was already decided.")
	}
	if current.OwnerUserID == approver {
		return Draw{}, Request{}, rule("second_approver_required", "A second person, not the owner, must approve an owner draw.")
	}

	drawID := newUUID()
	now := at.UTC()
	var journalID string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.journals
		  (tenant_id, branch_id, currency, memo, idempotency_key, posted_by, posted_at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6::uuid, $7::timestamptz)
		RETURNING id::text`,
		tenant, branch, journal.Currency, journal.Memo, journal.IdempotencyKey, approver, now).Scan(&journalID)
	if err != nil {
		return Draw{}, Request{}, mapWriteError(err)
	}
	for i, line := range journal.Lines {
		name := "Owner drawing"
		kind := "equity"
		switch line.AccountCode {
		case "CASH":
			name, kind = "Cash and bank", "asset"
		case "OWNER_LOAN":
			name, kind = "Owner loan to school", "liability"
		}
		accountID, err := ensureAccount(ctx, tx, tenant, line.AccountCode, name, kind)
		if err != nil {
			return Draw{}, Request{}, err
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.journal_lines
			  (tenant_id, journal_id, line_no, account_id, debit_minor, credit_minor)
			VALUES ($1::uuid, $2::uuid, $3, $4::uuid, $5, $6)`,
			tenant, journalID, i+1, accountID, line.DebitMinor, line.CreditMinor); err != nil {
			return Draw{}, Request{}, mapWriteError(err)
		}
	}

	row := tx.QueryRowContext(ctx, `
		INSERT INTO school.owner_draws
		  (id, tenant_id, branch_id, owner_user_id, direction, amount_minor, currency, purpose,
		   approved_by, vault_ref, idempotency_key, posted_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9::uuid, $10::uuid, $11, $12::timestamptz)
		RETURNING `+drawColumns,
		drawID, tenant, branch, current.OwnerUserID, current.Direction, current.AmountMinor,
		current.Currency, current.Purpose, approver, current.VaultRef, current.ID, now)
	draw, err := scanDraw(row.Scan)
	if err != nil {
		return Draw{}, Request{}, mapWriteError(err)
	}

	row = tx.QueryRowContext(ctx, `
		UPDATE school.owner_draw_requests
		SET status = 'approved', approved_by = $4::uuid, decided_at = $5::timestamptz, revision = revision + 1
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid AND status = 'pending'
		RETURNING `+requestColumns, tenant, branch, current.ID, approver, now)
	decided, err := scanRequest(row.Scan)
	if errors.Is(err, sql.ErrNoRows) {
		return Draw{}, Request{}, ErrConflict
	}
	if err != nil {
		return Draw{}, Request{}, err
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'owner_draw.posted', 'owner_draw', $4, $5, $6)`,
		tenant, branch, approver, drawID,
		fmt.Sprintf("direction=%s amount=%d currency=%s", current.Direction, current.AmountMinor, current.Currency),
		current.ID); err != nil {
		return Draw{}, Request{}, mapWriteError(err)
	}

	result := DecisionResult{Request: decided, Draw: &draw}
	op.Result = resultJSON(result)
	if err := s.insertOperation(ctx, tx, tenant, branch, op); err != nil {
		return Draw{}, Request{}, mapWriteError(err)
	}
	if err := tx.Commit(); err != nil {
		return Draw{}, Request{}, mapWriteError(err)
	}
	// draw.JournalID and draw.PostedAt come from drawColumns so the first
	// response and a replayed operation return the same values.
	return draw, decided, nil
}

func (s *PostgresStore) Reject(ctx context.Context, tenant, branch string, req Request, actor string, at time.Time, op Operation) (Request, error) {
	if err := s.ready(); err != nil {
		return Request{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Request{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Request{}, err
	}
	current, err := s.loadRequestForUpdate(ctx, tx, tenant, branch, req.ID)
	if err != nil {
		return Request{}, err
	}
	if current.Status != StatusPending {
		return Request{}, rule("request_already_decided", "This owner draw request was already decided.")
	}
	if current.OwnerUserID == actor {
		return Request{}, rule("second_approver_required", "A second person, not the owner, must decide an owner draw.")
	}
	now := at.UTC()
	row := tx.QueryRowContext(ctx, `
		UPDATE school.owner_draw_requests
		SET status = 'rejected', decided_at = $4::timestamptz, revision = revision + 1
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid AND status = 'pending'
		RETURNING `+requestColumns, tenant, branch, current.ID, now)
	decided, err := scanRequest(row.Scan)
	if errors.Is(err, sql.ErrNoRows) {
		return Request{}, ErrConflict
	}
	if err != nil {
		return Request{}, err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'owner_draw.rejected', 'owner_draw', $4, '', $5)`,
		tenant, branch, actor, current.ID, current.ID); err != nil {
		return Request{}, mapWriteError(err)
	}
	result := DecisionResult{Request: decided}
	op.Result = resultJSON(result)
	if err := s.insertOperation(ctx, tx, tenant, branch, op); err != nil {
		return Request{}, mapWriteError(err)
	}
	if err := tx.Commit(); err != nil {
		return Request{}, mapWriteError(err)
	}
	return decided, nil
}

func (s *PostgresStore) ListRequests(ctx context.Context, tenant, branch string) ([]Request, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `SELECT `+requestColumns+`
		FROM school.owner_draw_requests
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY created_at DESC, id`, tenant, branch)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Request{}
	for rows.Next() {
		req, err := scanRequest(rows.Scan)
		if err != nil {
			return nil, err
		}
		out = append(out, req)
	}
	return out, rows.Err()
}

func (s *PostgresStore) ListDraws(ctx context.Context, tenant, branch string) ([]Draw, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `SELECT `+drawColumns+`
		FROM school.owner_draws
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY posted_at DESC, id`, tenant, branch)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Draw{}
	for rows.Next() {
		d, err := scanDraw(rows.Scan)
		if err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

func mapWriteError(err error) error {
	if err == nil {
		return nil
	}
	if errors.Is(err, ErrOpConflict) || errors.Is(err, ErrConflict) || errors.Is(err, ErrNotFound) {
		return err
	}
	var ruleErr *RuleError
	if errors.As(err, &ruleErr) {
		return err
	}
	text := strings.ToLower(err.Error())
	if strings.Contains(text, "duplicate key") || strings.Contains(text, "already exists") {
		return ErrOpConflict
	}
	if strings.Contains(text, "security") || strings.Contains(text, "row-level") || strings.Contains(text, "permission denied") {
		return ErrConflict
	}
	return err
}
