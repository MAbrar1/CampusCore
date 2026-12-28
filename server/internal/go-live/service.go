package golive

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	setup "campuscore/server/internal/customisation_studio"
)

// Store persists the branch go-live document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies go-live rules over a Store.
type Service struct {
	Store     Store
	Readiness setup.Reader
	Now       func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) requireStore() error {
	if s == nil || s.Store == nil || s.Readiness == nil {
		return ErrStore
	}
	return nil
}

func (s *Service) readinessMeter(ctx context.Context, tenant, branch string) (setup.Meter, error) {
	if s == nil || s.Readiness == nil {
		return setup.Meter{}, ErrStore
	}
	meter, err := s.Readiness.Meter(ctx, tenant, branch)
	if err != nil {
		return setup.Meter{}, fmt.Errorf("go-live: read setup readiness: %w", err)
	}
	return meter, nil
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

func dayIndex(state *State, id string) int {
	for i := range state.ParallelDays {
		if state.ParallelDays[i].ID == id {
			return i
		}
	}
	return -1
}

func addAudit(state *State, branch, actor, action, targetID, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{
		ID: newID(), Actor: actor, Action: action, BranchID: branch,
		TargetID: targetID, Detail: detail, At: at.UTC().Format(time.RFC3339),
	})
}

// blockers lists every reason go-live cannot be approved yet.
func blockers(state State, readiness setup.Meter) []string {
	out := []string{}
	for _, kind := range GateKinds {
		gate, ok := state.Gates[kind]
		if !ok || gate.Status == "" || gate.Status == GatePending {
			out = append(out, "gate_pending:"+kind)
			continue
		}
		if gate.Status == GateWaived {
			if strings.TrimSpace(gate.WaiverReason) == "" {
				out = append(out, "gate_waiver_reason_missing:"+kind)
			}
			continue
		}
		if gate.Status != GateGreen {
			out = append(out, "gate_not_ready:"+kind)
		}
	}
	if strings.TrimSpace(state.RollbackPlan.Plan) == "" {
		out = append(out, "rollback_plan_missing")
	}
	for _, day := range state.ParallelDays {
		if day.Variance != 0 && strings.TrimSpace(day.ResolvedAt) == "" {
			out = append(out, "unresolved_variance:"+day.Date)
		}
	}
	if !readiness.Complete {
		out = append(out, "setup_readiness_incomplete:"+readiness.NextStep)
	}
	return out
}

func readinessPercent(state State) int {
	passed := 0
	for _, kind := range GateKinds {
		gate, ok := state.Gates[kind]
		if !ok {
			continue
		}
		if gate.Status == GateGreen || (gate.Status == GateWaived && strings.TrimSpace(gate.WaiverReason) != "") {
			passed++
		}
	}
	return passed * 100 / len(GateKinds)
}

func gateList(state State) []Gate {
	// One entry per canonical gate, with pending for the missing ones.
	gates := make([]Gate, 0, len(GateKinds))
	for _, kind := range GateKinds {
		if gate, ok := state.Gates[kind]; ok && gate.Status != "" {
			gates = append(gates, gate)
			continue
		}
		gates = append(gates, Gate{Kind: kind, Status: GatePending})
	}
	return gates
}

func isEmpty(state State) bool {
	if state.Cutover.Approved || len(state.ParallelDays) > 0 || strings.TrimSpace(state.RollbackPlan.Plan) != "" {
		return false
	}
	for _, gate := range state.Gates {
		if gate.Status != "" && gate.Status != GatePending {
			return false
		}
	}
	return true
}

// Overview returns the branch go-live document with readiness and blockers.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	meter, err := s.readinessMeter(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	blocked := blockers(state, meter)
	view := Overview{
		GeneratedAt:      s.now().Format(time.RFC3339),
		Gates:            gateList(state),
		RollbackPlan:     state.RollbackPlan,
		Cutover:          state.Cutover,
		ParallelDays:     state.ParallelDays,
		SetupReadiness:   meter,
		ReadinessPercent: readinessPercent(state),
		Ready:            len(blocked) == 0 && !state.Cutover.Approved,
		Blocking:         blocked,
		Empty:            isEmpty(state),
		AuditCount:       len(state.Audit),
	}
	if state.Cutover.Approved {
		view.Ready = true
		view.ReadinessPercent = 100
		view.Blocking = []string{}
	}
	return view, nil
}

// SaveGate marks one readiness gate green or waived. A waiver needs a reason;
// the actor signs the gate off, and the owner is named on the gate.
func (s *Service) SaveGate(ctx context.Context, tenantID, branchID, actorID string, in GateInput) (Gate, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Gate{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Gate{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Gate{}, err
	}
	kind := strings.TrimSpace(in.Kind)
	if !knownGateKind(kind) {
		return Gate{}, fmt.Errorf("%w: kind must be data, training, hardware, backups or approvals", ErrInvalid)
	}
	status := strings.TrimSpace(in.Status)
	if status != GateGreen && status != GateWaived {
		return Gate{}, fmt.Errorf("%w: status must be green or waived", ErrInvalid)
	}
	owner, err := textOf(in.Owner, 120, "owner", true)
	if err != nil {
		return Gate{}, err
	}
	note, err := textOf(in.Note, 500, "note", false)
	if err != nil {
		return Gate{}, err
	}
	waiverReason, err := textOf(in.WaiverReason, 500, "waiverReason", status == GateWaived)
	if err != nil {
		return Gate{}, err
	}
	if status == GateGreen {
		waiverReason = ""
	}
	hash := hashOf(in)
	var result Gate
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "gate_save", hash, actor); err != nil {
			return false, err
		} else if ok {
			result = state.Gates[kind]
			return false, nil
		}
		result = Gate{
			Kind: kind, Status: status, Owner: owner, Note: note,
			WaiverReason: waiverReason,
			SignedOffBy:  actor, SignedOffAt: now.UTC().Format(time.RFC3339),
		}
		state.Gates[kind] = result
		remember(state, op, "gate_save", hash, actor, kind)
		detail := kind + " " + status
		if waiverReason != "" {
			detail += ": " + waiverReason
		}
		addAudit(state, branch, actor, "gate.updated", kind, detail, now)
		return true, nil
	})
	return result, err
}

// SaveRollbackPlan stores the rollback plan and its owner.
func (s *Service) SaveRollbackPlan(ctx context.Context, tenantID, branchID, actorID string, in RollbackPlanInput) (RollbackPlan, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return RollbackPlan{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return RollbackPlan{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return RollbackPlan{}, err
	}
	plan, err := textOf(in.Plan, 2000, "plan", true)
	if err != nil {
		return RollbackPlan{}, err
	}
	owner, err := textOf(in.Owner, 120, "owner", true)
	if err != nil {
		return RollbackPlan{}, err
	}
	hash := hashOf(in)
	var result RollbackPlan
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "rollback_plan_save", hash, actor); err != nil {
			return false, err
		} else if ok {
			result = state.RollbackPlan
			return false, nil
		}
		result = RollbackPlan{
			Plan: plan, Owner: owner, UpdatedBy: actor,
			UpdatedAt: now.UTC().Format(time.RFC3339),
		}
		state.RollbackPlan = result
		remember(state, op, "rollback_plan_save", hash, actor, "rollback-plan")
		addAudit(state, branch, actor, "rollback_plan.saved", "rollback-plan", owner, now)
		return true, nil
	})
	return result, err
}

// ApproveGoLive records cut-over approval. It is refused while any gate is
// missing, pending or waived without a reason, the rollback plan is empty, or
// a parallel-run difference is unexplained.
func (s *Service) ApproveGoLive(ctx context.Context, tenantID, branchID, actorID string, in CutoverInput) (Cutover, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Cutover{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Cutover{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Cutover{}, err
	}
	hash := hashOf(in)
	var result Cutover
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "go_live_approve", hash, actor); err != nil {
			return false, err
		} else if ok {
			result = state.Cutover
			return false, nil
		}
		if state.Cutover.Approved {
			return false, rule("already_live", "Go-live is already approved.")
		}
		meter, err := s.readinessMeter(ctx, tenant, branch)
		if err != nil {
			return false, err
		}
		if blocked := blockers(*state, meter); len(blocked) > 0 {
			return false, rule("not_ready", "Go-live is blocked: "+strings.Join(blocked, ", "))
		}
		result = Cutover{
			Approved: true, ApprovedBy: actor,
			ApprovedAt: now.UTC().Format(time.RFC3339),
		}
		state.Cutover = result
		remember(state, op, "go_live_approve", hash, actor, "cutover")
		addAudit(state, branch, actor, "go_live.approved", "cutover", "all gates ready", now)
		return true, nil
	})
	return result, err
}

// RecordParallelDay stores one daily register-versus-CampusCore comparison.
// The variance is register count minus CampusCore count.
func (s *Service) RecordParallelDay(ctx context.Context, tenantID, branchID, actorID string, in ParallelDayInput) (ParallelDay, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ParallelDay{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ParallelDay{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ParallelDay{}, err
	}
	date := strings.TrimSpace(in.Date)
	if !validDate(date) {
		return ParallelDay{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	if in.RegisterCount < 0 || in.RegisterCount > 10_000_000 || in.CampusCount < 0 || in.CampusCount > 10_000_000 {
		return ParallelDay{}, fmt.Errorf("%w: counts must be between 0 and 10000000", ErrInvalid)
	}
	note, err := textOf(in.Note, 500, "note", false)
	if err != nil {
		return ParallelDay{}, err
	}
	hash := hashOf(in)
	var result ParallelDay
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "parallel_day_record", hash, actor); err != nil {
			return false, err
		} else if ok {
			if i := dayIndex(state, rec.ResultID); i >= 0 {
				result = state.ParallelDays[i]
			}
			return false, nil
		}
		for _, day := range state.ParallelDays {
			if day.Date == date {
				return false, rule("duplicate_day", "A parallel-run comparison already exists for that date.")
			}
		}
		result = ParallelDay{
			ID: newID(), Date: date,
			RegisterCount: in.RegisterCount, CampusCount: in.CampusCount,
			Variance: in.RegisterCount - in.CampusCount, Note: note,
			RecordedBy: actor, RecordedAt: now.UTC().Format(time.RFC3339),
		}
		state.ParallelDays = append(state.ParallelDays, result)
		remember(state, op, "parallel_day_record", hash, actor, result.ID)
		addAudit(state, branch, actor, "parallel_day.recorded", result.ID,
			fmt.Sprintf("%s register=%d campus=%d variance=%d", date, in.RegisterCount, in.CampusCount, result.Variance), now)
		return true, nil
	})
	return result, err
}

// ResolveVariance explains a non-zero parallel-run difference.
func (s *Service) ResolveVariance(ctx context.Context, tenantID, branchID, actorID, dayID string, in VarianceInput) (ParallelDay, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ParallelDay{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ParallelDay{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ParallelDay{}, err
	}
	explanation, err := textOf(in.Explanation, 500, "explanation", true)
	if err != nil {
		return ParallelDay{}, err
	}
	id := strings.TrimSpace(dayID)
	hash := hashOf(struct {
		DayID string        `json:"dayId"`
		Input VarianceInput `json:"input"`
	}{DayID: id, Input: in})
	var result ParallelDay
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "variance_resolve", hash, actor); err != nil {
			return false, err
		} else if ok {
			if i := dayIndex(state, rec.ResultID); i >= 0 {
				result = state.ParallelDays[i]
			}
			return false, nil
		}
		index := dayIndex(state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		day := &state.ParallelDays[index]
		if day.Variance == 0 {
			return false, rule("no_variance", "This day has no difference to explain.")
		}
		if strings.TrimSpace(day.ResolvedAt) != "" {
			return false, rule("already_resolved", "This difference is already explained.")
		}
		day.Explanation = explanation
		day.ResolvedBy = actor
		day.ResolvedAt = now.UTC().Format(time.RFC3339)
		remember(state, op, "variance_resolve", hash, actor, day.ID)
		addAudit(state, branch, actor, "variance.resolved", day.ID, day.Date+": "+explanation, now)
		result = *day
		return true, nil
	})
	return result, err
}
