//go:build integration

package payroll

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedPayrollBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Payroll Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "p-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresPayrollPersistenceApprovalAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedPayrollBranch(t, owner, tenant)
	otherBranch := seedPayrollBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	rules := standardRules()
	rules.BranchID = branch
	if _, err := svc.SetRules(ctx, tenant, branch, "hr-1", rules); err != nil {
		t.Fatalf("rules: %v", err)
	}
	salary := standardSalary()
	salary.BranchID = branch
	if _, err := svc.SetSalary(ctx, tenant, branch, "hr-1", salary); err != nil {
		t.Fatalf("salary: %v", err)
	}
	run, err := svc.RunPayroll(ctx, tenant, branch, "hr-1", RunInput{OperationID: "pg-run", Period: "2027-03"})
	if err != nil {
		t.Fatalf("run: %v", err)
	}
	if _, err := svc.ApproveRun(ctx, tenant, branch, "principal-1", run.ID, ApprovalInput{OperationID: "pg-approve", Decision: "approve", SecondFactor: "123456"}); err != nil {
		t.Fatalf("approve: %v", err)
	}
	if _, err := svc.ReleaseRun(ctx, tenant, branch, "principal-1", run.ID, ReleaseInput{OperationID: "pg-release", Reason: "March payroll"}); err != nil {
		t.Fatalf("release: %v", err)
	}
	doc, err := svc.OpenPayslip(ctx, tenant, branch, "staff-1", run.ID, "staff-1", PayslipOpenInput{Language: "ur"})
	if err != nil {
		t.Fatalf("open payslip: %v", err)
	}

	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	view, err := (&Service{Store: restarted}).Overview(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("overview after restart: %v", err)
	}
	if len(view.Profiles) != 1 || len(view.Rules) != 1 || len(view.Runs) != 1 || len(view.Accesses) != 1 {
		t.Fatalf("persisted view = %+v", view)
	}
	if view.Runs[0].Status != RunReleased || view.Runs[0].ReleasedBy != "principal-1" || view.Runs[0].NetTotal != 5168350 {
		t.Fatalf("persisted run = %+v", view.Runs[0])
	}
	if view.Accesses[0].Watermark != doc.Watermark || len(view.LockedPeriods) != 1 || view.LockedPeriods[0] != "2027-03" {
		t.Fatalf("persisted access/locks = %+v", view)
	}
	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "hr-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Runs) != 0 || len(other.Profiles) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Runs) != 0 {
		t.Fatalf("other tenant = %+v err=%v", otherTenantState, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.payroll_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.payroll_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.payroll_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
}
