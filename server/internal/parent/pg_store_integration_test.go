//go:build integration

package parent

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedParentBranch(t *testing.T, db *sql.DB, tenant string) (branch, guardian, childOne, childTwo string) {
	t.Helper()
	ctx := context.Background()
	branch = testsupport.UUID()
	guardian = testsupport.UUID()
	childOne = testsupport.UUID()
	childTwo = testsupport.UUID()
	classGroup := testsupport.UUID()
	actor := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Parent Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "parent-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.guardians (id, tenant_id, display_name)
		VALUES ($1::uuid, $2::uuid, 'Mr. Raza')`, guardian, tenant); err != nil {
		t.Fatalf("seed guardian: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, preferred_name, status,
		   class_label, section_label, roll_number)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'GR-2042', 'Hassan Raza', 'Hassan', 'active', '7', 'B', '1'),
		       ($4::uuid, $2::uuid, $3::uuid, 'GR-2043', 'Bilal Khan', 'Bilal', 'active', '7', 'B', '2')`,
		childOne, tenant, branch, childTwo); err != nil {
		t.Fatalf("seed students: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.student_guardians (tenant_id, student_id, guardian_id, relationship_code, is_primary)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'father', true)`,
		tenant, childOne, guardian); err != nil {
		t.Fatalf("seed link: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.fee_ledger_entries
		  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency, reference,
		   idempotency_key, actor_user_id, posted_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'charge', 1200000, 'PKR', 'Term fee',
		        $4, $5::uuid, now())`,
		tenant, branch, childOne, "fee-"+testsupport.UUID(), actor); err != nil {
		t.Fatalf("seed fee: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.class_groups (id, tenant_id, branch_id, academic_year, grade_label, section_label, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, '2026-2027', '7', 'B', 'active')`,
		classGroup, tenant, branch); err != nil {
		t.Fatalf("seed class group: %v", err)
	}
	statuses := make([]string, 0, 11)
	for i := 0; i < 11; i++ {
		statuses = append(statuses, "present")
	}
	statuses[0] = "absent"
	for i, status := range statuses {
		sessionID := testsupport.UUID()
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.attendance_sessions
			  (id, tenant_id, branch_id, class_group_id, session_date, session_code, state, created_by)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, current_date, $5, 'open', $6::uuid)`,
			sessionID, tenant, branch, classGroup, fmt.Sprintf("m-%d", i), actor); err != nil {
			t.Fatalf("seed session: %v", err)
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.attendance_events
			  (tenant_id, branch_id, session_id, student_id, status, actor_user_id, source, event_at, operation_id)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6::uuid, 'manual', now(), $7::uuid)`,
			tenant, branch, sessionID, childOne, status, actor, testsupport.UUID()); err != nil {
			t.Fatalf("seed event: %v", err)
		}
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch, guardian, childOne, childTwo
}

func TestPostgresParentActivationHomeAndRestart(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch, guardian, childOne, childTwo := seedParentBranch(t, owner, tenant)

	schoolCode := "sch-" + tenant[:8]
	code := "ACT-123456"
	pin := "1234"
	if _, err := owner.Exec(`
		INSERT INTO school.parent_activation_codes
		  (tenant_id, branch_id, guardian_id, school_code, code_sha256, pin_sha256, expires_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, now() + interval '1 day')`,
		tenant, branch, guardian, schoolCode, HashSecret(code), HashSecret(pin)); err != nil {
		t.Fatalf("seed activation: %v", err)
	}

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Now().UTC()
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	session, err := svc.Activate(ctx, ActivateInput{SchoolCode: schoolCode, ActivationCode: code, PIN: pin})
	if err != nil {
		t.Fatalf("activate: %v", err)
	}
	if session.Token == "" || session.GuardianID != guardian || session.GuardianName != "Mr. Raza" {
		t.Fatalf("session = %+v", session)
	}
	if len(session.Children) != 1 || session.Children[0].ID != childOne {
		t.Fatalf("children = %+v", session.Children)
	}

	// A used activation code cannot be used a second time.
	if _, err := svc.Activate(ctx, ActivateInput{SchoolCode: schoolCode, ActivationCode: code, PIN: pin}); !errors.Is(err, ErrActivation) {
		t.Fatalf("second activate err = %v, want ErrActivation", err)
	}
	// A wrong PIN is refused.
	if _, err := svc.Activate(ctx, ActivateInput{SchoolCode: schoolCode, ActivationCode: code, PIN: "9999"}); !errors.Is(err, ErrActivation) {
		t.Fatalf("wrong pin err = %v, want ErrActivation", err)
	}

	home, err := svc.Home(ctx, session.Token, guardian, childOne)
	if err != nil {
		t.Fatalf("home: %v", err)
	}
	if len(home.FeeItems) != 1 || home.FeeItems[0].AmountMinor != 1200000 || home.FeeItems[0].Currency != "PKR" {
		t.Fatalf("fee items = %+v", home.FeeItems)
	}
	if home.Attendance.Percent != 91 || home.Attendance.PresentDays != 10 || home.Attendance.AbsentDays != 1 || home.Attendance.LateDays != 0 {
		t.Fatalf("attendance = %+v", home.Attendance)
	}
	if home.EstimatedBytes < 8192 {
		t.Fatalf("estimated bytes = %d", home.EstimatedBytes)
	}

	// The child not linked to this guardian is refused.
	if _, err := svc.Home(ctx, session.Token, guardian, childTwo); !errors.Is(err, ErrGuardianScope) {
		t.Fatalf("unlinked child err = %v, want ErrGuardianScope", err)
	}
	// Another guardian id with the same token is refused.
	if _, err := svc.Home(ctx, session.Token, testsupport.UUID(), childOne); !errors.Is(err, ErrGuardianScope) {
		t.Fatalf("other guardian err = %v, want ErrGuardianScope", err)
	}
	// An unknown token is refused.
	if _, err := svc.Home(ctx, "not-a-token", guardian, childOne); !errors.Is(err, ErrSession) {
		t.Fatalf("bad token err = %v, want ErrSession", err)
	}

	// A new store (app restart) still accepts the live session token.
	reopened, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	defer reopened.Close()
	restarted := &Service{Store: reopened, Now: func() time.Time { return now }}
	again, err := restarted.Home(ctx, session.Token, guardian, childOne)
	if err != nil {
		t.Fatalf("restarted home: %v", err)
	}
	if again.ChildID != childOne || again.Attendance.Percent != 91 {
		t.Fatalf("restarted home = %+v", again)
	}
}
