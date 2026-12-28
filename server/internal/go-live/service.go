package golive

import (
	"context"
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
	if s == nil || s.Store == nil {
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
	return s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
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

func addAudit(state *State, branch, actor, action, targetID, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{
		ID: newID(), Actor: actor, Action: action, BranchID: branch,
		TargetID: targetID, Detail: detail, At: at.UTC().Format(time.RFC3339),
	})
}

func findGate(state State, key string) int {
	for i := range state.Gates {
		if state.Gates[i].Key == key {
			return i
		}
	}
	return -1
}

func findDay(state State, id string) int {
	for i := range state.ParallelDays {
		if state.ParallelDays[i].ID == id {
			return i
		}
	}
	return -1
}

func findVariance(state State, id string) int {
	for i := range state.Variances {
		if state.Variances[i].ID == id {
			return i
		}
	}
	return -1
}

func blockers(state State, meter setup.Meter) []string {
	out := []string{}
	for _, gate := range state.Gates {
		if gate.Status != GateGreen && gate.Status != GateWaived {
			out = append(out, "gate_"+gate.Key)
		}
	}
	if !meter.Complete {
		code := BlockerSetupReadiness
		if step := strings.TrimSpace(meter.NextStep); step != "" {
			code += ":" + step
		}
		out = append(out, code)
	}
	if strings.TrimSpace(state.Signoff.OwnerName) == "" || strings.TrimSpace(state.Signoff.SignedOffBy) == "" {
		out = append(out, BlockerSignoff)
	}
	if strings.TrimSpace(state.Signoff.RollbackPlan) == "" {
		out = append(out, BlockerRollback)
	}
	return out
}

// Overview returns the branch go-live document with all lists non-nil.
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
	open := 0
	for _, variance := range state.Variances {
		if variance.Status == VarianceOpen {
			open++
		}
	}
	view := Overview{
		GeneratedAt:    s.now().Format(time.RFC3339),
		Gates:          state.Gates,
		SetupReadiness: meter,
		Signoff:        state.Signoff,
		Cutover:        state.Cutover,
		Blockers:       blockers(state, meter),
		ParallelDays:   state.ParallelDays,
		Variances:      state.Variances,
		OpenVariances:  open,
		AuditCount:     len(state.Audit),
	}
	view.Status = StatusNotReady
	if state.Cutover.Live {
		view.Status = StatusLive
	} else if len(view.Blockers) == 0 {
		view.Status = StatusReady
	}
	view.Empty = len(state.ParallelDays) == 0 && len(state.Variances) == 0 &&
		strings.TrimSpace(state.Signoff.OwnerName) == "" && !state.Cutover.Live
	for _, gate := range state.Gates {
		if gate.Status != GatePending {
			view.Empty = false
			break
		}
	}
	return view, nil
}

// UpdateGate sets a readiness gate green, waived with a reason, or pending.
func (s *Service) UpdateGate(ctx context.Context, tenantID, branchID, actorID string, in GateInput) (Gate, error) {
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
	gateKey := strings.ToLower(strings.TrimSpace(in.Gate))
	if _, ok := gateTitles[gateKey]; !ok {
		return Gate{}, fmt.Errorf("%w: gate must be data, training, hardware, backups or approvals", ErrInvalid)
	}
	status := strings.ToLower(strings.TrimSpace(in.Status))
	if status != GatePending && status != GateGreen && status != GateWaived {
		return Gate{}, fmt.Errorf("%w: status must be pending, green or waived", ErrInvalid)
	}
	owner, err := textOf(in.Owner, 120, "owner", true)
	if err != nil {
		return Gate{}, err
	}
	evidence, err := textOf(in.Evidence, 300, "evidence", status == GateGreen)
	if err != nil {
		return Gate{}, err
	}
	waiverReason, err := textOf(in.WaiverReason, 300, "waiverReason", status == GateWaived)
	if err != nil {
		return Gate{}, err
	}
	hash := hashOf(in)
	var result Gate
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "gate_update", hash, actor); err != nil || ok {
			if ok {
				if index := findGate(*state, gateKey); index >= 0 {
					result = state.Gates[index]
				}
			}
			return false, err
		}
		index := findGate(*state, gateKey)
		if index < 0 {
			return false, rule("unknown_gate", "The readiness gate does not exist.")
		}
		gate := &state.Gates[index]
		gate.Owner = owner
		gate.UpdatedBy = actor
		stamp := now.UTC().Format(time.RFC3339)
		gate.UpdatedAt = stamp
		switch status {
		case GatePending:
			gate.Status = GatePending
			gate.Evidence = ""
			gate.WaiverReason = ""
			gate.DecidedBy = ""
			gate.DecidedAt = ""
		case GateGreen:
			gate.Status = GateGreen
			gate.Evidence = evidence
			gate.WaiverReason = ""
			gate.DecidedBy = actor
			gate.DecidedAt = stamp
		case GateWaived:
			gate.Status = GateWaived
			gate.Evidence = evidence
			gate.WaiverReason = waiverReason
			gate.DecidedBy = actor
			gate.DecidedAt = stamp
		}
		remember(state, op, "gate_update", hash, actor, gateKey)
		detail := gateKey + " " + status
		if status == GateWaived {
			detail += ": " + waiverReason
		}
		addAudit(state, branch, actor, "golive.gate."+status, gateKey, detail, now)
		result = *gate
		return true, nil
	})
	return result, err
}

// SignOff records the owner sign-off and rollback plan.
func (s *Service) SignOff(ctx context.Context, tenantID, branchID, actorID string, in SignoffInput) (Signoff, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Signoff{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Signoff{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Signoff{}, err
	}
	ownerName, err := textOf(in.OwnerName, 120, "ownerName", true)
	if err != nil {
		return Signoff{}, err
	}
	rollbackPlan, err := textOf(in.RollbackPlan, 1000, "rollbackPlan", true)
	if err != nil {
		return Signoff{}, err
	}
	note, err := textOf(in.Note, 300, "note", false)
	if err != nil {
		return Signoff{}, err
	}
	hash := hashOf(in)
	var result Signoff
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "signoff_record", hash, actor); err != nil || ok {
			if ok {
				result = state.Signoff
			}
			return false, err
		}
		signoff := Signoff{
			OwnerName: ownerName, RollbackPlan: rollbackPlan, Note: note,
			SignedOffBy: actor, SignedOffAt: now.UTC().Format(time.RFC3339),
		}
		state.Signoff = signoff
		remember(state, op, "signoff_record", hash, actor, "signoff")
		addAudit(state, branch, actor, "golive.signoff.recorded", "signoff",
			"owner sign-off and rollback plan recorded", now)
		result = signoff
		return true, nil
	})
	return result, err
}

// Cutover records go-live only when no gate, setup readiness or sign-off blocker remains.
func (s *Service) Cutover(ctx context.Context, tenantID, branchID, actorID string, in CutoverInput) (Cutover, error) {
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
	note, err := textOf(in.Note, 300, "note", false)
	if err != nil {
		return Cutover{}, err
	}
	hash := hashOf(in)
	var result Cutover
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "cutover", hash, actor); err != nil || ok {
			if ok {
				result = state.Cutover
			}
			return false, err
		}
		if state.Cutover.Live {
			return false, rule("already_live", "Go-live has already been recorded.")
		}
		meter, err := s.readinessMeter(ctx, tenant, branch)
		if err != nil {
			return false, err
		}
		if open := blockers(*state, meter); len(open) > 0 {
			return false, rule("gates_incomplete", "Go-live is blocked by: "+blockerMessage(open)+".")
		}
		cutover := Cutover{Live: true, By: actor, At: now.UTC().Format(time.RFC3339), Note: note}
		state.Cutover = cutover
		remember(state, op, "cutover", hash, actor, "cutover")
		addAudit(state, branch, actor, "golive.cutover.recorded", "cutover", "go-live recorded", now)
		result = cutover
		return true, nil
	})
	return result, err
}

// RecordParallelDay stores one daily register-versus-CampusCore comparison and
// opens a variance for every metric whose values differ.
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
	sourceLabel, err := textOf(in.SourceLabel, 120, "sourceLabel", true)
	if err != nil {
		return ParallelDay{}, err
	}
	note, err := textOf(in.Note, 300, "note", false)
	if err != nil {
		return ParallelDay{}, err
	}
	if len(in.Metrics) < 1 || len(in.Metrics) > 20 {
		return ParallelDay{}, fmt.Errorf("%w: metrics must contain 1 to 20 entries", ErrInvalid)
	}
	seen := make(map[string]struct{}, len(in.Metrics))
	metrics := make([]Metric, 0, len(in.Metrics))
	for _, item := range in.Metrics {
		key := strings.ToLower(strings.TrimSpace(item.Key))
		if key == "" || len(key) > 60 || !metricKeyPattern.MatchString(key) {
			return ParallelDay{}, fmt.Errorf("%w: metric key must start with a letter and use lowercase letters, digits, underscore, dot or dash", ErrInvalid)
		}
		if _, dup := seen[key]; dup {
			return ParallelDay{}, fmt.Errorf("%w: metric %s appears more than once", ErrInvalid, key)
		}
		seen[key] = struct{}{}
		label, err := textOf(item.Label, 120, "metric label", true)
		if err != nil {
			return ParallelDay{}, err
		}
		if item.RegisterValue < 0 || item.SystemValue < 0 ||
			item.RegisterValue > maxMetricValue || item.SystemValue > maxMetricValue {
			return ParallelDay{}, fmt.Errorf("%w: metric values must be between 0 and %d", ErrInvalid, maxMetricValue)
		}
		metrics = append(metrics, Metric{
			Key: key, Label: label, RegisterValue: item.RegisterValue,
			SystemValue: item.SystemValue, Difference: item.SystemValue - item.RegisterValue,
		})
	}
	hash := hashOf(in)
	var result ParallelDay
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "parallel_day_record", hash, actor); err != nil || ok {
			if ok {
				if index := findDay(*state, rec.ResultID); index >= 0 {
					result = state.ParallelDays[index]
				}
			}
			return false, err
		}
		for _, day := range state.ParallelDays {
			if day.Date == date {
				return false, rule("duplicate_day", "A parallel-run comparison already exists for that date.")
			}
		}
		stamp := now.UTC().Format(time.RFC3339)
		varianceCount := 0
		for _, metric := range metrics {
			if metric.Difference != 0 {
				varianceCount++
			}
		}
		day := ParallelDay{
			ID: newID(), Date: date, SourceLabel: sourceLabel, Note: note,
			Metrics: metrics, Matched: varianceCount == 0, VarianceCount: varianceCount,
			RecordedBy: actor, RecordedAt: stamp,
		}
		state.ParallelDays = append(state.ParallelDays, day)
		for _, metric := range metrics {
			if metric.Difference == 0 {
				continue
			}
			variance := Variance{
				ID: newID(), DayID: day.ID, Date: date,
				MetricKey: metric.Key, MetricLabel: metric.Label,
				RegisterValue: metric.RegisterValue, SystemValue: metric.SystemValue,
				Difference: metric.Difference, Status: VarianceOpen, CreatedAt: stamp,
			}
			state.Variances = append(state.Variances, variance)
			addAudit(state, branch, actor, "golive.variance.opened", variance.ID, date+" "+metric.Key, now)
		}
		remember(state, op, "parallel_day_record", hash, actor, day.ID)
		addAudit(state, branch, actor, "golive.parallel_day.recorded", day.ID,
			fmt.Sprintf("%s %d metrics %d variances", date, len(metrics), varianceCount), now)
		result = day
		return true, nil
	})
	return result, err
}

// ResolveVariance appends the explanation for an open daily difference. A
// resolved variance is never overwritten; a second explanation is refused.
func (s *Service) ResolveVariance(ctx context.Context, tenantID, branchID, actorID, varianceID string, in ResolveVarianceInput) (Variance, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Variance{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Variance{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Variance{}, err
	}
	id := strings.TrimSpace(varianceID)
	if !isUUID(id) {
		return Variance{}, fmt.Errorf("%w: varianceId must be a UUID", ErrInvalid)
	}
	explanation, err := textOf(in.Explanation, 500, "explanation", true)
	if err != nil {
		return Variance{}, err
	}
	hash := hashOf(struct {
		ID          string
		Explanation string
	}{id, explanation})
	var result Variance
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "variance_resolve", hash, actor); err != nil || ok {
			if ok {
				if index := findVariance(*state, rec.ResultID); index >= 0 {
					result = state.Variances[index]
				}
			}
			return false, err
		}
		index := findVariance(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		variance := &state.Variances[index]
		if variance.Status != VarianceOpen {
			return false, rule("variance_resolved", "The difference already has an explanation.")
		}
		variance.Status = VarianceResolved
		variance.Explanation = explanation
		variance.ResolvedBy = actor
		variance.ResolvedAt = now.UTC().Format(time.RFC3339)
		remember(state, op, "variance_resolve", hash, actor, id)
		addAudit(state, branch, actor, "golive.variance.resolved", id,
			variance.Date+" "+variance.MetricKey, now)
		result = *variance
		return true, nil
	})
	return result, err
}
