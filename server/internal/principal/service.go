package principal

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists the branch dashboard document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies dashboard, console, risk radar and anomaly rules.
type Service struct {
	Store Store
	Now   func() time.Time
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

func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		now := s.now()
		changed, err := apply(&state, now)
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

func text(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

func remember(state *State, op, kind, hash, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, ResultID: resultID}
}

// freshOperation reports whether op is new. A repeated op with the same kind
// and hash is a replay and returns false.
func freshOperation(state *State, op, kind, hash string) (bool, error) {
	if record, ok := state.Operations[op]; ok {
		if record.Kind != kind || record.Hash != hash {
			return false, ErrOpConflict
		}
		return false, nil
	}
	return true, nil
}

func audit(state *State, now time.Time, actor, action, detail string) {
	state.Audit = append(state.Audit, AuditEvent{ID: newID(), Actor: actor, Action: action, Detail: detail, At: now})
}

func normalizeTables(raw []string) ([]string, error) {
	seen := map[string]bool{}
	tables := []string{}
	for _, item := range raw {
		table := strings.TrimSpace(item)
		if table == "" || seen[table] {
			continue
		}
		if len(table) > 120 || len(tables) >= 20 {
			return nil, fmt.Errorf("%w: sourceTables are invalid or too many", ErrInvalid)
		}
		seen[table] = true
		tables = append(tables, table)
	}
	return tables, nil
}

func normalizeFactors(raw []string) ([]string, error) {
	factors := []string{}
	for _, item := range raw {
		factor := strings.TrimSpace(item)
		if factor == "" {
			continue
		}
		if len(factor) > 200 || len(factors) >= 10 {
			return nil, fmt.Errorf("%w: factors are invalid or too many", ErrInvalid)
		}
		factors = append(factors, factor)
	}
	return factors, nil
}

func metricOf(snapshot MetricSnapshot, now time.Time) Metric {
	age := int64(0)
	if at, err := time.Parse(time.RFC3339, snapshot.RefreshedAt); err == nil {
		if delta := now.Sub(at); delta > 0 {
			age = int64(delta / time.Second)
		}
	}
	stale := age > int64(staleAfter/time.Second)
	freshness := FreshnessFresh
	if stale {
		freshness = FreshnessStale
	}
	return Metric{MetricSnapshot: snapshot, AgeSeconds: age, Stale: stale, Freshness: freshness}
}

// RecordMetric appends one dashboard figure snapshot with its definition,
// source tables and refresh time. Replays return the same snapshot.
func (s *Service) RecordMetric(ctx context.Context, tenantID, branchID, actorID string, in MetricInput) (Metric, error) {
	if err := s.requireStore(); err != nil {
		return Metric{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Metric{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Metric{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Metric{}, err
	}
	in.Key = strings.TrimSpace(in.Key)
	in.Unit = strings.TrimSpace(in.Unit)
	in.PeriodDate = strings.TrimSpace(in.PeriodDate)
	if !keyPattern.MatchString(in.Key) {
		return Metric{}, fmt.Errorf("%w: key must be lowercase letters, digits or underscores", ErrInvalid)
	}
	if in.Label, err = text(in.Label, 120, "label", true); err != nil {
		return Metric{}, err
	}
	if !validUnit(in.Unit) {
		return Metric{}, fmt.Errorf("%w: unit must be percent, count or minor_units", ErrInvalid)
	}
	switch in.Unit {
	case "percent":
		if in.Value < 0 || in.Value > 100 {
			return Metric{}, fmt.Errorf("%w: percent value must be between 0 and 100", ErrInvalid)
		}
	case "count":
		if in.Value < 0 || in.Value > 1_000_000_000 {
			return Metric{}, fmt.Errorf("%w: count value is out of range", ErrInvalid)
		}
	case "minor_units":
		if in.Value < 0 || in.Value > 1_000_000_000_000 {
			return Metric{}, fmt.Errorf("%w: minor_units value is out of range", ErrInvalid)
		}
	}
	if !validDate(in.PeriodDate) {
		return Metric{}, fmt.Errorf("%w: periodDate must be a date (YYYY-MM-DD)", ErrInvalid)
	}
	if in.Definition, err = text(in.Definition, 1000, "definition", true); err != nil {
		return Metric{}, err
	}
	tables, err := normalizeTables(in.SourceTables)
	if err != nil {
		return Metric{}, err
	}
	if len(tables) == 0 {
		return Metric{}, fmt.Errorf("%w: sourceTables must name at least one table", ErrInvalid)
	}
	in.SourceTables = tables
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "metric.record", hash)
		if err != nil || !fresh {
			return false, err
		}
		id := newID()
		state.Metrics = append(state.Metrics, MetricSnapshot{
			ID: id, Key: in.Key, Label: in.Label, Value: in.Value, Unit: in.Unit,
			PeriodDate: in.PeriodDate, Definition: in.Definition, SourceTables: tables,
			RefreshedAt: now.Format(time.RFC3339), RecordedBy: actor,
		})
		audit(state, now, actor, "principal.metric.record", id+" "+in.Key)
		remember(state, op, "metric.record", hash, id)
		return true, nil
	})
	if err != nil {
		return Metric{}, err
	}
	resultID := state.Operations[op].ResultID
	for _, snapshot := range state.Metrics {
		if snapshot.ID == resultID {
			return metricOf(snapshot, s.now()), nil
		}
	}
	return Metric{}, ErrNotFound
}

// AddAttention appends one class the principal must look at today.
func (s *Service) AddAttention(ctx context.Context, tenantID, branchID, actorID string, in AttentionInput) (AttentionClass, error) {
	if err := s.requireStore(); err != nil {
		return AttentionClass{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return AttentionClass{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return AttentionClass{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return AttentionClass{}, err
	}
	if in.ClassName, err = text(in.ClassName, 120, "className", true); err != nil {
		return AttentionClass{}, err
	}
	if in.Reason, err = text(in.Reason, 500, "reason", true); err != nil {
		return AttentionClass{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "attention.add", hash)
		if err != nil || !fresh {
			return false, err
		}
		id := newID()
		state.Attention = append(state.Attention, AttentionClass{
			ID: id, ClassName: in.ClassName, Reason: in.Reason, At: now.Format(time.RFC3339), By: actor,
		})
		audit(state, now, actor, "principal.attention.add", id)
		remember(state, op, "attention.add", hash, id)
		return true, nil
	})
	if err != nil {
		return AttentionClass{}, err
	}
	for _, item := range state.Attention {
		if item.ID == state.Operations[op].ResultID {
			return item, nil
		}
	}
	return AttentionClass{}, ErrNotFound
}

// CreateRisk appends one early-risk radar item with its score and suggested
// action. The score is an explanation aid, never a silent decision.
func (s *Service) CreateRisk(ctx context.Context, tenantID, branchID, actorID string, in RiskInput) (Risk, error) {
	if err := s.requireStore(); err != nil {
		return Risk{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Risk{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Risk{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Risk{}, err
	}
	in.Category = strings.TrimSpace(in.Category)
	if !validRiskCategory(in.Category) {
		return Risk{}, fmt.Errorf("%w: category is not a supported risk category", ErrInvalid)
	}
	if in.Title, err = text(in.Title, 200, "title", true); err != nil {
		return Risk{}, err
	}
	if in.Reason, err = text(in.Reason, 1000, "reason", true); err != nil {
		return Risk{}, err
	}
	if in.SuggestedAction, err = text(in.SuggestedAction, 500, "suggestedAction", true); err != nil {
		return Risk{}, err
	}
	factors, err := normalizeFactors(in.Factors)
	if err != nil {
		return Risk{}, err
	}
	if in.Score < 0 || in.Score > 100 {
		return Risk{}, fmt.Errorf("%w: score must be between 0 and 100", ErrInvalid)
	}
	in.SubjectType = strings.TrimSpace(in.SubjectType)
	in.SubjectID = strings.TrimSpace(in.SubjectID)
	if in.SubjectType != "" || in.SubjectID != "" {
		if !validSubjectType(in.SubjectType) {
			return Risk{}, fmt.Errorf("%w: subjectType must be guardian, student or staff", ErrInvalid)
		}
		if !isUUID(in.SubjectID) {
			return Risk{}, fmt.Errorf("%w: subjectId must be a UUID", ErrInvalid)
		}
	}
	in.Factors = factors
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "risk.create", hash)
		if err != nil || !fresh {
			return false, err
		}
		id := newID()
		risk := Risk{
			ID: id, Category: in.Category, Title: in.Title, Reason: in.Reason,
			SuggestedAction: in.SuggestedAction, Factors: factors, Score: in.Score,
			SubjectType: in.SubjectType, SubjectID: in.SubjectID, OwnerCall: in.OwnerCall,
			Status: RiskOpen, DetectedAt: now.Format(time.RFC3339), DetectedBy: actor, Events: []RiskEvent{},
		}
		state.Risks = append(state.Risks, risk)
		audit(state, now, actor, "principal.risk.create", id+" "+in.Category)
		remember(state, op, "risk.create", hash, id)
		return true, nil
	})
	if err != nil {
		return Risk{}, err
	}
	for _, risk := range state.Risks {
		if risk.ID == state.Operations[op].ResultID {
			return risk, nil
		}
	}
	return Risk{}, ErrNotFound
}

// ResolveRisk appends a resolution note to an open risk item.
func (s *Service) ResolveRisk(ctx context.Context, tenantID, branchID, actorID, riskID string, in RiskResolveInput) (Risk, error) {
	if err := s.requireStore(); err != nil {
		return Risk{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Risk{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Risk{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Risk{}, err
	}
	riskID = strings.TrimSpace(riskID)
	if !isUUID(riskID) {
		return Risk{}, fmt.Errorf("%w: riskId must be a UUID", ErrInvalid)
	}
	if in.Note, err = text(in.Note, 1000, "note", true); err != nil {
		return Risk{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(map[string]any{"op": "risk.resolve", "riskId": riskID, "note": in.Note})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "risk.resolve", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.Risks {
			if state.Risks[i].ID == riskID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		risk := &state.Risks[index]
		if riskStatus(risk.Events) == RiskResolved {
			return false, rule("already_resolved", "This risk item is already resolved.")
		}
		risk.Events = append(risk.Events, RiskEvent{
			ID: newID(), Decision: RiskResolved, Note: in.Note, At: now.Format(time.RFC3339), By: actor,
		})
		risk.Status = RiskResolved
		audit(state, now, actor, "principal.risk.resolve", riskID)
		remember(state, op, "risk.resolve", hash, riskID)
		return true, nil
	})
	if err != nil {
		return Risk{}, err
	}
	for _, risk := range state.Risks {
		if risk.ID == riskID {
			return risk, nil
		}
	}
	return Risk{}, ErrNotFound
}

// deviationPercent compares observed with baseline. A zero baseline returns 100
// when anything was observed and 0 otherwise.
func deviationPercent(observed, baseline int64) int {
	if baseline <= 0 {
		if observed > 0 {
			return 100
		}
		return 0
	}
	return int((observed - baseline) * 100 / baseline)
}

// DetectAnomaly compares an observed figure with its baseline and appends an
// explained alert only when the deviation reaches the threshold. Below the
// threshold the request is refused with below_threshold.
func (s *Service) DetectAnomaly(ctx context.Context, tenantID, branchID, actorID string, in AnomalyInput) (Anomaly, error) {
	if err := s.requireStore(); err != nil {
		return Anomaly{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Anomaly{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Anomaly{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Anomaly{}, err
	}
	in.Kind = strings.TrimSpace(in.Kind)
	if !validAnomalyKind(in.Kind) {
		return Anomaly{}, fmt.Errorf("%w: kind is not a supported anomaly kind", ErrInvalid)
	}
	if in.Observed < 0 || in.Observed > 1_000_000_000_000 || in.Baseline < 0 || in.Baseline > 1_000_000_000_000 {
		return Anomaly{}, fmt.Errorf("%w: observed and baseline must be non-negative integers", ErrInvalid)
	}
	if in.ThresholdPercent < 1 || in.ThresholdPercent > 100 {
		return Anomaly{}, fmt.Errorf("%w: thresholdPercent must be between 1 and 100", ErrInvalid)
	}
	deviation := deviationPercent(in.Observed, in.Baseline)
	if deviation < in.ThresholdPercent {
		return Anomaly{}, rule("below_threshold", "The deviation is below the alert threshold; no alert was raised.")
	}
	if in.SubjectRef, err = text(in.SubjectRef, 200, "subjectRef", false); err != nil {
		return Anomaly{}, err
	}
	if in.Detail, err = text(in.Detail, 500, "detail", false); err != nil {
		return Anomaly{}, err
	}
	score := deviation
	if score > 100 {
		score = 100
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "anomaly.detect", hash)
		if err != nil || !fresh {
			return false, err
		}
		id := newID()
		explanation := fmt.Sprintf("%s is %d%% above the baseline (%d vs %d); the alert threshold is %d%%.",
			anomalyKindLabel(in.Kind), deviation, in.Observed, in.Baseline, in.ThresholdPercent)
		state.Anomalies = append(state.Anomalies, Anomaly{
			ID: id, Kind: in.Kind, Observed: in.Observed, Baseline: in.Baseline,
			ThresholdPercent: in.ThresholdPercent, DeviationPercent: deviation, Score: score,
			Explanation: explanation, SubjectRef: in.SubjectRef, Status: AnomalyOpen,
			DetectedAt: now.Format(time.RFC3339), DetectedBy: actor, Reviews: []AnomalyReview{},
		})
		audit(state, now, actor, "principal.anomaly.detect", id+" "+in.Kind)
		remember(state, op, "anomaly.detect", hash, id)
		return true, nil
	})
	if err != nil {
		return Anomaly{}, err
	}
	for _, anomaly := range state.Anomalies {
		if anomaly.ID == state.Operations[op].ResultID {
			return anomaly, nil
		}
	}
	return Anomaly{}, ErrNotFound
}

// ReviewAnomaly appends an acknowledgement or dismissal to an alert.
func (s *Service) ReviewAnomaly(ctx context.Context, tenantID, branchID, actorID, anomalyID string, in AnomalyReviewInput) (Anomaly, error) {
	if err := s.requireStore(); err != nil {
		return Anomaly{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Anomaly{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Anomaly{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Anomaly{}, err
	}
	anomalyID = strings.TrimSpace(anomalyID)
	if !isUUID(anomalyID) {
		return Anomaly{}, fmt.Errorf("%w: anomalyId must be a UUID", ErrInvalid)
	}
	in.Decision = strings.TrimSpace(in.Decision)
	if in.Decision != AnomalyAcknowledged && in.Decision != AnomalyDismissed {
		return Anomaly{}, fmt.Errorf("%w: decision must be acknowledged or dismissed", ErrInvalid)
	}
	if in.Note, err = text(in.Note, 1000, "note", true); err != nil {
		return Anomaly{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(map[string]any{"op": "anomaly.review", "anomalyId": anomalyID, "decision": in.Decision, "note": in.Note})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "anomaly.review", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.Anomalies {
			if state.Anomalies[i].ID == anomalyID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		anomaly := &state.Anomalies[index]
		anomaly.Reviews = append(anomaly.Reviews, AnomalyReview{
			ID: newID(), Decision: in.Decision, Note: in.Note, At: now.Format(time.RFC3339), By: actor,
		})
		anomaly.Status = in.Decision
		audit(state, now, actor, "principal.anomaly.review", anomalyID+" "+in.Decision)
		remember(state, op, "anomaly.review", hash, anomalyID)
		return true, nil
	})
	if err != nil {
		return Anomaly{}, err
	}
	for _, anomaly := range state.Anomalies {
		if anomaly.ID == anomalyID {
			return anomaly, nil
		}
	}
	return Anomaly{}, ErrNotFound
}

// Overview returns the branch dashboard with the latest metric per key, derived
// freshness, the health score and ranked risks and anomalies.
func (s *Service) Overview(ctx context.Context, tenantID, branchID, actorID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	if _, err := actorOf(actorID); err != nil {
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
	now := s.now()

	latest := map[string]MetricSnapshot{}
	for _, snapshot := range state.Metrics {
		current, ok := latest[snapshot.Key]
		if !ok {
			latest[snapshot.Key] = snapshot
			continue
		}
		// The last appended snapshot wins unless an earlier one is newer.
		if snapshot.RefreshedAt >= current.RefreshedAt {
			latest[snapshot.Key] = snapshot
		}
	}
	keys := make([]string, 0, len(latest))
	for key := range latest {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	view := Overview{
		Metrics: []Metric{}, HealthBasis: []string{}, AttentionClasses: state.Attention,
		Risks: []Risk{}, OwnerCallList: []Risk{}, Anomalies: []Anomaly{},
		GeneratedAt: now.Format(time.RFC3339), AuditCount: len(state.Audit),
	}
	for _, key := range keys {
		metric := metricOf(latest[key], now)
		view.Metrics = append(view.Metrics, metric)
		if metric.Stale {
			view.StaleMetrics++
		}
	}
	view.HealthScore, view.HealthBasis = healthScore(latest)

	for _, risk := range state.Risks {
		normalizeRisk(&risk)
		view.Risks = append(view.Risks, risk)
	}
	sort.SliceStable(view.Risks, func(i, j int) bool {
		left, right := view.Risks[i], view.Risks[j]
		if left.Status != right.Status {
			return left.Status == RiskOpen
		}
		if left.Score != right.Score {
			return left.Score > right.Score
		}
		return left.DetectedAt < right.DetectedAt
	})
	for _, risk := range view.Risks {
		if risk.Status == RiskOpen {
			view.OpenRisks++
			if risk.OwnerCall && len(view.OwnerCallList) < 10 {
				view.OwnerCallList = append(view.OwnerCallList, risk)
			}
		}
	}

	for _, anomaly := range state.Anomalies {
		normalizeAnomaly(&anomaly)
		view.Anomalies = append(view.Anomalies, anomaly)
	}
	sort.SliceStable(view.Anomalies, func(i, j int) bool {
		left, right := view.Anomalies[i], view.Anomalies[j]
		if left.Status != right.Status {
			return left.Status == AnomalyOpen
		}
		if left.Score != right.Score {
			return left.Score > right.Score
		}
		return left.DetectedAt < right.DetectedAt
	})
	for _, anomaly := range view.Anomalies {
		if anomaly.Status == AnomalyOpen {
			view.OpenAnomalies++
		}
	}
	return view, nil
}

// healthScore averages the latest percent metrics that make up the school
// health picture. Missing figures are left out and named in the basis.
func healthScore(latest map[string]MetricSnapshot) (int, []string) {
	sum, count := 0, 0
	basis := []string{}
	for _, key := range healthMetricKeys {
		snapshot, ok := latest[key]
		if !ok || snapshot.Unit != "percent" || snapshot.Value < 0 || snapshot.Value > 100 {
			continue
		}
		sum += int(snapshot.Value)
		count++
		basis = append(basis, key)
	}
	if count == 0 {
		return 0, basis
	}
	return (sum + count/2) / count, basis
}
