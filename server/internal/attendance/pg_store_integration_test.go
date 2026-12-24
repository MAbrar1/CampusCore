//go:build integration

package attendance

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedAttendanceBranch(t *testing.T, db *sql.DB, tenant string) (branch, classGroup, studentOne, studentTwo string) {
	t.Helper()
	ctx := context.Background()
	branch = testsupport.UUID()
	classGroup = testsupport.UUID()
	studentOne = testsupport.UUID()
	studentTwo = testsupport.UUID()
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
		VALUES ($1::uuid, $2::uuid, $3, 'Attendance Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "att-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.class_groups
		  (id, tenant_id, branch_id, academic_year, grade_label, section_label, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, '2026-2027', 'Grade 5', 'A', 'active')`,
		classGroup, tenant, branch); err != nil {
		t.Fatalf("seed class group: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'att-adm-1', 'Attendance One', 'active'),
		       ($4::uuid, $2::uuid, $3::uuid, 'att-adm-2', 'Attendance Two', 'active')`,
		studentOne, tenant, branch, studentTwo); err != nil {
		t.Fatalf("seed students: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.enrolments
		  (tenant_id, branch_id, student_id, class_group_id, roll_number, starts_on)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, '1', '2026-09-01'),
		       ($1::uuid, $2::uuid, $5::uuid, $4::uuid, '2', '2026-09-01')`,
		tenant, branch, studentOne, classGroup, studentTwo); err != nil {
		t.Fatalf("seed enrolments: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch, classGroup, studentOne, studentTwo
}

func TestPostgresAttendanceTwoDeviceRegisterRetryAndAlertOnce(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch, classGroup, studentOne, studentTwo := seedAttendanceBranch(t, owner, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2026, 12, 15, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()
	teacherOne, teacherTwo := testsupport.UUID(), testsupport.UUID()
	opOne, opTwo, opThree, opFour := testsupport.UUID(), testsupport.UUID(), testsupport.UUID(), testsupport.UUID()

	mark := func(student, status, actor, operation string, at time.Time) MarkResult {
		t.Helper()
		result, err := svc.Mark(ctx, tenant, MarkInput{
			BranchID: branch, ClassGroupID: classGroup, SessionDate: "2026-12-15",
			SessionCode: "morning", StudentID: student, Status: status,
			ActorUserID: actor, Source: SourceManual, EventAt: at, OperationID: operation,
		})
		if err != nil {
			t.Fatalf("mark %s %s: %v", student, status, err)
		}
		return result
	}

	// The class roster returns the active enrolled students in roll order.
	roster, err := svc.Roster(ctx, tenant, branch, classGroup, "2026-12-15")
	if err != nil {
		t.Fatalf("roster: %v", err)
	}
	if len(roster.Items) != 2 || roster.Items[0].StudentID != studentOne || roster.Items[1].StudentID != studentTwo {
		t.Fatalf("roster items = %+v", roster.Items)
	}
	if roster.Items[0].RollNumber != "1" || roster.Items[0].LegalName != "Attendance One" {
		t.Fatalf("roster first item = %+v", roster.Items[0])
	}
	before, err := svc.Roster(ctx, tenant, branch, classGroup, "2026-08-01")
	if err != nil || len(before.Items) != 0 {
		t.Fatalf("roster before enrolment = %+v err %v", before, err)
	}

	// Device one marks the student absent. The first absence alerts once.
	first := mark(studentOne, StatusAbsent, teacherOne, opOne, now)
	if !first.Created || !first.AlertSent || first.Event.ID == "" || first.Session.ID == "" {
		t.Fatalf("first mark = %+v", first)
	}
	// Idempotent retry returns the stored event and sends no second alert.
	retry := mark(studentOne, StatusAbsent, teacherOne, opOne, now)
	if retry.Created || retry.AlertSent || retry.Event.ID != first.Event.ID {
		t.Fatalf("retry = %+v", retry)
	}

	// Device two marks the same student present later. Both events stay.
	second := mark(studentOne, StatusPresent, teacherTwo, opTwo, now.Add(30*time.Second))
	if !second.Created || second.AlertSent || second.Event.SessionID != first.Session.ID {
		t.Fatalf("second mark = %+v", second)
	}

	// A second absent student alerts once; a second absence for the same
	// student on the same day sends no second alert.
	third := mark(studentTwo, StatusAbsent, teacherOne, opThree, now.Add(time.Minute))
	if !third.Created || !third.AlertSent {
		t.Fatalf("third mark = %+v", third)
	}
	fourth := mark(studentTwo, StatusAbsent, teacherTwo, opFour, now.Add(2*time.Minute))
	if !fourth.Created || fourth.AlertSent {
		t.Fatalf("fourth mark = %+v", fourth)
	}

	// Reusing an operation id with different data is a conflict.
	_, err = svc.Mark(ctx, tenant, MarkInput{
		BranchID: branch, ClassGroupID: classGroup, SessionDate: "2026-12-15",
		SessionCode: "morning", StudentID: studentOne, Status: StatusPresent,
		ActorUserID: teacherOne, Source: SourceManual, EventAt: now, OperationID: opOne,
	})
	if !errors.Is(err, ErrConflict) {
		t.Fatalf("operation reuse = %v, want ErrConflict", err)
	}

	// The register derives the latest result and keeps every earlier event.
	register, err := svc.Register(ctx, tenant, branch, first.Session.ID)
	if err != nil {
		t.Fatalf("register: %v", err)
	}
	if len(register.Rows) != 2 {
		t.Fatalf("register rows = %d, want 2", len(register.Rows))
	}
	byStudent := map[string]RegisterRow{}
	for _, row := range register.Rows {
		byStudent[row.StudentID] = row
	}
	one, ok := byStudent[studentOne]
	if !ok || one.Status != StatusPresent || one.ActorUserID != teacherTwo {
		t.Fatalf("student one row = %+v", one)
	}
	if len(one.History) != 2 || one.History[0].Status != StatusPresent || one.History[1].Status != StatusAbsent {
		t.Fatalf("student one history = %+v", one.History)
	}
	two, ok := byStudent[studentTwo]
	if !ok || two.Status != StatusAbsent || len(two.History) != 2 {
		t.Fatalf("student two row = %+v", two)
	}

	// A new store (restart) returns the same event for the same retry.
	reopened, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	defer reopened.Close()
	restarted := &Service{Store: reopened, Now: svc.Now}
	again, err := restarted.Mark(ctx, tenant, MarkInput{
		BranchID: branch, ClassGroupID: classGroup, SessionDate: "2026-12-15",
		SessionCode: "morning", StudentID: studentOne, Status: StatusAbsent,
		ActorUserID: teacherOne, Source: SourceManual, EventAt: now, OperationID: opOne,
	})
	if err != nil {
		t.Fatalf("restarted retry: %v", err)
	}
	if again.Created || again.AlertSent || again.Event.ID != first.Event.ID {
		t.Fatalf("restarted retry = %+v", again)
	}

	var count int
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.attendance_events
		WHERE tenant_id = $1::uuid AND session_id = $2::uuid`,
		tenant, first.Session.ID).Scan(&count); err != nil {
		t.Fatalf("count events: %v", err)
	}
	if count != 4 {
		t.Fatalf("stored events = %d, want 4", count)
	}

	// Events are append-only: the database refuses update and delete.
	updateTx, err := owner.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin update: %v", err)
	}
	if err := setTenantContext(ctx, updateTx, tenant, branch); err != nil {
		t.Fatalf("update context: %v", err)
	}
	if _, err := updateTx.ExecContext(ctx, `
		UPDATE school.attendance_events SET status = 'present'
		WHERE tenant_id = $1::uuid AND id = $2::uuid`,
		tenant, first.Event.ID); err == nil {
		t.Fatal("an attendance event was updated")
	}
	_ = updateTx.Rollback()

	deleteTx, err := owner.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin delete: %v", err)
	}
	if err := setTenantContext(ctx, deleteTx, tenant, branch); err != nil {
		t.Fatalf("delete context: %v", err)
	}
	if _, err := deleteTx.ExecContext(ctx, `
		DELETE FROM school.attendance_events
		WHERE tenant_id = $1::uuid AND id = $2::uuid`,
		tenant, first.Event.ID); err == nil {
		t.Fatal("an attendance event was deleted")
	}
	_ = deleteTx.Rollback()
}
