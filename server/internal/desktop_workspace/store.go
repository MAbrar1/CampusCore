package desktop_workspace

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

// MemoryStore is the in-process store for unit and HTTP tests.
type MemoryStore struct {
	mu          sync.Mutex
	Counts      Counts
	sessions    map[string]map[string]SignInSession
	relocations map[string][]RelocationReport
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		sessions:    map[string]map[string]SignInSession{},
		relocations: map[string][]RelocationReport{},
	}
}

func scopeKey(tenant, branch string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch)
}

func (s *MemoryStore) DatasetCounts(_ context.Context, _, _ string) (Counts, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.Counts, nil
}

func (s *MemoryStore) GetSignIn(_ context.Context, tenant, branch, deviceID string) (SignInSession, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	byDevice := s.sessions[scopeKey(tenant, branch)]
	session, ok := byDevice[deviceID]
	if !ok {
		return SignInSession{}, false, nil
	}
	session.Stages = append([]Stage(nil), session.Stages...)
	return session, true, nil
}

func (s *MemoryStore) CreateSignIn(_ context.Context, tenant, branch string, session SignInSession) (SignInSession, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	key := scopeKey(tenant, branch)
	if s.sessions[key] == nil {
		s.sessions[key] = map[string]SignInSession{}
	}
	if _, exists := s.sessions[key][session.DeviceID]; exists {
		return SignInSession{}, ErrConflict
	}
	if session.ID == "" {
		session.ID = newUUID()
	}
	s.sessions[key][session.DeviceID] = session
	return session, nil
}

func (s *MemoryStore) UpdateSignIn(_ context.Context, tenant, branch string, session SignInSession, expectedRevision int64) (SignInSession, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	key := scopeKey(tenant, branch)
	existing, ok := s.sessions[key][session.DeviceID]
	if !ok {
		return SignInSession{}, false, ErrNotFound
	}
	if existing.Revision != expectedRevision || existing.Status != SignInActive {
		return SignInSession{}, false, ErrConflict
	}
	existing.StageIndex = session.StageIndex
	existing.BytesDone = session.BytesDone
	existing.Cursor = session.Cursor
	existing.Status = session.Status
	existing.UpdatedAt = session.UpdatedAt
	existing.Revision = expectedRevision + 1
	s.sessions[key][session.DeviceID] = existing
	return existing, false, nil
}

func sameRelocation(a, b RelocationReport) bool {
	return a.WorkspaceID == b.WorkspaceID && a.DeviceID == b.DeviceID &&
		a.ManifestSHA256 == b.ManifestSHA256 && a.State == b.State && a.Note == b.Note
}

func (s *MemoryStore) RecordRelocation(_ context.Context, tenant, branch string, report RelocationReport) (RelocationReport, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	// Operation ids are unique per tenant across branches.
	tcKey := strings.TrimSpace(tenant)
	for key, list := range s.relocations {
		if !strings.HasPrefix(key, tcKey+"|") {
			continue
		}
		for _, existing := range list {
			if existing.OperationID != report.OperationID {
				continue
			}
			if key != scopeKey(tenant, branch) || !sameRelocation(existing, report) {
				return RelocationReport{}, false, ErrConflict
			}
			return existing, true, nil
		}
	}
	key := scopeKey(tenant, branch)
	s.relocations[key] = append(s.relocations[key], report)
	return report, false, nil
}

func (s *MemoryStore) ListRelocations(_ context.Context, tenant, branch string) ([]RelocationReport, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	list := s.relocations[scopeKey(tenant, branch)]
	out := make([]RelocationReport, len(list))
	for i := range list {
		out[len(list)-1-i] = list[i]
	}
	return out, nil
}

// PostgresStore persists sessions and relocation reports under runtime RLS.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgres(databaseURL string) (*PostgresStore, error) {
	if strings.TrimSpace(databaseURL) == "" {
		return nil, errors.New("desktop_workspace: database URL is empty")
	}
	db, err := sql.Open("pgx", databaseURL)
	if err != nil {
		return nil, fmt.Errorf("desktop_workspace: open postgres: %w", err)
	}
	db.SetMaxOpenConns(4)
	db.SetMaxIdleConns(2)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("desktop_workspace: ping postgres: %w", err)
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
		return errors.New("desktop_workspace: store is closed")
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

func mapSQLError(err error) error {
	if err == nil {
		return nil
	}
	msg := strings.ToLower(err.Error())
	switch {
	case strings.Contains(msg, "duplicate key"), strings.Contains(msg, "23505"):
		return ErrConflict
	case strings.Contains(msg, "check_violation"), strings.Contains(msg, "23514"), strings.Contains(msg, "23503"):
		return fmt.Errorf("%w: %v", ErrInvalid, err)
	default:
		return err
	}
}

func scanSession(row interface{ Scan(dest ...any) error }) (SignInSession, error) {
	var session SignInSession
	var stagesRaw []byte
	err := row.Scan(&session.ID, &session.DeviceID, &session.ActorID, &session.RoleKey, &stagesRaw,
		&session.StageIndex, &session.BytesTotal, &session.BytesDone, &session.Cursor,
		&session.Status, &session.Revision, &session.CreatedAt, &session.UpdatedAt)
	if err != nil {
		return SignInSession{}, err
	}
	if err := json.Unmarshal(stagesRaw, &session.Stages); err != nil {
		return SignInSession{}, fmt.Errorf("desktop_workspace: decode stages: %w", err)
	}
	session.CreatedAt = session.CreatedAt.UTC()
	session.UpdatedAt = session.UpdatedAt.UTC()
	return session, nil
}

const sessionColumns = `id::text, device_id, actor_id::text, role_key, stages, stage_index,
	bytes_total, bytes_done, cursor, status, revision, created_at, updated_at`

func (s *PostgresStore) DatasetCounts(ctx context.Context, tenantID, branchID string) (Counts, error) {
	if err := s.ready(); err != nil {
		return Counts{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Counts{}, err
	}
	defer tx.Rollback()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Counts{}, err
	}
	var counts Counts
	err = tx.QueryRowContext(ctx, `
		SELECT (SELECT count(*) FROM school.students),
		       (SELECT count(*) FROM school.guardians),
		       (SELECT count(*) FROM school.fee_ledger_entries),
		       (SELECT count(*) FROM school.sync_inbox)`).Scan(
		&counts.Students, &counts.Guardians, &counts.LedgerEntries, &counts.SyncOperations)
	if err != nil {
		return Counts{}, err
	}
	return counts, nil
}

func (s *PostgresStore) GetSignIn(ctx context.Context, tenantID, branchID, deviceID string) (SignInSession, bool, error) {
	if err := s.ready(); err != nil {
		return SignInSession{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return SignInSession{}, false, err
	}
	defer tx.Rollback()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return SignInSession{}, false, err
	}
	row := tx.QueryRowContext(ctx, `SELECT `+sessionColumns+`
		FROM school.workspace_sign_in_sessions
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND device_id = $3`, tenantID, branchID, deviceID)
	session, err := scanSession(row)
	if errors.Is(err, sql.ErrNoRows) {
		return SignInSession{}, false, nil
	}
	if err != nil {
		return SignInSession{}, false, err
	}
	return session, true, nil
}

func (s *PostgresStore) CreateSignIn(ctx context.Context, tenantID, branchID string, session SignInSession) (SignInSession, error) {
	if err := s.ready(); err != nil {
		return SignInSession{}, err
	}
	stagesRaw, err := json.Marshal(session.Stages)
	if err != nil {
		return SignInSession{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return SignInSession{}, err
	}
	defer tx.Rollback()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return SignInSession{}, err
	}
	row := tx.QueryRowContext(ctx, `
		INSERT INTO school.workspace_sign_in_sessions
		  (id, tenant_id, branch_id, device_id, actor_id, role_key, stages,
		   stage_index, bytes_total, bytes_done, cursor, status, revision, created_at, updated_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5::uuid, $6, $7::jsonb,
		        $8, $9, $10, $11, $12, $13, $14, $15)
		RETURNING `+sessionColumns,
		session.ID, tenantID, branchID, session.DeviceID, session.ActorID, session.RoleKey, string(stagesRaw),
		session.StageIndex, session.BytesTotal, session.BytesDone, session.Cursor,
		session.Status, session.Revision, session.CreatedAt, session.UpdatedAt)
	saved, err := scanSession(row)
	if err != nil {
		return SignInSession{}, mapSQLError(err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'desktop.workspace.signin.start', 'workspace_device', $4, $5, $6)`,
		tenantID, branchID, session.ActorID, session.DeviceID, "role="+session.RoleKey, "signin-start"); err != nil {
		return SignInSession{}, mapSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return SignInSession{}, mapSQLError(err)
	}
	return saved, nil
}

func (s *PostgresStore) UpdateSignIn(ctx context.Context, tenantID, branchID string, session SignInSession, expectedRevision int64) (SignInSession, bool, error) {
	if err := s.ready(); err != nil {
		return SignInSession{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return SignInSession{}, false, err
	}
	defer tx.Rollback()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return SignInSession{}, false, err
	}
	row := tx.QueryRowContext(ctx, `
		UPDATE school.workspace_sign_in_sessions
		SET stage_index = $4, bytes_done = $5, cursor = $6, status = $7,
		    revision = revision + 1, updated_at = $8
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND device_id = $3
		  AND revision = $9 AND status = 'active'
		RETURNING `+sessionColumns,
		tenantID, branchID, session.DeviceID, session.StageIndex, session.BytesDone,
		session.Cursor, session.Status, session.UpdatedAt, expectedRevision)
	saved, err := scanSession(row)
	if errors.Is(err, sql.ErrNoRows) {
		return SignInSession{}, false, ErrConflict
	}
	if err != nil {
		return SignInSession{}, false, mapSQLError(err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'desktop.workspace.signin.progress', 'workspace_device', $4, $5, $6)`,
		tenantID, branchID, session.ActorID, session.DeviceID,
		fmt.Sprintf("stage=%d;bytes=%d;cursor=%d;status=%s", saved.StageIndex, saved.BytesDone, saved.Cursor, saved.Status),
		fmt.Sprintf("signin-rev-%d", saved.Revision)); err != nil {
		return SignInSession{}, false, mapSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return SignInSession{}, false, mapSQLError(err)
	}
	return saved, false, nil
}

func scanRelocation(row interface{ Scan(dest ...any) error }) (RelocationReport, error) {
	var report RelocationReport
	err := row.Scan(&report.ID, &report.WorkspaceID, &report.DeviceID, &report.OperationID,
		&report.ManifestSHA256, &report.State, &report.Note, &report.ActorID, &report.CreatedAt)
	if err != nil {
		return RelocationReport{}, err
	}
	report.ManifestSHA256 = strings.TrimSpace(report.ManifestSHA256)
	report.CreatedAt = report.CreatedAt.UTC()
	return report, nil
}

const relocationColumns = `id::text, workspace_id, device_id, operation_id,
	manifest_sha256, state, note, actor_user_id::text, created_at`

func (s *PostgresStore) RecordRelocation(ctx context.Context, tenantID, branchID string, report RelocationReport) (RelocationReport, bool, error) {
	if err := s.ready(); err != nil {
		return RelocationReport{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return RelocationReport{}, false, err
	}
	defer tx.Rollback()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return RelocationReport{}, false, err
	}
	row := tx.QueryRowContext(ctx, `
		INSERT INTO school.workspace_relocations
		  (id, tenant_id, branch_id, workspace_id, device_id, operation_id,
		   manifest_sha256, state, note, actor_user_id, created_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8, $9, $10::uuid, $11)
		ON CONFLICT (tenant_id, operation_id) DO NOTHING
		RETURNING `+relocationColumns,
		report.ID, tenantID, branchID, report.WorkspaceID, report.DeviceID, report.OperationID,
		report.ManifestSHA256, report.State, report.Note, report.ActorID, report.CreatedAt)
	saved, err := scanRelocation(row)
	if errors.Is(err, sql.ErrNoRows) {
		// Existing operation id. It is visible only if it belongs to this branch.
		existing, gerr := scanRelocation(tx.QueryRowContext(ctx, `SELECT `+relocationColumns+`
			FROM school.workspace_relocations
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
			tenantID, branchID, report.OperationID))
		if gerr != nil {
			if errors.Is(gerr, sql.ErrNoRows) {
				return RelocationReport{}, false, ErrConflict
			}
			return RelocationReport{}, false, gerr
		}
		if !sameRelocation(existing, report) {
			return RelocationReport{}, false, ErrConflict
		}
		if err := tx.Commit(); err != nil {
			return RelocationReport{}, false, err
		}
		return existing, true, nil
	}
	if err != nil {
		return RelocationReport{}, false, mapSQLError(err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'desktop.workspace.relocation', 'workspace', $4, $5, $6)`,
		tenantID, branchID, report.ActorID, report.WorkspaceID,
		"state="+report.State+";manifest="+report.ManifestSHA256, report.OperationID); err != nil {
		return RelocationReport{}, false, mapSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return RelocationReport{}, false, mapSQLError(err)
	}
	return saved, false, nil
}

func (s *PostgresStore) ListRelocations(ctx context.Context, tenantID, branchID string) ([]RelocationReport, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `SELECT `+relocationColumns+`
		FROM school.workspace_relocations
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY created_at DESC, id DESC LIMIT 100`, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []RelocationReport{}
	for rows.Next() {
		report, err := scanRelocation(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, report)
	}
	return out, rows.Err()
}
