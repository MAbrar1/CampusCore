//go:build integration

package golive

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	setup "campuscore/server/internal/customisation_studio"
	"campuscore/server/internal/testsupport"
)

func seedGoLiveBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Go-live Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "g"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresGoLivePersistenceReplayRLSAndApproval(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedGoLiveBranch(t, owner, tenant)
	otherBranch := seedGoLiveBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 6, 1, 9, 0, 0, 0, time.UTC)
	setupStore, err := setup.NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("setup store: %v", err)
	}
	defer setupStore.Close()
	setupSvc := &setup.Service{Store: setupStore, Now: func() time.Time { return now }}
	svc := &Service{Store: store, Readiness: setupSvc, Now: func() time.Time { return now }}
	ctx := context.Background()

	completeSetup(t, svc, tenant, branch)
	greenGates(t, svc, tenant, branch)
	if _, err := svc.SaveRollbackPlan(ctx, tenant, branch, "lead-1", RollbackPlanInput{
		OperationID: "pg-plan", Plan: "Restore the Friday backup.", Owner: "IT Lead",
	}); err != nil {
		t.Fatalf("plan: %v", err)
	}
	day, err := svc.RecordParallelDay(ctx, tenant, branch, "lead-1", ParallelDayInput{
		OperationID: "pg-day", Date: "2027-06-07", RegisterCount: 198, CampusCount: 196,
	})
	if err != nil || day.Variance != 2 {
		t.Fatalf("day = %+v err=%v", day, err)
	}
	if _, err := svc.ResolveVariance(ctx, tenant, branch, "lead-1", day.ID, VarianceInput{
		OperationID: "pg-resolve", Explanation: "Two absent learners were in the paper register.",
	}); err != nil {
		t.Fatalf("resolve: %v", err)
	}

	// Restart the store: gates, plan, day and replay must survive.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	svc2 := &Service{Store: restarted, Readiness: setupSvc, Now: func() time.Time { return now }}
	cutover, err := svc2.ApproveGoLive(ctx, tenant, branch, "owner-1", CutoverInput{OperationID: "pg-approve"})
	if err != nil || !cutover.Approved {
		t.Fatalf("approve after restart = %+v err=%v", cutover, err)
	}
	replayed, err := svc2.ApproveGoLive(ctx, tenant, branch, "owner-1", CutoverInput{OperationID: "pg-approve"})
	if err != nil || replayed != cutover {
		t.Fatalf("approve replay = %+v err=%v", replayed, err)
	}
	view, err := svc2.Overview(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if !view.Ready || !view.Cutover.Approved || view.ReadinessPercent != 100 ||
		len(view.ParallelDays) != 1 || view.AuditCount != 9 || !view.SetupReadiness.Complete {
		t.Fatalf("persisted view = %+v", view)
	}

	// Optimistic version conflict and tenant/branch isolation.
	raw, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "lead-1", raw.Version-1, raw); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Gates) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Gates) != 0 {
		t.Fatalf("other tenant = %+v err=%v", otherTenantState, err)
	}

	// Runtime role under RLS: hidden without context, visible to the branch only,
	// and delete refused.
	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.go_live_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true), set_config('app.tenant_admin', 'false', true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.go_live_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, otherBranch); err != nil {
		t.Fatalf("branch context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.go_live_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-branch visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.go_live_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM school.go_live_state`); err == nil {
		t.Fatalf("runtime delete succeeded")
	}
}
