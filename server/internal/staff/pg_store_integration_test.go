//go:build integration

package staff

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedStaffBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Staff Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresStaffPersistenceEncryptionAlertsAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedStaffBranch(t, owner, tenant)
	otherBranch := seedStaffBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }, VaultKey: []byte("0123456789abcdef0123456789abcdef")}
	ctx := context.Background()
	profile, err := svc.SaveProfile(ctx, tenant, branch, "hr-1", ProfileInput{
		OperationID: "pg-profile", EmployeeNumber: "EMP-001", LegalName: "Ayesha Malik",
		Department: "Science", Designation: "Teacher", EmploymentStatus: EmploymentActive,
		ContractEndDate: "2027-04-09",
	})
	if err != nil {
		t.Fatalf("profile: %v", err)
	}
	plain := "35202-1234567-8"
	if _, err := svc.UploadDocument(ctx, tenant, branch, "hr-1", profile.ID, DocumentInput{
		OperationID: "pg-doc", Kind: DocCNIC, Label: "CNIC copy", Plaintext: plain,
	}); err != nil {
		t.Fatalf("document: %v", err)
	}
	if _, err := svc.RecordAttendance(ctx, tenant, branch, "hr-1", AttendanceInput{
		OperationID: "pg-att", StaffID: profile.ID, Date: "2027-03-10", Method: MethodQR, Status: AttendancePresent,
	}); err != nil {
		t.Fatalf("attendance: %v", err)
	}
	leave, err := svc.CreateLeave(ctx, tenant, branch, "hr-1", LeaveInput{
		OperationID: "pg-leave", StaffID: profile.ID, LeaveType: LeaveCasual,
		FromDate: "2027-03-15", ToDate: "2027-03-16", Reason: "Family event",
	})
	if err != nil {
		t.Fatalf("leave: %v", err)
	}
	if _, err := svc.DecideLeave(ctx, tenant, branch, "hr-1", leave.ID, DecisionInput{
		OperationID: "pg-decide", Decision: "approve", Reason: "Approved",
	}); err != nil {
		t.Fatalf("decide leave: %v", err)
	}
	if alerts, err := svc.RunContractAlerts(ctx, tenant, branch, "hr-1", AlertRunInput{OperationID: "pg-alert"}); err != nil || len(alerts) != 1 {
		t.Fatalf("alerts = %+v err=%v", alerts, err)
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
	if len(state.Profiles) != 1 || len(state.Documents) != 1 || len(state.Attendance) != 1 ||
		len(state.Leaves) != 1 || len(state.Substitutions) != 2 || len(state.ContractAlerts) != 1 {
		t.Fatalf("persisted state = %+v", state)
	}
	if plainText, err := decryptContent(svc.VaultKey, state.Documents[0].Ciphertext, state.Documents[0].Nonce); err != nil || plainText != plain {
		t.Fatalf("decrypt persisted = %q err=%v", plainText, err)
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
		SELECT state::text FROM school.staff_state
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenant, branch).Scan(&stored); err != nil {
		t.Fatalf("read stored state: %v", err)
	}
	_ = txRead.Rollback()
	if strings.Contains(stored, plain) {
		t.Fatal("stored state must not contain plaintext CNIC")
	}
	if !strings.Contains(stored, "ciphertext") {
		t.Fatal("stored state must contain encrypted document record")
	}
	if _, err := restarted.Save(ctx, tenant, branch, "hr-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Profiles) != 0 || len(other.Documents) != 0 {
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
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.staff_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.staff_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.staff_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
}
