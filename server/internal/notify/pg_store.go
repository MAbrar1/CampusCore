package notify

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists notices in school.notice_dispatches and
// school.notice_attempts under tenant and branch row-level security.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the notify store and checks connectivity.
func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrInvalid)
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	db.SetMaxIdleConns(2)
	db.SetConnMaxLifetime(5 * time.Minute)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("notify: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

// NewPostgresStore wraps an existing database handle.
func NewPostgresStore(db *sql.DB) (*PostgresStore, error) {
	if db == nil {
		return nil, fmt.Errorf("%w: nil database", ErrInvalid)
	}
	return &PostgresStore{db: db}, nil
}

// Close releases the connections.
func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func (s *PostgresStore) ready() error {
	if s == nil || s.db == nil {
		return fmt.Errorf("%w: store is not open", ErrInvalid)
	}
	return nil
}

func setNotifyBranchContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenant, branch)
	return mapNotifySQLError(err)
}

// setNotifyTenantAdminContext opens tenant-wide read scope for the monthly cost
// meter. Caps are per tenant, so the meter must sum every branch of the tenant.
func setNotifyTenantAdminContext(ctx context.Context, tx *sql.Tx, tenant string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', '', true),
		       set_config('app.tenant_admin', 'true', true)`, tenant)
	return mapNotifySQLError(err)
}

type notifySQLStater interface{ SQLState() string }

func mapNotifySQLError(err error) error {
	if err == nil {
		return nil
	}
	var state notifySQLStater
	if !errors.As(err, &state) {
		return err
	}
	switch state.SQLState() {
	case "22P02", "23503", "23514":
		return fmt.Errorf("%w: invalid value", ErrInvalid)
	case "23505":
		return ErrConflict
	}
	return err
}

// FindDispatch returns the stored result for an operation in this branch.
func (s *PostgresStore) FindDispatch(ctx context.Context, tenantID, branchID, operationID string) (DispatchRecord, bool, error) {
	if err := s.ready(); err != nil {
		return DispatchRecord{}, false, err
	}
	tenant, branch, operation := strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(operationID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return DispatchRecord{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setNotifyBranchContext(ctx, tx, tenant, branch); err != nil {
		return DispatchRecord{}, false, err
	}
	var record DispatchRecord
	var status, channel string
	var attemptsRaw []byte
	err = tx.QueryRowContext(ctx, `
		SELECT operation_id, fingerprint, status, coalesce(channel, ''), attempts
		FROM school.notice_dispatches
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
		tenant, branch, operation).Scan(&record.OperationID, &record.Fingerprint, &status, &channel, &attemptsRaw)
	if errors.Is(err, sql.ErrNoRows) {
		return DispatchRecord{}, false, nil
	}
	if err != nil {
		return DispatchRecord{}, false, mapNotifySQLError(err)
	}
	var attempts []Attempt
	if err := json.Unmarshal(attemptsRaw, &attempts); err != nil {
		return DispatchRecord{}, false, fmt.Errorf("%w: stored attempts are malformed", ErrInvalid)
	}
	record.TenantID = tenant
	record.BranchID = branch
	record.Result = DispatchResult{
		OperationID: record.OperationID,
		Status:      DispatchStatus(status),
		Channel:     Channel(channel),
		Attempts:    attempts,
	}
	if err := tx.Commit(); err != nil {
		return DispatchRecord{}, false, mapNotifySQLError(err)
	}
	return record, true, nil
}

// SaveDispatch inserts one dispatch and, when present, its accepted attempt in
// the same transaction. A repeated operation id conflicts and never replaces
// stored state.
func (s *PostgresStore) SaveDispatch(ctx context.Context, record DispatchRecord) error {
	if err := s.ready(); err != nil {
		return err
	}
	tenant, branch := strings.TrimSpace(record.TenantID), strings.TrimSpace(record.BranchID)
	operation := strings.TrimSpace(record.OperationID)
	if tenant == "" || branch == "" || operation == "" || strings.TrimSpace(record.Fingerprint) == "" {
		return fmt.Errorf("%w: dispatch identity is required", ErrInvalid)
	}
	attemptsRaw, err := json.Marshal(cloneDispatch(record.Result).Attempts)
	if err != nil {
		return fmt.Errorf("%w: cannot encode attempts", ErrInvalid)
	}
	if record.Attempt != nil {
		if record.Attempt.CostMinor < 0 || strings.TrimSpace(record.Month) == "" {
			return fmt.Errorf("%w: attempt cost and month are required", ErrInvalid)
		}
		if record.Attempt.Status == AttemptBlocked || record.Attempt.Status == AttemptFailed {
			return fmt.Errorf("%w: only accepted attempts are stored as attempts", ErrInvalid)
		}
		if strings.TrimSpace(record.Attempt.ProviderMessageID) == "" {
			return fmt.Errorf("%w: provider message id is required", ErrInvalid)
		}
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setNotifyBranchContext(ctx, tx, tenant, branch); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.notice_dispatches
		  (tenant_id, branch_id, operation_id, fingerprint, status, channel, attempts)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, NULLIF($6, ''), $7::jsonb)`,
		tenant, branch, operation, record.Fingerprint, string(record.Result.Status),
		string(record.Result.Channel), string(attemptsRaw)); err != nil {
		return mapNotifySQLError(err)
	}
	if record.Attempt != nil {
		attempt := record.Attempt
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.notice_attempts
			  (tenant_id, branch_id, provider_message_id, channel, status, cost_minor, budget_month)
			VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7)`,
			tenant, branch, attempt.ProviderMessageID, string(attempt.Channel),
			string(attempt.Status), attempt.CostMinor, strings.TrimSpace(record.Month)); err != nil {
			return mapNotifySQLError(err)
		}
	}
	if err := tx.Commit(); err != nil {
		return mapNotifySQLError(err)
	}
	return nil
}

// Spent sums accepted attempt costs for the tenant, month and channel.
func (s *PostgresStore) Spent(ctx context.Context, tenantID, month string, channel Channel) (int64, error) {
	if err := s.ready(); err != nil {
		return 0, err
	}
	tenant, month := strings.TrimSpace(tenantID), strings.TrimSpace(month)
	if tenant == "" || month == "" {
		return 0, fmt.Errorf("%w: tenant and month are required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setNotifyTenantAdminContext(ctx, tx, tenant); err != nil {
		return 0, err
	}
	var total int64
	if err := tx.QueryRowContext(ctx, `
		SELECT coalesce(sum(cost_minor), 0)::bigint
		FROM school.notice_attempts
		WHERE tenant_id = $1::uuid AND budget_month = $2 AND channel = $3`,
		tenant, month, string(channel)).Scan(&total); err != nil {
		return 0, mapNotifySQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return 0, mapNotifySQLError(err)
	}
	return total, nil
}

// GetAttempt returns one stored attempt scoped to its branch.
func (s *PostgresStore) GetAttempt(ctx context.Context, tenantID, branchID, providerMessageID string) (StoredAttempt, bool, error) {
	if err := s.ready(); err != nil {
		return StoredAttempt{}, false, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	messageID := strings.TrimSpace(providerMessageID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredAttempt{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setNotifyBranchContext(ctx, tx, tenant, branch); err != nil {
		return StoredAttempt{}, false, err
	}
	var out StoredAttempt
	var channel, status string
	err = tx.QueryRowContext(ctx, `
		SELECT provider_message_id, channel, status, cost_minor, budget_month
		FROM school.notice_attempts
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND provider_message_id = $3`,
		tenant, branch, messageID).Scan(
		&out.ProviderMessageID, &channel, &status, &out.CostMinor, &out.Month)
	if errors.Is(err, sql.ErrNoRows) {
		return StoredAttempt{}, false, nil
	}
	if err != nil {
		return StoredAttempt{}, false, mapNotifySQLError(err)
	}
	out.TenantID = tenant
	out.BranchID = branch
	out.Channel = Channel(channel)
	out.Status = AttemptStatus(status)
	if err := tx.Commit(); err != nil {
		return StoredAttempt{}, false, mapNotifySQLError(err)
	}
	return out, true, nil
}

// UpdateAttempt records reconciled status and actual cost for one attempt.
func (s *PostgresStore) UpdateAttempt(ctx context.Context, tenantID, branchID, providerMessageID string, status AttemptStatus, costMinor int64) (StoredAttempt, error) {
	if err := s.ready(); err != nil {
		return StoredAttempt{}, err
	}
	if costMinor < 0 {
		return StoredAttempt{}, fmt.Errorf("%w: cost must not be negative", ErrInvalid)
	}
	switch status {
	case AttemptAccepted, AttemptSent, AttemptDelivered, AttemptFailed:
	default:
		return StoredAttempt{}, fmt.Errorf("%w: invalid reconciled status", ErrInvalid)
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	messageID := strings.TrimSpace(providerMessageID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredAttempt{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setNotifyBranchContext(ctx, tx, tenant, branch); err != nil {
		return StoredAttempt{}, err
	}
	var out StoredAttempt
	var channel, storedStatus string
	err = tx.QueryRowContext(ctx, `
		UPDATE school.notice_attempts
		SET status = $4, cost_minor = $5
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND provider_message_id = $3
		RETURNING provider_message_id, channel, status, cost_minor, budget_month`,
		tenant, branch, messageID, string(status), costMinor).Scan(
		&out.ProviderMessageID, &channel, &storedStatus, &out.CostMinor, &out.Month)
	if errors.Is(err, sql.ErrNoRows) {
		return StoredAttempt{}, fmt.Errorf("%w: %s", ErrNotFound, messageID)
	}
	if err != nil {
		return StoredAttempt{}, mapNotifySQLError(err)
	}
	out.TenantID = tenant
	out.BranchID = branch
	out.Channel = Channel(channel)
	out.Status = AttemptStatus(storedStatus)
	if err := tx.Commit(); err != nil {
		return StoredAttempt{}, mapNotifySQLError(err)
	}
	return out, nil
}

var _ Store = (*PostgresStore)(nil)
