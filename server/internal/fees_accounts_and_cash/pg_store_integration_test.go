//go:build integration

package fees_accounts_and_cash

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedDefaulterBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	branch := testsupport.UUID()
	if _, err := db.Exec(`
		INSERT INTO school.branches (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Defaulter Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "d"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	return branch
}

func seedDefaulterStudent(t *testing.T, db *sql.DB, tenant, branch, family, guardianName string, amount int64, posted time.Time) string {
	t.Helper()
	student := testsupport.UUID()
	guardian := testsupport.UUID()
	actor := testsupport.UUID()
	tx, err := db.Begin()
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.Exec(`
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, status, class_label, section_label)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Test Learner', 'active', 'Grade 5', 'A')`,
		student, tenant, branch, "ADM-"+student[:8]); err != nil {
		t.Fatalf("seed student: %v", err)
	}
	if _, err := tx.Exec(`
		INSERT INTO school.guardians (id, tenant_id, display_name)
		VALUES ($1::uuid, $2::uuid, $3)`, guardian, tenant, guardianName); err != nil {
		t.Fatalf("seed guardian: %v", err)
	}
	if _, err := tx.Exec(`
		INSERT INTO school.student_guardians (tenant_id, student_id, guardian_id, relationship_code, is_primary)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'father', true)`, tenant, student, guardian); err != nil {
		t.Fatalf("seed link: %v", err)
	}
	if _, err := tx.Exec(`
		INSERT INTO school.fee_ledger_entries
		  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency, reference,
		   idempotency_key, actor_user_id, posted_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'charge', $4, 'PKR', 'test charge',
		        $5, $6::uuid, $7)`,
		tenant, branch, student, amount, "charge/"+student, actor, posted); err != nil {
		t.Fatalf("seed charge: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return student
}

func TestPostgresDefaulterEventsReplayRLSAndAppendOnly(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedDefaulterBranch(t, owner, tenant)
	otherBranch := seedDefaulterBranch(t, owner, tenant)
	student := seedDefaulterStudent(t, owner, tenant, branch, "guardian-family", "Test Guardian", 120000,
		time.Date(2027, 5, 1, 9, 0, 0, 0, time.UTC))
	_ = seedDefaulterStudent(t, owner, tenant, otherBranch, "other-family", "Other Guardian", 90000,
		time.Date(2027, 4, 1, 9, 0, 0, 0, time.UTC))

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 5, 12, 10, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()
	actor := testsupport.UUID()

	view, err := svc.Overview(ctx, tenant, branch, now)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Families) != 1 || view.Families[0].GuardianName != "Test Guardian" ||
		view.Families[0].TotalOutstandingMinor != 120000 {
		t.Fatalf("overview = %+v", view)
	}
	if view.Families[0].Students[0].DaysOverdue != 11 {
		t.Fatalf("ageing = %+v", view.Families[0].Students[0])
	}

	ev, replayed, err := svc.RecordStage(ctx, tenant, branch, actor, StageInput{
		OperationID: "pg-reminder-1", StudentID: student, Stage: StageReminder,
	})
	if err != nil || replayed || ev.ID == "" {
		t.Fatalf("reminder = %+v replayed=%v err=%v", ev, replayed, err)
	}
	again, replayed, err := svc.RecordStage(ctx, tenant, branch, actor, StageInput{
		OperationID: "pg-reminder-1", StudentID: student, Stage: StageReminder,
	})
	if err != nil || !replayed || again.ID != ev.ID {
		t.Fatalf("replay = %+v replayed=%v err=%v", again, replayed, err)
	}

	promise, replayed, err := svc.CreatePromise(ctx, tenant, branch, actor, PromiseInput{
		OperationID: "pg-promise-1", StudentID: student, AmountMinor: 60000,
		Currency: "PKR", PromisedOn: "2027-05-20", Note: "First instalment",
	})
	if err != nil || replayed || promise.State != PromiseOpen {
		t.Fatalf("promise = %+v replayed=%v err=%v", promise, replayed, err)
	}
	kept, _, err := svc.DecidePromise(ctx, tenant, branch, actor, promise.PromiseID, PromiseDecision{
		OperationID: "pg-kept", Decision: PromiseKept, Note: "Paid",
	})
	if err != nil || kept.State != PromiseKept {
		t.Fatalf("kept = %+v err=%v", kept, err)
	}
	if _, _, err := svc.DecidePromise(ctx, tenant, branch, actor, promise.PromiseID, PromiseDecision{
		OperationID: "pg-broken", Decision: PromiseBroken, Note: "Missed",
	}); !errors.Is(err, ErrPromiseDecided) {
		t.Fatalf("second decision error = %v", err)
	}

	// A restart must show the same state from the append-only rows.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	svc2 := &Service{Store: restarted, Now: func() time.Time { return now }}
	view, err = svc2.Overview(ctx, tenant, branch, now)
	if err != nil || len(view.Families) != 1 {
		t.Fatalf("restart overview = %+v err=%v", view, err)
	}
	if view.Families[0].Students[0].CurrentStage != StageReminder {
		t.Fatalf("restart stage = %+v", view.Families[0].Students[0])
	}

	// Other branch and other tenant cannot see this branch's rows through RLS.
	otherView, err := svc2.Overview(ctx, tenant, otherBranch, now)
	if err != nil || len(otherView.Families) != 1 {
		t.Fatalf("other branch overview = %+v err=%v", otherView, err)
	}
	if len(otherView.Families[0].CallTasks) != 0 || otherView.Families[0].Students[0].CurrentStage != "" {
		t.Fatalf("other branch leaked events: %+v", otherView.Families[0])
	}
	foreign, err := svc2.Overview(ctx, otherTenant, branch, now)
	if err != nil || len(foreign.Families) != 0 {
		t.Fatalf("other tenant overview = %+v err=%v", foreign, err)
	}

	// Both tables are append-only for the runtime role.
	if _, err := owner.Exec(`UPDATE school.defaulter_stage_events SET message = 'changed' WHERE id = $1::uuid`, ev.ID); err == nil {
		t.Fatal("stage event update must be refused")
	}
	if _, err := owner.Exec(`DELETE FROM school.defaulter_stage_events WHERE id = $1::uuid`, ev.ID); err == nil {
		t.Fatal("stage event delete must be refused")
	}
	if _, err := owner.Exec(`UPDATE school.defaulter_promise_events SET kind = 'broken' WHERE promise_id = $1::uuid`, promise.PromiseID); err == nil {
		t.Fatal("promise event update must be refused")
	}

	// The audit chain recorded both material changes without the message text.
	var auditCount int
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.tenant_audit_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND action IN ('fees.defaulter.stage','fees.defaulter.promise')`, tenant, branch).Scan(&auditCount); err != nil {
		t.Fatalf("audit count: %v", err)
	}
	if auditCount < 3 {
		t.Fatalf("audit events = %d, want at least 3", auditCount)
	}
}
