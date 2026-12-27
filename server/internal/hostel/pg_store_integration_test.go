//go:build integration

package hostel

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedHostelBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Hostel Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "h"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresHostelPersistenceReplayRLSAndHashedCodes(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedHostelBranch(t, owner, tenant)
	otherBranch := seedHostelBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 5, 12, 21, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	room, err := svc.SaveRoom(ctx, tenant, branch, "warden-1", RoomInput{
		OperationID: "pg-room", Name: "PG Hostel Hall", Capacity: 2, Warden: "Mr Tariq", Wing: "East",
	})
	if err != nil {
		t.Fatalf("room: %v", err)
	}
	resident, err := svc.AllocateResident(ctx, tenant, branch, "warden-1", ResidentInput{
		OperationID: "pg-res", StudentID: "student-pg", StudentReference: "CC-PG1", RoomID: room.ID,
		BedCode: "A", GuardianRef: "guardian-pg",
	})
	if err != nil {
		t.Fatalf("resident: %v", err)
	}
	pass, err := svc.RequestPass(ctx, tenant, branch, "warden-1", PassInput{
		OperationID: "pg-pass", Type: PassTypeLeave, ResidentID: resident.ID,
		FromDate: "2027-05-14", ToDate: "2027-05-15", Reason: "Weekend at home",
	})
	if err != nil || len(pass.Code) != 6 {
		t.Fatalf("pass = %+v err=%v", pass, err)
	}
	if _, err := svc.ApprovePass(ctx, tenant, branch, "guardian-pg", pass.ID, PassActionInput{OperationID: "pg-approve"}); err != nil {
		t.Fatalf("approve: %v", err)
	}

	// Restart the store: persisted data, code hashes and replay must survive.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	svc2 := &Service{Store: restarted, Now: func() time.Time { return now }}
	exited, err := svc2.ExitPass(ctx, tenant, branch, "warden-1", pass.ID, PassActionInput{OperationID: "pg-exit"})
	if err != nil || exited.Status != LeaveCheckedOut {
		t.Fatalf("exit after restart = %+v err=%v", exited, err)
	}
	replayed, err := svc2.ExitPass(ctx, tenant, branch, "warden-1", pass.ID, PassActionInput{OperationID: "pg-exit"})
	if err != nil || replayed.ID != pass.ID {
		t.Fatalf("exit replay = %+v err=%v", replayed, err)
	}
	// Visitor OTP works after restart, proving the hash was persisted, and the
	// plaintext is never in the persisted document or the overview.
	visitor, err := svc2.RequestPass(ctx, tenant, branch, "warden-1", PassInput{
		OperationID: "pg-visitor", Type: PassTypeVisitor, ResidentID: resident.ID,
		FromDate: "2027-05-13", VisitorName: "Mr Ahmed", Purpose: "Family visit",
	})
	if err != nil {
		t.Fatalf("visitor: %v", err)
	}
	restarted2, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart 2: %v", err)
	}
	defer restarted2.Close()
	svc3 := &Service{Store: restarted2, Now: func() time.Time { return now }}
	checked, err := svc3.VisitorCheckIn(ctx, tenant, branch, "warden-1", visitor.ID, PassActionInput{
		OperationID: "pg-vin", Code: visitor.Code,
	})
	if err != nil || checked.Status != VisitorCheckedIn {
		t.Fatalf("visitor check in after restart = %+v err=%v", checked, err)
	}
	view, err := svc3.Overview(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Rooms) != 1 || len(view.Residents) != 1 || len(view.Passes) != 2 ||
		len(view.Movements) != 3 || view.AuditCount == 0 {
		t.Fatalf("persisted view = %+v", view)
	}
	for _, p := range view.Passes {
		if p.CodeHash != "" || p.Code != "" {
			t.Fatalf("overview leaked code material: %+v", p)
		}
	}
	raw, err := restarted2.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	for _, p := range raw.Passes {
		if p.CodeHash == "" {
			t.Fatalf("stored pass lost hash: %+v", p)
		}
	}

	// Optimistic version conflict and tenant/branch isolation.
	if _, err := restarted2.Save(ctx, tenant, branch, "warden-1", raw.Version-1, raw); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted2.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Rooms) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted2.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Rooms) != 0 {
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
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.hostel_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true), set_config('app.tenant_admin', 'false', true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.hostel_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, otherBranch); err != nil {
		t.Fatalf("branch context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.hostel_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-branch visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.hostel_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM school.hostel_state`); err == nil {
		t.Fatalf("runtime delete succeeded")
	}
}
