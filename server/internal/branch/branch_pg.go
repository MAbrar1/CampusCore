package branch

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

const branchColumns = `id::text, tenant_id::text, branch_code, branch_name, timezone_id,
	status, assigned_by::text, created_at`

const requestColumns = `id::text, tenant_id::text, requested_by_subject, requested_name,
	requested_timezone, rationale, state, requested_at, coalesce(decided_by::text,''),
	coalesce(decision_reason,''), coalesce(decided_at, 'epoch'::timestamptz)`

// PostgresStore persists branches in platform.tenant_branches and requests in
// platform.branch_requests. Only the platform control plane writes these tables.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgresStore(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrInvalid)
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(8)
	db.SetMaxIdleConns(4)
	db.SetConnMaxLifetime(5 * time.Minute)

	pingCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("branch: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func scanBranch(row interface{ Scan(...any) error }) (Branch, error) {
	var b Branch
	if err := row.Scan(&b.ID, &b.TenantID, &b.Code, &b.Name, &b.Timezone, &b.Status,
		&b.AssignedBy, &b.CreatedAt); err != nil {
		return Branch{}, err
	}
	b.CreatedAt = b.CreatedAt.UTC()
	return b, nil
}

func scanRequest(row interface{ Scan(...any) error }) (Request, error) {
	var r Request
	var decidedAt time.Time
	if err := row.Scan(&r.ID, &r.TenantID, &r.RequestedBy, &r.Name, &r.Timezone, &r.Rationale,
		&r.State, &r.RequestedAt, &r.DecidedBy, &r.DecisionReason, &decidedAt); err != nil {
		return Request{}, err
	}
	r.RequestedAt = r.RequestedAt.UTC()
	if decidedAt.Year() > 1 {
		r.DecidedAt = decidedAt.UTC()
	}
	return r, nil
}

// BranchLimit implements QuotaSource from the tenant entitlement row so the same store
// can back both persistence and the quota check.
func (s *PostgresStore) BranchLimit(ctx context.Context, tenantID string) (int, error) {
	if s == nil || s.db == nil {
		return 0, ErrNoStore
	}
	var raw []byte
	err := s.db.QueryRowContext(ctx, `
		SELECT value_json FROM platform.tenant_entitlements
		WHERE tenant_id = $1::uuid AND entitlement_key IN ('branches', 'branch_quota')
		ORDER BY entitlement_key LIMIT 1`, tenantID).Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	limit, err := parseLimit(raw)
	if err != nil {
		return 0, err
	}
	return limit, nil
}

func parseLimit(raw []byte) (int, error) {
	// Accept {"limit": 3}, {"branches": 3} or a bare number; anything else is ignored so a
	// malformed entitlement cannot silently become unlimited.
	var obj map[string]any
	if err := json.Unmarshal(raw, &obj); err == nil {
		for _, key := range []string{"limit", "branches", "branch_limit"} {
			if v, ok := obj[key]; ok {
				if f, ok := v.(float64); ok && f >= 0 {
					return int(f), nil
				}
			}
		}
		return 0, nil
	}
	var n int
	if err := json.Unmarshal(raw, &n); err == nil && n >= 0 {
		return n, nil
	}
	return 0, fmt.Errorf("%w: branch entitlement is not a number", ErrInvalid)
}

func (s *PostgresStore) ListBranches(ctx context.Context, tenantID string) ([]Branch, error) {
	if s == nil || s.db == nil {
		return nil, ErrNoStore
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+branchColumns+` FROM platform.tenant_branches
		WHERE tenant_id = $1::uuid ORDER BY created_at DESC, id DESC`, tenantID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []Branch
	for rows.Next() {
		b, err := scanBranch(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

func (s *PostgresStore) GetBranch(ctx context.Context, tenantID, id string) (Branch, error) {
	if s == nil || s.db == nil {
		return Branch{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		SELECT `+branchColumns+` FROM platform.tenant_branches
		WHERE tenant_id = $1::uuid AND id = $2::uuid`, tenantID, id)
	b, err := scanBranch(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Branch{}, ErrNotFound
	}
	return b, err
}

func (s *PostgresStore) CreateBranchWithinLimit(ctx context.Context, b Branch, limit int) (Branch, error) {
	if s == nil || s.db == nil {
		return Branch{}, ErrNoStore
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Branch{}, err
	}
	defer func() { _ = tx.Rollback() }()

	// One writer per tenant: the count and the insert cannot be split by a concurrent
	// approval, so two Super Admins cannot both take the last slot.
	if _, err := tx.ExecContext(ctx, `SELECT pg_advisory_xact_lock(hashtext('branches:' || $1))`, b.TenantID); err != nil {
		return Branch{}, err
	}
	var active int
	if err := tx.QueryRowContext(ctx, `
		SELECT count(*) FROM platform.tenant_branches
		WHERE tenant_id = $1::uuid AND status <> 'retired'`, b.TenantID).Scan(&active); err != nil {
		return Branch{}, err
	}
	if limit > 0 && active >= limit {
		return Branch{}, fmt.Errorf("%w: this plan allows %d active branch(es)", ErrBranchLimit, limit)
	}

	// assigned_by references platform.platform_users, so the verified token subject is
	// resolved to the operator's row: a subject that is not an active platform operator
	// cannot provision a branch.
	row := tx.QueryRowContext(ctx, `
		INSERT INTO platform.tenant_branches
		  (tenant_id, branch_code, branch_name, timezone_id, status, assigned_by)
		SELECT $1::uuid, $2, $3, $4, $5, u.id
		FROM platform.platform_users u
		WHERE u.subject_id = $6 AND u.status = 'active'
		RETURNING `+branchColumns,
		b.TenantID, b.Code, b.Name, b.Timezone, b.Status, b.AssignedBy)
	created, err := scanBranch(row)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return Branch{}, fmt.Errorf("%w: assigned_by is not an active platform operator", ErrForbidden)
		}
		if strings.Contains(err.Error(), "tenant_branches_tenant_id_branch_code_key") {
			return Branch{}, ErrExists
		}
		return Branch{}, err
	}
	if err := tx.Commit(); err != nil {
		return Branch{}, err
	}
	return created, nil
}

func (s *PostgresStore) RetireBranch(ctx context.Context, tenantID, id string) (Branch, error) {
	if s == nil || s.db == nil {
		return Branch{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		UPDATE platform.tenant_branches SET status = 'retired'
		WHERE tenant_id = $1::uuid AND id = $2::uuid AND status <> 'retired'
		RETURNING `+branchColumns, tenantID, id)
	retired, err := scanBranch(row)
	if errors.Is(err, sql.ErrNoRows) {
		// Either it does not exist for this tenant, or it is already retired.
		if _, gerr := s.GetBranch(ctx, tenantID, id); gerr == nil {
			return Branch{}, fmt.Errorf("%w: branch is already retired", ErrInvalid)
		}
		return Branch{}, ErrNotFound
	}
	return retired, err
}

func (s *PostgresStore) CreateRequest(ctx context.Context, r Request) (Request, error) {
	if s == nil || s.db == nil {
		return Request{}, ErrNoStore
	}
	state := strings.TrimSpace(r.State)
	if state == "" {
		state = "pending"
	}
	row := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.branch_requests
		  (tenant_id, requested_by_subject, requested_name, requested_timezone,
		   rationale, state, requested_at)
		VALUES ($1::uuid, $2, $3, $4, $5, $6, $7)
		RETURNING `+requestColumns,
		r.TenantID, r.RequestedBy, r.Name, r.Timezone, r.Rationale, state, r.RequestedAt)
	return scanRequest(row)
}

func (s *PostgresStore) GetRequest(ctx context.Context, id string) (Request, error) {
	if s == nil || s.db == nil {
		return Request{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		SELECT `+requestColumns+` FROM platform.branch_requests WHERE id = $1::uuid`, id)
	r, err := scanRequest(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Request{}, ErrNotFound
	}
	return r, err
}

func (s *PostgresStore) ListRequests(ctx context.Context, f RequestFilter) ([]Request, error) {
	if s == nil || s.db == nil {
		return nil, ErrNoStore
	}
	query := `SELECT ` + requestColumns + ` FROM platform.branch_requests WHERE 1 = 1`
	args := make([]any, 0, 2)
	if strings.TrimSpace(f.TenantID) != "" {
		args = append(args, f.TenantID)
		query += fmt.Sprintf(" AND tenant_id = $%d::uuid", len(args))
	}
	if strings.TrimSpace(f.State) != "" {
		args = append(args, f.State)
		query += fmt.Sprintf(" AND state = $%d", len(args))
	}
	query += " ORDER BY requested_at DESC, id DESC"

	rows, err := s.db.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []Request
	for rows.Next() {
		r, err := scanRequest(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *PostgresStore) DecideRequest(ctx context.Context, id, state, decidedBy, reason string, now time.Time) (Request, error) {
	if s == nil || s.db == nil {
		return Request{}, ErrNoStore
	}
	// decided_by references platform.platform_users; the subject is resolved the same way
	// as assigned_by so a decision is attributed to a real, active operator.
	row := s.db.QueryRowContext(ctx, `
		UPDATE platform.branch_requests
		SET state = $2,
		    decided_by = (SELECT id FROM platform.platform_users
		                  WHERE subject_id = $3 AND status = 'active'),
		    decided_at = $4, decision_reason = $5
		WHERE id = $1::uuid AND state = 'pending'
		RETURNING `+requestColumns, id, state, strings.TrimSpace(decidedBy), now, reason)
	decided, err := scanRequest(row)
	if errors.Is(err, sql.ErrNoRows) {
		if _, gerr := s.GetRequest(ctx, id); gerr == nil {
			return Request{}, ErrNotPending
		}
		return Request{}, ErrNotFound
	}
	return decided, err
}
