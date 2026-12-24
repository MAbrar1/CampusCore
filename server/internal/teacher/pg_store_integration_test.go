//go:build integration

package teacher

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedTeacherBranch(t *testing.T, db *sql.DB, tenant string) (branch, classGroup, assessment, studentOne, studentTwo string) {
	t.Helper()
	ctx := context.Background()
	branch = testsupport.UUID()
	classGroup = testsupport.UUID()
	subject := testsupport.UUID()
	assessment = testsupport.UUID()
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
		VALUES ($1::uuid, $2::uuid, $3, 'Teacher Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "tea-"+branch[:8]); err != nil {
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
		INSERT INTO school.subjects (id, tenant_id, code, name)
		VALUES ($1::uuid, $2::uuid, $3, 'Mathematics')`,
		subject, tenant, "math-"+subject[:8]); err != nil {
		t.Fatalf("seed subject: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.assessments
		  (id, tenant_id, branch_id, class_group_id, subject_id, title, max_marks_x100, state)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, 'Quiz 3', 2000, 'draft')`,
		assessment, tenant, branch, classGroup, subject); err != nil {
		t.Fatalf("seed assessment: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'tea-adm-1', 'Hassan Raza', 'active'),
		       ($4::uuid, $2::uuid, $3::uuid, 'tea-adm-2', 'Ayesha Khan', 'active')`,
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
	return branch, classGroup, assessment, studentOne, studentTwo
}

func TestPostgresTeacherTodayAndMarksRevisions(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch, classGroup, assessment, studentOne, studentTwo := seedTeacherBranch(t, owner, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()
	teacher := testsupport.UUID()
	opOne, opTwo := testsupport.UUID(), testsupport.UUID()

	day, err := svc.Today(ctx, tenant, branch, "2026-12-16")
	if err != nil {
		t.Fatalf("today: %v", err)
	}
	if len(day.Periods) != 1 || day.Periods[0].AssessmentID != assessment || len(day.Tasks) != 1 {
		t.Fatalf("day = %+v", day)
	}

	sheet, err := svc.Marks(ctx, tenant, branch, classGroup, assessment)
	if err != nil {
		t.Fatalf("load marks: %v", err)
	}
	if sheet.MaxMarks != 20 || len(sheet.Students) != 2 || len(sheet.Revisions) != 0 {
		t.Fatalf("sheet = %+v", sheet)
	}
	if _, err := svc.Marks(ctx, tenant, branch, classGroup, "not-a-uuid"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid uuid = %v, want ErrInvalid", err)
	}

	first, err := svc.SubmitMarks(ctx, tenant, branch, teacher, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: 1, Marks: map[string]*int{studentOne: intPtr(14), studentTwo: nil},
		OperationID: opOne,
	})
	if err != nil || first.Revision != 1 || *first.Marks[studentOne] != 14 || first.Marks[studentTwo] != nil {
		t.Fatalf("first = %+v err %v", first, err)
	}

	// A retry with the same operation id returns the stored revision, even after reopen.
	reopened, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer reopened.Close()
	restarted := &Service{Store: reopened, Now: svc.Now}
	retry, err := restarted.SubmitMarks(ctx, tenant, branch, teacher, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: 1, Marks: map[string]*int{studentOne: intPtr(14), studentTwo: nil},
		OperationID: opOne,
	})
	if err != nil || retry.Revision != 1 || *retry.Marks[studentOne] != 14 {
		t.Fatalf("retry = %+v err %v", retry, err)
	}
	// Reusing the same operation id with different marks is a conflict.
	if _, err := restarted.SubmitMarks(ctx, tenant, branch, teacher, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: 1, Marks: map[string]*int{studentOne: intPtr(15), studentTwo: nil},
		OperationID: opOne,
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("operation payload reuse = %v, want ErrOperationConflict", err)
	}

	// A reason is required after publish; a stale revision is refused.
	if _, err := svc.SubmitMarks(ctx, tenant, branch, teacher, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: 2, Marks: map[string]*int{studentOne: intPtr(18), studentTwo: nil},
		Reason: "", OperationID: opTwo,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing reason = %v, want ErrInvalid", err)
	}
	if _, err := svc.SubmitMarks(ctx, tenant, branch, teacher, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: 1, Marks: map[string]*int{studentOne: intPtr(15), studentTwo: nil},
		Reason: "stale", OperationID: opTwo,
	}); !errors.Is(err, ErrRevisionConflict) {
		t.Fatalf("stale revision = %v, want ErrRevisionConflict", err)
	}

	second, err := svc.SubmitMarks(ctx, tenant, branch, teacher, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: 2, Marks: map[string]*int{studentOne: intPtr(18), studentTwo: nil},
		Reason: "Recheck answer 4", OperationID: opTwo,
	})
	if err != nil || second.Revision != 2 || *second.Marks[studentOne] != 18 {
		t.Fatalf("second = %+v err %v", second, err)
	}
	if _, err := svc.SubmitMarks(ctx, tenant, branch, teacher, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: 3, Marks: map[string]*int{studentOne: intPtr(19), studentTwo: nil},
		Reason: "reuse", OperationID: opTwo,
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("operation reuse = %v, want ErrOperationConflict", err)
	}

	loaded, err := restarted.Marks(ctx, tenant, branch, classGroup, assessment)
	if err != nil {
		t.Fatalf("reload: %v", err)
	}
	if len(loaded.Revisions) != 2 {
		t.Fatalf("revisions = %d, want 2", len(loaded.Revisions))
	}
	if *loaded.Revisions[0].Marks[studentOne] != 14 || *loaded.Revisions[1].Marks[studentOne] != 18 {
		t.Fatalf("revisions = %+v", loaded.Revisions)
	}
	if loaded.Revisions[0].Reason != "" || loaded.Revisions[1].Reason != "Recheck answer 4" {
		t.Fatalf("reasons = %q %q", loaded.Revisions[0].Reason, loaded.Revisions[1].Reason)
	}
	if loaded.Revisions[0].PublishedBy != teacher {
		t.Fatalf("publishedBy = %q, want %q", loaded.Revisions[0].PublishedBy, teacher)
	}

	// The database refuses to change or delete an earlier marks revision.
	tx, err := owner.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin update: %v", err)
	}
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("update context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE school.mark_revisions SET marks_x100 = 0
		WHERE tenant_id = $1::uuid AND assessment_id = $2::uuid AND revision = 1 AND student_id = $3::uuid`,
		tenant, assessment, studentOne); err == nil {
		t.Fatal("a marks revision was updated")
	}
	_ = tx.Rollback()

	var count int
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.mark_revisions
		WHERE tenant_id = $1::uuid AND assessment_id = $2::uuid AND revision = 1`,
		tenant, assessment).Scan(&count); err != nil {
		t.Fatalf("count first revision: %v", err)
	}
	if count != 2 {
		t.Fatalf("first revision rows = %d, want 2", count)
	}
}
