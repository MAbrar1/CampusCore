//go:build integration

package library

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedLibraryBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Library Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "l"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresLibraryPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedLibraryBranch(t, owner, tenant)
	otherBranch := seedLibraryBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	book, err := svc.AddBook(ctx, tenant, branch, "lib-1", BookInput{
		OperationID: "pg-book", Title: "PG Book", Author: "Author", QRCode: "PG-QR-1", TotalCopies: 2,
	})
	if err != nil {
		t.Fatalf("book: %v", err)
	}
	issueInput := IssueInput{OperationID: "pg-issue", QRCode: "PG-QR-1", StudentID: "s-1", GuardianID: "g-1"}
	loan, err := svc.IssueBook(ctx, tenant, branch, "lib-1", issueInput)
	if err != nil {
		t.Fatalf("issue: %v", err)
	}
	visit, err := svc.PreRegisterVisitor(ctx, tenant, branch, "lib-1", VisitorInput{
		OperationID: "pg-visit", VisitorName: "PG Visitor", HostName: "Ms Khan", Purpose: "Meeting",
	})
	if err != nil {
		t.Fatalf("visitor: %v", err)
	}

	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	view, err := (&Service{Store: restarted, Now: func() time.Time { return now }}).Overview(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("overview after restart: %v", err)
	}
	if len(view.Books) != 1 || view.Books[0].AvailableQty != 1 || len(view.Loans) != 1 || len(view.Visits) != 1 || view.Visits[0].PassCode != visit.PassCode {
		t.Fatalf("persisted view = %+v", view)
	}
	replayed, err := (&Service{Store: restarted, Now: func() time.Time { return now }}).IssueBook(ctx, tenant, branch, "lib-1", issueInput)
	if err != nil || replayed.ID != loan.ID {
		t.Fatalf("issue replay after restart = %+v err=%v", replayed, err)
	}
	view, _ = (&Service{Store: restarted, Now: func() time.Time { return now }}).Overview(ctx, tenant, branch)
	if len(view.Loans) != 1 || view.Books[0].AvailableQty != 1 || view.Books[0].ID != book.ID {
		t.Fatalf("replay duplicated issue: %+v", view)
	}

	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "lib-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Books) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Books) != 0 {
		t.Fatalf("other tenant = %+v err=%v", otherTenantState, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.library_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.library_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, otherBranch); err != nil {
		t.Fatalf("branch context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.library_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-branch visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.library_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM school.library_state`); err == nil {
		t.Fatalf("runtime delete succeeded")
	}
}
