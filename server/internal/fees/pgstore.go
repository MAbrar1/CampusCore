package fees

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"

	"campuscore/server/internal/money"
)

const defaultPingTimeout = 5 * time.Second

var (
	ErrStoreClosed = errors.New("fees: store is not initialized")
	ErrScope       = errors.New("fees: tenant, branch and actor are required")
	// ErrDetailsMissing means a charge was saved before the detail table existed.
	// It has a total but no heads or discounts, so a reprint must not pretend to
	// be complete.
	ErrDetailsMissing = errors.New("fees: stored voucher has no detail lines")
)

// StoredVoucher is a voucher as the database stored it, with the heads and
// discounts saved with it. A stored voucher can be reprinted from these lines
// without the plan version that produced it.
type StoredVoucher struct {
	ID        string
	Key       string
	Number    string
	StudentID string
	Amount    money.Money
	PostedAt  time.Time
	Lines     []Line
	Discounts []Discount
	// DetailsMissing is true for a charge written before migration 005. The total
	// is real, but no breakdown exists, so a reprint would be blank.
	DetailsMissing bool
}

// SaveResult separates new vouchers from ones an earlier save already wrote.
type SaveResult struct {
	Created     []StoredVoucher
	Existing    []StoredVoucher
	SkippedZero int
}

// PostgresStore writes each voucher as one append-only charge in
// school.fee_ledger_entries. The table already has a unique index on
// (tenant_id, idempotency_key), so the voucher key is unique in the database and
// a rerun cannot create a second charge.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens a store and checks database connectivity.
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

	pingCtx, cancel := context.WithTimeout(context.Background(), defaultPingTimeout)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("fees: ping postgres: %w", err)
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

// Save writes every voucher in one transaction. A voucher key already present
// is returned unchanged in Existing, with the amount stored first. A zero-total
// voucher is not a charge, so it is counted in SkippedZero and not written.
func (s *PostgresStore) Save(
	ctx context.Context,
	tenantID, branchID, actorID string,
	vouchers []Voucher,
) (SaveResult, error) {
	if s == nil || s.db == nil {
		return SaveResult{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	if tenant == "" || branch == "" || actor == "" {
		return SaveResult{}, ErrScope
	}

	seen := make(map[string]bool, len(vouchers))
	for _, v := range vouchers {
		if strings.TrimSpace(v.Key) == "" || strings.TrimSpace(v.StudentID) == "" {
			return SaveResult{}, fmt.Errorf("%w: key and student are required", ErrVoucher)
		}
		if v.TenantID != tenant || v.BranchID != branch {
			return SaveResult{}, fmt.Errorf("%w: scope does not match the store call", ErrVoucher)
		}
		if err := v.Period.validate(); err != nil {
			return SaveResult{}, fmt.Errorf("%w: %v", ErrVoucher, err)
		}
		if want := VoucherKey(tenant, branch, v.Period, v.StudentID); v.Key != want {
			return SaveResult{}, fmt.Errorf("%w: key %q must be %q", ErrVoucher, v.Key, want)
		}
		if !money.ValidCurrency(v.Currency) || v.Total.Currency != v.Currency || v.Total.Minor < 0 {
			return SaveResult{}, fmt.Errorf("%w: total or currency", ErrVoucher)
		}
		if len(v.Lines) == 0 {
			// Never store a voucher whose breakdown cannot be reprinted.
			return SaveResult{}, fmt.Errorf("%w: key %s has no heads", ErrVoucher, v.Key)
		}
		if seen[v.Key] {
			return SaveResult{}, fmt.Errorf("%w: duplicate key %s", ErrVoucher, v.Key)
		}
		seen[v.Key] = true
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return SaveResult{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return SaveResult{}, err
	}

	var out SaveResult
	for _, v := range vouchers {
		if v.Total.Minor == 0 {
			out.SkippedZero++
			continue
		}
		var id string
		var postedAt time.Time
		reference := strings.TrimSpace(v.Number)
		if reference == "" {
			reference = v.Key
		}
		err := tx.QueryRowContext(ctx, `
			INSERT INTO school.fee_ledger_entries
			  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency,
			   reference, idempotency_key, actor_user_id, reason)
			VALUES ($1::uuid, $2::uuid, $3::uuid, 'charge', $4, $5, $6, $7, $8::uuid, NULL)
			ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
			RETURNING id::text, posted_at`,
			tenant, branch, v.StudentID, v.Total.Minor, v.Currency,
			reference, v.Key, actor).Scan(&id, &postedAt)
		if errors.Is(err, sql.ErrNoRows) {
			existing, err := readStored(ctx, tx, tenant, branch, v.Key)
			if err != nil {
				return SaveResult{}, err
			}
			out.Existing = append(out.Existing, existing)
			continue
		}
		if err != nil {
			return SaveResult{}, mapFeeSQLError(err)
		}
		if err := insertDetails(ctx, tx, tenant, branch, id, v); err != nil {
			return SaveResult{}, err
		}
		out.Created = append(out.Created, StoredVoucher{
			ID:        id,
			Key:       v.Key,
			Number:    strings.TrimSpace(v.Number),
			StudentID: v.StudentID,
			Amount:    money.Money{Minor: v.Total.Minor, Currency: v.Currency},
			PostedAt:  postedAt.UTC(),
			Lines:     append([]Line(nil), v.Lines...),
			Discounts: append([]Discount(nil), v.Discounts...),
		})
	}
	if err := tx.Commit(); err != nil {
		return SaveResult{}, mapFeeSQLError(err)
	}
	return out, nil
}

// List returns the stored charges for one period in one branch, oldest first.
func (s *PostgresStore) List(
	ctx context.Context,
	tenantID, branchID string,
	period Period,
) ([]StoredVoucher, error) {
	if s == nil || s.db == nil {
		return nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrScope
	}
	if err := period.validate(); err != nil {
		return nil, err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}

	prefix := VoucherKey(tenant, branch, period, "")
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, idempotency_key, reference, student_id::text, amount_minor, currency, posted_at
		FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND entry_type = 'charge' AND starts_with(idempotency_key, $3)
		ORDER BY posted_at, id`, tenant, branch, prefix)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}

	var out []StoredVoucher
	for rows.Next() {
		var v StoredVoucher
		var currency string
		var reference string
		if err := rows.Scan(&v.ID, &v.Key, &reference, &v.StudentID, &v.Amount.Minor, &currency, &v.PostedAt); err != nil {
			_ = rows.Close()
			return nil, err
		}
		if reference != v.Key {
			v.Number = reference
		}
		v.Amount.Currency = strings.TrimSpace(currency)
		v.PostedAt = v.PostedAt.UTC()
		out = append(out, v)
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return nil, err
	}
	// The driver serves one statement at a time, so the detail reads wait until
	// the entry rows are closed.
	if err := rows.Close(); err != nil {
		return nil, err
	}
	for i := range out {
		if err := readDetails(ctx, tx, tenant, &out[i]); err != nil {
			return nil, err
		}
	}
	return out, tx.Commit()
}

// Get returns one stored voucher by its idempotency key, with its heads and
// discounts, so a receipt or voucher can be reprinted after a restart.
func (s *PostgresStore) Get(
	ctx context.Context,
	tenantID, branchID, key string,
) (StoredVoucher, error) {
	if s == nil || s.db == nil {
		return StoredVoucher{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" || strings.TrimSpace(key) == "" {
		return StoredVoucher{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredVoucher{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredVoucher{}, err
	}
	v, err := readStored(ctx, tx, tenant, branch, strings.TrimSpace(key))
	if err != nil {
		return StoredVoucher{}, err
	}
	return v, tx.Commit()
}

// Reprint returns one stored voucher only when its heads and discounts exist.
// An older charge without them returns ErrDetailsMissing instead of a blank
// receipt, so the caller can ask a person to rebuild the breakdown.
func (s *PostgresStore) Reprint(
	ctx context.Context,
	tenantID, branchID, key string,
) (StoredVoucher, error) {
	v, err := s.Get(ctx, tenantID, branchID, key)
	if err != nil {
		return StoredVoucher{}, err
	}
	if v.DetailsMissing {
		return StoredVoucher{}, fmt.Errorf("%w: %s", ErrDetailsMissing, v.Key)
	}
	return v, nil
}

func insertDetails(ctx context.Context, tx *sql.Tx, tenant, branch, entryID string, v Voucher) error {
	insert := func(kind string, lineNo int, code, name string, amount int64) error {
		_, err := tx.ExecContext(ctx, `
			INSERT INTO school.fee_voucher_lines
			  (tenant_id, branch_id, entry_id, line_kind, line_no, code, name, amount_minor, currency)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8, $9)`,
			tenant, branch, entryID, kind, lineNo, code, name, amount, v.Currency)
		if err != nil {
			return mapFeeSQLError(err)
		}
		return nil
	}
	for i, line := range v.Lines {
		if err := insert("head", i+1, line.Code, line.Name, line.Amount.Minor); err != nil {
			return err
		}
	}
	for i, d := range v.Discounts {
		if err := insert("discount", i+1, d.Kind, "", d.Amount.Minor); err != nil {
			return err
		}
	}
	return nil
}

func readDetails(ctx context.Context, tx *sql.Tx, tenant string, v *StoredVoucher) error {
	rows, err := tx.QueryContext(ctx, `
		SELECT line_kind, line_no, code, name, amount_minor
		FROM school.fee_voucher_lines
		WHERE tenant_id = $1::uuid AND entry_id = $2::uuid
		ORDER BY line_kind, line_no`, tenant, v.ID)
	if err != nil {
		return mapFeeSQLError(err)
	}
	defer rows.Close()
	for rows.Next() {
		var kind, code, name string
		var lineNo int
		var minor int64
		if err := rows.Scan(&kind, &lineNo, &code, &name, &minor); err != nil {
			return err
		}
		amount := money.Money{Minor: minor, Currency: v.Amount.Currency}
		if kind == "discount" {
			v.Discounts = append(v.Discounts, Discount{Kind: code, Amount: amount})
		} else {
			v.Lines = append(v.Lines, Line{Code: code, Name: name, Amount: amount})
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}
	// A charge saved before migration 005 has a total but no rows here.
	v.DetailsMissing = len(v.Lines) == 0
	return nil
}

func readStored(ctx context.Context, tx *sql.Tx, tenant, branch, key string) (StoredVoucher, error) {
	var v StoredVoucher
	var currency string
	var reference string
	err := tx.QueryRowContext(ctx, `
		SELECT id::text, idempotency_key, reference, student_id::text, amount_minor, currency, posted_at
		FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND idempotency_key = $3`,
		tenant, branch, key).Scan(&v.ID, &v.Key, &reference, &v.StudentID, &v.Amount.Minor, &currency, &v.PostedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return StoredVoucher{}, fmt.Errorf("%w: %s not found", ErrVoucher, key)
	}
	if err != nil {
		return StoredVoucher{}, mapFeeSQLError(err)
	}
	if reference != v.Key {
		v.Number = reference
	}
	v.Amount.Currency = strings.TrimSpace(currency)
	v.PostedAt = v.PostedAt.UTC()
	if err := readDetails(ctx, tx, tenant, &v); err != nil {
		return StoredVoucher{}, err
	}
	return v, nil
}

// setTenantContext scopes the transaction to one tenant and one branch. It does
// not set app.tenant_admin, so the branch policy filters every row.
func setTenantContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true)`, tenant, branch)
	return err
}

// sqlStater reports the SQLSTATE the PostgreSQL driver received. The mapping
// uses the code, so a message change or a non-English locale cannot break it.
type sqlStater interface {
	SQLState() string
}

func sqlStateOf(err error) string {
	var state sqlStater
	if errors.As(err, &state) {
		return state.SQLState()
	}
	return ""
}

func mapFeeSQLError(err error) error {
	if err == nil {
		return nil
	}
	switch sqlStateOf(err) {
	case "23503", "22P02":
		// Foreign-key violation, or a student id that is not a UUID.
		return fmt.Errorf("%w: %v", ErrStudent, err)
	case "23514":
		// A check constraint refused the row.
		return fmt.Errorf("%w: %v", ErrVoucher, err)
	}
	return err
}
