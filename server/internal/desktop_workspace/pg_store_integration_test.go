//go:build integration

package desktop_workspace

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedWorkspaceBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	branch := testsupport.UUID()
	if _, err := db.Exec(`
		INSERT INTO school.branches (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Workspace Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "w"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	return branch
}

func seedWorkspaceData(t *testing.T, db *sql.DB, tenant, branch string) {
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
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Workspace Learner', 'active', 'Grade 5', 'A')`,
		student, tenant, branch, "WS-"+student[:8]); err != nil {
		t.Fatalf("seed student: %v", err)
	}
	if _, err := tx.Exec(`INSERT INTO school.guardians (id, tenant_id, display_name) VALUES ($1::uuid, $2::uuid, 'Workspace Guardian')`,
		guardian, tenant); err != nil {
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
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'charge', 50000, 'PKR', 'workspace fee',
		        $4, $5::uuid, $6)`,
		tenant, branch, student, "charge/ws/"+student, actor, time.Date(2027, 1, 1, 9, 0, 0, 0, time.UTC)); err != nil {
		t.Fatalf("seed charge: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
}

func runtimeExec(t *testing.T, runtimeURL, tenant, branch, sqlText string, args ...any) error {
	t.Helper()
	db := testsupport.Open(t, runtimeURL)
	defer db.Close()
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(context.Background(), tx, tenant, branch); err != nil {
		return err
	}
	_, err = tx.Exec(sqlText, args...)
	return err
}

func TestPostgresWorkspaceSignInRelocationRLSAndAppendOnly(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := seedWorkspaceBranch(t, owner, tenant)
	otherBranch := seedWorkspaceBranch(t, owner, tenant)
	seedWorkspaceData(t, owner, tenant, branch)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 1, 2, 10, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()
	actor := testsupport.UUID()
	device := "pc-pg-01"

	first, resumed, err := svc.StartSignIn(ctx, tenant, branch, actor, []string{"teacher"}, device)
	if err != nil || resumed {
		t.Fatalf("start = %+v resumed=%v err=%v", first, resumed, err)
	}
	if first.BytesTotal <= 0 || first.Stages[0].Key != StageTodayClasses {
		t.Fatalf("start plan = %+v", first)
	}
	again, resumed, err := svc.StartSignIn(ctx, tenant, branch, actor, []string{"teacher"}, device)
	if err != nil || !resumed || again.ID != first.ID {
		t.Fatalf("resume = %+v resumed=%v err=%v", again, resumed, err)
	}
	advanced, replayed, err := svc.AdvanceSignIn(ctx, tenant, branch, actor, device, ProgressInput{
		StageIndex: 1, BytesDone: first.Stages[0].EstimatedByte, Cursor: 64, Status: SignInActive, Revision: 1,
	})
	if err != nil || replayed || advanced.Revision != 2 || advanced.StageIndex != 1 {
		t.Fatalf("advance = %+v replayed=%v err=%v", advanced, replayed, err)
	}

	// Restart proves progress is persisted.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	svcRestart := &Service{Store: restarted, Now: func() time.Time { return now }}
	resumedSession, err := svcRestart.GetSignIn(ctx, tenant, branch, device)
	if err != nil || resumedSession.StageIndex != 1 || resumedSession.BytesDone != first.Stages[0].EstimatedByte {
		t.Fatalf("restart session = %+v err=%v", resumedSession, err)
	}
	// Other branch cannot see the session or the relocation report.
	if _, err := svcRestart.GetSignIn(ctx, tenant, otherBranch, device); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other branch session error = %v", err)
	}

	manifest := strings.Repeat("c", 64)
	report, replayed, err := svcRestart.RecordRelocation(ctx, tenant, branch, actor, RelocationInput{
		OperationID: "pg-reloc-1", WorkspaceID: "ws-pg", DeviceID: device,
		ManifestSHA256: manifest, State: LocationSwitched, Note: "verified on new disk",
	})
	if err != nil || replayed || report.ID == "" {
		t.Fatalf("relocation = %+v replayed=%v err=%v", report, replayed, err)
	}
	replay, replayed, err := svcRestart.RecordRelocation(ctx, tenant, branch, actor, RelocationInput{
		OperationID: "pg-reloc-1", WorkspaceID: "ws-pg", DeviceID: device,
		ManifestSHA256: manifest, State: LocationSwitched, Note: "verified on new disk",
	})
	if err != nil || !replayed || replay.ID != report.ID {
		t.Fatalf("relocation replay = %+v replayed=%v err=%v", replay, replayed, err)
	}
	changed := RelocationInput{
		OperationID: "pg-reloc-1", WorkspaceID: "ws-pg", DeviceID: device,
		ManifestSHA256: manifest, State: LocationRolledBack,
	}
	if _, _, err := svcRestart.RecordRelocation(ctx, tenant, branch, actor, changed); !errors.Is(err, ErrConflict) {
		t.Fatalf("changed replay error = %v", err)
	}
	if _, _, err := svcRestart.RecordRelocation(ctx, tenant, otherBranch, actor, changed); !errors.Is(err, ErrConflict) {
		t.Fatalf("other branch operation reuse error = %v", err)
	}
	list, err := svcRestart.ListRelocations(ctx, tenant, branch)
	if err != nil || len(list) != 1 || list[0].ID != report.ID {
		t.Fatalf("list = %+v err=%v", list, err)
	}
	otherList, err := svcRestart.ListRelocations(ctx, tenant, otherBranch)
	if err != nil || len(otherList) != 0 {
		t.Fatalf("other branch list = %+v err=%v", otherList, err)
	}

	// Append-only and guard triggers hold at the database as well as the service.
	runtimeURL := testsupport.RuntimeURL(t, rawURL)
	if err := runtimeExec(t, runtimeURL, tenant, branch,
		`UPDATE school.workspace_relocations SET note = 'edited' WHERE operation_id = 'pg-reloc-1'`); err == nil {
		t.Fatal("relocation update should be refused")
	}
	if err := runtimeExec(t, runtimeURL, tenant, branch,
		`DELETE FROM school.workspace_relocations WHERE operation_id = 'pg-reloc-1'`); err == nil {
		t.Fatal("relocation delete should be refused")
	}
	if err := runtimeExec(t, runtimeURL, tenant, branch,
		`UPDATE school.workspace_sign_in_sessions SET device_id = 'renamed' WHERE device_id = $1`, device); err == nil {
		t.Fatal("session identity update should be refused")
	}
	if err := runtimeExec(t, runtimeURL, tenant, branch,
		`UPDATE school.workspace_sign_in_sessions SET stage_index = 0 WHERE device_id = $1`, device); err == nil {
		t.Fatal("backward session progress update should be refused")
	}
	if err := runtimeExec(t, runtimeURL, tenant, branch,
		`DELETE FROM school.workspace_sign_in_sessions WHERE device_id = $1`, device); err == nil {
		t.Fatal("session delete should be refused")
	}

	var audits int
	if err := owner.QueryRow(`SELECT count(*) FROM school.tenant_audit_events WHERE tenant_id = $1::uuid AND action IN
		('desktop.workspace.signin.start','desktop.workspace.signin.progress','desktop.workspace.relocation')`, tenant).Scan(&audits); err != nil {
		t.Fatalf("audit count: %v", err)
	}
	if audits < 3 {
		t.Fatalf("expected start, progress and relocation audits, got %d", audits)
	}
}
