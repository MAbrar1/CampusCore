package multibranch

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// MemoryStore is the in-memory store for service and HTTP tests.
// It also implements Directory with seeded branches and limits.
type MemoryStore struct {
	mu           sync.Mutex
	state        map[string]State
	branches     map[string]map[string]bool
	branchLimits map[string]int
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		state:        make(map[string]State),
		branches:     make(map[string]map[string]bool),
		branchLimits: make(map[string]int),
	}
}

func (m *MemoryStore) seedBranch(tenant, branch string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := strings.TrimSpace(tenant)
	if m.branches[key] == nil {
		m.branches[key] = map[string]bool{}
	}
	m.branches[key][strings.TrimSpace(branch)] = true
}

func (m *MemoryStore) setBranchLimit(tenant string, limit int) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.branchLimits[strings.TrimSpace(tenant)] = limit
}

func (m *MemoryStore) BranchBelongs(_ context.Context, tenantID, branchID string) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.branches[strings.TrimSpace(tenantID)][strings.TrimSpace(branchID)], nil
}

func (m *MemoryStore) BranchLimit(_ context.Context, tenantID string) (int, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.branchLimits[strings.TrimSpace(tenantID)], nil
}

func cloneState(state State) State {
	raw, _ := json.Marshal(state)
	var out State
	_ = json.Unmarshal(raw, &out)
	out.Version = state.Version
	ensureState(&out)
	return out
}

func (m *MemoryStore) Load(_ context.Context, tenantID string) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	state, ok := m.state[strings.TrimSpace(tenantID)]
	if !ok {
		return State{}, nil
	}
	return cloneState(state), nil
}

func (m *MemoryStore) Save(_ context.Context, tenantID, _ string, expectedVersion int64, state State) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := strings.TrimSpace(tenantID)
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

// PostgresStore persists the tenant group document in
// school.multi_branch_state (tenant migration 043). Every query sets the
// tenant context so row-level security applies; the table is tenant-scoped
// because the document spans the tenant's branches.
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
		return nil, fmt.Errorf("multibranch: ping postgres: %w", err)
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

func setTenantContext(ctx context.Context, tx *sql.Tx, tenant string) error {
	// The group document spans the tenant's branches, so the trusted server
	// transaction reads the branch directory with tenant-admin scope.
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', '', true),
		       set_config('app.tenant_admin', 'true', true)`, tenant)
	return err
}

func (s *PostgresStore) BranchBelongs(ctx context.Context, tenantID, branchID string) (bool, error) {
	if err := s.ready(); err != nil {
		return false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID); err != nil {
		return false, err
	}
	var exists bool
	err = tx.QueryRowContext(ctx, `
		SELECT EXISTS(SELECT 1 FROM school.branches
		WHERE tenant_id = $1::uuid AND id = $2::uuid)`, tenantID, branchID).Scan(&exists)
	return exists, err
}

func (s *PostgresStore) BranchLimit(ctx context.Context, tenantID string) (int, error) {
	if err := s.ready(); err != nil {
		return 0, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return 0, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID); err != nil {
		return 0, err
	}
	var raw []byte
	if err := tx.QueryRowContext(ctx, `SELECT school.tenant_branch_entitlement()`).Scan(&raw); err != nil {
		return 0, err
	}
	if len(raw) == 0 {
		return 0, nil
	}
	return parseBranchLimit(raw)
}

func parseBranchLimit(raw []byte) (int, error) {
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

func (s *PostgresStore) Load(ctx context.Context, tenantID string) (State, error) {
	if err := s.ready(); err != nil {
		return State{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return State{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID); err != nil {
		return State{}, err
	}
	var raw []byte
	var version int64
	err = tx.QueryRowContext(ctx, `
		SELECT state, version FROM school.multi_branch_state
		WHERE tenant_id = $1::uuid`, tenantID).Scan(&raw, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return State{}, nil
	}
	if err != nil {
		return State{}, err
	}
	var state State
	if len(raw) > 0 {
		if err := json.Unmarshal(raw, &state); err != nil {
			return State{}, fmt.Errorf("%w: stored multi-branch document is invalid", ErrInvalid)
		}
	}
	state.Version = version
	ensureState(&state)
	return state, nil
}

func (s *PostgresStore) Save(ctx context.Context, tenantID, actorID string, expectedVersion int64, state State) (State, error) {
	if err := s.ready(); err != nil {
		return State{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return State{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID); err != nil {
		return State{}, err
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`,
		"multi-branch-state|"+strings.TrimSpace(tenantID)); err != nil {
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
			INSERT INTO school.multi_branch_state
			  (tenant_id, state, version, updated_by, updated_at)
			VALUES ($1::uuid, $2::jsonb, $3, $4, now())
			ON CONFLICT (tenant_id) DO NOTHING`,
			tenantID, raw, next, strings.TrimSpace(actorID))
		if err != nil {
			return State{}, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return State{}, ErrConflict
		}
	} else {
		res, err := tx.ExecContext(ctx, `
			UPDATE school.multi_branch_state
			SET state = $2::jsonb, version = $3, updated_by = $4, updated_at = now()
			WHERE tenant_id = $1::uuid AND version = $5`,
			tenantID, raw, next, strings.TrimSpace(actorID), expectedVersion)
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

var _ Store = (*MemoryStore)(nil)
var _ Store = (*PostgresStore)(nil)
