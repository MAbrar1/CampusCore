package aigateway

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

// PostgresStore persists the copilot tables added by tenant migrations 051
// and 054. Every transaction sets the tenant and branch context so RLS applies.
// Audit, messages, action events and operations are append-only in the database.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the copilot store.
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
		return nil, fmt.Errorf("aigateway: ping postgres: %w", err)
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

func mapWriteError(err error) error {
	if err == nil {
		return nil
	}
	text := strings.ToLower(err.Error())
	if strings.Contains(text, "duplicate key") || strings.Contains(text, "already reviewed") {
		return ErrOpConflict
	}
	return err
}

func insertOperationTx(ctx context.Context, tx *sql.Tx, tenant, branch string, op OperationRecord) error {
	result := op.Result
	if len(result) == 0 {
		result = json.RawMessage(`{}`)
	}
	_, err := tx.ExecContext(ctx, `
		INSERT INTO school.copilot_operations
		  (tenant_id, branch_id, operation_id, kind, hash, result, created_at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6::jsonb, now())`,
		tenant, branch, op.ID, op.Kind, op.Hash, string(result))
	return mapWriteError(err)
}

func insertAuditTx(ctx context.Context, tx *sql.Tx, tenant, branch string, event AuditEvent) error {
	_, err := tx.ExecContext(ctx, `
		INSERT INTO school.copilot_audit (tenant_id, branch_id, id, actor, action, detail, at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7::timestamptz)`,
		tenant, branch, event.ID, event.Actor, event.Action, event.Detail, event.At.UTC().Format(time.RFC3339Nano))
	return err
}

func findOperationTx(ctx context.Context, tx *sql.Tx, tenant, branch, opID string) (OperationRecord, bool, error) {
	var rec OperationRecord
	var raw []byte
	err := tx.QueryRowContext(ctx, `
		SELECT operation_id, kind, hash, result FROM school.copilot_operations
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
		tenant, branch, opID).Scan(&rec.ID, &rec.Kind, &rec.Hash, &raw)
	if errors.Is(err, sql.ErrNoRows) {
		return OperationRecord{}, false, nil
	}
	if err != nil {
		return OperationRecord{}, false, err
	}
	rec.Result = append(json.RawMessage(nil), raw...)
	return rec, true, nil
}

func (s *PostgresStore) FindOperation(ctx context.Context, tenant, branch, opID string) (OperationRecord, bool, error) {
	if err := s.ready(); err != nil {
		return OperationRecord{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return OperationRecord{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return OperationRecord{}, false, err
	}
	return findOperationTx(ctx, tx, tenant, branch, opID)
}

func (s *PostgresStore) LoadState(ctx context.Context, tenant, branch string) (State, error) {
	if err := s.ready(); err != nil {
		return State{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return State{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return State{}, err
	}
	var raw []byte
	var version int64
	err = tx.QueryRowContext(ctx, `
		SELECT state, version FROM school.copilot_state
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenant, branch).Scan(&raw, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return State{}, nil
	}
	if err != nil {
		return State{}, err
	}
	var state State
	if len(raw) > 0 {
		if err := json.Unmarshal(raw, &state); err != nil {
			return State{}, fmt.Errorf("%w: stored copilot state is invalid", ErrInvalid)
		}
	}
	state.Version = version
	ensureState(&state)
	return state, nil
}

func (s *PostgresStore) SaveState(ctx context.Context, tenant, branch, actor string, expectedVersion int64, state State, op OperationRecord, event AuditEvent) (State, error) {
	if err := s.ready(); err != nil {
		return State{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return State{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return State{}, err
	}
	if _, err := tx.ExecContext(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`,
		"copilot-state|"+tenant+"|"+branch); err != nil {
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
			INSERT INTO school.copilot_state
			  (tenant_id, branch_id, state, version, updated_by, updated_at)
			VALUES ($1::uuid, $2::uuid, $3::jsonb, $4, $5, now())
			ON CONFLICT (tenant_id, branch_id) DO NOTHING`,
			tenant, branch, string(raw), next, strings.TrimSpace(actor))
		if err != nil {
			return State{}, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return State{}, ErrConflict
		}
	} else {
		res, err := tx.ExecContext(ctx, `
			UPDATE school.copilot_state
			SET state = $3::jsonb, version = $4, updated_by = $5, updated_at = now()
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND version = $6`,
			tenant, branch, string(raw), next, strings.TrimSpace(actor), expectedVersion)
		if err != nil {
			return State{}, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return State{}, ErrConflict
		}
	}
	if err := insertOperationTx(ctx, tx, tenant, branch, op); err != nil {
		return State{}, err
	}
	if err := insertAuditTx(ctx, tx, tenant, branch, event); err != nil {
		return State{}, err
	}
	if err := tx.Commit(); err != nil {
		return State{}, err
	}
	return state, nil
}

func (s *PostgresStore) ListThreads(ctx context.Context, tenant, branch, actor string, limit int) ([]Thread, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	if limit <= 0 {
		limit = 10
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT t.id::text, t.actor, t.title, t.language, t.created_at, t.updated_at,
		  (SELECT count(*)::int FROM school.copilot_messages m
		    WHERE m.tenant_id = t.tenant_id AND m.branch_id = t.branch_id AND m.thread_id = t.id)
		FROM school.copilot_threads t
		WHERE t.tenant_id = $1::uuid AND t.branch_id = $2::uuid AND t.actor = $3
		ORDER BY t.updated_at DESC, t.id LIMIT $4`, tenant, branch, actor, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Thread{}
	for rows.Next() {
		var thread Thread
		var createdAt, updatedAt time.Time
		if err := rows.Scan(&thread.ID, &thread.Actor, &thread.Title, &thread.Language, &createdAt, &updatedAt, &thread.MessageCount); err != nil {
			return nil, err
		}
		thread.CreatedAt = createdAt.UTC().Format(time.RFC3339)
		thread.UpdatedAt = updatedAt.UTC().Format(time.RFC3339)
		out = append(out, thread)
	}
	return out, rows.Err()
}

func (s *PostgresStore) LoadThread(ctx context.Context, tenant, branch, actor, threadID string) (Thread, []Message, error) {
	if err := s.ready(); err != nil {
		return Thread{}, nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Thread{}, nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Thread{}, nil, err
	}
	var thread Thread
	var createdAt, updatedAt time.Time
	err = tx.QueryRowContext(ctx, `
		SELECT id::text, actor, title, language, created_at, updated_at
		FROM school.copilot_threads
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid AND actor = $4`,
		tenant, branch, threadID, actor).Scan(&thread.ID, &thread.Actor, &thread.Title, &thread.Language, &createdAt, &updatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Thread{}, nil, ErrNotFound
	}
	if err != nil {
		return Thread{}, nil, err
	}
	thread.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	thread.UpdatedAt = updatedAt.UTC().Format(time.RFC3339)
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, role, language, text, answer, created_at
		FROM school.copilot_messages
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND thread_id = $3::uuid
		ORDER BY created_at ASC, seq ASC, id ASC`, tenant, branch, threadID)
	if err != nil {
		return Thread{}, nil, err
	}
	defer rows.Close()
	messages := []Message{}
	for rows.Next() {
		var message Message
		var raw []byte
		var msgAt time.Time
		if err := rows.Scan(&message.ID, &message.Role, &message.Language, &message.Text, &raw, &msgAt); err != nil {
			return Thread{}, nil, err
		}
		message.ThreadID = threadID
		message.CreatedAt = msgAt.UTC().Format(time.RFC3339)
		if len(raw) > 0 && string(raw) != "null" && string(raw) != "{}" {
			var answer Answer
			if err := json.Unmarshal(raw, &answer); err == nil {
				message.Answer = &answer
			}
		}
		messages = append(messages, message)
	}
	if err := rows.Err(); err != nil {
		return Thread{}, nil, err
	}
	thread.MessageCount = len(messages)
	return thread, messages, nil
}

func scanPlan(scan func(dest ...any) error) (ActionPlan, error) {
	var plan ActionPlan
	var targets []byte
	var decidedBy sql.NullString
	var createdAt time.Time
	var decidedTime, undoneTime sql.NullTime
	if err := scan(&plan.ID, &plan.ThreadID, &plan.Actor, &plan.Kind, &plan.Title, &plan.Summary,
		&targets, &plan.TargetCount, &plan.Status, &plan.Version, &decidedBy, &decidedTime, &undoneTime, &createdAt); err != nil {
		return ActionPlan{}, err
	}
	if len(targets) > 0 {
		_ = json.Unmarshal(targets, &plan.Targets)
	}
	plan.ApprovedBy = decidedBy.String
	if decidedTime.Valid {
		plan.DecidedAt = decidedTime.Time.UTC().Format(time.RFC3339)
	}
	if undoneTime.Valid {
		plan.UndoneAt = undoneTime.Time.UTC().Format(time.RFC3339)
	}
	plan.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	return plan, nil
}

const planColumns = `id::text, coalesce(thread_id::text, ''), actor, kind, title, summary, targets,
	target_count, status, version, approved_by, decided_at, undone_at, created_at`

func (s *PostgresStore) GetPlan(ctx context.Context, tenant, branch, planID string) (ActionPlan, error) {
	if err := s.ready(); err != nil {
		return ActionPlan{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return ActionPlan{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return ActionPlan{}, err
	}
	row := tx.QueryRowContext(ctx, `
		SELECT `+planColumns+` FROM school.copilot_plans
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`, tenant, branch, planID)
	plan, err := scanPlan(row.Scan)
	if errors.Is(err, sql.ErrNoRows) {
		return ActionPlan{}, ErrNotFound
	}
	return plan, err
}

func (s *PostgresStore) CommitAsk(ctx context.Context, tenant, branch string, req AskCommit) error {
	if err := s.ready(); err != nil {
		return err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return err
	}
	if err := insertOperationTx(ctx, tx, tenant, branch, req.Operation); err != nil {
		return err
	}
	thread := req.Thread
	if req.NewThread {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.copilot_threads
			  (tenant_id, branch_id, id, actor, title, language, created_at, updated_at)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7::timestamptz, $8::timestamptz)`,
			tenant, branch, thread.ID, thread.Actor, thread.Title, thread.Language, thread.CreatedAt, thread.UpdatedAt); err != nil {
			return mapWriteError(err)
		}
	} else {
		res, err := tx.ExecContext(ctx, `
			UPDATE school.copilot_threads
			SET updated_at = $5::timestamptz, language = $6
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid AND actor = $4`,
			tenant, branch, thread.ID, thread.Actor, thread.UpdatedAt, thread.Language)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return ErrNotFound
		}
	}
	// Lock the thread row and number messages after the thread's current last
	// seq, so turns that share one timestamp never interleave.
	var locked int
	if err := tx.QueryRowContext(ctx, `
		SELECT 1 FROM school.copilot_threads
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid AND actor = $4
		FOR UPDATE`, tenant, branch, thread.ID, thread.Actor).Scan(&locked); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNotFound
		}
		return err
	}
	var baseSeq int64
	if err := tx.QueryRowContext(ctx, `
		SELECT coalesce(max(seq), 0) FROM school.copilot_messages
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND thread_id = $3::uuid`,
		tenant, branch, thread.ID).Scan(&baseSeq); err != nil {
		return err
	}
	for index, message := range []Message{req.UserMessage, req.AssistantMessage} {
		var answer any
		if message.Answer != nil {
			raw, err := json.Marshal(message.Answer)
			if err != nil {
				return err
			}
			answer = string(raw)
		} else {
			answer = nil
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.copilot_messages
			  (tenant_id, branch_id, id, thread_id, actor, role, language, text, answer, seq, created_at)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9::jsonb, $10, $11::timestamptz)`,
			tenant, branch, message.ID, message.ThreadID, thread.Actor, message.Role, message.Language,
			message.Text, answer, baseSeq+int64(index)+1, message.CreatedAt); err != nil {
			return mapWriteError(err)
		}
	}
	if req.Plan != nil {
		rawTargets, err := json.Marshal(req.Plan.Targets)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.copilot_plans
			  (tenant_id, branch_id, id, thread_id, actor, kind, title, summary, targets,
			   target_count, status, version, created_at)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9::jsonb, $10, $11, 1, $12::timestamptz)`,
			tenant, branch, req.Plan.ID, req.Plan.ThreadID, req.Plan.Actor, req.Plan.Kind,
			req.Plan.Title, req.Plan.Summary, string(rawTargets), req.Plan.TargetCount,
			req.Plan.Status, req.Plan.CreatedAt); err != nil {
			return mapWriteError(err)
		}
	}
	for _, event := range req.Audit {
		if err := insertAuditTx(ctx, tx, tenant, branch, event); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func insertActionEventsTx(ctx context.Context, tx *sql.Tx, tenant, branch string, events []ActionEvent) error {
	for _, event := range events {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.copilot_action_events
			  (tenant_id, branch_id, id, plan_id, student_id, event, actor, at)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, $6, $7, $8::timestamptz)`,
			tenant, branch, event.ID, event.PlanID, event.StudentID, event.Event, event.Actor,
			event.At.UTC().Format(time.RFC3339Nano)); err != nil {
			return err
		}
	}
	return nil
}

func (s *PostgresStore) CommitDecision(ctx context.Context, tenant, branch string, req DecisionCommit) (ActionPlan, error) {
	if err := s.ready(); err != nil {
		return ActionPlan{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ActionPlan{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return ActionPlan{}, err
	}
	if _, ok, err := findOperationTx(ctx, tx, tenant, branch, req.Operation.ID); err != nil {
		return ActionPlan{}, err
	} else if ok {
		return ActionPlan{}, ErrOpConflict
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE school.copilot_plans
		SET status = $5, approved_by = $6, decided_at = $7::timestamptz, version = version + 1
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		  AND version = $4 AND status = 'prepared'`,
		tenant, branch, req.PlanID, req.ExpectedVersion, req.Status, req.Actor, req.At.UTC().Format(time.RFC3339Nano))
	if err != nil {
		return ActionPlan{}, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ActionPlan{}, ErrConflict
	}
	if err := insertActionEventsTx(ctx, tx, tenant, branch, req.ActionEvents); err != nil {
		return ActionPlan{}, err
	}
	if err := insertOperationTx(ctx, tx, tenant, branch, req.Operation); err != nil {
		return ActionPlan{}, err
	}
	if err := insertAuditTx(ctx, tx, tenant, branch, req.Audit); err != nil {
		return ActionPlan{}, err
	}
	row := tx.QueryRowContext(ctx, `
		SELECT `+planColumns+` FROM school.copilot_plans
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`, tenant, branch, req.PlanID)
	plan, err := scanPlan(row.Scan)
	if err != nil {
		return ActionPlan{}, err
	}
	if err := tx.Commit(); err != nil {
		return ActionPlan{}, err
	}
	return plan, nil
}

func (s *PostgresStore) CommitUndo(ctx context.Context, tenant, branch string, req UndoCommit) (ActionPlan, error) {
	if err := s.ready(); err != nil {
		return ActionPlan{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ActionPlan{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return ActionPlan{}, err
	}
	if _, ok, err := findOperationTx(ctx, tx, tenant, branch, req.Operation.ID); err != nil {
		return ActionPlan{}, err
	} else if ok {
		return ActionPlan{}, ErrOpConflict
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE school.copilot_plans
		SET status = 'undone', undone_at = $5::timestamptz, version = version + 1
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		  AND version = $4 AND status = 'executed'`,
		tenant, branch, req.PlanID, req.ExpectedVersion, req.At.UTC().Format(time.RFC3339Nano))
	if err != nil {
		return ActionPlan{}, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ActionPlan{}, ErrConflict
	}
	if err := insertActionEventsTx(ctx, tx, tenant, branch, req.ActionEvents); err != nil {
		return ActionPlan{}, err
	}
	if err := insertOperationTx(ctx, tx, tenant, branch, req.Operation); err != nil {
		return ActionPlan{}, err
	}
	if err := insertAuditTx(ctx, tx, tenant, branch, req.Audit); err != nil {
		return ActionPlan{}, err
	}
	row := tx.QueryRowContext(ctx, `
		SELECT `+planColumns+` FROM school.copilot_plans
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`, tenant, branch, req.PlanID)
	plan, err := scanPlan(row.Scan)
	if err != nil {
		return ActionPlan{}, err
	}
	if err := tx.Commit(); err != nil {
		return ActionPlan{}, err
	}
	return plan, nil
}
