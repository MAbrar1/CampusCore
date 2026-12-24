package transport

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
type MemoryStore struct {
	mu    sync.Mutex
	state map[string]State
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{state: make(map[string]State)}
}

func branchKey(tenant, branch string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch)
}

func cloneState(state State) State {
	raw, _ := json.Marshal(state)
	var out State
	_ = json.Unmarshal(raw, &out)
	out.Version = state.Version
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

// PostgresStore persists the branch transport document in school.transport_state
// (migration 033). Every query sets tenant and branch context so RLS applies.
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
		return nil, fmt.Errorf("transport: ping postgres: %w", err)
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
		       set_config('app.tenant_admin', 'false', true)`, tenant, branch)
	return err
}

func jsonBytes(v any) []byte {
	raw, err := json.Marshal(v)
	if err != nil {
		return []byte("{}")
	}
	return raw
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
	var zone string
	err = tx.QueryRowContext(ctx, `
		SELECT state, version FROM school.transport_state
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
			return State{}, fmt.Errorf("%w: stored transport document is invalid", ErrInvalid)
		}
	}
	state.Version = version
	_ = tx.QueryRowContext(ctx, `
		SELECT timezone_id FROM school.branches
		WHERE tenant_id = $1::uuid AND id = $2::uuid`, tenantID, branchID).Scan(&zone)
	state.Timezone = strings.TrimSpace(zone)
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
		"transport-state|"+strings.TrimSpace(tenantID)+"|"+strings.TrimSpace(branchID)); err != nil {
		return State{}, err
	}
	next := expectedVersion + 1
	state.Version = next
	raw := jsonBytes(state)
	if expectedVersion == 0 {
		res, err := tx.ExecContext(ctx, `
			INSERT INTO school.transport_state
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
			UPDATE school.transport_state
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
