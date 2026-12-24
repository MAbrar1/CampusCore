//go:build integration

package workload

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedWorkloadBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Workload Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "w-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresWorkloadPersistenceAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedWorkloadBranch(t, owner, tenant)
	otherBranch := seedWorkloadBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	for _, slot := range []SlotInput{
		{OperationID: "pg-slot-1", StaffID: "t-1", Subject: "math", Day: DayMon, Period: 1},
		{OperationID: "pg-slot-2", StaffID: "t-2", Subject: "math", Day: DayMon, Period: 2},
	} {
		slot.BranchID = branch
		if _, err := svc.AddSlot(ctx, tenant, branch, "hr-1", slot); err != nil {
			t.Fatalf("slot: %v", err)
		}
	}
	sub, err := svc.CreateSubstitution(ctx, tenant, branch, "hr-1", SubstitutionInput{
		OperationID: "pg-sub", AbsentStaffID: "t-1", Date: "2027-03-15", Day: DayMon, Period: 1,
		Subject: "math", Reason: "Leave",
	})
	if err != nil || sub.SuggestedStaffID != "t-2" {
		t.Fatalf("substitution = %+v err=%v", sub, err)
	}
	duty, err := svc.AddDuty(ctx, tenant, branch, "hr-1", DutyInput{
		OperationID: "pg-duty", StaffID: "t-1", Kind: KindExam, Date: "2027-03-15",
	})
	if err != nil {
		t.Fatalf("duty: %v", err)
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
	if len(view.Slots) != 2 || len(view.Substitutions) != 1 || len(view.Duties) != 1 || len(view.Alerts) != 1 {
		t.Fatalf("persisted view = %+v", view)
	}
	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "hr-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Slots) != 0 || len(other.Duties) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherDuty, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherDuty.Duties) != 0 {
		t.Fatalf("other tenant = %+v err=%v", otherDuty, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.workload_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.workload_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.workload_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
	_ = duty
}
