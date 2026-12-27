package lifecycle

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	_ "github.com/jackc/pgx/stdlib"

	"campuscore/server/internal/ledger"
)

// MemoryStore is the in-memory store for service and HTTP tests. It also
// implements DonationLedger with the in-memory double-entry ledger package.
type MemoryStore struct {
	mu       sync.Mutex
	state    map[string]State
	ledgerMu sync.Mutex
	books    map[string]*ledger.Store
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{state: make(map[string]State), books: make(map[string]*ledger.Store)}
}

func branchKey(tenant, branch string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch)
}

func cloneState(state State) State {
	raw, _ := json.Marshal(state)
	var out State
	_ = json.Unmarshal(raw, &out)
	out.Version = state.Version
	for i := range out.Certificates {
		if i < len(state.Certificates) {
			out.Certificates[i].VerifyTokenHash = state.Certificates[i].VerifyTokenHash
		}
	}
	ensureState(&out)
	return out
}

func (m *MemoryStore) Load(_ context.Context, tenantID, branchID string) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	state, ok := m.state[branchKey(tenantID, branchID)]
	if !ok {
		return State{}, nil
	}
	return cloneState(state), nil
}

func (m *MemoryStore) Save(_ context.Context, tenantID, branchID, _ string, expectedVersion int64, state State) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := branchKey(tenantID, branchID)
	current := int64(0)
	if existing, ok := m.state[key]; ok {
		current = existing.Version
	}
	if current != expectedVersion {
		return State{}, ErrConflict
	}
	state.Version = expectedVersion + 1
	m.state[key] = cloneState(state)
	return cloneState(m.state[key]), nil
}

// PostDonation posts a balanced journal to the in-memory ledger book. The
// idempotency key is the operation id, so a retry returns the first journal.
func (m *MemoryStore) PostDonation(_ context.Context, tenantID, branchID, _, operationID string, amountMinor int64, currency, _ string) (DonationPosting, error) {
	m.ledgerMu.Lock()
	defer m.ledgerMu.Unlock()
	key := branchKey(tenantID, branchID)
	book, ok := m.books[key]
	if !ok {
		book = ledger.NewStore()
		m.books[key] = book
	}
	id := "alumni-donation|" + strings.TrimSpace(operationID)
	journal := ledger.Journal{
		ID: id, Currency: currency,
		Lines: []ledger.Line{
			{Account: "1000", DebitMinor: amountMinor},
			{Account: "4100", CreditMinor: amountMinor},
		},
	}
	if err := book.Post(journal); err != nil && !errors.Is(err, ledger.ErrDuplicate) {
		return DonationPosting{}, err
	}
	return DonationPosting{JournalID: id}, nil
}

// PostgresStore persists the branch lifecycle document in
// school.lifecycle_state (migration 042). Every query sets tenant and branch
// context so RLS applies. Donations post through the general ledger package.
type PostgresStore struct {
	db     *sql.DB
	ledger *ledger.PostgresStore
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
		return nil, fmt.Errorf("lifecycle: ping postgres: %w", err)
	}
	books, err := ledger.NewPostgres(connStr)
	if err != nil {
		_ = db.Close()
		return nil, err
	}
	return &PostgresStore{db: db, ledger: books}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil {
		return nil
	}
	var first error
	if s.ledger != nil {
		first = s.ledger.Close()
	}
	if s.db != nil {
		if err := s.db.Close(); err != nil && first == nil {
			first = err
		}
	}
	return first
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

func (s *PostgresStore) Load(ctx context.Context, tenantID, branchID string) (State, error) {
	if err := s.ready(); err != nil {
		return State{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return State{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return State{}, err
	}
	var raw []byte
	var version int64
	err = tx.QueryRowContext(ctx, `
		SELECT state, version FROM school.lifecycle_state
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenantID, branchID).Scan(&raw, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return State{}, nil
	}
	if err != nil {
		return State{}, err
	}
	var state State
	if len(raw) > 0 {
		if err := json.Unmarshal(raw, &state); err != nil {
			return State{}, fmt.Errorf("%w: stored lifecycle document is invalid", ErrInvalid)
		}
	}
	state.Version = version
	ensureState(&state)
	return state, nil
}

func (s *PostgresStore) Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error) {
	if err := s.ready(); err != nil {
		return State{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return State{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return State{}, err
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`,
		"lifecycle-state|"+strings.TrimSpace(tenantID)+"|"+strings.TrimSpace(branchID)); err != nil {
		return State{}, err
	}
	next := expectedVersion + 1
	state.Version = next
	raw, err := json.Marshal(state)
	if err != nil {
		return State{}, err
	}
	if expectedVersion == 0 {
		res, err := tx.ExecContext(ctx, `
			INSERT INTO school.lifecycle_state
			  (tenant_id, branch_id, state, version, updated_by, updated_at)
			VALUES ($1::uuid, $2::uuid, $3::jsonb, $4, $5, now())
			ON CONFLICT (tenant_id, branch_id) DO NOTHING`,
			tenantID, branchID, raw, next, strings.TrimSpace(actorID))
		if err != nil {
			return State{}, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return State{}, ErrConflict
		}
	} else {
		res, err := tx.ExecContext(ctx, `
			UPDATE school.lifecycle_state
			SET state = $3::jsonb, version = $4, updated_by = $5, updated_at = now()
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND version = $6`,
			tenantID, branchID, raw, next, strings.TrimSpace(actorID), expectedVersion)
		if err != nil {
			return State{}, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return State{}, ErrConflict
		}
	}
	if err := tx.Commit(); err != nil {
		return State{}, err
	}
	return state, nil
}

// actorUUID maps an arbitrary actor subject to a deterministic UUID for the
// journals.posted_by column, which is a UUID. A real UUID subject is kept as is.
func actorUUID(actor string) string {
	trimmed := strings.TrimSpace(actor)
	if isUUID(trimmed) {
		return strings.ToLower(trimmed)
	}
	sum := sha256.Sum256([]byte("lifecycle-actor|" + trimmed))
	bytes := sum[:16]
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := fmt.Sprintf("%x", bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func ensureDonationAccounts(ctx context.Context, tx *sql.Tx, tenant string) (string, string, error) {
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.ledger_accounts (tenant_id, code, name, kind)
		VALUES ($1::uuid, '1000', 'Cash', 'asset'),
		       ($1::uuid, '4100', 'Alumni donations', 'income')
		ON CONFLICT (tenant_id, code) DO NOTHING`, tenant); err != nil {
		return "", "", err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, code FROM school.ledger_accounts
		WHERE tenant_id = $1::uuid AND code IN ('1000','4100')`, tenant)
	if err != nil {
		return "", "", err
	}
	defer rows.Close()
	var cash, income string
	for rows.Next() {
		var id, code string
		if err := rows.Scan(&id, &code); err != nil {
			return "", "", err
		}
		switch code {
		case "1000":
			cash = id
		case "4100":
			income = id
		}
	}
	if err := rows.Err(); err != nil {
		return "", "", err
	}
	if cash == "" || income == "" {
		return "", "", fmt.Errorf("%w: donation ledger accounts are missing", ErrStore)
	}
	return cash, income, nil
}

// PostDonation posts a balanced journal to the general ledger: debit Cash,
// credit Alumni donations income. The journal idempotency key is the operation
// id, and the donation is never written to fee_ledger_entries.
func (s *PostgresStore) PostDonation(ctx context.Context, tenantID, branchID, actorID, operationID string, amountMinor int64, currency, reason string) (DonationPosting, error) {
	if err := s.ready(); err != nil {
		return DonationPosting{}, err
	}
	if s.ledger == nil {
		return DonationPosting{}, ErrLedger
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return DonationPosting{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return DonationPosting{}, err
	}
	cash, income, err := ensureDonationAccounts(ctx, tx, tenantID)
	if err != nil {
		return DonationPosting{}, err
	}
	if err := tx.Commit(); err != nil {
		return DonationPosting{}, err
	}
	posted, err := s.ledger.Post(ctx, ledger.Posting{
		TenantID: tenantID, BranchID: branchID, PostedBy: actorUUID(actorID),
		IdempotencyKey: "alumni-donation|" + strings.TrimSpace(operationID),
		Currency:       currency, Memo: reason,
		Lines: []ledger.PostingLine{
			{AccountID: cash, DebitMinor: amountMinor},
			{AccountID: income, CreditMinor: amountMinor},
		},
	})
	if err != nil {
		return DonationPosting{}, err
	}
	return DonationPosting{JournalID: posted.ID}, nil
}

var _ DonationLedger = (*MemoryStore)(nil)
var _ DonationLedger = (*PostgresStore)(nil)
