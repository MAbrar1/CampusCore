package ai

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// MemoryStore is the in-memory store for service and HTTP tests.
type MemoryStore struct {
	mu       sync.Mutex
	branches map[string]*memoryBranch
}

type memoryBranch struct {
	state   State
	drafts  map[string]Draft
	usage   []UsageEntry
	ops     map[string]OperationRecord
	audit   []AuditEvent
	threads map[string]Thread
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{branches: make(map[string]*memoryBranch)}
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

func normalizeDraft(d Draft) Draft {
	if d.Sources == nil {
		d.Sources = []Source{}
	}
	if d.Plan == nil {
		d.Plan = []string{}
	}
	if d.RedactionCounts == nil {
		d.RedactionCounts = map[string]int{}
	}
	return d
}

func (m *MemoryStore) branch(key string, create bool) *memoryBranch {
	if b, ok := m.branches[key]; ok {
		return b
	}
	if !create {
		return nil
	}
	b := &memoryBranch{
		drafts:  make(map[string]Draft),
		ops:     make(map[string]OperationRecord),
		threads: make(map[string]Thread),
	}
	m.branches[key] = b
	return b
}

func (m *MemoryStore) LoadConfig(_ context.Context, tenantID, branchID string) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return State{}, nil
	}
	return cloneState(b.state), nil
}

func (m *MemoryStore) SaveConfig(_ context.Context, tenantID, branchID, _ string, expectedVersion int64, state State, op OperationRecord, event AuditEvent) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := branchKey(tenantID, branchID)
	b := m.branch(key, false)
	current := int64(0)
	if b != nil {
		current = b.state.Version
	}
	if current != expectedVersion {
		return State{}, ErrConflict
	}
	if b != nil {
		if _, exists := b.ops[op.ID]; exists {
			return State{}, ErrConflict
		}
	}
	b = m.branch(key, true)
	state.Version = expectedVersion + 1
	b.state = cloneState(state)
	b.ops[op.ID] = op
	b.audit = append(b.audit, event)
	return cloneState(b.state), nil
}

func (m *MemoryStore) FindOperation(_ context.Context, tenantID, branchID, operationID string) (OperationRecord, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return OperationRecord{}, false, nil
	}
	rec, ok := b.ops[operationID]
	if ok {
		rec.ID = operationID
	}
	return rec, ok, nil
}

func (m *MemoryStore) LoadDraft(_ context.Context, tenantID, branchID, draftID string) (Draft, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return Draft{}, ErrNotFound
	}
	draft, ok := b.drafts[draftID]
	if !ok {
		return Draft{}, ErrNotFound
	}
	return normalizeDraft(draft), nil
}

func (m *MemoryStore) LoadOverview(_ context.Context, tenantID, branchID string) (OverviewData, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return OverviewData{}, nil
	}
	data := OverviewData{
		State:      cloneState(b.state),
		Drafts:     make([]Draft, 0, len(b.drafts)),
		Usage:      append([]UsageEntry(nil), b.usage...),
		AuditCount: len(b.audit),
	}
	for _, draft := range b.drafts {
		data.Drafts = append(data.Drafts, normalizeDraft(draft))
	}
	return data, nil
}

func (m *MemoryStore) AppendAudit(_ context.Context, tenantID, branchID string, event AuditEvent) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if strings.TrimSpace(event.ID) == "" {
		return fmt.Errorf("%w: audit id is required", ErrInvalid)
	}
	b := m.branch(branchKey(tenantID, branchID), true)
	b.audit = append(b.audit, event)
	return nil
}

func cloneThread(thread Thread) Thread {
	raw, _ := json.Marshal(thread)
	var out Thread
	_ = json.Unmarshal(raw, &out)
	if out.Messages == nil {
		out.Messages = []Message{}
	}
	return out
}

func (m *MemoryStore) ListThreads(_ context.Context, tenantID, branchID string) ([]Thread, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return []Thread{}, nil
	}
	out := make([]Thread, 0, len(b.threads))
	for _, thread := range b.threads {
		copy := cloneThread(thread)
		copy.Messages = nil
		out = append(out, copy)
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].UpdatedAt > out[j].UpdatedAt })
	return out, nil
}

func (m *MemoryStore) LoadThread(_ context.Context, tenantID, branchID, threadID string) (Thread, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return Thread{}, ErrNotFound
	}
	thread, ok := b.threads[threadID]
	if !ok {
		return Thread{}, ErrNotFound
	}
	return cloneThread(thread), nil
}

func (m *MemoryStore) SaveThreadTurn(_ context.Context, tenantID, branchID, actor, threadID, title string, messages []Message) (Thread, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := branchKey(tenantID, branchID)
	b := m.branch(key, false)
	now := time.Now().UTC()
	if len(messages) > 0 {
		if parsed, err := time.Parse(time.RFC3339, messages[len(messages)-1].At); err == nil {
			now = parsed
		}
	}
	at := now.Format(time.RFC3339)
	var thread Thread
	if id := strings.TrimSpace(threadID); id != "" {
		if b == nil {
			return Thread{}, ErrNotFound
		}
		existing, ok := b.threads[id]
		if !ok {
			return Thread{}, ErrNotFound
		}
		thread = cloneThread(existing)
	} else {
		if b == nil {
			b = m.branch(key, true)
		}
		cleanTitle := strings.TrimSpace(title)
		if cleanTitle == "" {
			cleanTitle = "Copilot chat"
		}
		thread = Thread{
			ID: newID(), Title: cleanTitle, CreatedBy: strings.TrimSpace(actor),
			CreatedAt: at, UpdatedAt: at, Messages: []Message{},
		}
	}
	for _, message := range messages {
		if strings.TrimSpace(message.ID) == "" {
			message.ID = newID()
		}
		if strings.TrimSpace(message.At) == "" {
			message.At = at
		}
		raw, _ := json.Marshal(message)
		var copy Message
		_ = json.Unmarshal(raw, &copy)
		if copy.Body == nil {
			copy.Body = map[string]any{}
		}
		thread.Messages = append(thread.Messages, copy)
	}
	thread.UpdatedAt = at
	b.threads[thread.ID] = cloneThread(thread)
	return cloneThread(thread), nil
}

func (m *MemoryStore) MonthlySpend(_ context.Context, tenantID, branchID, month, skill, actorID string) (int64, int64, int64, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return 0, 0, 0, nil
	}
	var branchSpent, skillSpent, userSpent int64
	for _, entry := range b.usage {
		if entry.Month != month {
			continue
		}
		branchSpent += entry.CostMinor
		if entry.Skill == skill {
			skillSpent += entry.CostMinor
		}
		if entry.ActorID == actorID {
			userSpent += entry.CostMinor
		}
	}
	return branchSpent, skillSpent, userSpent, nil
}

func memorySpend(b *memoryBranch, month, skill, actorID string) (int64, int64, int64) {
	if b == nil {
		return 0, 0, 0
	}
	var branchSpent, skillSpent, userSpent int64
	for _, entry := range b.usage {
		if entry.Month != month {
			continue
		}
		branchSpent += entry.CostMinor
		if entry.Skill == skill {
			skillSpent += entry.CostMinor
		}
		if entry.ActorID == actorID {
			userSpent += entry.CostMinor
		}
	}
	return branchSpent, skillSpent, userSpent
}

func memoryInvokeReplay(b *memoryBranch, rec OperationRecord) (InvokeResult, error) {
	if b == nil {
		return InvokeResult{}, ErrNotFound
	}
	draft, ok := b.drafts[rec.ResultID]
	if !ok {
		return InvokeResult{}, ErrNotFound
	}
	for _, usage := range b.usage {
		if usage.DraftID != rec.ResultID {
			continue
		}
		state := cloneState(b.state)
		branchSpent, _, _ := memorySpend(b, usage.Month, usage.Skill, usage.ActorID)
		return InvokeResult{
			Draft: normalizeDraft(draft), Usage: usage,
			Budget: newBudgetMeter(state.Settings, usage.Month, branchSpent),
		}, nil
	}
	return InvokeResult{}, ErrNotFound
}

func (m *MemoryStore) CommitInvoke(_ context.Context, tenantID, branchID string, req InvokeCommit) (InvokeResult, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := branchKey(tenantID, branchID)
	b := m.branch(key, false)
	if b != nil {
		if rec, ok := b.ops[req.Operation.ID]; ok {
			if rec.Kind != req.Operation.Kind || rec.Hash != req.Operation.Hash {
				return InvokeResult{}, ErrOpConflict
			}
			return memoryInvokeReplay(b, rec)
		}
	}
	state := State{}
	if b != nil {
		state = cloneState(b.state)
	}
	ensureState(&state)
	skill, _, err := validateInvoke(&state, req.Draft.Skill, req.CallerRoles)
	if err != nil {
		return InvokeResult{}, err
	}
	if req.Usage.Skill != req.Draft.Skill || req.Usage.DraftID != req.Draft.ID || req.Usage.CostMinor < 0 {
		return InvokeResult{}, fmt.Errorf("%w: usage does not match draft", ErrInvalid)
	}
	branchSpent, skillSpent, userSpent := memorySpend(b, req.Usage.Month, skill.Key, req.Usage.ActorID)
	if err := checkBudgets(state.Settings, *skill, branchSpent, skillSpent, userSpent, req.Usage.CostMinor); err != nil {
		return InvokeResult{}, err
	}
	b = m.branch(key, true)
	b.drafts[req.Draft.ID] = normalizeDraft(req.Draft)
	b.usage = append(b.usage, req.Usage)
	b.ops[req.Operation.ID] = req.Operation
	b.audit = append(b.audit, req.Audit)
	return InvokeResult{
		Draft: normalizeDraft(req.Draft), Usage: req.Usage,
		Budget: newBudgetMeter(state.Settings, req.Usage.Month, branchSpent+req.Usage.CostMinor),
	}, nil
}

func (m *MemoryStore) CommitReview(_ context.Context, tenantID, branchID string, req ReviewCommit) (Draft, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(branchKey(tenantID, branchID), false)
	if b == nil {
		return Draft{}, ErrNotFound
	}
	if rec, ok := b.ops[req.Operation.ID]; ok {
		if rec.Kind != req.Operation.Kind || rec.Hash != req.Operation.Hash {
			return Draft{}, ErrOpConflict
		}
		draft, ok := b.drafts[rec.ResultID]
		if !ok {
			return Draft{}, ErrNotFound
		}
		return normalizeDraft(draft), nil
	}
	draft, ok := b.drafts[req.DraftID]
	if !ok {
		return Draft{}, ErrNotFound
	}
	if draft.Status != DraftPending {
		return Draft{}, rule("already_reviewed", "This AI draft was already reviewed.")
	}
	if req.Decision == "approve" {
		draft.Status = DraftApproved
		if req.EditedOutput != "" {
			draft.Edited = req.EditedOutput != draft.Output
			draft.EditedOutput = req.EditedOutput
		}
	} else {
		draft.Status = DraftRejected
	}
	draft.ReviewedBy = req.Actor
	draft.ReviewedAt = req.ReviewedAt
	draft.ReviewNote = req.Note
	draft = normalizeDraft(draft)
	b.drafts[req.DraftID] = draft
	b.ops[req.Operation.ID] = req.Operation
	b.audit = append(b.audit, req.Audit)
	return draft, nil
}

// PostgresStore persists the AI configuration document in school.ai_state and
// the drafts, usage ledger, operation log and audit trail in their own tables
// (migrations 040 and 041). Every query sets tenant and branch context so RLS
// applies.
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
		return nil, fmt.Errorf("ai: ping postgres: %w", err)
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

func lockAIBranch(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`,
		"ai-state|"+strings.TrimSpace(tenant)+"|"+strings.TrimSpace(branch))
	return err
}

func loadConfigTx(ctx context.Context, tx *sql.Tx, tenant, branch string) (State, error) {
	var raw []byte
	var version int64
	err := tx.QueryRowContext(ctx, `
		SELECT state, version FROM school.ai_state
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
			return State{}, fmt.Errorf("%w: stored AI document is invalid", ErrInvalid)
		}
	}
	state.Version = version
	ensureState(&state)
	return state, nil
}

func (s *PostgresStore) LoadConfig(ctx context.Context, tenantID, branchID string) (State, error) {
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
	return loadConfigTx(ctx, tx, tenantID, branchID)
}

func insertOperationTx(ctx context.Context, tx *sql.Tx, tenant, branch string, op OperationRecord) error {
	_, err := tx.ExecContext(ctx, `
		INSERT INTO school.ai_operations
		  (tenant_id, branch_id, operation_id, kind, hash, result_id)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6)`,
		tenant, branch, op.ID, op.Kind, op.Hash, op.ResultID)
	return err
}

func insertAuditTx(ctx context.Context, tx *sql.Tx, tenant, branch string, event AuditEvent) error {
	_, err := tx.ExecContext(ctx, `
		INSERT INTO school.ai_audit (tenant_id, branch_id, id, actor, action, detail, at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7::timestamptz)`,
		tenant, branch, event.ID, event.Actor, event.Action, event.Detail, event.At.UTC().Format(time.RFC3339Nano))
	return err
}

func findOperationTx(ctx context.Context, tx *sql.Tx, tenant, branch, operationID string) (OperationRecord, bool, error) {
	var rec OperationRecord
	err := tx.QueryRowContext(ctx, `
		SELECT operation_id, kind, hash, result_id FROM school.ai_operations
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
		tenant, branch, operationID).Scan(&rec.ID, &rec.Kind, &rec.Hash, &rec.ResultID)
	if errors.Is(err, sql.ErrNoRows) {
		return OperationRecord{}, false, nil
	}
	if err != nil {
		return OperationRecord{}, false, err
	}
	return rec, true, nil
}

func (s *PostgresStore) FindOperation(ctx context.Context, tenantID, branchID, operationID string) (OperationRecord, bool, error) {
	if err := s.ready(); err != nil {
		return OperationRecord{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return OperationRecord{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return OperationRecord{}, false, err
	}
	return findOperationTx(ctx, tx, tenantID, branchID, operationID)
}

func (s *PostgresStore) SaveConfig(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State, op OperationRecord, event AuditEvent) (State, error) {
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
	if err := lockAIBranch(ctx, tx, tenantID, branchID); err != nil {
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
			INSERT INTO school.ai_state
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
			UPDATE school.ai_state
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
	if err := insertOperationTx(ctx, tx, tenantID, branchID, op); err != nil {
		return State{}, err
	}
	if err := insertAuditTx(ctx, tx, tenantID, branchID, event); err != nil {
		return State{}, err
	}
	if err := tx.Commit(); err != nil {
		return State{}, err
	}
	return state, nil
}

const draftColumns = `id::text, skill, requested_by, provider_id::text, model, mode, prompt, output,
	sources, confidence, plan, redaction_counts, documents_read, injection_detected, training_used,
	status, edited, edited_output, reviewed_by, reviewed_at, review_note, created_at`

func scanDraft(scan func(dest ...any) error) (Draft, error) {
	var d Draft
	var sources, plan, counts []byte
	var editedOutput, reviewedBy, reviewNote sql.NullString
	var reviewedAt sql.NullTime
	var createdAt time.Time
	if err := scan(&d.ID, &d.Skill, &d.RequestedBy, &d.ProviderID, &d.Model, &d.Mode, &d.Prompt, &d.Output,
		&sources, &d.Confidence, &plan, &counts, &d.DocumentsRead, &d.InjectionDetected, &d.TrainingUsed,
		&d.Status, &d.Edited, &editedOutput, &reviewedBy, &reviewedAt, &reviewNote, &createdAt); err != nil {
		return Draft{}, err
	}
	_ = json.Unmarshal(sources, &d.Sources)
	_ = json.Unmarshal(plan, &d.Plan)
	_ = json.Unmarshal(counts, &d.RedactionCounts)
	d.EditedOutput = editedOutput.String
	d.ReviewedBy = reviewedBy.String
	d.ReviewNote = reviewNote.String
	if reviewedAt.Valid {
		d.ReviewedAt = reviewedAt.Time.UTC().Format(time.RFC3339)
	}
	d.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	return normalizeDraft(d), nil
}

func loadDraftTx(ctx context.Context, tx *sql.Tx, tenant, branch, draftID string) (Draft, error) {
	row := tx.QueryRowContext(ctx, `
		SELECT `+draftColumns+` FROM school.ai_drafts
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenant, branch, draftID)
	draft, err := scanDraft(row.Scan)
	if errors.Is(err, sql.ErrNoRows) {
		return Draft{}, ErrNotFound
	}
	return draft, err
}

func (s *PostgresStore) LoadDraft(ctx context.Context, tenantID, branchID, draftID string) (Draft, error) {
	if err := s.ready(); err != nil {
		return Draft{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Draft{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Draft{}, err
	}
	return loadDraftTx(ctx, tx, tenantID, branchID, draftID)
}

func loadInvokeTx(ctx context.Context, tx *sql.Tx, tenant, branch, draftID string) (Draft, UsageEntry, error) {
	draft, err := loadDraftTx(ctx, tx, tenant, branch, draftID)
	if err != nil {
		return Draft{}, UsageEntry{}, err
	}
	var usage UsageEntry
	var at time.Time
	err = tx.QueryRowContext(ctx, `
		SELECT id::text, draft_id::text, skill, actor_id, provider_id::text, month, at,
		       input_tokens, output_tokens, cost_minor, private
		FROM school.ai_usage
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND draft_id = $3::uuid
		ORDER BY at LIMIT 1`, tenant, branch, draftID).Scan(
		&usage.ID, &usage.DraftID, &usage.Skill, &usage.ActorID, &usage.ProviderID, &usage.Month, &at,
		&usage.InputTokens, &usage.OutputTokens, &usage.CostMinor, &usage.Private)
	if errors.Is(err, sql.ErrNoRows) {
		return Draft{}, UsageEntry{}, ErrNotFound
	}
	if err != nil {
		return Draft{}, UsageEntry{}, err
	}
	usage.At = at.UTC().Format(time.RFC3339)
	return draft, usage, nil
}

func spendQuery(ctx context.Context, q interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}, tenant, branch, month, skill, actorID string) (int64, int64, int64, error) {
	var branchSpent, skillSpent, userSpent int64
	err := q.QueryRowContext(ctx, `
		SELECT COALESCE(SUM(cost_minor), 0),
		       COALESCE(SUM(cost_minor) FILTER (WHERE skill = $3), 0),
		       COALESCE(SUM(cost_minor) FILTER (WHERE actor_id = $4), 0)
		FROM school.ai_usage
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND month = $5`,
		tenant, branch, skill, actorID, month).Scan(&branchSpent, &skillSpent, &userSpent)
	return branchSpent, skillSpent, userSpent, err
}

func (s *PostgresStore) MonthlySpend(ctx context.Context, tenantID, branchID, month, skill, actorID string) (int64, int64, int64, error) {
	if err := s.ready(); err != nil {
		return 0, 0, 0, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return 0, 0, 0, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return 0, 0, 0, err
	}
	return spendQuery(ctx, tx, tenantID, branchID, month, skill, actorID)
}

func (s *PostgresStore) LoadOverview(ctx context.Context, tenantID, branchID string) (OverviewData, error) {
	if err := s.ready(); err != nil {
		return OverviewData{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return OverviewData{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return OverviewData{}, err
	}
	state, err := loadConfigTx(ctx, tx, tenantID, branchID)
	if err != nil {
		return OverviewData{}, err
	}
	data := OverviewData{State: state}

	rows, err := tx.QueryContext(ctx, `
		SELECT `+draftColumns+` FROM school.ai_drafts
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY created_at DESC`, tenantID, branchID)
	if err != nil {
		return OverviewData{}, err
	}
	for rows.Next() {
		draft, err := scanDraft(rows.Scan)
		if err != nil {
			_ = rows.Close()
			return OverviewData{}, err
		}
		data.Drafts = append(data.Drafts, draft)
	}
	if err := rows.Close(); err != nil {
		return OverviewData{}, err
	}
	if err := rows.Err(); err != nil {
		return OverviewData{}, err
	}

	usageRows, err := tx.QueryContext(ctx, `
		SELECT id::text, draft_id::text, skill, actor_id, provider_id::text, month, at,
		       input_tokens, output_tokens, cost_minor, private
		FROM school.ai_usage
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY at DESC`, tenantID, branchID)
	if err != nil {
		return OverviewData{}, err
	}
	for usageRows.Next() {
		var usage UsageEntry
		var at time.Time
		if err := usageRows.Scan(&usage.ID, &usage.DraftID, &usage.Skill, &usage.ActorID, &usage.ProviderID,
			&usage.Month, &at, &usage.InputTokens, &usage.OutputTokens, &usage.CostMinor, &usage.Private); err != nil {
			_ = usageRows.Close()
			return OverviewData{}, err
		}
		usage.At = at.UTC().Format(time.RFC3339)
		data.Usage = append(data.Usage, usage)
	}
	if err := usageRows.Close(); err != nil {
		return OverviewData{}, err
	}
	if err := usageRows.Err(); err != nil {
		return OverviewData{}, err
	}

	if err := tx.QueryRowContext(ctx, `
		SELECT count(*) FROM school.ai_audit
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenantID, branchID).Scan(&data.AuditCount); err != nil {
		return OverviewData{}, err
	}
	return data, nil
}

func nullableText(value string) any {
	if value == "" {
		return nil
	}
	return value
}

func (s *PostgresStore) AppendAudit(ctx context.Context, tenantID, branchID string, event AuditEvent) error {
	if err := s.ready(); err != nil {
		return err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return err
	}
	if err := insertAuditTx(ctx, tx, tenantID, branchID, event); err != nil {
		return err
	}
	return tx.Commit()
}

const threadColumns = `id::text, title, created_by, created_at, updated_at`

func scanThread(scan func(dest ...any) error) (Thread, error) {
	var thread Thread
	var createdAt, updatedAt time.Time
	if err := scan(&thread.ID, &thread.Title, &thread.CreatedBy, &createdAt, &updatedAt); err != nil {
		return Thread{}, err
	}
	thread.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	thread.UpdatedAt = updatedAt.UTC().Format(time.RFC3339)
	return thread, nil
}

func loadThreadTx(ctx context.Context, tx *sql.Tx, tenant, branch, threadID string) (Thread, error) {
	thread, err := scanThread(tx.QueryRowContext(ctx, `
		SELECT `+threadColumns+` FROM school.ai_threads
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenant, branch, threadID).Scan)
	if errors.Is(err, sql.ErrNoRows) {
		return Thread{}, ErrNotFound
	}
	if err != nil {
		return Thread{}, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, role, body, created_at FROM school.ai_messages
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND thread_id = $3::uuid
		ORDER BY created_at, seq, id`, tenant, branch, threadID)
	if err != nil {
		return Thread{}, err
	}
	defer func() { _ = rows.Close() }()
	thread.Messages = []Message{}
	for rows.Next() {
		var message Message
		var body []byte
		var at time.Time
		if err := rows.Scan(&message.ID, &message.Role, &body, &at); err != nil {
			return Thread{}, err
		}
		_ = json.Unmarshal(body, &message.Body)
		if message.Body == nil {
			message.Body = map[string]any{}
		}
		message.At = at.UTC().Format(time.RFC3339)
		thread.Messages = append(thread.Messages, message)
	}
	if err := rows.Err(); err != nil {
		return Thread{}, err
	}
	return thread, nil
}

func (s *PostgresStore) ListThreads(ctx context.Context, tenantID, branchID string) ([]Thread, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT `+threadColumns+` FROM school.ai_threads
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY updated_at DESC`, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()
	threads := []Thread{}
	for rows.Next() {
		thread, err := scanThread(rows.Scan)
		if err != nil {
			return nil, err
		}
		threads = append(threads, thread)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return threads, nil
}

func (s *PostgresStore) LoadThread(ctx context.Context, tenantID, branchID, threadID string) (Thread, error) {
	if err := s.ready(); err != nil {
		return Thread{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Thread{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Thread{}, err
	}
	return loadThreadTx(ctx, tx, tenantID, branchID, threadID)
}

func (s *PostgresStore) SaveThreadTurn(ctx context.Context, tenantID, branchID, actor, threadID, title string, messages []Message) (Thread, error) {
	if err := s.ready(); err != nil {
		return Thread{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Thread{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Thread{}, err
	}
	if err := lockAIBranch(ctx, tx, tenantID, branchID); err != nil {
		return Thread{}, err
	}
	now := time.Now().UTC()
	if len(messages) > 0 {
		if parsed, err := time.Parse(time.RFC3339, messages[len(messages)-1].At); err == nil {
			now = parsed
		}
	}
	id := strings.TrimSpace(threadID)
	if id != "" {
		var exists int
		if err := tx.QueryRowContext(ctx, `
			SELECT 1 FROM school.ai_threads
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
			tenantID, branchID, id).Scan(&exists); errors.Is(err, sql.ErrNoRows) {
			return Thread{}, ErrNotFound
		} else if err != nil {
			return Thread{}, err
		}
		if _, err := tx.ExecContext(ctx, `
			UPDATE school.ai_threads SET updated_at = $4
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
			tenantID, branchID, id, now); err != nil {
			return Thread{}, err
		}
	} else {
		id = newID()
		cleanTitle := strings.TrimSpace(title)
		if cleanTitle == "" {
			cleanTitle = "Copilot chat"
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.ai_threads
			  (tenant_id, branch_id, id, title, created_by, created_at, updated_at)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6::timestamptz, $6::timestamptz)`,
			tenantID, branchID, id, cleanTitle, strings.TrimSpace(actor), now); err != nil {
			return Thread{}, err
		}
	}
	var seq int64
	if err := tx.QueryRowContext(ctx, `
		SELECT COALESCE(MAX(seq), 0) FROM school.ai_messages
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND thread_id = $3::uuid`,
		tenantID, branchID, id).Scan(&seq); err != nil {
		return Thread{}, err
	}
	for _, message := range messages {
		seq++
		msgID := strings.TrimSpace(message.ID)
		if msgID == "" {
			msgID = newID()
		}
		at := now
		if parsed, err := time.Parse(time.RFC3339, message.At); err == nil {
			at = parsed
		}
		body, err := json.Marshal(message.Body)
		if err != nil {
			return Thread{}, err
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.ai_messages
			  (tenant_id, branch_id, thread_id, id, role, body, created_at, seq)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6::jsonb, $7::timestamptz, $8)`,
			tenantID, branchID, id, msgID, message.Role, body, at, seq); err != nil {
			return Thread{}, err
		}
	}
	thread, err := loadThreadTx(ctx, tx, tenantID, branchID, id)
	if err != nil {
		return Thread{}, err
	}
	if err := tx.Commit(); err != nil {
		return Thread{}, err
	}
	return thread, nil
}

func (s *PostgresStore) CommitInvoke(ctx context.Context, tenantID, branchID string, req InvokeCommit) (InvokeResult, error) {
	if err := s.ready(); err != nil {
		return InvokeResult{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return InvokeResult{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return InvokeResult{}, err
	}
	if err := lockAIBranch(ctx, tx, tenantID, branchID); err != nil {
		return InvokeResult{}, err
	}
	if rec, ok, err := findOperationTx(ctx, tx, tenantID, branchID, req.Operation.ID); err != nil {
		return InvokeResult{}, err
	} else if ok {
		if rec.Kind != req.Operation.Kind || rec.Hash != req.Operation.Hash {
			return InvokeResult{}, ErrOpConflict
		}
		draft, usage, err := loadInvokeTx(ctx, tx, tenantID, branchID, rec.ResultID)
		if err != nil {
			return InvokeResult{}, err
		}
		state, err := loadConfigTx(ctx, tx, tenantID, branchID)
		if err != nil {
			return InvokeResult{}, err
		}
		ensureState(&state)
		branchSpent, _, _, err := spendQuery(ctx, tx, tenantID, branchID, usage.Month, usage.Skill, usage.ActorID)
		if err != nil {
			return InvokeResult{}, err
		}
		return InvokeResult{Draft: draft, Usage: usage, Budget: newBudgetMeter(state.Settings, usage.Month, branchSpent)}, nil
	}

	state, err := loadConfigTx(ctx, tx, tenantID, branchID)
	if err != nil {
		return InvokeResult{}, err
	}
	ensureState(&state)
	skill, _, err := validateInvoke(&state, req.Draft.Skill, req.CallerRoles)
	if err != nil {
		return InvokeResult{}, err
	}
	if req.Usage.Skill != req.Draft.Skill || req.Usage.DraftID != req.Draft.ID || req.Usage.CostMinor < 0 {
		return InvokeResult{}, fmt.Errorf("%w: usage does not match draft", ErrInvalid)
	}
	branchSpent, skillSpent, userSpent, err := spendQuery(ctx, tx, tenantID, branchID, req.Usage.Month, skill.Key, req.Usage.ActorID)
	if err != nil {
		return InvokeResult{}, err
	}
	if err := checkBudgets(state.Settings, *skill, branchSpent, skillSpent, userSpent, req.Usage.CostMinor); err != nil {
		return InvokeResult{}, err
	}

	draft := normalizeDraft(req.Draft)
	sources, err := json.Marshal(draft.Sources)
	if err != nil {
		return InvokeResult{}, err
	}
	plan, err := json.Marshal(draft.Plan)
	if err != nil {
		return InvokeResult{}, err
	}
	counts, err := json.Marshal(draft.RedactionCounts)
	if err != nil {
		return InvokeResult{}, err
	}
	createdAt, err := time.Parse(time.RFC3339, draft.CreatedAt)
	if err != nil {
		return InvokeResult{}, fmt.Errorf("%w: createdAt must be RFC3339", ErrInvalid)
	}
	var reviewedAt any
	if draft.ReviewedAt != "" {
		parsed, err := time.Parse(time.RFC3339, draft.ReviewedAt)
		if err != nil {
			return InvokeResult{}, fmt.Errorf("%w: reviewedAt must be RFC3339", ErrInvalid)
		}
		reviewedAt = parsed
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.ai_drafts
		  (tenant_id, branch_id, id, skill, requested_by, provider_id, model, mode, prompt, output,
		   sources, confidence, plan, redaction_counts, documents_read, injection_detected, training_used,
		   status, edited, edited_output, reviewed_by, reviewed_at, review_note, created_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6::uuid, $7, $8, $9, $10,
		        $11::jsonb, $12, $13::jsonb, $14::jsonb, $15, $16, $17,
		        $18, $19, $20, $21, $22, $23, $24::timestamptz)`,
		tenantID, branchID, draft.ID, draft.Skill, draft.RequestedBy, draft.ProviderID, draft.Model, draft.Mode,
		draft.Prompt, draft.Output, sources, draft.Confidence, plan, counts, draft.DocumentsRead,
		draft.InjectionDetected, draft.TrainingUsed, draft.Status, draft.Edited, nullableText(draft.EditedOutput),
		nullableText(draft.ReviewedBy), reviewedAt, nullableText(draft.ReviewNote), createdAt); err != nil {
		return InvokeResult{}, err
	}
	usage := req.Usage
	at, err := time.Parse(time.RFC3339, usage.At)
	if err != nil {
		return InvokeResult{}, fmt.Errorf("%w: usage at must be RFC3339", ErrInvalid)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.ai_usage
		  (tenant_id, branch_id, id, draft_id, skill, actor_id, provider_id, month, at,
		   input_tokens, output_tokens, cost_minor, private)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7::uuid, $8, $9::timestamptz,
		        $10, $11, $12, $13)`,
		tenantID, branchID, usage.ID, usage.DraftID, usage.Skill, usage.ActorID, usage.ProviderID, usage.Month,
		at, usage.InputTokens, usage.OutputTokens, usage.CostMinor, usage.Private); err != nil {
		return InvokeResult{}, err
	}
	if err := insertOperationTx(ctx, tx, tenantID, branchID, req.Operation); err != nil {
		return InvokeResult{}, err
	}
	if err := insertAuditTx(ctx, tx, tenantID, branchID, req.Audit); err != nil {
		return InvokeResult{}, err
	}
	if err := tx.Commit(); err != nil {
		return InvokeResult{}, err
	}
	return InvokeResult{
		Draft: draft, Usage: usage,
		Budget: newBudgetMeter(state.Settings, usage.Month, branchSpent+usage.CostMinor),
	}, nil
}

func (s *PostgresStore) CommitReview(ctx context.Context, tenantID, branchID string, req ReviewCommit) (Draft, error) {
	if err := s.ready(); err != nil {
		return Draft{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Draft{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Draft{}, err
	}
	if err := lockAIBranch(ctx, tx, tenantID, branchID); err != nil {
		return Draft{}, err
	}
	if rec, ok, err := findOperationTx(ctx, tx, tenantID, branchID, req.Operation.ID); err != nil {
		return Draft{}, err
	} else if ok {
		if rec.Kind != req.Operation.Kind || rec.Hash != req.Operation.Hash {
			return Draft{}, ErrOpConflict
		}
		return loadDraftTx(ctx, tx, tenantID, branchID, rec.ResultID)
	}
	draft, err := loadDraftTx(ctx, tx, tenantID, branchID, req.DraftID)
	if err != nil {
		return Draft{}, err
	}
	if draft.Status != DraftPending {
		return Draft{}, rule("already_reviewed", "This AI draft was already reviewed.")
	}
	if req.Decision == "approve" {
		draft.Status = DraftApproved
		if req.EditedOutput != "" {
			draft.Edited = req.EditedOutput != draft.Output
			draft.EditedOutput = req.EditedOutput
		}
	} else {
		draft.Status = DraftRejected
	}
	draft.ReviewedBy = req.Actor
	draft.ReviewedAt = req.ReviewedAt
	draft.ReviewNote = req.Note
	reviewedAt, err := time.Parse(time.RFC3339, req.ReviewedAt)
	if err != nil {
		return Draft{}, fmt.Errorf("%w: reviewedAt must be RFC3339", ErrInvalid)
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE school.ai_drafts
		SET status = $4, edited = $5, edited_output = $6, reviewed_by = $7, reviewed_at = $8::timestamptz, review_note = $9
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid AND status = 'pending'`,
		tenantID, branchID, draft.ID, draft.Status, draft.Edited, nullableText(draft.EditedOutput),
		draft.ReviewedBy, reviewedAt, nullableText(draft.ReviewNote))
	if err != nil {
		return Draft{}, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return Draft{}, rule("already_reviewed", "This AI draft was already reviewed.")
	}
	if err := insertOperationTx(ctx, tx, tenantID, branchID, req.Operation); err != nil {
		return Draft{}, err
	}
	if err := insertAuditTx(ctx, tx, tenantID, branchID, req.Audit); err != nil {
		return Draft{}, err
	}
	if err := tx.Commit(); err != nil {
		return Draft{}, err
	}
	return draft, nil
}
