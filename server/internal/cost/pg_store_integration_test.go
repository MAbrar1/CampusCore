//go:build integration

package cost

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/audit"
	"campuscore/server/internal/testsupport"
)

func seedCostBranch(t *testing.T, db *sql.DB, operator, tenant string) string {
	t.Helper()
	var operatorID string
	if err := db.QueryRow(`SELECT id::text FROM platform.platform_users WHERE subject_id = $1`, operator).Scan(&operatorID); err != nil {
		t.Fatalf("operator id: %v", err)
	}
	branch := testsupport.UUID()
	if _, err := db.Exec(`
		INSERT INTO platform.tenant_branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status, assigned_by)
		VALUES ($1::uuid, $2::uuid, $3, 'Cost Campus', 'Asia/Karachi', 'active', $4::uuid)`,
		branch, tenant, "cost"+branch[:7], operatorID); err != nil {
		t.Fatalf("seed cost branch: %v", err)
	}
	return branch
}

func TestPostgresCostStoreStatementBudgetReplayAndIsolation(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	operator := testsupport.SeedOperator(t, owner)
	tenant := testsupport.SeedTenant(t, owner, operator)
	branch := seedCostBranch(t, owner, operator, tenant)
	otherBranch := seedCostBranch(t, owner, operator, tenant)

	store, err := NewPostgresStore(rawURL)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	auditor, err := audit.NewPostgres(rawURL, "platform")
	if err != nil {
		t.Fatalf("audit: %v", err)
	}
	defer auditor.Close()
	now := time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)
	svc, err := NewService(store, auditor)
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	svc.Now = func() time.Time { return now }
	ctx := context.Background()

	meter := func(op, category, provider, metric, unit, branchID string, qty float64, rate int64, class, allocation string) MeterInput {
		return MeterInput{
			OperationID: op, TenantID: tenant, BranchID: branchID, Month: "2026-12",
			Category: category, Provider: provider, MetricKey: metric, Quantity: qty,
			Unit: unit, UnitRateMinor: rate, Currency: "PKR", NativeCurrency: "PKR",
			ExchangeRate: 1, Classification: class, AllocationMethod: allocation,
			OccurredAt: "2026-12-10T08:00:00Z",
		}
	}
	first, replayed, err := svc.RecordMeter(ctx, operator,
		meter("pg-cost-meter-1", "sms", "sms-a", "sms_sent", "sms", branch, 10, 250, "actual", "direct"))
	if err != nil || replayed || first.ID == "" {
		t.Fatalf("record meter: %+v replayed=%v err=%v", first, replayed, err)
	}
	if _, _, err := svc.RecordMeter(ctx, operator,
		meter("pg-cost-meter-2", "ai_ocr", "ocr-a", "pages", "pages", branch, 3, 150, "estimated", "direct")); err != nil {
		t.Fatalf("record estimated meter: %v", err)
	}
	for i, b := range []struct {
		id  string
		qty float64
	}{{branch, 3}, {otherBranch, 1}} {
		if _, _, err := svc.RecordMeter(ctx, operator,
			meter("pg-cost-net-"+string(rune('1'+i)), "network", "net-a", "requests", "requests", b.id, b.qty, 0, "actual", "usage_share")); err != nil {
			t.Fatalf("record usage meter: %v", err)
		}
	}
	pool, replayed, err := svc.CreatePool(ctx, operator, PoolInput{
		OperationID: "pg-cost-pool-1", TenantID: tenant, Month: "2026-12",
		Category: "cloud_compute_database", Provider: "cloud-a", Description: "Shared database pool",
		TotalMinor: 101, Currency: "PKR", Classification: "estimated", BasisMetricKey: "requests",
	})
	if err != nil || replayed || pool.ID == "" {
		t.Fatalf("create pool: %+v replayed=%v err=%v", pool, replayed, err)
	}
	if _, _, err := svc.CreatePool(ctx, operator, PoolInput{
		OperationID: "pg-cost-pool-2", TenantID: tenant, Month: "2026-12",
		Category: "cloud_compute_database", Provider: "cloud-a", Description: "Unused GPU pool",
		TotalMinor: 500, Currency: "PKR", Classification: "actual", BasisMetricKey: "gpu_hours",
	}); err != nil {
		t.Fatalf("create unallocated pool: %v", err)
	}
	count, err := svc.SaveActiveStudents(ctx, operator, ActiveStudentsInput{
		OperationID: "pg-cost-students-1", TenantID: tenant, BranchID: branch, Month: "2026-12",
		Reason: "Monthly active count", ActiveStudents: 100,
	})
	if err != nil || count.ID == "" {
		t.Fatalf("save active students: %+v %v", count, err)
	}
	count, err = svc.SaveActiveStudents(ctx, operator, ActiveStudentsInput{
		OperationID: "pg-cost-students-2", TenantID: tenant, BranchID: branch, Month: "2026-12",
		Reason: "Corrected active count", ActiveStudents: 120,
	})
	if err != nil || count.ActiveStudents != 120 {
		t.Fatalf("update active students: %+v %v", count, err)
	}

	budget, replayed, err := svc.SaveBudget(ctx, operator, BudgetInput{
		OperationID: "pg-cost-budget-1", TenantID: tenant, Month: "2026-12",
		Reason: "December guardrail", ExpectedVersion: 0, SoftWarningMinor: 1000, HardCapMinor: 3000,
		AutoThrottle: true, ThrottleChannels: []string{"whatsapp", "sms"}, Currency: "PKR",
	})
	if err != nil || replayed || budget.Version != 1 {
		t.Fatalf("save budget: %+v replayed=%v err=%v", budget, replayed, err)
	}
	if replay, replayed, err := svc.RecordMeter(ctx, operator,
		meter("pg-cost-meter-1", "sms", "sms-a", "sms_sent", "sms", branch, 10, 250, "actual", "direct")); err != nil ||
		!replayed || replay.ID != first.ID {
		t.Fatalf("meter replay: %+v replayed=%v err=%v", replay, replayed, err)
	}
	if replay, replayed, err := svc.SaveBudget(ctx, operator, BudgetInput{
		OperationID: "pg-cost-budget-1", TenantID: tenant, Month: "2026-12",
		Reason: "December guardrail", ExpectedVersion: 0, SoftWarningMinor: 1000, HardCapMinor: 3000,
		AutoThrottle: true, ThrottleChannels: []string{"whatsapp", "sms"}, Currency: "PKR",
	}); err != nil || !replayed || replay.ID != budget.ID || replay.Version != 1 {
		t.Fatalf("budget replay: %+v replayed=%v err=%v", replay, replayed, err)
	}
	if _, _, err := svc.SaveBudget(ctx, operator, BudgetInput{
		OperationID: "pg-cost-budget-stale", TenantID: tenant, Month: "2026-12",
		Reason: "Stale edit", ExpectedVersion: 0, SoftWarningMinor: 1000, HardCapMinor: 3000,
		Currency: "PKR",
	}); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale budget write: got %v, want ErrConflict", err)
	}

	reloaded, err := NewPostgresStore(rawURL)
	if err != nil {
		t.Fatalf("reload store: %v", err)
	}
	defer reloaded.Close()
	fresh, err := NewService(reloaded, auditor)
	if err != nil {
		t.Fatalf("reload service: %v", err)
	}
	stmt, err := fresh.Statement(ctx, tenant, "", "2026-12")
	if err != nil {
		t.Fatalf("statement: %v", err)
	}
	if stmt.TotalMinor != 3551 || stmt.ActualMinor != 3000 || stmt.EstimatedMinor != 551 ||
		stmt.UnallocatedMinor != 500 || stmt.ActiveStudents != 120 || stmt.MeteredEventCount != 4 ||
		stmt.CostPerActiveStudentMinor == nil || *stmt.CostPerActiveStudentMinor != 30 {
		t.Fatalf("unexpected statement totals: %+v", stmt)
	}
	var sum, allocated, unallocated int64
	for _, line := range stmt.Lines {
		sum += line.AmountMinor
		switch line.Source {
		case "unallocated":
			unallocated += line.AmountMinor
		case "shared_allocation":
			if line.BranchID == branch {
				allocated += line.AmountMinor
			}
		}
	}
	if sum != stmt.TotalMinor || allocated != 76 || unallocated != 500 {
		t.Fatalf("statement lines sum=%d total=%d allocated=%d unallocated=%d", sum, stmt.TotalMinor, allocated, unallocated)
	}
	budgets, err := fresh.ListBudgets(ctx, tenant, "", "2026-12")
	if err != nil || len(budgets) != 1 {
		t.Fatalf("list budgets: %+v %v", budgets, err)
	}
	view := budgets[0]
	if view.SpentMinor != 3551 || view.Level != "hard" || !view.ThrottleActive ||
		len(view.Alerts) != 2 || len(view.ThrottledChannels) != 2 {
		t.Fatalf("budget view: %+v", view)
	}
	if allowed, reason, err := fresh.AllowChannel(ctx, tenant, branch, "sms", "2026-12"); err != nil || allowed || reason != "hard_cap" {
		t.Fatalf("sms throttle: allowed=%v reason=%q err=%v", allowed, reason, err)
	}
	if allowed, _, err := fresh.AllowChannel(ctx, tenant, branch, "email", "2026-12"); err != nil || !allowed {
		t.Fatalf("email should be allowed: %v %v", allowed, err)
	}

	// A tenant runtime connection must not reach platform cost rows.
	runtimeStore, err := NewPostgresStore(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("runtime store: %v", err)
	}
	defer runtimeStore.Close()
	if _, err := runtimeStore.Targets(ctx); err == nil {
		t.Fatal("tenant runtime role must not read platform cost targets")
	}
	if _, err := owner.Exec(`UPDATE platform.cost_meter_events SET amount_minor=1 WHERE tenant_id=$1::uuid`, tenant); err == nil {
		t.Fatal("append-only cost meter update must be refused")
	}
	if _, err := owner.Exec(`DELETE FROM platform.cost_meter_events WHERE tenant_id=$1::uuid`, tenant); err == nil {
		t.Fatal("append-only cost meter delete must be refused")
	}
}
