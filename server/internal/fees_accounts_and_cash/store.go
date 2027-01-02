package fees_accounts_and_cash

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// MemoryStore is the in-memory store used by unit and HTTP tests.
type MemoryStore struct {
	mu     sync.Mutex
	states map[string]*defaulterState
}

type defaulterState struct {
	dues     []StudentDue
	stages   []StageEvent
	promises []PromiseEvent
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{states: map[string]*defaulterState{}}
}

func defaulterKey(tenant, branch string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch)
}

// SetDues seeds the overdue balances for a branch; tests use it in place of
// the fee ledger query.
func (m *MemoryStore) SetDues(tenantID, branchID string, dues []StudentDue) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := defaulterKey(tenantID, branchID)
	st := m.states[key]
	if st == nil {
		st = &defaulterState{}
		m.states[key] = st
	}
	st.dues = append([]StudentDue(nil), dues...)
}

func (m *MemoryStore) stateLocked(tenantID, branchID string) *defaulterState {
	key := defaulterKey(tenantID, branchID)
	st := m.states[key]
	if st == nil {
		st = &defaulterState{}
		m.states[key] = st
	}
	return st
}

func (m *MemoryStore) LoadDues(_ context.Context, tenantID, branchID string) ([]StudentDue, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.stateLocked(tenantID, branchID)
	return append([]StudentDue(nil), st.dues...), nil
}

func (m *MemoryStore) AppendStageEvent(_ context.Context, tenantID, branchID string, ev StageEvent) (StageEvent, bool, error) {
	if strings.TrimSpace(ev.OperationID) == "" {
		return StageEvent{}, false, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.stateLocked(tenantID, branchID)
	for _, existing := range st.stages {
		if existing.OperationID == ev.OperationID {
			if sameStageEvent(existing, ev) {
				return existing, false, nil
			}
			return StageEvent{}, false, ErrOperationConflict
		}
	}
	for _, existing := range st.stages {
		if existing.StudentID == ev.StudentID && existing.Stage == ev.Stage {
			return StageEvent{}, false, ErrStageAlready
		}
	}
	if ev.ID == "" {
		ev.ID = newUUID()
	}
	if ev.CreatedAt.IsZero() {
		ev.CreatedAt = time.Now().UTC()
	}
	st.stages = append(st.stages, ev)
	return ev, true, nil
}

func (m *MemoryStore) ListStageEvents(_ context.Context, tenantID, branchID string) ([]StageEvent, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.stateLocked(tenantID, branchID)
	out := append([]StageEvent(nil), st.stages...)
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].CreatedAt.Before(out[j].CreatedAt)
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

func (m *MemoryStore) AppendPromiseEvent(_ context.Context, tenantID, branchID string, ev PromiseEvent) (PromiseEvent, bool, error) {
	if strings.TrimSpace(ev.OperationID) == "" || strings.TrimSpace(ev.PromiseID) == "" {
		return PromiseEvent{}, false, fmt.Errorf("%w: operationId and promiseId are required", ErrInvalid)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.stateLocked(tenantID, branchID)
	for _, existing := range st.promises {
		if existing.OperationID == ev.OperationID {
			if samePromiseEvent(existing, ev) {
				return existing, false, nil
			}
			return PromiseEvent{}, false, ErrOperationConflict
		}
	}
	hasCreated, hasTerminal := false, false
	for _, existing := range st.promises {
		if existing.PromiseID != ev.PromiseID {
			continue
		}
		if existing.Kind == PromiseKindCreated {
			hasCreated = true
		} else {
			hasTerminal = true
		}
	}
	if ev.Kind == PromiseKindCreated {
		if hasCreated {
			return PromiseEvent{}, false, ErrOperationConflict
		}
		open := map[string]string{}
		for _, existing := range st.promises {
			if existing.Kind == PromiseKindCreated {
				open[existing.PromiseID] = existing.StudentID
			} else {
				delete(open, existing.PromiseID)
			}
		}
		for _, studentID := range open {
			if studentID == ev.StudentID {
				return PromiseEvent{}, false, ErrPromiseOpen
			}
		}
	} else {
		if !hasCreated {
			return PromiseEvent{}, false, ErrPromiseNotFound
		}
		if hasTerminal {
			return PromiseEvent{}, false, ErrPromiseDecided
		}
	}
	if ev.ID == "" {
		ev.ID = newUUID()
	}
	if ev.CreatedAt.IsZero() {
		ev.CreatedAt = time.Now().UTC()
	}
	st.promises = append(st.promises, ev)
	return ev, true, nil
}

func (m *MemoryStore) ListPromiseEvents(_ context.Context, tenantID, branchID string) ([]PromiseEvent, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.stateLocked(tenantID, branchID)
	out := append([]PromiseEvent(nil), st.promises...)
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].CreatedAt.Before(out[j].CreatedAt)
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

func sameStageEvent(a, b StageEvent) bool {
	return a.StudentID == b.StudentID && a.Stage == b.Stage && a.Message == b.Message
}

func samePromiseEvent(a, b PromiseEvent) bool {
	return a.PromiseID == b.PromiseID && a.StudentID == b.StudentID &&
		a.Kind == b.Kind && a.AmountMinor == b.AmountMinor &&
		normalizeCurrency(a.Currency) == normalizeCurrency(b.Currency) &&
		a.PromisedOn.UTC().Format("2006-01-02") == b.PromisedOn.UTC().Format("2006-01-02") &&
		a.Note == b.Note
}

// PostgresStore persists stage and promise events in tenant migration 055.
// Every query sets tenant and branch context so RLS applies. Both tables are
// append-only; the current promise state is derived from its event order.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrStoreClosed)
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
		return nil, fmt.Errorf("fees_accounts_and_cash: ping postgres: %w", err)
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
		return ErrStoreClosed
	}
	return nil
}

func isUUID(value string) bool {
	if len(value) != 36 {
		return false
	}
	for i, c := range value {
		switch i {
		case 8, 13, 18, 23:
			if c != '-' {
				return false
			}
		default:
			if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
				return false
			}
		}
	}
	return true
}

func setTenantContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenant, branch)
	return err
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanStageEvent(row rowScanner) (StageEvent, error) {
	var ev StageEvent
	err := row.Scan(&ev.ID, &ev.StudentID, &ev.FamilyID, &ev.Stage, &ev.Message,
		&ev.OperationID, &ev.ActorID, &ev.CreatedAt)
	if err != nil {
		return StageEvent{}, err
	}
	ev.CreatedAt = ev.CreatedAt.UTC()
	return ev, nil
}

func scanPromiseEvent(row rowScanner) (PromiseEvent, error) {
	var ev PromiseEvent
	var promisedOn time.Time
	err := row.Scan(&ev.ID, &ev.PromiseID, &ev.StudentID, &ev.FamilyID, &ev.Kind,
		&ev.AmountMinor, &ev.Currency, &promisedOn, &ev.Note, &ev.OperationID, &ev.ActorID, &ev.CreatedAt)
	if err != nil {
		return PromiseEvent{}, err
	}
	ev.Currency = strings.ToUpper(strings.TrimSpace(ev.Currency))
	ev.PromisedOn = time.Date(promisedOn.Year(), promisedOn.Month(), promisedOn.Day(), 0, 0, 0, 0, time.UTC)
	ev.CreatedAt = ev.CreatedAt.UTC()
	return ev, nil
}

// LoadDues reads open student balances for one branch. The ledger has no
// due-date column, so the oldest open charge (posted_at) is the ageing anchor.
func (s *PostgresStore) LoadDues(ctx context.Context, tenantID, branchID string) ([]StudentDue, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT s.id::text,
		       COALESCE(NULLIF(btrim(s.preferred_name), ''), s.legal_name),
		       btrim(COALESCE(s.class_label, '') || ' ' || COALESCE(s.section_label, '')),
		       COALESCE(g.id::text, ''),
		       COALESCE(g.display_name, ''),
		       l.outstanding,
		       btrim(l.currency),
		       l.oldest_due
		FROM (
			SELECT student_id, currency::text AS currency,
			       SUM(CASE
			             WHEN entry_type IN ('charge','adjustment') THEN amount_minor
			             WHEN entry_type IN ('payment','discount','waiver','refund') THEN -ABS(amount_minor)
			             WHEN entry_type = 'reversal' THEN amount_minor
			             ELSE 0
			           END)::bigint AS outstanding,
			       MIN(CASE WHEN entry_type IN ('charge','adjustment') AND amount_minor > 0
			                THEN posted_at END) AS oldest_due
			FROM school.fee_ledger_entries
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
			GROUP BY student_id, currency
			HAVING SUM(CASE
			             WHEN entry_type IN ('charge','adjustment') THEN amount_minor
			             WHEN entry_type IN ('payment','discount','waiver','refund') THEN -ABS(amount_minor)
			             WHEN entry_type = 'reversal' THEN amount_minor
			             ELSE 0
			           END) > 0
		) l
		JOIN school.students s
		  ON s.tenant_id = $1::uuid AND s.id = l.student_id AND s.branch_id = $2::uuid
		 AND s.status <> 'archived'
		LEFT JOIN LATERAL (
			SELECT g.id, g.display_name
			FROM school.student_guardians sg
			JOIN school.guardians g ON g.tenant_id = sg.tenant_id AND g.id = sg.guardian_id
			WHERE sg.tenant_id = $1::uuid AND sg.student_id = s.id
			ORDER BY sg.is_primary DESC, g.display_name, g.id
			LIMIT 1
		) g ON true
		ORDER BY s.legal_name, s.id, l.currency`, tenant, branch)
	if err != nil {
		return nil, mapDefaulterSQLError(err)
	}
	defer rows.Close()
	dues := make([]StudentDue, 0)
	for rows.Next() {
		var due StudentDue
		var oldest sql.NullTime
		var currency string
		if err := rows.Scan(&due.StudentID, &due.StudentName, &due.ClassLabel,
			&due.FamilyID, &due.GuardianName, &due.AmountMinor, &currency, &oldest); err != nil {
			return nil, err
		}
		due.Currency = strings.ToUpper(strings.TrimSpace(currency))
		if oldest.Valid {
			due.OldestDueOn = oldest.Time.UTC()
		}
		dues = append(dues, due)
	}
	if err := rows.Err(); err != nil {
		return nil, mapDefaulterSQLError(err)
	}
	return dues, nil
}

func (s *PostgresStore) readStageByOperation(ctx context.Context, tx *sql.Tx, tenant, opID string) (StageEvent, bool, error) {
	ev, err := scanStageEvent(tx.QueryRowContext(ctx, `
		SELECT id::text, student_id::text, family_id, stage, message, operation_id,
		       actor_user_id::text, created_at
		FROM school.defaulter_stage_events
		WHERE tenant_id = $1::uuid AND operation_id = $2`, tenant, opID))
	if errors.Is(err, sql.ErrNoRows) {
		return StageEvent{}, false, nil
	}
	if err != nil {
		return StageEvent{}, false, err
	}
	return ev, true, nil
}

func (s *PostgresStore) AppendStageEvent(ctx context.Context, tenantID, branchID string, ev StageEvent) (StageEvent, bool, error) {
	if err := s.ready(); err != nil {
		return StageEvent{}, false, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return StageEvent{}, false, ErrScope
	}
	if strings.TrimSpace(ev.OperationID) == "" {
		return StageEvent{}, false, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	if ev.CreatedAt.IsZero() {
		ev.CreatedAt = time.Now().UTC()
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StageEvent{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StageEvent{}, false, err
	}
	var id string
	var createdAt time.Time
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.defaulter_stage_events
		  (tenant_id, branch_id, student_id, family_id, stage, message, operation_id, actor_user_id, created_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8::uuid, $9)
		ON CONFLICT (tenant_id, operation_id) DO NOTHING
		RETURNING id::text, created_at`,
		tenant, branch, ev.StudentID, ev.FamilyID, ev.Stage, ev.Message, ev.OperationID, ev.ActorID, ev.CreatedAt).Scan(&id, &createdAt)
	if errors.Is(err, sql.ErrNoRows) {
		existing, found, findErr := s.readStageByOperation(ctx, tx, tenant, ev.OperationID)
		if findErr != nil {
			return StageEvent{}, false, findErr
		}
		if found && sameStageEvent(existing, ev) {
			return existing, false, nil
		}
		return StageEvent{}, false, ErrOperationConflict
	}
	if err != nil {
		if sqlStateOf(err) == "23505" {
			existing, found, findErr := s.readStageByOperation(ctx, tx, tenant, ev.OperationID)
			if findErr != nil {
				return StageEvent{}, false, findErr
			}
			if found {
				if sameStageEvent(existing, ev) {
					return existing, false, nil
				}
				return StageEvent{}, false, ErrOperationConflict
			}
			return StageEvent{}, false, ErrStageAlready
		}
		return StageEvent{}, false, mapDefaulterSQLError(err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'fees.defaulter.stage', 'student', $4, $5, $6)`,
		tenant, branch, ev.ActorID, ev.StudentID, "stage="+ev.Stage, ev.OperationID); err != nil {
		return StageEvent{}, false, mapDefaulterSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return StageEvent{}, false, mapDefaulterSQLError(err)
	}
	ev.ID = id
	ev.CreatedAt = createdAt.UTC()
	return ev, true, nil
}

func (s *PostgresStore) ListStageEvents(ctx context.Context, tenantID, branchID string) ([]StageEvent, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, student_id::text, family_id, stage, message, operation_id,
		       actor_user_id::text, created_at
		FROM school.defaulter_stage_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY created_at, id`, tenant, branch)
	if err != nil {
		return nil, mapDefaulterSQLError(err)
	}
	defer rows.Close()
	out := make([]StageEvent, 0)
	for rows.Next() {
		ev, err := scanStageEvent(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, ev)
	}
	if err := rows.Err(); err != nil {
		return nil, mapDefaulterSQLError(err)
	}
	return out, nil
}

func (s *PostgresStore) readPromiseByOperation(ctx context.Context, tx *sql.Tx, tenant, opID string) (PromiseEvent, bool, error) {
	ev, err := scanPromiseEvent(tx.QueryRowContext(ctx, `
		SELECT id::text, promise_id::text, student_id::text, family_id, kind,
		       amount_minor, btrim(currency), promised_on, note, operation_id,
		       actor_user_id::text, created_at
		FROM school.defaulter_promise_events
		WHERE tenant_id = $1::uuid AND operation_id = $2`, tenant, opID))
	if errors.Is(err, sql.ErrNoRows) {
		return PromiseEvent{}, false, nil
	}
	if err != nil {
		return PromiseEvent{}, false, err
	}
	return ev, true, nil
}

func (s *PostgresStore) AppendPromiseEvent(ctx context.Context, tenantID, branchID string, ev PromiseEvent) (PromiseEvent, bool, error) {
	if err := s.ready(); err != nil {
		return PromiseEvent{}, false, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return PromiseEvent{}, false, ErrScope
	}
	if strings.TrimSpace(ev.OperationID) == "" || strings.TrimSpace(ev.PromiseID) == "" {
		return PromiseEvent{}, false, fmt.Errorf("%w: operationId and promiseId are required", ErrInvalid)
	}
	if ev.CreatedAt.IsZero() {
		ev.CreatedAt = time.Now().UTC()
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return PromiseEvent{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if ev.Kind == PromiseKindCreated {
		if _, err := tx.ExecContext(ctx,
			`SELECT pg_advisory_xact_lock(hashtext('fees.defaulter.student:' || $1 || ':' || $2 || ':' || $3))`,
			tenant, branch, ev.StudentID); err != nil {
			return PromiseEvent{}, false, mapDefaulterSQLError(err)
		}
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtext('fees.defaulter.promise:' || $1 || ':' || $2 || ':' || $3))`,
		tenant, branch, ev.PromiseID); err != nil {
		return PromiseEvent{}, false, mapDefaulterSQLError(err)
	}
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return PromiseEvent{}, false, err
	}
	if existing, found, err := s.readPromiseByOperation(ctx, tx, tenant, ev.OperationID); err != nil {
		return PromiseEvent{}, false, err
	} else if found {
		if samePromiseEvent(existing, ev) {
			return existing, false, nil
		}
		return PromiseEvent{}, false, ErrOperationConflict
	}
	if ev.Kind == PromiseKindCreated {
		var hasOpen bool
		if err := tx.QueryRowContext(ctx, `
			SELECT EXISTS (
			  SELECT 1
			  FROM school.defaulter_promise_events c
			  WHERE c.tenant_id = $1::uuid AND c.branch_id = $2::uuid
			    AND c.student_id = $3::uuid AND c.kind = $4
			    AND c.promise_id <> $5::uuid
			    AND NOT EXISTS (
			      SELECT 1 FROM school.defaulter_promise_events d
			      WHERE d.tenant_id = c.tenant_id AND d.branch_id = c.branch_id
			        AND d.promise_id = c.promise_id AND d.kind <> $4
			    )
			)`, tenant, branch, ev.StudentID, PromiseKindCreated, ev.PromiseID).Scan(&hasOpen); err != nil {
			return PromiseEvent{}, false, mapDefaulterSQLError(err)
		}
		if hasOpen {
			return PromiseEvent{}, false, ErrPromiseOpen
		}
	}

	var id string
	var createdAt time.Time
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.defaulter_promise_events
		  (tenant_id, branch_id, promise_id, student_id, family_id, kind,
		   amount_minor, currency, promised_on, note, operation_id, actor_user_id, created_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9::date, $10, $11, $12::uuid, $13)
		RETURNING id::text, created_at`,
		tenant, branch, ev.PromiseID, ev.StudentID, ev.FamilyID, ev.Kind,
		ev.AmountMinor, normalizeCurrency(ev.Currency), ev.PromisedOn.UTC().Format("2006-01-02"),
		ev.Note, ev.OperationID, ev.ActorID, ev.CreatedAt).Scan(&id, &createdAt)
	if err != nil {
		state := sqlStateOf(err)
		if state == "23505" {
			if existing, found, findErr := s.readPromiseByOperation(ctx, tx, tenant, ev.OperationID); findErr == nil && found {
				if samePromiseEvent(existing, ev) {
					return existing, false, nil
				}
				return PromiseEvent{}, false, ErrOperationConflict
			}
			if ev.Kind != PromiseKindCreated {
				return PromiseEvent{}, false, ErrPromiseDecided
			}
			return PromiseEvent{}, false, ErrOperationConflict
		}
		if state == "P0001" {
			msg := err.Error()
			switch {
			case strings.Contains(msg, "already decided"):
				return PromiseEvent{}, false, ErrPromiseDecided
			case strings.Contains(msg, "does not exist"):
				return PromiseEvent{}, false, ErrPromiseNotFound
			case strings.Contains(msg, "already exists"):
				return PromiseEvent{}, false, ErrOperationConflict
			}
		}
		return PromiseEvent{}, false, mapDefaulterSQLError(err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'fees.defaulter.promise', 'promise', $4, $5, $6)`,
		tenant, branch, ev.ActorID, ev.PromiseID, "kind="+ev.Kind, ev.OperationID); err != nil {
		return PromiseEvent{}, false, mapDefaulterSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return PromiseEvent{}, false, mapDefaulterSQLError(err)
	}
	ev.ID = id
	ev.CreatedAt = createdAt.UTC()
	return ev, true, nil
}

func (s *PostgresStore) ListPromiseEvents(ctx context.Context, tenantID, branchID string) ([]PromiseEvent, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, promise_id::text, student_id::text, family_id, kind,
		       amount_minor, btrim(currency), promised_on, note, operation_id,
		       actor_user_id::text, created_at
		FROM school.defaulter_promise_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY created_at, id`, tenant, branch)
	if err != nil {
		return nil, mapDefaulterSQLError(err)
	}
	defer rows.Close()
	out := make([]PromiseEvent, 0)
	for rows.Next() {
		ev, err := scanPromiseEvent(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, ev)
	}
	if err := rows.Err(); err != nil {
		return nil, mapDefaulterSQLError(err)
	}
	return out, nil
}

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

func mapDefaulterSQLError(err error) error {
	if err == nil {
		return nil
	}
	switch sqlStateOf(err) {
	case "22P02", "23503", "23514":
		return fmt.Errorf("%w: %v", ErrInvalid, err)
	default:
		return err
	}
}

var _ Store = (*MemoryStore)(nil)
var _ Store = (*PostgresStore)(nil)
