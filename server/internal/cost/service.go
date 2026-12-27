package cost

import (
	"context"
	"fmt"
	"time"

	"campuscore/server/internal/audit"
)

// AuditSink is the append-only platform audit chain. State changes in the
// cost center write actor, tenant, action and operation id to it.
type AuditSink interface {
	Append(ctx context.Context, e audit.Event) (audit.Event, error)
}

type Service struct {
	Store   Store
	Auditor AuditSink
	Now     func() time.Time
}

func NewService(store Store, auditor AuditSink) (*Service, error) {
	if store == nil {
		return nil, fmt.Errorf("cost: a store is required")
	}
	if auditor == nil {
		return nil, fmt.Errorf("cost: an audit sink is required")
	}
	return &Service{Store: store, Auditor: auditor, Now: func() time.Time { return time.Now().UTC() }}, nil
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) audit(ctx context.Context, actor, tenantID, action, targetType, targetID, reason, requestID string) error {
	if actor == "" {
		return fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	_, err := s.Auditor.Append(ctx, audit.Event{
		Actor: actor, Tenant: tenantID, Action: action, TargetType: targetType,
		TargetID: targetID, Reason: reason, RequestID: requestID,
	})
	return err
}

func (s *Service) Targets(ctx context.Context) ([]TenantTarget, error) {
	targets, err := s.Store.Targets(ctx)
	if err != nil {
		return nil, err
	}
	for i := range targets {
		if targets[i].Branches == nil {
			targets[i].Branches = []BranchTarget{}
		}
	}
	if targets == nil {
		targets = []TenantTarget{}
	}
	return targets, nil
}

func validateScope(tenantID, branchID, month string) error {
	return validateTenantBranchMonth(clean(tenantID), clean(branchID), clean(month))
}

func (s *Service) Statement(ctx context.Context, tenantID, branchID, month string) (Statement, error) {
	tenantID, branchID, month = clean(tenantID), clean(branchID), clean(month)
	if err := validateScope(tenantID, branchID, month); err != nil {
		return Statement{}, err
	}
	if err := s.Store.ResolveScope(ctx, tenantID, branchID); err != nil {
		return Statement{}, err
	}
	events, err := s.Store.ListMeterEvents(ctx, tenantID, month)
	if err != nil {
		return Statement{}, err
	}
	pools, err := s.Store.ListSharedPools(ctx, tenantID, month)
	if err != nil {
		return Statement{}, err
	}
	counts, err := s.Store.ListActiveStudents(ctx, tenantID, month)
	if err != nil {
		return Statement{}, err
	}
	return buildStatement(tenantID, branchID, month, events, pools, counts, s.now()), nil
}

func (s *Service) RecordMeter(ctx context.Context, actor string, in MeterInput) (MeterEvent, bool, error) {
	now := s.now()
	ev, err := prepareMeter(in, now)
	if err != nil {
		return MeterEvent{}, false, err
	}
	if actor = clean(actor); actor == "" {
		return MeterEvent{}, false, fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	if err := s.Store.ResolveScope(ctx, ev.TenantID, ev.BranchID); err != nil {
		return MeterEvent{}, false, err
	}
	ev.CreatedBy = actor
	ev.CreatedAt = now
	saved, replayed, err := s.Store.InsertMeterEvent(ctx, ev)
	if err != nil {
		return MeterEvent{}, false, err
	}
	if replayed {
		return saved, true, nil
	}
	if err := s.audit(ctx, actor, ev.TenantID, "platform.cost.meter.record", "cost_meter_event",
		saved.ID, ev.Provider+" "+ev.MetricKey, ev.IdempotencyKey); err != nil {
		return MeterEvent{}, false, err
	}
	if err := s.evaluateBudgets(ctx, ev.TenantID, ev.Month); err != nil {
		return MeterEvent{}, false, err
	}
	return saved, false, nil
}

func (s *Service) CreatePool(ctx context.Context, actor string, in PoolInput) (SharedPool, bool, error) {
	pool, err := preparePool(in)
	if err != nil {
		return SharedPool{}, false, err
	}
	if actor = clean(actor); actor == "" {
		return SharedPool{}, false, fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	if err := s.Store.ResolveScope(ctx, pool.TenantID, pool.BranchID); err != nil {
		return SharedPool{}, false, err
	}
	pool.CreatedBy = actor
	pool.CreatedAt = s.now()
	saved, replayed, err := s.Store.InsertSharedPool(ctx, pool)
	if err != nil {
		return SharedPool{}, false, err
	}
	if replayed {
		return saved, true, nil
	}
	if err := s.audit(ctx, actor, pool.TenantID, "platform.cost.pool.create", "cost_shared_pool",
		saved.ID, pool.Description, pool.IdempotencyKey); err != nil {
		return SharedPool{}, false, err
	}
	if err := s.evaluateBudgets(ctx, pool.TenantID, pool.Month); err != nil {
		return SharedPool{}, false, err
	}
	return saved, false, nil
}

func (s *Service) SaveBudget(ctx context.Context, actor string, in BudgetInput) (Budget, bool, error) {
	budget, err := prepareBudget(in)
	if err != nil {
		return Budget{}, false, err
	}
	if actor = clean(actor); actor == "" {
		return Budget{}, false, fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	if err := s.Store.ResolveScope(ctx, budget.TenantID, budget.BranchID); err != nil {
		return Budget{}, false, err
	}
	budget.UpdatedBy = actor
	saved, replayed, err := s.Store.SaveBudget(ctx, budget, in.ExpectedVersion)
	if err != nil {
		return Budget{}, false, err
	}
	if replayed {
		return saved, true, nil
	}
	if err := s.audit(ctx, actor, budget.TenantID, "platform.cost.budget.set", "cost_budget",
		saved.ID, clean(in.Reason), budget.LastOperationID); err != nil {
		return Budget{}, false, err
	}
	if err := s.evaluateBudget(ctx, saved, clean(in.Month)); err != nil {
		return Budget{}, false, err
	}
	return saved, false, nil
}

func (s *Service) SaveActiveStudents(ctx context.Context, actor string, in ActiveStudentsInput) (ActiveStudentCount, error) {
	count, err := prepareActiveStudents(in)
	if err != nil {
		return ActiveStudentCount{}, err
	}
	if actor = clean(actor); actor == "" {
		return ActiveStudentCount{}, fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	if err := s.Store.ResolveScope(ctx, count.TenantID, count.BranchID); err != nil {
		return ActiveStudentCount{}, err
	}
	count.UpdatedBy = actor
	saved, err := s.Store.SaveActiveStudents(ctx, count)
	if err != nil {
		return ActiveStudentCount{}, err
	}
	if err := s.audit(ctx, actor, count.TenantID, "platform.cost.active_students.set",
		"cost_active_students", saved.ID, clean(in.Reason), clean(in.OperationID)); err != nil {
		return ActiveStudentCount{}, err
	}
	return saved, nil
}

func (s *Service) ListBudgets(ctx context.Context, tenantID, branchID, month string) ([]BudgetView, error) {
	tenantID, branchID, month = clean(tenantID), clean(branchID), clean(month)
	if err := validateScope(tenantID, branchID, month); err != nil {
		return nil, err
	}
	if err := s.Store.ResolveScope(ctx, tenantID, branchID); err != nil {
		return nil, err
	}
	budgets, err := s.Store.ListBudgets(ctx, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	ids := make([]string, 0, len(budgets))
	for _, b := range budgets {
		ids = append(ids, b.ID)
	}
	alerts, err := s.Store.ListAlerts(ctx, ids, month)
	if err != nil {
		return nil, err
	}
	byBudget := map[string][]Alert{}
	for _, a := range alerts {
		byBudget[a.BudgetID] = append(byBudget[a.BudgetID], a)
	}
	statementCache := map[string]Statement{}
	views := make([]BudgetView, 0, len(budgets))
	for _, b := range budgets {
		stmt, ok := statementCache[b.BranchID]
		if !ok {
			stmt, err = s.Statement(ctx, tenantID, b.BranchID, month)
			if err != nil {
				return nil, err
			}
			statementCache[b.BranchID] = stmt
		}
		level := "ok"
		if stmt.TotalMinor >= b.HardCapMinor {
			level = "hard"
		} else if stmt.TotalMinor >= b.SoftWarningMinor {
			level = "soft"
		}
		active := b.Enabled && b.AutoThrottle && stmt.TotalMinor >= b.HardCapMinor
		throttled := []string{}
		if active {
			throttled = append(throttled, b.ThrottleChannels...)
		}
		viewAlerts := byBudget[b.ID]
		if viewAlerts == nil {
			viewAlerts = []Alert{}
		}
		views = append(views, BudgetView{
			Budget: b, Month: month, SpentMinor: stmt.TotalMinor, Level: level,
			ThrottleActive: active, ThrottledChannels: throttled, Alerts: viewAlerts,
		})
	}
	return views, nil
}

// AllowChannel reports whether a costly channel may send under the active
// budget. A branch budget overrides the tenant budget; a hard cap with
// auto-throttle blocks the listed channels until the next period.
func (s *Service) AllowChannel(ctx context.Context, tenantID, branchID, channel, month string) (bool, string, error) {
	tenantID, branchID, channel, month = clean(tenantID), clean(branchID), clean(channel), clean(month)
	if err := validateScope(tenantID, branchID, month); err != nil {
		return false, "", err
	}
	if !validThrottleChannels[channel] {
		return false, "", fmt.Errorf("%w: unknown throttle channel %q", ErrInvalid, channel)
	}
	if err := s.Store.ResolveScope(ctx, tenantID, branchID); err != nil {
		return false, "", err
	}
	budgets, err := s.Store.ListBudgets(ctx, tenantID, branchID)
	if err != nil {
		return false, "", err
	}
	var chosen *Budget
	for i := range budgets {
		b := &budgets[i]
		if !b.Enabled {
			continue
		}
		if b.BranchID == branchID {
			chosen = b
			break
		}
		if b.BranchID == "" {
			chosen = b
		}
	}
	if chosen == nil || !chosen.AutoThrottle {
		return true, "", nil
	}
	stmt, err := s.Statement(ctx, tenantID, chosen.BranchID, month)
	if err != nil {
		return false, "", err
	}
	if stmt.TotalMinor < chosen.HardCapMinor {
		return true, "", nil
	}
	for _, ch := range chosen.ThrottleChannels {
		if ch == channel {
			return false, "hard_cap", nil
		}
	}
	return true, "", nil
}

func (s *Service) evaluateBudgets(ctx context.Context, tenantID, month string) error {
	budgets, err := s.Store.ListBudgets(ctx, tenantID, "")
	if err != nil {
		return err
	}
	alerts := make([]Alert, 0)
	statementCache := map[string]Statement{}
	for _, b := range budgets {
		if !b.Enabled {
			continue
		}
		stmt, ok := statementCache[b.BranchID]
		if !ok {
			stmt, err = s.Statement(ctx, tenantID, b.BranchID, month)
			if err != nil {
				return err
			}
			statementCache[b.BranchID] = stmt
		}
		alerts = append(alerts, budgetAlerts(b, month, stmt.TotalMinor, s.now())...)
	}
	if len(alerts) == 0 {
		return nil
	}
	return s.Store.InsertAlerts(ctx, alerts)
}

func (s *Service) evaluateBudget(ctx context.Context, b Budget, month string) error {
	if !b.Enabled {
		return nil
	}
	stmt, err := s.Statement(ctx, b.TenantID, b.BranchID, month)
	if err != nil {
		return err
	}
	alerts := budgetAlerts(b, month, stmt.TotalMinor, s.now())
	if len(alerts) == 0 {
		return nil
	}
	return s.Store.InsertAlerts(ctx, alerts)
}

func budgetAlerts(b Budget, month string, spent int64, now time.Time) []Alert {
	out := make([]Alert, 0, 2)
	base := Alert{
		BudgetID: b.ID, TenantID: b.TenantID, BranchID: b.BranchID,
		Month: month, SpentMinor: spent, CreatedAt: now,
	}
	if spent >= b.HardCapMinor {
		hard := base
		hard.Level = "hard"
		out = append(out, hard)
	}
	if spent >= b.SoftWarningMinor {
		soft := base
		soft.Level = "soft"
		out = append(out, soft)
	}
	return out
}
