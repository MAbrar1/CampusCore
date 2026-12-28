// Package customisationstudio implements the T-19 guided setup readiness meter.
//
// The guided order has nine steps: campus, classes and sections, subjects,
// teachers, fee plans, students, ID cards, attendance and communication. Every
// step can be skipped and revisited. A step can be marked done only after its
// earlier steps are resolved (done or skipped). The go-live gates read this
// meter and keep approval blocked until every step is resolved.
//
// The document is tenant and branch scoped in school.setup_readiness_state
// (tenant migration 048) with RLS and an optimistic version. Every change
// appends an audit event and is idempotent by operation id.
package customisationstudio

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	ActionRead  = "settings.read"
	ActionWrite = "settings.write"

	StepCampus        = "campus"
	StepClasses       = "classes"
	StepSubjects      = "subjects"
	StepTeachers      = "teachers"
	StepFeePlans      = "fee_plans"
	StepStudents      = "students"
	StepIDCards       = "id_cards"
	StepAttendance    = "attendance"
	StepCommunication = "communication"

	StatusTodo    = "todo"
	StatusDone    = "done"
	StatusSkipped = "skipped"
)

// StepKinds is the canonical guided setup order.
var StepKinds = []string{
	StepCampus, StepClasses, StepSubjects, StepTeachers, StepFeePlans,
	StepStudents, StepIDCards, StepAttendance, StepCommunication,
}

var stepDeps = map[string][]string{
	StepCampus:        {},
	StepClasses:       {StepCampus},
	StepSubjects:      {StepClasses},
	StepTeachers:      {StepCampus},
	StepFeePlans:      {StepClasses},
	StepStudents:      {StepClasses},
	StepIDCards:       {StepStudents},
	StepAttendance:    {StepStudents, StepTeachers},
	StepCommunication: {StepStudents},
}

var stepLabels = map[string]string{
	StepCampus:        "campus",
	StepClasses:       "classes and sections",
	StepSubjects:      "subjects",
	StepTeachers:      "teachers",
	StepFeePlans:      "fee plans",
	StepStudents:      "students",
	StepIDCards:       "ID cards",
	StepAttendance:    "attendance",
	StepCommunication: "communication",
}

var (
	ErrScope      = errors.New("setup readiness: tenant and branch are required")
	ErrStore      = errors.New("setup readiness: store is not configured")
	ErrInvalid    = errors.New("setup readiness: invalid request")
	ErrNotFound   = errors.New("setup readiness: not found")
	ErrConflict   = errors.New("setup readiness: state changed on another device")
	ErrOpConflict = errors.New("setup readiness: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "setup readiness rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func knownStep(kind string) bool {
	for _, candidate := range StepKinds {
		if candidate == kind {
			return true
		}
	}
	return false
}

func knownStatus(status string) bool {
	return status == StatusTodo || status == StatusDone || status == StatusSkipped
}

func resolved(status string) bool { return status == StatusDone || status == StatusSkipped }

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func textOf(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

// StepInput is one status change for a guided setup step.
type StepInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	Step        string `json:"step"`
	Status      string `json:"status"`
	Note        string `json:"note"`
}

// Step is the stored status of one guided setup step.
type Step struct {
	Kind      string `json:"kind"`
	Status    string `json:"status"`
	Note      string `json:"note,omitempty"`
	UpdatedBy string `json:"updatedBy,omitempty"`
	UpdatedAt string `json:"updatedAt,omitempty"`
}

// StepView adds the dependency facts the screen explains in plain words.
type StepView struct {
	Kind      string   `json:"kind"`
	Status    string   `json:"status"`
	Note      string   `json:"note,omitempty"`
	UpdatedBy string   `json:"updatedBy,omitempty"`
	UpdatedAt string   `json:"updatedAt,omitempty"`
	DependsOn []string `json:"dependsOn"`
	Unlocks   []string `json:"unlocks"`
}

// AuditEvent records one setup change.
type AuditEvent struct {
	ID       string `json:"id"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	BranchID string `json:"branchId"`
	Step     string `json:"step"`
	Detail   string `json:"detail"`
	At       string `json:"at"`
}

// OperationRecord makes command replay idempotent.
type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	Actor    string `json:"actor,omitempty"`
	ResultID string `json:"resultId"`
}

// State is the stored setup readiness document.
type State struct {
	Version    int64                      `json:"version"`
	Steps      map[string]Step            `json:"steps"`
	Audit      []AuditEvent               `json:"audit"`
	Operations map[string]OperationRecord `json:"operations"`
}

// Meter is the readiness meter read by the setup screen and the go-live gates.
type Meter struct {
	GeneratedAt      string     `json:"generatedAt"`
	Steps            []StepView `json:"steps"`
	Resolved         int        `json:"resolved"`
	Total            int        `json:"total"`
	ReadinessPercent int        `json:"readinessPercent"`
	Complete         bool       `json:"complete"`
	NextStep         string     `json:"nextStep,omitempty"`
	Started          bool       `json:"started"`
	AuditCount       int        `json:"auditCount"`
}

func ensureState(state *State) {
	if state.Steps == nil {
		state.Steps = map[string]Step{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

func stepOf(state State, kind string) Step {
	if step, ok := state.Steps[kind]; ok && step.Status != "" {
		return step
	}
	return Step{Kind: kind, Status: StatusTodo}
}

func stepsDependingOn(kind string) []string {
	out := []string{}
	for _, candidate := range StepKinds {
		for _, dep := range stepDeps[candidate] {
			if dep == kind {
				out = append(out, candidate)
				break
			}
		}
	}
	return out
}

func stepViews(state State) []StepView {
	views := make([]StepView, 0, len(StepKinds))
	for _, kind := range StepKinds {
		step := stepOf(state, kind)
		deps := append([]string{}, stepDeps[kind]...)
		views = append(views, StepView{
			Kind: step.Kind, Status: step.Status, Note: step.Note,
			UpdatedBy: step.UpdatedBy, UpdatedAt: step.UpdatedAt,
			DependsOn: deps, Unlocks: stepsDependingOn(kind),
		})
	}
	return views
}

// store.go implements Store; the service only needs Load and Save.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies setup readiness rules over a Store.
type Service struct {
	Store Store
	Now   func() time.Time
}

// Reader is the read-only meter contract used by the go-live gates.
type Reader interface {
	Meter(ctx context.Context, tenantID, branchID string) (Meter, error)
}

var _ Reader = (*Service)(nil)

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) requireStore() error {
	if s == nil || s.Store == nil {
		return ErrStore
	}
	return nil
}

func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	if err := s.requireStore(); err != nil {
		return State{}, err
	}
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		changed, err := apply(&state, s.now())
		if err != nil {
			return State{}, err
		}
		if !changed {
			return state, nil
		}
		saved, err := s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return State{}, err
		}
		return saved, nil
	}
	return State{}, ErrConflict
}

func actorOf(value string) (string, error) {
	actor := strings.TrimSpace(value)
	if actor == "" || len(actor) > 200 {
		return "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return actor, nil
}

func requireOp(value string) (string, error) {
	op := strings.TrimSpace(value)
	if op == "" || len(op) > 200 {
		return "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return op, nil
}

func scopeOf(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return "", "", fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return tenant, branch, nil
}

func remember(state *State, op, kind, hash, actor, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, Actor: actor, ResultID: resultID}
}

func replay(state *State, op, kind, hash, actor string) (OperationRecord, bool, error) {
	record, ok := state.Operations[op]
	if !ok {
		return OperationRecord{}, false, nil
	}
	if record.Kind != kind || record.Hash != hash || record.Actor != actor {
		return OperationRecord{}, false, ErrOpConflict
	}
	return record, true, nil
}

func addAudit(state *State, branch, actor, action, step, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{
		ID: newID(), Actor: actor, Action: action, BranchID: branch,
		Step: step, Detail: detail, At: at.UTC().Format(time.RFC3339),
	})
}

// Meter reads the branch setup document and computes the readiness meter.
func (s *Service) Meter(ctx context.Context, tenantID, branchID string) (Meter, error) {
	if err := s.requireStore(); err != nil {
		return Meter{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Meter{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Meter{}, err
	}
	ensureState(&state)
	views := stepViews(state)
	resolvedCount := 0
	next := ""
	for _, view := range views {
		if resolved(view.Status) {
			resolvedCount++
		} else if next == "" {
			next = view.Kind
		}
	}
	total := len(StepKinds)
	return Meter{
		GeneratedAt:      s.now().Format(time.RFC3339),
		Steps:            views,
		Resolved:         resolvedCount,
		Total:            total,
		ReadinessPercent: resolvedCount * 100 / total,
		Complete:         resolvedCount == total,
		NextStep:         next,
		Started:          resolvedCount > 0 || len(state.Audit) > 0,
		AuditCount:       len(state.Audit),
	}, nil
}

// SaveStep marks one setup step done, skipped or open again (todo).
// Marking done needs every earlier step to be done or skipped first.
func (s *Service) SaveStep(ctx context.Context, tenantID, branchID, actorID string, in StepInput) (Step, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Step{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Step{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Step{}, err
	}
	step := strings.TrimSpace(in.Step)
	if !knownStep(step) {
		return Step{}, fmt.Errorf("%w: step must be one of %s", ErrInvalid, strings.Join(StepKinds, ", "))
	}
	status := strings.TrimSpace(in.Status)
	if !knownStatus(status) {
		return Step{}, fmt.Errorf("%w: status must be todo, done or skipped", ErrInvalid)
	}
	note, err := textOf(in.Note, 500, "note", false)
	if err != nil {
		return Step{}, err
	}
	if status == StatusTodo {
		note = ""
	}
	hash := hashOf(in)
	var result Step
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "step_save", hash, actor); err != nil {
			return false, err
		} else if ok {
			result = stepOf(*state, step)
			return false, nil
		}
		if status == StatusDone {
			for _, dep := range stepDeps[step] {
				if !resolved(stepOf(*state, dep).Status) {
					return false, rule("dependency_incomplete",
						"Finish "+stepLabels[dep]+" first. "+stepLabels[step]+" needs it.")
				}
			}
		}
		result = Step{Kind: step, Status: status}
		if status != StatusTodo {
			result.Note = note
			result.UpdatedBy = actor
			result.UpdatedAt = now.UTC().Format(time.RFC3339)
		}
		state.Steps[step] = result
		remember(state, op, "step_save", hash, actor, step)
		action := "step.reopened"
		if status == StatusDone {
			action = "step.done"
		} else if status == StatusSkipped {
			action = "step.skipped"
		}
		detail := step + " " + status
		if note != "" {
			detail += ": " + note
		}
		addAudit(state, branch, actor, action, step, detail, now)
		return true, nil
	})
	return result, err
}
