//go:build integration

package quran

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedQuranBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Quran Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresQuranPersistenceReplayRLSAndParentView(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedQuranBranch(t, owner, tenant)
	otherBranch := seedQuranBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()
	if _, err := svc.AssignQari(ctx, tenant, branch, "admin-1", AssignInput{
		OperationID: "pg-assign", StudentID: "s-1", QariID: "qari-1", Track: TrackHifz,
	}); err != nil {
		t.Fatalf("assign: %v", err)
	}
	logInput := LogInput{
		OperationID: "pg-log", StudentID: "s-1", Track: TrackHifz, Kind: KindSabaq,
		Portion: "Al-Mulk", Para: 29, Ruku: 1, ArabicText: arabic, EntryDate: "2027-03-10",
	}
	entry, err := svc.RecordLog(ctx, tenant, branch, "qari-1", logInput)
	if err != nil {
		t.Fatalf("log: %v", err)
	}
	replay, err := svc.RecordLog(ctx, tenant, branch, "qari-1", logInput)
	if err != nil || replay.ID != entry.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
	if _, err := svc.SaveRevision(ctx, tenant, branch, "qari-1", RevisionInput{
		OperationID: "pg-rev", StudentID: "s-1", Portion: "Al-Mulk", ArabicText: arabic, CycleDays: 4, StartDate: "2027-03-10",
	}); err != nil {
		t.Fatalf("revision: %v", err)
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
	if len(state.Logs) != 1 || len(state.Assignments) != 1 || len(state.Revisions) != 1 {
		t.Fatalf("persisted state = %+v", state)
	}
	progress, err := (&Service{Store: restarted, Now: func() time.Time { return now }}).StudentProgress(ctx, tenant, branch, "s-1")
	if err != nil || progress.SabaqCount != 1 || progress.RevisionDebt != 1 || progress.RevisionDue != 1 {
		t.Fatalf("progress = %+v err=%v", progress, err)
	}
	var stored string
	txRead, err := owner.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		t.Fatalf("read tx: %v", err)
	}
	if err := setTenantContext(ctx, txRead, tenant, branch); err != nil {
		t.Fatalf("read context: %v", err)
	}
	if err := txRead.QueryRowContext(ctx, `
		SELECT state::text FROM school.quran_state
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenant, branch).Scan(&stored); err != nil {
		t.Fatalf("read stored state: %v", err)
	}
	_ = txRead.Rollback()
	if !strings.Contains(stored, arabic) {
		t.Fatalf("stored state must keep Arabic diacritics intact")
	}
	if _, err := restarted.Save(ctx, tenant, branch, "admin-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Logs) != 0 || len(other.Assignments) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.quran_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.quran_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.quran_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
}

func seedQuranParent(t *testing.T, db *sql.DB, tenant, branch string) (guardianA, guardianB, childA, childB, tokenA, tokenB string) {
	t.Helper()
	ctx := context.Background()
	guardianA, guardianB = testsupport.UUID(), testsupport.UUID()
	childA, childB = testsupport.UUID(), testsupport.UUID()
	tokenA, tokenB = "quran-parent-a-"+testsupport.UUID(), "quran-parent-b-"+testsupport.UUID()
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
		VALUES ($1::uuid, $2::uuid, 'Mr. A'), ($3::uuid, $2::uuid, 'Mr. B')`,
		guardianA, tenant, guardianB); err != nil {
		t.Fatalf("seed guardians: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, preferred_name, status,
		   class_label, section_label, roll_number)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Hifz A', 'A', 'active', 'Hifz 1', '', '1'),
		       ($5::uuid, $6::uuid, $7::uuid, $8, 'Hifz B', 'B', 'active', 'Hifz 1', '', '2')`,
		childA, tenant, branch, "QRN-"+childA[:8],
		childB, tenant, branch, "QRN-"+childB[:8]); err != nil {
		t.Fatalf("seed students: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.student_guardians (tenant_id, student_id, guardian_id, relationship_code, is_primary)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'father', true),
		       ($1::uuid, $4::uuid, $5::uuid, 'father', true)`,
		tenant, childA, guardianA, childB, guardianB); err != nil {
		t.Fatalf("seed links: %v", err)
	}
	sumA, sumB := sha256.Sum256([]byte(tokenA)), sha256.Sum256([]byte(tokenB))
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.parent_sessions (tenant_id, branch_id, guardian_id, token_sha256, expires_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, now() + interval '1 day'),
		       ($1::uuid, $2::uuid, $5::uuid, $6, now() + interval '1 day')`,
		tenant, branch, guardianA, sumA[:], guardianB, sumB[:]); err != nil {
		t.Fatalf("seed sessions: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return guardianA, guardianB, childA, childB, tokenA, tokenB
}

func TestPostgresQuranParentGuardianAccess(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := seedQuranBranch(t, owner, tenant)
	guardianA, guardianB, childA, _, tokenA, tokenB := seedQuranParent(t, owner, tenant, branch)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()
	if _, err := svc.AssignQari(ctx, tenant, branch, "admin-1", AssignInput{
		OperationID: "pg-parent-assign", StudentID: childA, QariID: "qari-1",
	}); err != nil {
		t.Fatalf("assign: %v", err)
	}
	if _, err := svc.RecordLog(ctx, tenant, branch, "qari-1", LogInput{
		OperationID: "pg-parent-log", StudentID: childA, Track: TrackHifz, Kind: KindSabaq,
		Portion: "Al-Mulk", ArabicText: arabic, EntryDate: "2027-03-10",
	}); err != nil {
		t.Fatalf("log: %v", err)
	}
	// Service checks: the guardian reads their own child, and no other guardian
	// or unlinked child can read that summary.
	if view, err := svc.ParentViewForGuardian(ctx, tokenA, guardianA, childA); err != nil || !view.Visible || view.SabaqCount != 1 {
		t.Fatalf("guardian view = %+v err=%v", view, err)
	}
	if _, err := svc.ParentViewForGuardian(ctx, tokenB, guardianB, childA); !errors.Is(err, ErrParentScope) {
		t.Fatalf("non-guardian child read = %v", err)
	}
	if _, err := svc.ParentViewForGuardian(ctx, tokenA, guardianA, testsupport.UUID()); !errors.Is(err, ErrParentScope) {
		t.Fatalf("unlinked child read = %v", err)
	}
	if _, err := svc.ParentViewForGuardian(ctx, "bad-token", guardianA, childA); !errors.Is(err, ErrParentSession) {
		t.Fatalf("bad session = %v", err)
	}

	// HTTP route: a non-guardian session is refused with 403 scope_denied.
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.MountParent(mux)
	read := func(token, guardianID, studentID string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, "/v1/quran/parent/"+studentID+"?guardianId="+guardianID, nil)
		req.Header.Set("X-Parent-Session", token)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		return rec
	}
	if rec := read(tokenA, guardianA, childA); rec.Code != http.StatusOK {
		t.Fatalf("guardian HTTP status %d: %s", rec.Code, rec.Body.String())
	}
	if rec := read(tokenB, guardianB, childA); rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "scope_denied") {
		t.Fatalf("non-guardian HTTP status %d: %s", rec.Code, rec.Body.String())
	}
	if rec := read("", guardianA, childA); rec.Code != http.StatusUnauthorized {
		t.Fatalf("missing session HTTP status %d", rec.Code)
	}
}
