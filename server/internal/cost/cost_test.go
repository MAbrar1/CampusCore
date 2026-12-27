package cost

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/audit"
)

const (
	tenant1  = "11111111-1111-4111-8111-111111111111"
	tenant2  = "22222222-2222-4222-8222-222222222222"
	branch1  = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
	branch2  = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
	branch3  = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
	opPrefix = "cost-op-"
)

var testNow = time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)

type fakeAudit struct {
	events []audit.Event
}

func (f *fakeAudit) Append(_ context.Context, e audit.Event) (audit.Event, error) {
	f.events = append(f.events, e)
	return e, nil
}

func newTestService(t *testing.T) (*Service, *MemoryStore, *fakeAudit) {
	t.Helper()
	targets := []TenantTarget{
		{ID: tenant1, Code: "school-one", Branches: []BranchTarget{
			{ID: branch1, Code: "main", Name: "Main Campus"},
			{ID: branch2, Code: "north", Name: "North Campus"},
		}},
		{ID: tenant2, Code: "school-two", Branches: []BranchTarget{
			{ID: branch3, Code: "main", Name: "Other Campus"},
		}},
	}
	store := NewMemoryStore(targets)
	sink := &fakeAudit{}
	svc, err := NewService(store, sink)
	if err != nil {
		t.Fatal(err)
	}
	svc.Now = func() time.Time { return testNow }
	return svc, store, sink
}

func meterInput(op, category, provider, metric string, qty float64, rate int64, class, branch, month string) MeterInput {
	return MeterInput{
		OperationID: op, TenantID: tenant1, BranchID: branch, Month: month,
		Category: category, Provider: provider, MetricKey: metric, Quantity: qty,
		Unit: "unit", UnitRateMinor: rate, Currency: "PKR", NativeCurrency: "PKR",
		ExchangeRate: 1, Classification: class, AllocationMethod: "direct",
		OccurredAt: month + "-10T08:00:00Z",
	}
}

func TestStatementTotalsMatchMeteredEventsAndEstimates(t *testing.T) {
	ctx := context.Background()
	svc, _, sink := newTestService(t)
	if _, _, err := svc.RecordMeter(ctx, "operator-1",
		meterInput(opPrefix+"0001", "sms", "sms-a", "sms_sent", 10, 250, "actual", branch1, "2026-12")); err != nil {
		t.Fatal(err)
	}
	if _, _, err := svc.RecordMeter(ctx, "operator-1",
		meterInput(opPrefix+"0002", "ai_ocr", "ocr-a", "pages", 3, 150, "estimated", branch1, "2026-12")); err != nil {
		t.Fatal(err)
	}
	if _, _, err := svc.RecordMeter(ctx, "operator-1",
		meterInput(opPrefix+"0003", "storage_backup", "store-a", "gb", 5, 100, "estimated", branch2, "2026-12")); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.SaveActiveStudents(ctx, "operator-1", ActiveStudentsInput{
		OperationID: opPrefix + "1001", TenantID: tenant1, BranchID: branch1, Month: "2026-12",
		Reason: "Monthly active count", ActiveStudents: 100,
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.SaveActiveStudents(ctx, "operator-1", ActiveStudentsInput{
		OperationID: opPrefix + "1002", TenantID: tenant1, BranchID: branch2, Month: "2026-12",
		Reason: "Monthly active count", ActiveStudents: 50,
	}); err != nil {
		t.Fatal(err)
	}

	stmt, err := svc.Statement(ctx, tenant1, branch1, "2026-12")
	if err != nil {
		t.Fatal(err)
	}
	if stmt.TotalMinor != 2950 || stmt.ActualMinor != 2500 || stmt.EstimatedMinor != 450 {
		t.Fatalf("branch totals got total=%d actual=%d estimated=%d", stmt.TotalMinor, stmt.ActualMinor, stmt.EstimatedMinor)
	}
	if stmt.ActiveStudents != 100 || stmt.CostPerActiveStudentMinor == nil || *stmt.CostPerActiveStudentMinor != 30 {
		t.Fatalf("cost per active student got active=%d per=%v", stmt.ActiveStudents, stmt.CostPerActiveStudentMinor)
	}
	var sum int64
	estimatedLines := 0
	for _, line := range stmt.Lines {
		sum += line.AmountMinor
		if line.AmountMinor > 0 && line.Classification == "estimated" {
			estimatedLines++
		}
	}
	if sum != stmt.TotalMinor || stmt.MeteredEventCount != 2 || estimatedLines != 1 {
		t.Fatalf("lines sum=%d total=%d metered=%d estimatedLines=%d", sum, stmt.TotalMinor, stmt.MeteredEventCount, estimatedLines)
	}

	tenantStmt, err := svc.Statement(ctx, tenant1, "", "2026-12")
	if err != nil {
		t.Fatal(err)
	}
	if tenantStmt.TotalMinor != 3450 || tenantStmt.EstimatedMinor != 950 || tenantStmt.ActiveStudents != 150 {
		t.Fatalf("tenant totals got %+v", tenantStmt)
	}
	if tenantStmt.CostPerActiveStudentMinor == nil || *tenantStmt.CostPerActiveStudentMinor != 23 {
		t.Fatalf("tenant cost per student got %v", tenantStmt.CostPerActiveStudentMinor)
	}
	if len(sink.events) != 5 {
		t.Fatalf("want 5 audit events (3 meter + 2 counts), got %d", len(sink.events))
	}

	saved, replayed, err := svc.RecordMeter(ctx, "operator-1",
		meterInput(opPrefix+"0001", "sms", "sms-a", "sms_sent", 10, 250, "actual", branch1, "2026-12"))
	if err != nil || !replayed || saved.ID == "" {
		t.Fatalf("replay got saved=%+v replayed=%v err=%v", saved, replayed, err)
	}
	if len(sink.events) != 5 {
		t.Fatalf("replay must not audit again, got %d events", len(sink.events))
	}
	after, err := svc.Statement(ctx, tenant1, branch1, "2026-12")
	if err != nil || after.TotalMinor != 2950 {
		t.Fatalf("replay changed totals: %+v %v", after, err)
	}
}

func TestSharedPoolAllocationAndUnallocatedLine(t *testing.T) {
	ctx := context.Background()
	svc, _, _ := newTestService(t)
	for i, b := range []struct {
		branch string
		qty    float64
	}{{branch1, 3}, {branch2, 1}} {
		if _, _, err := svc.RecordMeter(ctx, "operator-1", MeterInput{
			OperationID: opPrefix + "200" + string(rune('0'+i)), TenantID: tenant1, BranchID: b.branch,
			Month: "2026-12", Category: "network", Provider: "net-a", MetricKey: "requests",
			Quantity: b.qty, Unit: "requests", UnitRateMinor: 0, Currency: "PKR", NativeCurrency: "PKR",
			ExchangeRate: 1, Classification: "actual", AllocationMethod: "usage_share",
			OccurredAt: "2026-12-10T08:00:00Z",
		}); err != nil {
			t.Fatal(err)
		}
	}
	pool, replayed, err := svc.CreatePool(ctx, "operator-1", PoolInput{
		OperationID: opPrefix + "3001", TenantID: tenant1, Month: "2026-12",
		Category: "cloud_compute_database", Provider: "cloud-a", Description: "Shared database pool",
		TotalMinor: 101, Currency: "PKR", Classification: "estimated", BasisMetricKey: "requests",
	})
	if err != nil || replayed || pool.ID == "" {
		t.Fatalf("pool create got %+v replayed=%v err=%v", pool, replayed, err)
	}
	if _, _, err := svc.CreatePool(ctx, "operator-1", PoolInput{
		OperationID: opPrefix + "3002", TenantID: tenant1, Month: "2026-12",
		Category: "cloud_compute_database", Provider: "cloud-a", Description: "Unused GPU pool",
		TotalMinor: 500, Currency: "PKR", Classification: "actual", BasisMetricKey: "gpu_hours",
	}); err != nil {
		t.Fatal(err)
	}

	stmt, err := svc.Statement(ctx, tenant1, "", "2026-12")
	if err != nil {
		t.Fatal(err)
	}
	// 101 split 3:1 -> branch1 76, branch2 25; the unused 500 pool stays unallocated.
	if stmt.TotalMinor != 601 || stmt.EstimatedMinor != 101 || stmt.ActualMinor != 500 {
		t.Fatalf("tenant statement got total=%d actual=%d estimated=%d", stmt.TotalMinor, stmt.ActualMinor, stmt.EstimatedMinor)
	}
	if stmt.UnallocatedMinor != 500 {
		t.Fatalf("unallocated got %d, want 500", stmt.UnallocatedMinor)
	}
	var gotB1, gotB2, gotUnallocated int64
	var sum int64
	for _, line := range stmt.Lines {
		sum += line.AmountMinor
		switch {
		case line.Source == "unallocated":
			gotUnallocated += line.AmountMinor
		case line.Source == "shared_allocation" && line.BranchID == branch1:
			gotB1 += line.AmountMinor
		case line.Source == "shared_allocation" && line.BranchID == branch2:
			gotB2 += line.AmountMinor
		}
	}
	if gotB1 != 76 || gotB2 != 25 || gotUnallocated != 500 || sum != stmt.TotalMinor {
		t.Fatalf("allocation got b1=%d b2=%d unallocated=%d sum=%d total=%d", gotB1, gotB2, gotUnallocated, sum, stmt.TotalMinor)
	}

	branchStmt, err := svc.Statement(ctx, tenant1, branch1, "2026-12")
	if err != nil {
		t.Fatal(err)
	}
	if branchStmt.TotalMinor != 76 || branchStmt.UnallocatedMinor != 500 {
		t.Fatalf("branch statement got total=%d unallocated=%d", branchStmt.TotalMinor, branchStmt.UnallocatedMinor)
	}
	for _, line := range branchStmt.Lines {
		if line.Source == "unallocated" {
			t.Fatalf("branch statement must not add tenant unallocated amount to its total: %+v", line)
		}
	}
}

func TestBudgetsAlertsAutoThrottleAndVersionConflict(t *testing.T) {
	ctx := context.Background()
	svc, _, sink := newTestService(t)
	if _, _, err := svc.RecordMeter(ctx, "operator-1",
		meterInput(opPrefix+"4001", "sms", "sms-a", "sms_sent", 10, 250, "actual", branch1, "2026-12")); err != nil {
		t.Fatal(err)
	}
	enabled := true
	budget, replayed, err := svc.SaveBudget(ctx, "operator-1", BudgetInput{
		OperationID: opPrefix + "5001", TenantID: tenant1, Month: "2026-12",
		Reason: "December guardrail", ExpectedVersion: 0, SoftWarningMinor: 1000, HardCapMinor: 2000,
		AutoThrottle: true, ThrottleChannels: []string{"whatsapp", "sms", "sms"},
		Currency: "PKR", Enabled: &enabled,
	})
	if err != nil || replayed || budget.Version != 1 {
		t.Fatalf("save budget got %+v replayed=%v err=%v", budget, replayed, err)
	}
	if strings.Join(budget.ThrottleChannels, ",") != "sms,whatsapp" {
		t.Fatalf("channels not normalized: %v", budget.ThrottleChannels)
	}
	if len(sink.events) != 2 || sink.events[1].Action != "platform.cost.budget.set" {
		t.Fatalf("budget audit missing: %+v", sink.events)
	}

	views, err := svc.ListBudgets(ctx, tenant1, "", "2026-12")
	if err != nil || len(views) != 1 {
		t.Fatalf("list budgets got %+v err=%v", views, err)
	}
	view := views[0]
	if view.SpentMinor != 2500 || view.Level != "hard" || !view.ThrottleActive ||
		strings.Join(view.ThrottledChannels, ",") != "sms,whatsapp" {
		t.Fatalf("budget view got %+v", view)
	}
	levels := map[string]bool{}
	for _, alert := range view.Alerts {
		levels[alert.Level] = true
	}
	if !levels["soft"] || !levels["hard"] {
		t.Fatalf("want soft and hard alerts, got %+v", view.Alerts)
	}

	allowed, reason, err := svc.AllowChannel(ctx, tenant1, branch1, "sms", "2026-12")
	if err != nil || allowed || reason != "hard_cap" {
		t.Fatalf("sms should be throttled: allowed=%v reason=%q err=%v", allowed, reason, err)
	}
	if allowed, _, err := svc.AllowChannel(ctx, tenant1, branch1, "email", "2026-12"); err != nil || !allowed {
		t.Fatalf("email is not throttled: allowed=%v err=%v", allowed, err)
	}
	// A branch budget overrides the tenant budget for that branch.
	if _, _, err := svc.SaveBudget(ctx, "operator-1", BudgetInput{
		OperationID: opPrefix + "5002", TenantID: tenant1, BranchID: branch1, Month: "2026-12",
		Reason: "Branch allowance", ExpectedVersion: 0, SoftWarningMinor: 5000, HardCapMinor: 6000,
		AutoThrottle: true, ThrottleChannels: []string{"sms"}, Currency: "PKR",
	}); err != nil {
		t.Fatal(err)
	}
	if allowed, reason, err := svc.AllowChannel(ctx, tenant1, branch1, "sms", "2026-12"); err != nil || !allowed || reason != "" {
		t.Fatalf("branch budget should allow sms: allowed=%v reason=%q err=%v", allowed, reason, err)
	}

	// Replaying the same operation returns the previous budget without a new audit.
	replay, replayed, err := svc.SaveBudget(ctx, "operator-1", BudgetInput{
		OperationID: opPrefix + "5001", TenantID: tenant1, Month: "2026-12",
		Reason: "December guardrail", ExpectedVersion: 0, SoftWarningMinor: 1000, HardCapMinor: 2000,
		AutoThrottle: true, ThrottleChannels: []string{"sms"}, Currency: "PKR",
	})
	if err != nil || !replayed || replay.Version != 1 {
		t.Fatalf("budget replay got %+v replayed=%v err=%v", replay, replayed, err)
	}
	// A stale version is a conflict, not a silent overwrite.
	if _, _, err := svc.SaveBudget(ctx, "operator-1", BudgetInput{
		OperationID: opPrefix + "5003", TenantID: tenant1, Month: "2026-12",
		Reason: "Stale change", ExpectedVersion: 0, SoftWarningMinor: 1500, HardCapMinor: 2500,
		Currency: "PKR",
	}); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale budget write should conflict, got %v", err)
	}
}

func TestValidationAndScopeIsolation(t *testing.T) {
	ctx := context.Background()
	svc, _, _ := newTestService(t)
	if _, _, err := svc.RecordMeter(ctx, "operator-1",
		meterInput(opPrefix+"6001", "not-a-category", "p", "m", 1, 100, "actual", branch1, "2026-12")); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown category should be invalid, got %v", err)
	}
	badMonth := meterInput(opPrefix+"6002", "sms", "p", "m", 1, 100, "actual", branch1, "2026-13")
	if _, _, err := svc.RecordMeter(ctx, "operator-1", badMonth); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad month should be invalid, got %v", err)
	}
	if _, _, err := svc.RecordMeter(ctx, "operator-1",
		meterInput(opPrefix+"6003", "sms", "p", "m", 1, 100, "actual", branch3, "2026-12")); !errors.Is(err, ErrNotFound) {
		t.Fatalf("cross-tenant branch should not resolve, got %v", err)
	}
	if _, _, err := svc.SaveBudget(ctx, "operator-1", BudgetInput{
		OperationID: opPrefix + "6004", TenantID: tenant1, Month: "2026-12", Reason: "r",
		SoftWarningMinor: 3000, HardCapMinor: 2000,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("soft above hard should be invalid, got %v", err)
	}
	if _, _, err := svc.SaveBudget(ctx, "operator-1", BudgetInput{
		OperationID: opPrefix + "6005", TenantID: tenant1, Month: "2026-12", Reason: "budget cap",
		SoftWarningMinor: 100, HardCapMinor: 200, ThrottleChannels: []string{"pigeon"},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown throttle channel should be invalid, got %v", err)
	}
	if _, _, err := svc.AllowChannel(ctx, tenant1, branch1, "pigeon", "2026-12"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown channel check should be invalid, got %v", err)
	}
	if _, _, err := svc.SaveBudget(ctx, "operator-1", BudgetInput{
		OperationID: opPrefix + "6006", TenantID: tenant2, BranchID: branch1, Month: "2026-12",
		Reason: "wrong branch", SoftWarningMinor: 100, HardCapMinor: 200,
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("branch from another tenant should not resolve, got %v", err)
	}
}

func TestAllocatePoolLargestRemainder(t *testing.T) {
	alloc, unallocated := allocatePool(100, map[string]float64{"b": 1, "c": 1, "a": 1})
	if alloc["a"] != 34 || alloc["b"] != 33 || alloc["c"] != 33 || unallocated != 0 {
		t.Fatalf("rounding got %+v unallocated=%d", alloc, unallocated)
	}
	if alloc, unallocated := allocatePool(500, map[string]float64{}); len(alloc) != 0 || unallocated != 500 {
		t.Fatalf("empty usage should be fully unallocated, got %+v %d", alloc, unallocated)
	}
}
