package ledger

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

const defaultPingTimeout = 5 * time.Second

var (
	// ErrScope means the tenant, branch or poster is missing.
	ErrScope = errors.New("ledger: tenant, branch and poster are required")
	// ErrAccount means an account id is not a UUID or does not exist in the tenant.
	ErrAccount = errors.New("ledger: unknown or invalid account")
	// ErrImmutable means a caller tried to change posted rows.
	ErrImmutable = errors.New("ledger: posted journals are append-only")
	// ErrStoreClosed means the store was not opened.
	ErrStoreClosed = errors.New("ledger: store is not initialized")
)

// PostingLine is one side of a posting. Exactly one of the two amounts is
// positive and the other is zero.
type PostingLine struct {
	AccountID   string
	DebitMinor  int64
	CreditMinor int64
}

// Posting is a balanced journal to append under an idempotency key.
type Posting struct {
	TenantID          string
	BranchID          string
	PostedBy          string
	IdempotencyKey    string
	Currency          string
	Memo              string
	ReversesJournalID string
	Lines             []PostingLine
}

// PostedLine is a stored line, numbered from 1 in posting order.
type PostedLine struct {
	LineNo      int
	AccountID   string
	DebitMinor  int64
	CreditMinor int64
}

// Posted is a journal as the database stored it.
type Posted struct {
	ID                string
	TenantID          string
	BranchID          string
	Currency          string
	Memo              string
	PostedBy          string
	IdempotencyKey    string
	ReversesJournalID string
	PostedAt          time.Time
	Lines             []PostedLine
}

// PostgresStore appends journals to school.journals and school.journal_lines.
// The database enforces balance at commit and rejects every UPDATE, DELETE or
// TRUNCATE on both tables, so this store has no update or delete method.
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
		return nil, fmt.Errorf("ledger: ping postgres: %w", err)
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

func postJournal(p Posting) Journal {
	lines := make([]Line, len(p.Lines))
	for i, l := range p.Lines {
		lines[i] = Line{
			Account:     strings.TrimSpace(l.AccountID),
			DebitMinor:  l.DebitMinor,
			CreditMinor: l.CreditMinor,
		}
	}
	return Journal{ID: p.IdempotencyKey, Currency: p.Currency, Lines: lines, ReversesID: p.ReversesJournalID}
}

// Post validates the posting, then appends the journal and all lines in one
// transaction. A duplicate idempotency key returns the journal that was stored
// first instead of an error, so a retried command is safe.
func (s *PostgresStore) Post(ctx context.Context, p Posting) (Posted, error) {
	if s == nil || s.db == nil {
		return Posted{}, ErrStoreClosed
	}
	for _, v := range []string{p.TenantID, p.BranchID, p.PostedBy, p.IdempotencyKey} {
		if strings.TrimSpace(v) == "" {
			return Posted{}, ErrScope
		}
	}
	if err := Validate(postJournal(p)); err != nil {
		return Posted{}, err
	}

	tenant := strings.TrimSpace(p.TenantID)
	branch := strings.TrimSpace(p.BranchID)
	postedBy := strings.TrimSpace(p.PostedBy)
	key := strings.TrimSpace(p.IdempotencyKey)

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Posted{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Posted{}, err
	}

	var id string
	var postedAt time.Time
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.journals
		  (tenant_id, branch_id, currency, memo, reverses_journal_id, idempotency_key, posted_by)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5::uuid, $6, $7::uuid)
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
		RETURNING id::text, posted_at`,
		tenant, branch, strings.TrimSpace(p.Currency), nullText(p.Memo),
		nullText(p.ReversesJournalID), key, postedBy).Scan(&id, &postedAt)
	if errors.Is(err, sql.ErrNoRows) {
		// The key is already posted; return the first journal unchanged.
		_ = tx.Rollback()
		return s.getByKey(ctx, tenant, branch, key)
	}
	if err != nil {
		return Posted{}, mapSQLError(err)
	}

	for i, l := range p.Lines {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.journal_lines
			  (tenant_id, journal_id, line_no, account_id, debit_minor, credit_minor)
			VALUES ($1::uuid, $2::uuid, $3, $4::uuid, $5, $6)`,
			tenant, id, i+1, strings.TrimSpace(l.AccountID),
			l.DebitMinor, l.CreditMinor); err != nil {
			return Posted{}, mapSQLError(err)
		}
	}

	// The deferred constraint trigger checks balance here; an unbalanced
	// journal fails the commit even when Go validation was bypassed.
	if err := tx.Commit(); err != nil {
		return Posted{}, mapSQLError(err)
	}

	return Posted{
		ID:                id,
		TenantID:          tenant,
		BranchID:          branch,
		Currency:          strings.TrimSpace(p.Currency),
		Memo:              strings.TrimSpace(p.Memo),
		PostedBy:          postedBy,
		IdempotencyKey:    key,
		ReversesJournalID: strings.TrimSpace(p.ReversesJournalID),
		PostedAt:          postedAt.UTC(),
		Lines:             linesOf(p.Lines),
	}, nil
}

// Get returns a posted journal by id inside one branch. ErrUnknown is returned
// when it is absent from this tenant and branch.
func (s *PostgresStore) Get(ctx context.Context, tenantID, branchID, journalID string) (Posted, error) {
	if s == nil || s.db == nil {
		return Posted{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	journal := strings.TrimSpace(journalID)
	if tenant == "" || branch == "" || journal == "" {
		return Posted{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Posted{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Posted{}, err
	}

	out, err := readJournal(ctx, tx, tenant, branch, "j.id = $3::uuid", journal)
	if err != nil {
		return Posted{}, err
	}
	return out, tx.Commit()
}

func (s *PostgresStore) getByKey(ctx context.Context, tenant, branch, key string) (Posted, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Posted{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Posted{}, err
	}
	out, err := readJournal(ctx, tx, tenant, branch, "j.idempotency_key = $3", key)
	if err != nil {
		return Posted{}, err
	}
	return out, tx.Commit()
}

// readJournal filters on tenant and branch in the statement itself. RLS is the
// second layer, not the only one, so a connection with broad rights still
// cannot read another branch's journal.
func readJournal(ctx context.Context, tx *sql.Tx, tenant, branch, where, arg string) (Posted, error) {
	var p Posted
	var memo, reverses sql.NullString
	err := tx.QueryRowContext(ctx, `
		SELECT j.id::text, j.tenant_id::text, j.branch_id::text, j.currency,
		       j.memo, j.posted_by::text, j.idempotency_key,
		       j.reverses_journal_id::text, j.posted_at
		FROM school.journals j
		WHERE j.tenant_id = $1::uuid AND j.branch_id = $2::uuid AND `+where,
		tenant, branch, arg).Scan(&p.ID, &p.TenantID, &p.BranchID, &p.Currency,
		&memo, &p.PostedBy, &p.IdempotencyKey, &reverses, &p.PostedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Posted{}, ErrUnknown
	}
	if err != nil {
		return Posted{}, mapSQLError(err)
	}
	p.Memo = memo.String
	p.ReversesJournalID = reverses.String
	p.PostedAt = p.PostedAt.UTC()

	rows, err := tx.QueryContext(ctx, `
		SELECT line_no, account_id::text, debit_minor, credit_minor
		FROM school.journal_lines
		WHERE tenant_id = $1::uuid AND journal_id = $2::uuid
		ORDER BY line_no`, tenant, p.ID)
	if err != nil {
		return Posted{}, mapSQLError(err)
	}
	defer rows.Close()
	for rows.Next() {
		var l PostedLine
		if err := rows.Scan(&l.LineNo, &l.AccountID, &l.DebitMinor, &l.CreditMinor); err != nil {
			return Posted{}, err
		}
		p.Lines = append(p.Lines, l)
	}
	if err := rows.Err(); err != nil {
		return Posted{}, err
	}
	return p, nil
}

// Balance returns debit minus credit for one account in one branch over every
// journal posted at or before asOf. A zero asOf means "all time". The sum is
// read as a decimal so an int64 overflow is reported, not silently wrapped.
func (s *PostgresStore) Balance(ctx context.Context, tenantID, branchID, accountID string, asOf time.Time) (int64, error) {
	if s == nil || s.db == nil {
		return 0, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	account := strings.TrimSpace(accountID)
	if tenant == "" || branch == "" || account == "" {
		return 0, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return 0, err
	}

	cutoff := "infinity"
	if !asOf.IsZero() {
		cutoff = asOf.UTC().Format(time.RFC3339Nano)
	}
	var sum string
	if err := tx.QueryRowContext(ctx, `
		SELECT coalesce(sum(jl.debit_minor - jl.credit_minor), 0)::text
		FROM school.journal_lines jl
		JOIN school.journals j
		  ON j.tenant_id = jl.tenant_id AND j.id = jl.journal_id
		WHERE jl.tenant_id = $1::uuid AND j.branch_id = $2::uuid
		  AND jl.account_id = $3::uuid AND j.posted_at <= $4::timestamptz`,
		tenant, branch, account, cutoff).Scan(&sum); err != nil {
		return 0, mapSQLError(err)
	}
	value, err := strconv.ParseInt(sum, 10, 64)
	if err != nil {
		return 0, fmt.Errorf("%w: balance sum %q", ErrOverflow, sum)
	}
	return value, tx.Commit()
}

// setTenantContext scopes the transaction to one tenant and one branch. It does
// not set app.tenant_admin: the database's branch policy must filter every row,
// so this store can never read across branches by accident.
func setTenantContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true)`, tenant, branch)
	return err
}

func linesOf(lines []PostingLine) []PostedLine {
	out := make([]PostedLine, len(lines))
	for i, l := range lines {
		out[i] = PostedLine{
			LineNo:      i + 1,
			AccountID:   strings.TrimSpace(l.AccountID),
			DebitMinor:  l.DebitMinor,
			CreditMinor: l.CreditMinor,
		}
	}
	return out
}

func nullText(s string) any {
	if strings.TrimSpace(s) == "" {
		return nil
	}
	return strings.TrimSpace(s)
}

// sqlStater is the SQLSTATE that the PostgreSQL driver reports. Reading the
// code, never the message text, keeps the mapping correct in any locale and
// when PostgreSQL changes a message.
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

// mapSQLError turns the database's own refusals into the package errors, so a
// caller sees the same error from Go validation and from the SQL constraint.
func mapSQLError(err error) error {
	if err == nil {
		return nil
	}
	switch sqlStateOf(err) {
	case "23503", "22P02":
		// Foreign-key violation or an id that is not a UUID.
		return fmt.Errorf("%w: %v", ErrAccount, err)
	case "23514":
		// A check constraint refused the line.
		return fmt.Errorf("%w: %v", ErrLine, err)
	case "P0001":
		// A trigger raised. Post only inserts, and its guard trigger is the
		// deferred balance check, so this is the unbalanced refusal.
		return fmt.Errorf("%w: %v", ErrUnbalanced, err)
	}
	return err
}
