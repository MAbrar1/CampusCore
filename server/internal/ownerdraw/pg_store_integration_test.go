//go:build integration

package ownerdraw

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedOwnerdrawBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Owner Draw Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "od"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func countRows(t *testing.T, db *sql.DB, query string, args ...any) int {
	t.Helper()
	var n int
	if err := db.QueryRow(query, args...).Scan(&n); err != nil {
		t.Fatalf("count %q: %v", query, err)
	}
	return n
}

func TestPostgresOwnerDrawAtomicApprovalAuditAndReplay(t *testing.T) {
	rawURL := testsupport.URL(t)
	ownerDB := testsupport.Open(t, rawURL)
	defer ownerDB.Close()
	tenant := testsupport.UUID()
	branch := seedOwnerdrawBranch(t, ownerDB, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	vaultStore := NewMemoryVault()
	owner := testsupport.UUID()
	approver := testsupport.UUID()
	vaultRef := testsupport.UUID()
	if err := vaultStore.UpsertHeader(context.Background(), owner, 1, []byte{1, 2, 3}); err != nil {
		t.Fatalf("vault header: %v", err)
	}
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Vault: vaultStore, Now: func() time.Time { return now }}
	ctx := context.Background()
	ownerCaller := Caller{ID: owner, Admin: true, Permissions: map[string]bool{ActionRead: true, ActionPost: true}}
	approverCaller := Caller{ID: approver, Permissions: map[string]bool{ActionRead: true, ActionPost: true}}

	in := CreateInput{
		BranchID: branch, OperationID: "pg-od-create", Direction: DirectionDraw,
		AmountMinor: 20000000, Currency: "PKR", Purpose: "Shop stock", VaultRef: vaultRef,
		Ciphertext: []byte("sealed-owner-draw"), Nonce: []byte("123456789012"), KeyVersion: 1,
	}
	req, err := svc.CreateRequest(ctx, tenant, branch, ownerCaller, in)
	if err != nil {
		t.Fatalf("create request: %v", err)
	}
	if req.Status != StatusPending {
		t.Fatalf("new request status = %s", req.Status)
	}
	if got, _ := vaultStore.List(ctx, owner); len(got) != 1 || got[0].DeviceOperationID != vaultRef {
		t.Fatalf("vault records = %+v", got)
	}

	// The owner cannot approve. The service and the store both refuse it, and
	// no journal, draw, audit or operation row appears.
	ownerDecision := DecisionInput{BranchID: branch, OperationID: "pg-od-owner-approve"}
	if _, err := svc.Approve(ctx, tenant, branch, req.ID, ownerCaller, ownerDecision); err == nil {
		t.Fatal("owner approval succeeded")
	} else {
		var ruleErr *RuleError
		if !errors.As(err, &ruleErr) || ruleErr.Code != "second_approver_required" {
			t.Fatalf("owner approval error = %v", err)
		}
	}
	journal, err := JournalFor(req.ID, req.Direction, req.Currency, req.Purpose, req.AmountMinor)
	if err != nil {
		t.Fatalf("journal: %v", err)
	}
	storeOp := Operation{ID: "pg-od-store-owner", Kind: "ownerdraw.approve", Hash: hashJSON(struct{ Kind, RequestID string }{"ownerdraw.approve", req.ID})}
	if _, _, err := store.Approve(ctx, tenant, branch, req, owner, journal, now, storeOp); err == nil {
		t.Fatal("store owner approval succeeded")
	} else {
		var ruleErr *RuleError
		if !errors.As(err, &ruleErr) || ruleErr.Code != "second_approver_required" {
			t.Fatalf("store owner approval error = %v", err)
		}
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journals WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 0 {
		t.Fatalf("journals after owner refusal = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draws WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 0 {
		t.Fatalf("owner_draws after owner refusal = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draw_operations WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND operation_id IN ('pg-od-owner-approve','pg-od-store-owner')`, tenant, branch); n != 0 {
		t.Fatalf("operations after owner refusal = %d", n)
	}

	// A second person approves. Journal, lines, draw row, audit row, request
	// status and operation row commit together.
	approveInput := DecisionInput{BranchID: branch, OperationID: "pg-od-approve"}
	result, err := svc.Approve(ctx, tenant, branch, req.ID, approverCaller, approveInput)
	if err != nil {
		t.Fatalf("approve: %v", err)
	}
	if result.Draw == nil || result.Request.Status != StatusApproved {
		t.Fatalf("approve result = %+v", result)
	}
	draw := *result.Draw
	if draw.JournalID == "" || draw.ApprovedBy != approver || draw.AmountMinor != 20000000 {
		t.Fatalf("draw = %+v", draw)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journals WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND idempotency_key=$3`, tenant, branch, journal.IdempotencyKey); n != 1 {
		t.Fatalf("journals = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journal_lines jl JOIN school.journals j ON j.id=jl.journal_id WHERE j.tenant_id=$1::uuid AND j.idempotency_key=$2`, tenant, journal.IdempotencyKey); n != 2 {
		t.Fatalf("journal lines = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journal_lines jl JOIN school.journals j ON j.id=jl.journal_id WHERE j.tenant_id=$1::uuid AND j.idempotency_key=$2 AND ((jl.debit_minor=20000000 AND jl.credit_minor=0) OR (jl.debit_minor=0 AND jl.credit_minor=20000000))`, tenant, journal.IdempotencyKey); n != 2 {
		t.Fatalf("balanced journal lines = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM (SELECT jl.journal_id FROM school.journal_lines jl JOIN school.journals j ON j.id=jl.journal_id WHERE j.tenant_id=$1::uuid AND j.idempotency_key=$2 GROUP BY jl.journal_id HAVING sum(jl.debit_minor)=sum(jl.credit_minor)) b`, tenant, journal.IdempotencyKey); n != 1 {
		t.Fatalf("balanced journal count = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draws WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND id=$3::uuid AND approved_by=$4::uuid AND owner_user_id=$5::uuid`, tenant, branch, draw.ID, approver, owner); n != 1 {
		t.Fatalf("owner_draws = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.tenant_audit_events WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND action='owner_draw.posted' AND target_id=$3 AND request_id=$4`, tenant, branch, draw.ID, req.ID); n != 1 {
		t.Fatalf("audit rows = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draw_requests WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND id=$3::uuid AND status='approved' AND approved_by=$4::uuid AND revision=2`, tenant, branch, req.ID, approver); n != 1 {
		t.Fatalf("approved request = %d", n)
	}

	// Replaying the same operation id returns the same draw and adds no rows.
	replay, err := svc.Approve(ctx, tenant, branch, req.ID, approverCaller, approveInput)
	if err != nil {
		t.Fatalf("replay approve: %v", err)
	}
	if replay.Draw == nil || replay.Draw.ID != draw.ID || replay.Request.Status != StatusApproved {
		t.Fatalf("replay result = %+v", replay)
	}
	if replay.Draw.JournalID != draw.JournalID {
		t.Fatalf("replay journal id = %q, want %q", replay.Draw.JournalID, draw.JournalID)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journals WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 1 {
		t.Fatalf("journals after replay = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draws WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 1 {
		t.Fatalf("owner_draws after replay = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.tenant_audit_events WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND action='owner_draw.posted'`, tenant, branch); n != 1 {
		t.Fatalf("audit rows after replay = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journal_lines jl JOIN school.journals j ON j.id=jl.journal_id WHERE j.tenant_id=$1::uuid AND j.branch_id=$2::uuid`, tenant, branch); n != 2 {
		t.Fatalf("journal lines after replay = %d", n)
	}

	// A different operation on the decided request is refused and changes nothing.
	if _, err := svc.Approve(ctx, tenant, branch, req.ID, approverCaller, DecisionInput{BranchID: branch, OperationID: "pg-od-approve-2"}); err == nil {
		t.Fatal("second decision succeeded")
	} else {
		var ruleErr *RuleError
		if !errors.As(err, &ruleErr) || ruleErr.Code != "request_already_decided" {
			t.Fatalf("second decision error = %v", err)
		}
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draw_operations WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND operation_id='pg-od-approve-2'`, tenant, branch); n != 0 {
		t.Fatalf("operations after refused second decision = %d", n)
	}

	// A pending request rejection does not post a journal or a draw either.
	rejectReq, err := svc.CreateRequest(ctx, tenant, branch, ownerCaller, CreateInput{
		BranchID: branch, OperationID: "pg-od-create-reject", Direction: DirectionLoanToSchool,
		AmountMinor: 500000, Currency: "PKR", Purpose: "Building", VaultRef: testsupport.UUID(),
		Ciphertext: []byte("sealed-reject"), Nonce: []byte("123456789012"), KeyVersion: 1,
	})
	if err != nil {
		t.Fatalf("reject request: %v", err)
	}
	rejected, err := svc.Reject(ctx, tenant, branch, rejectReq.ID, approverCaller, DecisionInput{BranchID: branch, OperationID: "pg-od-reject"})
	if err != nil || rejected.Request.Status != StatusRejected || rejected.Draw != nil {
		t.Fatalf("reject = %+v err=%v", rejected, err)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draws WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 1 {
		t.Fatalf("owner_draws after rejection = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journals WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 1 {
		t.Fatalf("journals after rejection = %d", n)
	}
}

func TestPostgresOwnerDrawFailureRollsBackWholeApproval(t *testing.T) {
	rawURL := testsupport.URL(t)
	ownerDB := testsupport.Open(t, rawURL)
	defer ownerDB.Close()
	tenant := testsupport.UUID()
	branch := seedOwnerdrawBranch(t, ownerDB, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	vaultStore := NewMemoryVault()
	owner := testsupport.UUID()
	approver := testsupport.UUID()
	if err := vaultStore.UpsertHeader(context.Background(), owner, 1, []byte{1, 2, 3}); err != nil {
		t.Fatalf("vault header: %v", err)
	}
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Vault: vaultStore, Now: func() time.Time { return now }}
	ctx := context.Background()
	ownerCaller := Caller{ID: owner, Admin: true, Permissions: map[string]bool{ActionRead: true, ActionPost: true}}
	approverCaller := Caller{ID: approver, Permissions: map[string]bool{ActionRead: true, ActionPost: true}}
	req, err := svc.CreateRequest(ctx, tenant, branch, ownerCaller, CreateInput{
		BranchID: branch, OperationID: "pg-od-rollback-create", Direction: DirectionDraw,
		AmountMinor: 100000, Currency: "PKR", Purpose: "Test rollback", VaultRef: testsupport.UUID(),
		Ciphertext: []byte("sealed-rollback"), Nonce: []byte("123456789012"), KeyVersion: 1,
	})
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	// Reuse an operation id that already belongs to another kind. The store
	// inserts the operation last, so a duplicate here must roll back the
	// journal, lines, draw, audit and request update in the same transaction.
	if _, err := ownerDB.ExecContext(ctx, `
		INSERT INTO school.owner_draw_operations (tenant_id, branch_id, operation_id, kind, hash, result)
		VALUES ($1::uuid, $2::uuid, 'pg-od-dup-op', 'other.kind', 'h', '{}')`, tenant, branch); err != nil {
		t.Fatalf("seed dup operation: %v", err)
	}
	journal, err := JournalFor(req.ID, req.Direction, req.Currency, req.Purpose, req.AmountMinor)
	if err != nil {
		t.Fatalf("journal: %v", err)
	}
	op := Operation{ID: "pg-od-dup-op", Kind: "ownerdraw.approve", Hash: "hash"}
	if _, _, err := store.Approve(ctx, tenant, branch, req, approver, journal, now, op); err == nil {
		t.Fatal("approval with duplicate operation id succeeded")
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.journals WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 0 {
		t.Fatalf("journals after failed approval = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draws WHERE tenant_id=$1::uuid AND branch_id=$2::uuid`, tenant, branch); n != 0 {
		t.Fatalf("owner_draws after failed approval = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.tenant_audit_events WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND action='owner_draw.posted'`, tenant, branch); n != 0 {
		t.Fatalf("audit rows after failed approval = %d", n)
	}
	if n := countRows(t, ownerDB, `SELECT count(*) FROM school.owner_draw_requests WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND id=$3::uuid AND status='pending' AND revision=1`, tenant, branch, req.ID); n != 1 {
		t.Fatalf("pending request after failed approval = %d", n)
	}
	// The real approver can still approve the request afterwards.
	if res, err := svc.Approve(ctx, tenant, branch, req.ID, approverCaller, DecisionInput{BranchID: branch, OperationID: "pg-od-rollback-approve"}); err != nil || res.Draw == nil {
		t.Fatalf("approval after rollback = %+v err=%v", res, err)
	}
}
