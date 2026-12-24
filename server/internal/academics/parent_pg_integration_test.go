//go:build integration

package academics

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"testing"

	"campuscore/server/internal/testsupport"
)

func seedAcademicsParent(t *testing.T, db *sql.DB, tenant, branch string) (guardian, childLinked, childUnlinked, token string) {
	t.Helper()
	ctx := context.Background()
	guardian = testsupport.UUID()
	childLinked = testsupport.UUID()
	childUnlinked = testsupport.UUID()
	token = "parent-session-" + testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.guardians (id, tenant_id, display_name)
		VALUES ($1::uuid, $2::uuid, 'Mrs. Khan')`, guardian, tenant); err != nil {
		t.Fatalf("seed guardian: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, preferred_name, status,
		   class_label, section_label, roll_number)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Sara Khan', 'Sara', 'active', 'Grade 5-A', '', '1'),
		       ($5::uuid, $6::uuid, $7::uuid, $8, 'Ali Khan', 'Ali', 'active', 'Grade 6-B', '', '2')`,
		childLinked, tenant, branch, "PAR-"+childLinked[:8],
		childUnlinked, tenant, branch, "PAR-"+childUnlinked[:8]); err != nil {
		t.Fatalf("seed students: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.student_guardians (tenant_id, student_id, guardian_id, relationship_code, is_primary)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'mother', true)`,
		tenant, childLinked, guardian); err != nil {
		t.Fatalf("seed link: %v", err)
	}
	sum := sha256.Sum256([]byte(token))
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.parent_sessions
		  (tenant_id, branch_id, guardian_id, token_sha256, expires_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, now() + interval '1 day')`,
		tenant, branch, guardian, sum[:]); err != nil {
		t.Fatalf("seed session: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return guardian, childLinked, childUnlinked, token
}

func TestPostgresParentDiaryScopeAndReadTracking(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := seedAcademicsBranch(t, owner, tenant)
	guardian, child, unlinked, token := seedAcademicsParent(t, owner, tenant, branch)
	otherGuardian := testsupport.UUID()

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &Service{Store: store}
	ctx := context.Background()

	entry, err := svc.PostDiary(ctx, tenant, branch, "teacher-1", DiaryInput{
		ClassLabel: "Grade 5-A", Subject: "Science", Title: "Read chapter 2",
		DueDate: "2026-12-20", OperationID: "pg-parent-diary-1",
	})
	if err != nil {
		t.Fatalf("post diary: %v", err)
	}
	if _, err := svc.PostDiary(ctx, tenant, branch, "teacher-1", DiaryInput{
		ClassLabel: "Grade 6-B", Subject: "Maths", Title: "Other class",
		OperationID: "pg-parent-diary-2",
	}); err != nil {
		t.Fatalf("post other diary: %v", err)
	}

	page, err := svc.ParentDiary(ctx, token, guardian, child)
	if err != nil || page.Child.ID != child || page.Child.ClassLabel != "Grade 5-A" ||
		len(page.Items) != 1 || page.Items[0].ID != entry.ID || page.Items[0].Read {
		t.Fatalf("parent diary = %+v err=%v", page, err)
	}
	if _, err := svc.ParentDiary(ctx, token, otherGuardian, child); !errors.Is(err, ErrParentScope) {
		t.Fatalf("wrong guardian scope = %v", err)
	}
	if _, err := svc.ParentDiary(ctx, token, guardian, unlinked); !errors.Is(err, ErrParentScope) {
		t.Fatalf("unlinked child scope = %v", err)
	}
	if _, err := svc.ParentDiary(ctx, "wrong-token", guardian, child); !errors.Is(err, ErrParentSession) {
		t.Fatalf("wrong session = %v", err)
	}
	marked, err := svc.MarkParentDiaryRead(ctx, token, guardian, child, entry.ID, "pg-parent-read-1")
	if err != nil || !marked.Read || marked.ReadAt == nil {
		t.Fatalf("parent read = %+v err=%v", marked, err)
	}
	if replay, err := svc.MarkParentDiaryRead(ctx, token, guardian, child, entry.ID, "pg-parent-read-1"); err != nil || !replay.Read {
		t.Fatalf("parent read replay = %+v err=%v", replay, err)
	}
	if _, err := svc.MarkParentDiaryRead(ctx, token, guardian, unlinked, entry.ID, "pg-parent-read-2"); !errors.Is(err, ErrParentScope) {
		t.Fatalf("parent read unlinked = %v", err)
	}
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart store: %v", err)
	}
	defer restarted.Close()
	restartedSvc := &Service{Store: restarted}
	page, err = restartedSvc.ParentDiary(ctx, token, guardian, child)
	if err != nil || len(page.Items) != 1 || !page.Items[0].Read {
		t.Fatalf("parent diary after restart = %+v err=%v", page, err)
	}
	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil || len(state.Diary) != 2 {
		t.Fatalf("persisted diary = %+v err=%v", state, err)
	}
	readAudit := 0
	for _, event := range state.Audit {
		if event.Action == "diary.read" && event.Actor == "parent:"+guardian {
			readAudit++
		}
	}
	if readAudit != 1 {
		t.Fatalf("parent read audit count = %d audit=%+v", readAudit, state.Audit)
	}
}
