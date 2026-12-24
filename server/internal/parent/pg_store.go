package parent

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore reads and writes parent activation codes, sessions and child
// home data. Home queries run in a transaction with tenant and branch context
// so the row-level security policies apply as for staff routes.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the store and checks connectivity.
func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrStore)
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
		return nil, fmt.Errorf("parent: ping postgres: %w", err)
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
		return ErrStore
	}
	return nil
}

func setTenantContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenant, branch)
	return err
}

// Activate consumes a single-use activation code and creates a session token.
func (s *PostgresStore) Activate(ctx context.Context, in ActivateRequest) (Session, error) {
	if err := s.ready(); err != nil {
		return Session{}, err
	}
	if len(in.CodeHash) != 32 || len(in.PinHash) != 32 || len(in.TokenHash) != 32 || in.TokenExpiresAt.IsZero() {
		return Session{}, ErrInvalid
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Session{}, err
	}
	defer func() { _ = tx.Rollback() }()

	var tenant, branch, guardian string
	err = tx.QueryRowContext(ctx, `
		UPDATE school.parent_activation_codes
		SET used_at = now()
		WHERE school_code = lower(btrim($1))
		  AND code_sha256 = $2
		  AND pin_sha256 = $3
		  AND used_at IS NULL
		  AND expires_at > now()
		RETURNING tenant_id::text, branch_id::text, guardian_id::text`,
		in.SchoolCode, in.CodeHash, in.PinHash,
	).Scan(&tenant, &branch, &guardian)
	if errors.Is(err, sql.ErrNoRows) {
		return Session{}, ErrActivation
	}
	if err != nil {
		return Session{}, err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.parent_sessions
		  (tenant_id, branch_id, guardian_id, token_sha256, expires_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5)`,
		tenant, branch, guardian, in.TokenHash, in.TokenExpiresAt); err != nil {
		return Session{}, err
	}
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Session{}, err
	}

	var guardianName string
	_ = tx.QueryRowContext(ctx, `
		SELECT display_name FROM school.guardians
		WHERE tenant_id = $1::uuid AND id = $2::uuid`, tenant, guardian).Scan(&guardianName)

	rows, err := tx.QueryContext(ctx, `
		SELECT s.id::text, s.legal_name, COALESCE(s.preferred_name, ''),
		       COALESCE(s.class_label, ''), COALESCE(s.section_label, ''),
		       s.admission_number
		FROM school.student_guardians sg
		JOIN school.students s
		  ON s.tenant_id = sg.tenant_id AND s.id = sg.student_id
		WHERE sg.tenant_id = $1::uuid AND sg.guardian_id = $2::uuid
		  AND s.tenant_id = $1::uuid AND s.branch_id = $3::uuid
		  AND s.status <> 'archived'
		ORDER BY s.legal_name, s.id`,
		tenant, guardian, branch)
	if err != nil {
		return Session{}, err
	}
	defer rows.Close()
	children := make([]Child, 0, 2)
	for rows.Next() {
		var child Child
		if err := rows.Scan(&child.ID, &child.LegalName, &child.CallName,
			&child.ClassLabel, &child.SectionLabel, &child.AdmissionNumber); err != nil {
			return Session{}, err
		}
		children = append(children, child)
	}
	if err := rows.Err(); err != nil {
		return Session{}, err
	}
	if err := tx.Commit(); err != nil {
		return Session{}, err
	}
	return Session{
		GuardianID:   guardian,
		GuardianName: guardianName,
		Children:     children,
		TenantID:     tenant,
		BranchID:     branch,
	}, nil
}

// ResolveSession returns the guardian bound to a live session token hash.
func (s *PostgresStore) ResolveSession(ctx context.Context, tokenHash []byte) (TokenSession, error) {
	if err := s.ready(); err != nil {
		return TokenSession{}, err
	}
	if len(tokenHash) != 32 {
		return TokenSession{}, ErrSession
	}
	var identity TokenSession
	err := s.db.QueryRowContext(ctx, `
		SELECT tenant_id::text, branch_id::text, guardian_id::text
		FROM school.parent_sessions
		WHERE token_sha256 = $1 AND expires_at > now()`,
		tokenHash,
	).Scan(&identity.TenantID, &identity.BranchID, &identity.GuardianID)
	if errors.Is(err, sql.ErrNoRows) {
		return TokenSession{}, ErrSession
	}
	if err != nil {
		return TokenSession{}, err
	}
	return identity, nil
}

// Home returns one linked child's fee, attendance and low-data summary.
func (s *PostgresStore) Home(ctx context.Context, tenantID, branchID, guardianID, childID string) (Home, error) {
	if err := s.ready(); err != nil {
		return Home{}, err
	}
	if !isUUID(tenantID) || !isUUID(branchID) || !isUUID(guardianID) || !isUUID(childID) {
		return Home{}, ErrInvalid
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Home{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Home{}, err
	}

	var child Child
	err = tx.QueryRowContext(ctx, `
		SELECT s.id::text, s.legal_name, COALESCE(s.preferred_name, ''),
		       COALESCE(s.class_label, ''), COALESCE(s.section_label, ''),
		       s.admission_number
		FROM school.student_guardians sg
		JOIN school.students s
		  ON s.tenant_id = sg.tenant_id AND s.id = sg.student_id
		WHERE sg.tenant_id = $1::uuid AND sg.guardian_id = $2::uuid
		  AND s.tenant_id = $1::uuid AND s.id = $3::uuid
		  AND s.branch_id = $4::uuid AND s.status <> 'archived'`,
		tenantID, guardianID, childID, branchID,
	).Scan(&child.ID, &child.LegalName, &child.CallName,
		&child.ClassLabel, &child.SectionLabel, &child.AdmissionNumber)
	if errors.Is(err, sql.ErrNoRows) {
		return Home{}, ErrGuardianScope
	}
	if err != nil {
		return Home{}, err
	}

	feeRows, err := tx.QueryContext(ctx, `
		SELECT currency::text,
		       SUM(CASE
		             WHEN entry_type IN ('charge','adjustment') THEN amount_minor
		             WHEN entry_type IN ('payment','discount','waiver','refund') THEN -ABS(amount_minor)
		             WHEN entry_type = 'reversal' THEN amount_minor
		             ELSE 0
		           END)::bigint AS outstanding,
		       COALESCE(to_char(MAX(posted_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
		                to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD')) AS due_on
		FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND student_id = $3::uuid
		GROUP BY currency
		HAVING SUM(CASE
		             WHEN entry_type IN ('charge','adjustment') THEN amount_minor
		             WHEN entry_type IN ('payment','discount','waiver','refund') THEN -ABS(amount_minor)
		             WHEN entry_type = 'reversal' THEN amount_minor
		             ELSE 0
		           END) > 0
		ORDER BY currency`,
		tenantID, branchID, childID)
	if err != nil {
		return Home{}, err
	}
	defer feeRows.Close()
	fees := make([]FeeItem, 0, 2)
	for feeRows.Next() {
		var currency, dueOn string
		var amount int64
		if err := feeRows.Scan(&currency, &amount, &dueOn); err != nil {
			return Home{}, err
		}
		currency = strings.TrimSpace(currency)
		fees = append(fees, FeeItem{
			ID:          "fee-" + childID + "-" + strings.ToLower(currency),
			Title:       "Outstanding fees",
			ChildID:     childID,
			AmountMinor: amount,
			Currency:    currency,
			DueOn:       dueOn,
			PaymentID:   "PAY-" + child.AdmissionNumber + "-" + currency,
		})
	}
	if err := feeRows.Err(); err != nil {
		return Home{}, err
	}

	var total, present, absent, late int
	err = tx.QueryRowContext(ctx, `
		WITH latest AS (
			SELECT DISTINCT ON (session_id) status
			FROM school.attendance_events
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND student_id = $3::uuid
			  AND event_at >= date_trunc('month', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC'
			ORDER BY session_id, event_at DESC, operation_id DESC
		)
		SELECT count(*)::int,
		       count(*) FILTER (WHERE status = 'present')::int,
		       count(*) FILTER (WHERE status = 'absent')::int,
		       count(*) FILTER (WHERE status = 'late')::int
		FROM latest`,
		tenantID, branchID, childID,
	).Scan(&total, &present, &absent, &late)
	if err != nil {
		return Home{}, err
	}
	percent := 0
	if total > 0 {
		percent = ((present+late)*100 + total/2) / total
	}
	if err := tx.Commit(); err != nil {
		return Home{}, err
	}
	return Home{
		GuardianID: guardianID,
		ChildID:    childID,
		FeeItems:   fees,
		Attendance: AttendanceSummary{
			Percent:     percent,
			PresentDays: present,
			AbsentDays:  absent,
			LateDays:    late,
		},
		EstimatedBytes: 8192 + len(fees)*512,
	}, nil
}
