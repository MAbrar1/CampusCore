//go:build integration

package exam

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedExamBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setExamTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Exam Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresExamPersistenceReplayRLSAndEvidence(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedExamBranch(t, owner, tenant)
	otherBranch := seedExamBranch(t, owner, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 1, 9, 5, 0, 0, time.UTC)
	key, err := NewVaultKey("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	if err != nil {
		t.Fatal(err)
	}
	svc := &Service{
		Store: store, VaultKey: key, Now: func() time.Time { return now },
		Students: examFakeStudents{items: []StudentCandidate{
			{ID: testsupport.UUID(), DisplayName: "A", ClassLabel: "Grade 5-A"},
			{ID: testsupport.UUID(), DisplayName: "B", ClassLabel: "Grade 6-B"},
		}},
	}
	ctx := context.Background()
	paper, err := svc.SavePaper(ctx, tenant, branch, "controller-1", PaperInput{
		OperationID: "pg-paper-1", Title: "Mid Term", ClassLabel: "Grade 5-A", Subject: "Maths",
		ExamDate: "2027-03-01", StartTime: "09:00", EndTime: "11:00", MaxMarks: 100,
		Content: "PG secret question", UnlockFrom: "2027-03-01T08:50:00Z", UnlockUntil: "2027-03-01T11:10:00Z",
	})
	if err != nil || paper.Version != 1 {
		t.Fatalf("paper = %+v err=%v", paper, err)
	}
	replay, err := svc.SavePaper(ctx, tenant, branch, "controller-1", PaperInput{
		OperationID: "pg-paper-1", Title: "Mid Term", ClassLabel: "Grade 5-A", Subject: "Maths",
		ExamDate: "2027-03-01", StartTime: "09:00", EndTime: "11:00", MaxMarks: 100,
		Content: "PG secret question", UnlockFrom: "2027-03-01T08:50:00Z", UnlockUntil: "2027-03-01T11:10:00Z",
	})
	if err != nil || replay.ID != paper.ID || replay.Version != 1 {
		t.Fatalf("paper replay = %+v err=%v", replay, err)
	}
	if _, err := svc.ApprovePaper(ctx, tenant, branch, "controller-1", paper.ID, PaperActionInput{OperationID: "pg-approve", Reason: "Checked"}); err != nil {
		t.Fatal(err)
	}
	seating, err := svc.GenerateSeating(ctx, tenant, branch, "controller-1", paper.ID, SeatingInput{
		OperationID: "pg-seat", Rooms: []string{"Hall A"}, SeatsPerRoom: 10, Invigilators: []string{"inv-1"},
	})
	if err != nil || len(seating.Seats) != 2 {
		t.Fatalf("seating = %+v err=%v", seating, err)
	}
	_, err = svc.SaveAccommodation(ctx, tenant, branch, "controller-1", AccommodationInput{
		OperationID: "pg-acc", StudentID: seating.Seats[0].StudentID, ExtraTimeMinutes: 20, Reason: "Plan",
	})
	if err != nil {
		t.Fatal(err)
	}
	session, err := svc.SaveSession(ctx, tenant, branch, "controller-1", SessionInput{
		OperationID: "pg-session", Title: "Morning", PaperIDs: []string{paper.ID}, DevicePolicy: "No phones",
		ReleaseFrom: "2027-03-01T08:55:00Z", ReleaseUntil: "2027-03-01T11:15:00Z", Invigilators: []string{"inv-1"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.ReleaseSession(ctx, tenant, branch, "controller-1", session.ID, SessionActionInput{OperationID: "pg-release", Reason: "Exam"}); err != nil {
		t.Fatal(err)
	}
	opened, err := svc.OpenSession(ctx, tenant, branch, "inv-1", session.ID, SessionActionInput{OperationID: "pg-open-session"})
	if err != nil || len(opened.Papers) != 1 {
		t.Fatalf("open session = %+v err=%v", opened, err)
	}
	vault, err := svc.OpenPaper(ctx, tenant, branch, "inv-1", paper.ID, VaultOpenInput{OperationID: "pg-vault", SessionID: session.ID, Reason: "Invigilation"})
	if err != nil || vault.Content != "PG secret question" || vault.Watermark == "" {
		t.Fatalf("vault = %+v err=%v", vault, err)
	}
	bundle, err := svc.CreateBundle(ctx, tenant, branch, "controller-1", CustodyBundleInput{
		OperationID: "pg-bundle", PaperIDs: []string{paper.ID}, SealIDs: []string{"SEAL-PG"}, Custodian: "custodian-1", Reason: "High stakes",
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.TransitionBundle(ctx, tenant, branch, "controller-1", bundle.ID, CustodyTransitionInput{
		OperationID: "pg-transition", Transition: "issue", SealIDs: []string{"SEAL-PG"}, Custodian: "custodian-2", Reason: "Issue",
	}); err != nil {
		t.Fatal(err)
	}

	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if len(state.Papers) != 1 || len(state.Sessions) != 1 || len(state.Bundles) != 1 || len(state.Accommodations) != 1 {
		t.Fatalf("persisted state = %+v", state)
	}
	if len(state.Evidence) < 5 || !validEvidence(state.Evidence) {
		t.Fatalf("evidence = %+v", state.Evidence)
	}
	if len(state.AccessLogs) < 2 {
		t.Fatalf("access logs = %+v", state.AccessLogs)
	}
	// Ciphertext is stored, plaintext is not.
	var stored string
	txRead, err := owner.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		t.Fatalf("read tx: %v", err)
	}
	if err := setExamTenantContext(ctx, txRead, tenant, branch); err != nil {
		t.Fatalf("read context: %v", err)
	}
	if err := txRead.QueryRowContext(ctx, `
		SELECT state::text FROM school.exam_state
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenant, branch).Scan(&stored); err != nil {
		t.Fatalf("read stored state: %v", err)
	}
	_ = txRead.Rollback()
	if strings.Contains(stored, "PG secret question") || !strings.Contains(stored, "ciphertext") {
		t.Fatalf("stored state must hold ciphertext, not plaintext")
	}
	if _, err := restarted.Save(ctx, tenant, branch, "controller-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	otherState, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(otherState.Papers) != 0 || len(otherState.Sessions) != 0 || len(otherState.Evidence) != 0 {
		t.Fatalf("other branch state = %+v err=%v", otherState, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.exam_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.exam_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.exam_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
}

type examFakeStudents struct{ items []StudentCandidate }

func (f examFakeStudents) Students(context.Context, string, string) ([]StudentCandidate, error) {
	return f.items, nil
}

func validEvidence(chain []Evidence) bool {
	ok, _ := VerifyEvidence(chain)
	return ok
}
