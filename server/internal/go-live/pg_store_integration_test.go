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

func TestPostgresGoLivePersistenceReplayRLSAndVarianceReview(t *testing.T) {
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
	setupSvc := &setup.Service{Store: setup.NewMemoryStore(), Now: func() time.Time { return now }}
	svc := &Service{Store: store, Readiness: setupSvc, Now: func() time.Time { return now }}
	ctx := context.Background()
	for _, step := range setup.StepKinds {
		if _, err := setupSvc.SaveStep(ctx, tenant, branch, "admin-1", setup.StepInput{
			OperationID: "pg-setup-" + step, Step: step, Status: setup.StatusSkipped,
		}); err != nil {
			t.Fatalf("setup step %s: %v", step, err)
		}
	}

	for _, key := range []string{GateData, GateTraining, GateHardware, GateBackups} {
		if _, err := svc.UpdateGate(ctx, tenant, branch, "onboarding-1", GateInput{
			OperationID: "pg-gate-" + key, Gate: key, Status: GateGreen,
			Owner: "Onboarding Lead", Evidence: key + " verified",
		}); err != nil {
			t.Fatalf("gate %s: %v", key, err)
		}
	}
	if _, err := svc.UpdateGate(ctx, tenant, branch, "principal-1", GateInput{
		OperationID: "pg-gate-approvals", Gate: GateApprovals, Status: GateWaived,
		Owner: "Principal", WaiverReason: "Board approval due on cut-over day",
	}); err != nil {
		t.Fatalf("waived gate: %v", err)
	}
	if _, err := svc.SignOff(ctx, tenant, branch, "principal-1", SignoffInput{
		OperationID: "pg-sign", OwnerName: "School Owner",
		RollbackPlan: "Restore Friday snapshot and reopen manual registers",
	}); err != nil {
		t.Fatalf("signoff: %v", err)
	}
	if _, err := svc.Cutover(ctx, tenant, branch, "principal-1", CutoverInput{
		OperationID: "pg-cutover", Note: "Pilot term starts Monday",
	}); err != nil {
		t.Fatalf("cutover: %v", err)
	}
	day, err := svc.RecordParallelDay(ctx, tenant, branch, "onboarding-1", ParallelDayInput{
		OperationID: "pg-day", Date: "2027-06-01", SourceLabel: "Paper register",
		Metrics: []MetricInput{
			{Key: "attendance_present", Label: "Attendance present", RegisterValue: 180, SystemValue: 178},
			{Key: "fees_collected", Label: "Fees collected (paisa)", RegisterValue: 50000, SystemValue: 50000},
		},
	})
	if err != nil {
		t.Fatalf("day: %v", err)
	}
	view, err := svc.Overview(ctx, tenant, branch)
	if err != nil || len(view.Variances) != 1 {
		t.Fatalf("overview variances = %+v err=%v", view.Variances, err)
	}
	variance := view.Variances[0]
	resolved, err := svc.ResolveVariance(ctx, tenant, branch, "principal-1", variance.ID, ResolveVarianceInput{
		OperationID: "pg-resolve", Explanation: "Two late arrivals were marked absent on paper.",
	})
	if err != nil || resolved.Status != VarianceResolved {
		t.Fatalf("resolve: %+v err=%v", resolved, err)
	}

	// Restart the store: persisted data, cut-over and variance review survive.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	svc2 := &Service{Store: restarted, Readiness: setupSvc, Now: func() time.Time { return now }}
	replayedCut, err := svc2.Cutover(ctx, tenant, branch, "principal-1", CutoverInput{
		OperationID: "pg-cutover", Note: "Pilot term starts Monday",
	})
	if err != nil || !replayedCut.Live {
		t.Fatalf("cutover replay = %+v err=%v", replayedCut, err)
	}
	replayedDay, err := svc2.RecordParallelDay(ctx, tenant, branch, "onboarding-1", ParallelDayInput{
		OperationID: "pg-day", Date: "2027-06-01", SourceLabel: "Paper register",
		Metrics: []MetricInput{
			{Key: "attendance_present", Label: "Attendance present", RegisterValue: 180, SystemValue: 178},
			{Key: "fees_collected", Label: "Fees collected (paisa)", RegisterValue: 50000, SystemValue: 50000},
		},
	})
	if err != nil || replayedDay.ID != day.ID {
		t.Fatalf("day replay = %+v err=%v", replayedDay, err)
	}
	replayedVariance, err := svc2.ResolveVariance(ctx, tenant, branch, "principal-1", variance.ID, ResolveVarianceInput{
		OperationID: "pg-resolve", Explanation: "Two late arrivals were marked absent on paper.",
	})
	if err != nil || replayedVariance.Status != VarianceResolved || replayedVariance.ResolvedAt != resolved.ResolvedAt {
		t.Fatalf("variance replay = %+v err=%v", replayedVariance, err)
	}
	// Actor-aware replay and changed payload conflict for a stored operation.
	if _, err := svc2.Cutover(ctx, tenant, branch, "principal-2", CutoverInput{
		OperationID: "pg-cutover", Note: "Pilot term starts Monday",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("actor replay = %v", err)
	}
	if _, err := svc2.Cutover(ctx, tenant, branch, "principal-1", CutoverInput{
		OperationID: "pg-cutover", Note: "Changed note",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("payload replay = %v", err)
	}
	view, err = svc2.Overview(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("overview after restart: %v", err)
	}
	if view.Status != StatusLive || !view.Cutover.Live || !view.SetupReadiness.Complete ||
		len(view.ParallelDays) != 1 || len(view.Variances) != 1 || view.OpenVariances != 0 ||
		view.AuditCount == 0 || view.Signoff.RollbackPlan == "" {
		t.Fatalf("persisted view = %+v", view)
	}
	// Optimistic version conflict and tenant/branch isolation.
	raw, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "onboarding-1", raw.Version-1, raw); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || other.Cutover.Live || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || otherTenantState.Cutover.Live || len(otherTenantState.ParallelDays) != 0 {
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
