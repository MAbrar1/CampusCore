package academics

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// MemoryStore is the reference in-memory store for service and HTTP tests.
type MemoryStore struct {
	mu             sync.Mutex
	state          map[string]State
	parentSessions map[string]ParentSessionIdentity
	parentChildren map[string]ParentChild
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		state: make(map[string]State), parentSessions: make(map[string]ParentSessionIdentity),
		parentChildren: make(map[string]ParentChild),
	}
}

// SeedParent links a child to a guardian and registers a parent session token
// for service and HTTP tests. Production links come from school.student_guardians.
func (m *MemoryStore) SeedParent(token, tenant, branch, guardian, child, name, classLabel, sectionLabel string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	sum := sha256.Sum256([]byte(strings.TrimSpace(token)))
	m.parentSessions[hex.EncodeToString(sum[:])] = ParentSessionIdentity{
		TenantID: strings.TrimSpace(tenant), BranchID: strings.TrimSpace(branch), GuardianID: strings.TrimSpace(guardian),
	}
	key := strings.Join([]string{strings.TrimSpace(tenant), strings.TrimSpace(branch), strings.TrimSpace(guardian), strings.TrimSpace(child)}, "|")
	m.parentChildren[key] = ParentChild{
		ID: strings.TrimSpace(child), DisplayName: strings.TrimSpace(name),
		ClassLabel: strings.TrimSpace(classLabel), SectionLabel: strings.TrimSpace(sectionLabel),
	}
}

func (m *MemoryStore) ResolveParentSession(_ context.Context, tokenHash []byte) (ParentSessionIdentity, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	identity, ok := m.parentSessions[hex.EncodeToString(tokenHash)]
	if !ok {
		return ParentSessionIdentity{}, ErrParentSession
	}
	return identity, nil
}

func (m *MemoryStore) ParentChild(_ context.Context, tenantID, branchID, guardianID, childID string) (ParentChild, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := strings.Join([]string{strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(guardianID), strings.TrimSpace(childID)}, "|")
	child, ok := m.parentChildren[key]
	if !ok {
		return ParentChild{}, ErrParentScope
	}
	return child, nil
}

func branchKey(tenant, branch string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch)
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
	return cloneState(state), nil
}

// PostgresStore persists the whole branch academics document in
// school.academics_state (migration 026). Every query sets the tenant and branch
// context so row-level security applies, and the version column stops two
// devices from silently overwriting each other.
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
		return nil, fmt.Errorf("academics: ping postgres: %w", err)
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
	err = tx.QueryRowContext(ctx, `
		SELECT state, version FROM school.academics_state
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
			return State{}, fmt.Errorf("%w: stored academics document is invalid", ErrInvalid)
		}
	}
	state.Version = version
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
		"academics-state|"+strings.TrimSpace(tenantID)+"|"+strings.TrimSpace(branchID)); err != nil {
		return State{}, err
	}
	next := expectedVersion + 1
	state.Version = next
	raw := jsonBytes(state)
	if expectedVersion == 0 {
		res, err := tx.ExecContext(ctx, `
			INSERT INTO school.academics_state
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
			UPDATE school.academics_state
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
