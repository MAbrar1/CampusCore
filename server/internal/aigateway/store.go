package aigateway

import (
	"context"
	"encoding/json"
	"sort"
	"strings"
	"sync"
)

// MemoryStore is the in-memory copilot store for unit and HTTP tests.
type MemoryStore struct {
	mu       sync.Mutex
	branches map[string]*memoryBranch
}

type memoryBranch struct {
	state    State
	threads  map[string]Thread
	messages map[string][]Message
	plans    map[string]ActionPlan
	events   []ActionEvent
	audit    []AuditEvent
	ops      map[string]OperationRecord
}

// NewMemoryStore creates an empty in-memory copilot store.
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

func clonePlan(plan ActionPlan) ActionPlan {
	raw, _ := json.Marshal(plan)
	var out ActionPlan
	_ = json.Unmarshal(raw, &out)
	out.Actor = plan.Actor
	out.Version = plan.Version
	return out
}

func cloneMessage(message Message) Message {
	raw, _ := json.Marshal(message)
	var out Message
	_ = json.Unmarshal(raw, &out)
	return out
}

func cloneThread(thread Thread) Thread {
	raw, _ := json.Marshal(thread)
	var out Thread
	_ = json.Unmarshal(raw, &out)
	out.Actor = thread.Actor
	return out
}

func (m *MemoryStore) branch(tenant, branch string, create bool) *memoryBranch {
	key := branchKey(tenant, branch)
	b, ok := m.branches[key]
	if ok {
		return b
	}
	if !create {
		return nil
	}
	b = &memoryBranch{
		threads:  make(map[string]Thread),
		messages: make(map[string][]Message),
		plans:    make(map[string]ActionPlan),
		ops:      make(map[string]OperationRecord),
	}
	m.branches[key] = b
	return b
}

func (m *MemoryStore) LoadState(_ context.Context, tenant, branch string) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return State{}, nil
	}
	return cloneState(b.state), nil
}

func (m *MemoryStore) SaveState(_ context.Context, tenant, branch, actor string, expectedVersion int64, state State, op OperationRecord, event AuditEvent) (State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	current := int64(0)
	if b != nil {
		current = b.state.Version
	}
	if current != expectedVersion {
		return State{}, ErrConflict
	}
	if b != nil {
		if _, exists := b.ops[op.ID]; exists {
			return State{}, ErrOpConflict
		}
	}
	b = m.branch(tenant, branch, true)
	state.Version = expectedVersion + 1
	b.state = cloneState(state)
	b.ops[op.ID] = op
	b.audit = append(b.audit, event)
	return cloneState(b.state), nil
}

func (m *MemoryStore) FindOperation(_ context.Context, tenant, branch, opID string) (OperationRecord, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return OperationRecord{}, false, nil
	}
	rec, ok := b.ops[opID]
	if ok {
		rec.ID = opID
	}
	return rec, ok, nil
}

func (m *MemoryStore) ListThreads(_ context.Context, tenant, branch, actor string, limit int) ([]Thread, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	out := []Thread{}
	if b == nil {
		return out, nil
	}
	for id, thread := range b.threads {
		if thread.Actor != actor {
			continue
		}
		item := cloneThread(thread)
		item.MessageCount = len(b.messages[id])
		out = append(out, item)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].UpdatedAt != out[j].UpdatedAt {
			return out[i].UpdatedAt > out[j].UpdatedAt
		}
		return out[i].ID < out[j].ID
	})
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

func (m *MemoryStore) LoadThread(_ context.Context, tenant, branch, actor, threadID string) (Thread, []Message, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return Thread{}, nil, ErrNotFound
	}
	thread, ok := b.threads[threadID]
	if !ok || thread.Actor != actor {
		return Thread{}, nil, ErrNotFound
	}
	messages := make([]Message, 0, len(b.messages[threadID]))
	for _, message := range b.messages[threadID] {
		messages = append(messages, cloneMessage(message))
	}
	item := cloneThread(thread)
	item.MessageCount = len(messages)
	return item, messages, nil
}

func (m *MemoryStore) GetPlan(_ context.Context, tenant, branch, planID string) (ActionPlan, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return ActionPlan{}, ErrNotFound
	}
	plan, ok := b.plans[planID]
	if !ok {
		return ActionPlan{}, ErrNotFound
	}
	return clonePlan(plan), nil
}

func (m *MemoryStore) CommitAsk(_ context.Context, tenant, branch string, req AskCommit) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, true)
	if _, exists := b.ops[req.Operation.ID]; exists {
		return ErrOpConflict
	}
	thread := cloneThread(req.Thread)
	thread.Actor = req.Thread.Actor
	if !req.NewThread {
		if _, ok := b.threads[thread.ID]; !ok {
			return ErrNotFound
		}
	}
	b.threads[thread.ID] = thread
	b.messages[thread.ID] = append(b.messages[thread.ID], cloneMessage(req.UserMessage), cloneMessage(req.AssistantMessage))
	if req.Plan != nil {
		b.plans[req.Plan.ID] = clonePlan(*req.Plan)
	}
	b.audit = append(b.audit, req.Audit...)
	b.ops[req.Operation.ID] = req.Operation
	return nil
}

func (m *MemoryStore) CommitDecision(_ context.Context, tenant, branch string, req DecisionCommit) (ActionPlan, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return ActionPlan{}, ErrNotFound
	}
	if _, exists := b.ops[req.Operation.ID]; exists {
		return ActionPlan{}, ErrOpConflict
	}
	plan, ok := b.plans[req.PlanID]
	if !ok {
		return ActionPlan{}, ErrNotFound
	}
	if plan.Version != req.ExpectedVersion || plan.Status != PlanPrepared {
		return ActionPlan{}, ErrConflict
	}
	plan.Status = req.Status
	plan.ApprovedBy = req.Actor
	plan.DecidedAt = req.At.Format("2006-01-02T15:04:05Z07:00")
	plan.Version++
	b.plans[plan.ID] = plan
	b.events = append(b.events, req.ActionEvents...)
	b.audit = append(b.audit, req.Audit)
	b.ops[req.Operation.ID] = req.Operation
	return clonePlan(plan), nil
}

func (m *MemoryStore) CommitUndo(_ context.Context, tenant, branch string, req UndoCommit) (ActionPlan, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return ActionPlan{}, ErrNotFound
	}
	if _, exists := b.ops[req.Operation.ID]; exists {
		return ActionPlan{}, ErrOpConflict
	}
	plan, ok := b.plans[req.PlanID]
	if !ok {
		return ActionPlan{}, ErrNotFound
	}
	if plan.Version != req.ExpectedVersion || plan.Status != PlanExecuted {
		return ActionPlan{}, ErrConflict
	}
	plan.Status = PlanUndone
	plan.UndoneAt = req.At.Format("2006-01-02T15:04:05Z07:00")
	plan.Version++
	b.plans[plan.ID] = plan
	b.events = append(b.events, req.ActionEvents...)
	b.audit = append(b.audit, req.Audit)
	b.ops[req.Operation.ID] = req.Operation
	return clonePlan(plan), nil
}

// ActionEvents returns the append-only queued/cancelled events. It is used by
// tests to prove that no event exists before approval and undo cancels items.
func (m *MemoryStore) ActionEvents(tenant, branch string) []ActionEvent {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return nil
	}
	return append([]ActionEvent(nil), b.events...)
}

// Audit returns the append-only audit events. It is used by tests.
func (m *MemoryStore) Audit(tenant, branch string) []AuditEvent {
	m.mu.Lock()
	defer m.mu.Unlock()
	b := m.branch(tenant, branch, false)
	if b == nil {
		return nil
	}
	return append([]AuditEvent(nil), b.audit...)
}
