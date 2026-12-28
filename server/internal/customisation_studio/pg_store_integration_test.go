//go:build integration

package customisationstudio

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedSetupBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Setup Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "s"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresSetupReadinessPersistenceReplayRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedSetupBranch(t, owner, tenant)
	otherBranch := seedSetupBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 6, 1, 9, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	if _, err := svc.SaveStep(ctx, tenant, branch, "admin-1", StepInput{
		OperationID: "pg-classes-early", Step: StepClasses, Status: StatusDone,
	}); !isRule(err, "dependency_incomplete") {
		t.Fatalf("early classes error = %v, want dependency_incomplete", err)
	}
	campus, err := svc.SaveStep(ctx, tenant, branch, "admin-1", StepInput{
		OperationID: "pg-campus", Step: StepCampus, Status: StatusDone, Note: "Main campus",
	})
	if err != nil || campus.Status != StatusDone {
		t.Fatalf("campus = %+v err=%v", campus, err)
	}
	for _, step := range StepKinds {
		if step == StepCampus {
			continue
		}
		if _, err := svc.SaveStep(ctx, tenant, branch, "admin-1", StepInput{
			OperationID: "pg-skip-" + step, Step: step, Status: StatusSkipped,
		}); err != nil {
			t.Fatalf("skip %s: %v", step, err)
		}
	}

	configIn := testConfigInput("pg-config")
	configSaved, err := svc.SaveConfig(ctx, tenant, branch, "admin-1", configIn)
	if err != nil || configSaved.Numbering[1].Example != "RCP-0042/2027" || configSaved.LateFee.AmountMinor != 25000 {
		t.Fatalf("config = %+v err=%v", configSaved, err)
	}

	// Restart the store: steps, config, audit and operation replay must survive.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	svc2 := &Service{Store: restarted, Now: func() time.Time { return now }}
	replayedCampus, err := svc2.SaveStep(ctx, tenant, branch, "admin-1", StepInput{
		OperationID: "pg-campus", Step: StepCampus, Status: StatusDone, Note: "Main campus",
	})
	if err != nil || replayedCampus != campus {
		t.Fatalf("campus replay = %+v err=%v", replayedCampus, err)
	}
	replayedConfig, err := svc2.SaveConfig(ctx, tenant, branch, "admin-1", configIn)
	if err != nil || replayedConfig.Numbering[1].Example != configSaved.Numbering[1].Example || replayedConfig.LateFee != configSaved.LateFee {
		t.Fatalf("config replay = %+v err=%v", replayedConfig, err)
	}
	meter, err := svc2.Meter(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("meter: %v", err)
	}
	if !meter.Complete || meter.Resolved != 9 || meter.ReadinessPercent != 100 || meter.AuditCount != 10 || !meter.Started {
		t.Fatalf("persisted meter = %+v", meter)
	}
	if meter.ReceiptHeader.NameLatin != "Al Noor School" || meter.ReceiptHeader.NameUrdu != "النور اسکول" ||
		meter.LateFee.AmountMinor != 25000 || meter.LateFee.Frequency != LateFeeMonthly || meter.Numbering[2].Example != "VCH-0003" {
		t.Fatalf("persisted config = %+v", meter)
	}

	// Optimistic version conflict and tenant/branch isolation.
	raw, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "admin-1", raw.Version-1, raw); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v, want ErrConflict", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Steps) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Steps) != 0 {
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
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.setup_readiness_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true), set_config('app.tenant_admin', 'false', true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.setup_readiness_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, otherBranch); err != nil {
		t.Fatalf("branch context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.setup_readiness_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-branch visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.setup_readiness_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM school.setup_readiness_state`); err == nil {
		t.Fatalf("runtime delete succeeded")
	}
}
