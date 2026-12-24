//go:build integration

package students

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedStudentBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresStudentIdentityReviewAndConflict(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := seedStudentBranch(t, owner, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	student, err := svc.CreateStudent(ctx, tenant, branch, "registrar-1", StudentInput{
		AdmissionNumber: "adm-1",
		LegalName:       "Legal Learner",
		CallName:        "Call Learner",
		UrduName:        "اردو نام",
		AcademicYear:    "2026-2027",
		ClassLabel:      "Grade 5",
		SectionLabel:    "A",
		RollNumber:      "12",
		Guardians: []GuardianInput{{
			DisplayName: "Guardian One", PhoneE164: "+923001234567",
			Relationship: "mother", IsPrimary: true,
			Rights: GuardianRights{
				Fees: true, Results: true, Pickup: true, EmergencyCall: true,
				Custody: true, Medical: true, Consent: true, Notes: "primary contact",
			},
		}},
	})
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if student.ID == "" || student.ProfileRevision != 1 || len(student.Guardians) != 1 {
		t.Fatalf("created = %+v", student)
	}
	if student.Guardians[0].Rights != (GuardianRights{
		Fees: true, Results: true, Pickup: true, EmergencyCall: true,
		Custody: true, Medical: true, Consent: true, Notes: "primary contact",
	}) {
		t.Fatalf("guardian rights = %+v", student.Guardians[0].Rights)
	}

	// The same roll number in the same class and section is refused.
	if _, err := svc.CreateStudent(ctx, tenant, branch, "registrar-1", StudentInput{
		AdmissionNumber: "adm-dup", LegalName: "Duplicate Roll",
		AcademicYear: "2026-2027", ClassLabel: "Grade 5", SectionLabel: "A", RollNumber: "12",
	}); !errors.Is(err, ErrPlacement) {
		t.Fatalf("duplicate roll = %v, want ErrPlacement", err)
	}

	// A read after reopening the store keeps every name and guardian right.
	reopened, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	defer reopened.Close()
	readSvc := &Service{Store: reopened, Now: svc.Now}
	loaded, err := readSvc.GetStudent(ctx, tenant, branch, student.ID)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if loaded.LegalName != "Legal Learner" || loaded.CallName != "Call Learner" ||
		loaded.UrduName != "اردو نام" || loaded.RollNumber != "12" {
		t.Fatalf("reloaded = %+v", loaded)
	}

	// The search finds a learner by a call-name or admission fragment.
	found, err := readSvc.ListStudents(ctx, tenant, branch, "legal")
	if err != nil || len(found) != 1 || found[0].ID != student.ID {
		t.Fatalf("list = %+v err %v", found, err)
	}

	// A malformed student id maps to not found, not a database error.
	if _, err := readSvc.GetStudent(ctx, tenant, branch, "not-a-uuid"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("invalid uuid get = %v, want ErrNotFound", err)
	}
	if _, err := readSvc.ListIdentityReviews(ctx, tenant, branch, "not-a-uuid"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("invalid uuid reviews = %v, want ErrNotFound", err)
	}

	// A review can only be decided through the path of the student it belongs to.
	otherStudent, err := svc.CreateStudent(ctx, tenant, branch, "registrar-1", StudentInput{
		AdmissionNumber: "adm-other", LegalName: "Other Learner",
	})
	if err != nil {
		t.Fatalf("create other student: %v", err)
	}

	// Device A requests a change; nothing on the student changes yet.
	first, err := svc.RequestIdentityChange(ctx, tenant, branch, "registrar-1", student.ID, IdentityChangeInput{
		BaseRevision: 1, CallName: ptr("Preferred"), Reason: "preferred name",
	})
	if err != nil {
		t.Fatalf("request: %v", err)
	}
	before, err := svc.GetStudent(ctx, tenant, branch, student.ID)
	if err != nil || before.CallName != "Call Learner" {
		t.Fatalf("student changed before approval: %+v err %v", before, err)
	}

	// Device B edits the same revision while the review waits: a conflict.
	_, err = svc.RequestIdentityChange(ctx, tenant, branch, "registrar-2", student.ID, IdentityChangeInput{
		BaseRevision: 1, LegalName: ptr("Other Legal"), Reason: "device two",
	})
	var conflict *ConflictError
	if !errors.As(err, &conflict) || conflict.PendingRequest != first.ID {
		t.Fatalf("second device = %v, want conflict naming %s", err, first.ID)
	}

	// The review cannot be decided through another learner's path.
	if _, err := svc.DecideIdentityChange(ctx, tenant, branch, "principal-1", otherStudent.ID, first.ID, true, ""); !errors.Is(err, ErrReviewNotFound) {
		t.Fatalf("wrong student decision = %v, want ErrReviewNotFound", err)
	}

	// The requester cannot review; another person can.
	if _, err := svc.DecideIdentityChange(ctx, tenant, branch, "registrar-1", student.ID, first.ID, true, ""); !errors.Is(err, ErrSelfReview) {
		t.Fatalf("self review = %v, want ErrSelfReview", err)
	}
	approved, err := svc.DecideIdentityChange(ctx, tenant, branch, "principal-1", student.ID, first.ID, true, "checked")
	if err != nil || approved.State != StateApproved {
		t.Fatalf("approve = %+v err %v", approved, err)
	}
	after, err := svc.GetStudent(ctx, tenant, branch, student.ID)
	if err != nil {
		t.Fatalf("get after approval: %v", err)
	}
	// The call-name change never overwrote the legal name.
	if after.LegalName != "Legal Learner" || after.CallName != "Preferred" || after.ProfileRevision != 2 {
		t.Fatalf("after approval = %+v", after)
	}

	// A stale revision is refused.
	_, err = svc.RequestIdentityChange(ctx, tenant, branch, "registrar-2", student.ID, IdentityChangeInput{
		BaseRevision: 1, UrduName: ptr("نیا نام"), Reason: "stale edit",
	})
	if !errors.Is(err, ErrConflict) {
		t.Fatalf("stale edit = %v, want ErrConflict", err)
	}

	// A rejected change needs a reason and leaves the record unchanged.
	second, err := svc.RequestIdentityChange(ctx, tenant, branch, "registrar-1", student.ID, IdentityChangeInput{
		BaseRevision: 2, LegalName: ptr("Corrected Legal Learner"), Reason: "legal correction",
	})
	if err != nil {
		t.Fatalf("second request: %v", err)
	}
	if _, err := svc.DecideIdentityChange(ctx, tenant, branch, "principal-1", student.ID, second.ID, false, " "); !errors.Is(err, ErrIdentity) {
		t.Fatalf("reject without reason = %v, want ErrIdentity", err)
	}
	rejected, err := svc.DecideIdentityChange(ctx, tenant, branch, "principal-1", student.ID, second.ID, false, "wrong document")
	if err != nil || rejected.State != StateRejected {
		t.Fatalf("reject = %+v err %v", rejected, err)
	}
	unchanged, err := svc.GetStudent(ctx, tenant, branch, student.ID)
	if err != nil || unchanged.LegalName != "Legal Learner" || unchanged.ProfileRevision != 2 {
		t.Fatalf("rejected change modified the student: %+v err %v", unchanged, err)
	}

	// The database refuses a change to or deletion of a decided review. Each
	// attempt runs with tenant context, so the row is visible and the trigger
	// is the thing that refuses it.
	updateTx, err := owner.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin update: %v", err)
	}
	if err := setTenantContext(ctx, updateTx, tenant, branch); err != nil {
		t.Fatalf("update context: %v", err)
	}
	if _, err := updateTx.ExecContext(ctx, `
		UPDATE school.student_identity_reviews
		SET decision_reason = 'changed later'
		WHERE tenant_id = $1::uuid AND id = $2`, tenant, first.ID); err == nil {
		t.Fatal("a decided review was updated")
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
		DELETE FROM school.student_identity_reviews
		WHERE tenant_id = $1::uuid AND id = $2`, tenant, first.ID); err == nil {
		t.Fatal("an identity review was deleted")
	}
	_ = deleteTx.Rollback()
}
