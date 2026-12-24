//go:build integration

package ledger

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedLedger(t *testing.T, db *sql.DB) (tenant, branch, cash, income string) {
	t.Helper()
	ctx := context.Background()
	tenant = testsupport.UUID()
	branch = testsupport.UUID()

	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("seed begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("seed context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, 'main', 'Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	cash = insertAccount(t, ctx, tx, tenant, "cash", "asset")
	income = insertAccount(t, ctx, tx, tenant, "fee_income", "income")
	if err := tx.Commit(); err != nil {
		t.Fatalf("seed commit: %v", err)
	}
	return tenant, branch, cash, income
}

func insertAccount(t *testing.T, ctx context.Context, tx *sql.Tx, tenant, code, kind string) string {
	t.Helper()
	var id string
	if err := tx.QueryRowContext(ctx, `
		INSERT INTO school.ledger_accounts (tenant_id, code, name, kind)
		VALUES ($1::uuid, $2, $3, $4) RETURNING id::text`,
		tenant, code, strings.ToUpper(code), kind).Scan(&id); err != nil {
		t.Fatalf("seed account %s: %v", code, err)
	}
	return id
}

func feePosting(tenant, branch, cash, income, key string) Posting {
	return Posting{
		TenantID: tenant, BranchID: branch, PostedBy: testsupport.UUID(),
		IdempotencyKey: key, Currency: "PKR", Memo: "term fee",
		Lines: []PostingLine{
			{AccountID: cash, DebitMinor: 500000},
			{AccountID: income, CreditMinor: 500000},
		},
	}
}

func countJournals(t *testing.T, db *sql.DB, tenant string) int {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("count begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, ""); err != nil {
		t.Fatalf("count context: %v", err)
	}
	var n int
	if err := tx.QueryRowContext(ctx,
		`SELECT count(*) FROM school.journals WHERE tenant_id = $1::uuid`, tenant).Scan(&n); err != nil {
		t.Fatalf("count: %v", err)
	}
	return n
}

func TestPostgresPostAndBalance(t *testing.T) {
	db := testsupport.Open(t, testsupport.URL(t))
	defer db.Close()
	store, err := NewPostgres(testsupport.URL(t))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	tenant, branch, cash, income := seedLedger(t, db)
	ctx := context.Background()

	posted, err := store.Post(ctx, feePosting(tenant, branch, cash, income, "fee-1"))
	if err != nil {
		t.Fatalf("post: %v", err)
	}
	if posted.ID == "" || posted.PostedAt.IsZero() {
		t.Fatalf("post returned no id or time: %+v", posted)
	}
	if len(posted.Lines) != 2 || posted.Lines[0].LineNo != 1 || posted.Lines[1].LineNo != 2 {
		t.Fatalf("posted lines: %+v", posted.Lines)
	}

	bal, err := store.Balance(ctx, tenant, branch, cash, time.Time{})
	if err != nil {
		t.Fatalf("balance cash: %v", err)
	}
	if bal != 500000 {
		t.Fatalf("cash balance = %d, want 500000", bal)
	}
	bal, err = store.Balance(ctx, tenant, branch, income, time.Time{})
	if err != nil {
		t.Fatalf("balance income: %v", err)
	}
	if bal != -500000 {
		t.Fatalf("income balance = %d, want -500000", bal)
	}

	// Before the posting the account has no balance; after it, the balance is full.
	before, err := store.Balance(ctx, tenant, branch, cash, time.Now().Add(-time.Hour))
	if err != nil {
		t.Fatalf("balance before: %v", err)
	}
	if before != 0 {
		t.Fatalf("balance before posting = %d, want 0", before)
	}
	after, err := store.Balance(ctx, tenant, branch, cash, time.Now().Add(time.Hour))
	if err != nil {
		t.Fatalf("balance after: %v", err)
	}
	if after != 500000 {
		t.Fatalf("balance after posting = %d, want 500000", after)
	}

	got, err := store.Get(ctx, tenant, branch, posted.ID)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if got.IdempotencyKey != "fee-1" || len(got.Lines) != 2 {
		t.Fatalf("get: %+v", got)
	}
}

func TestPostgresBranchScopeIsEnforced(t *testing.T) {
	db := testsupport.Open(t, testsupport.URL(t))
	defer db.Close()
	store, err := NewPostgres(testsupport.URL(t))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	tenant, branch, cash, income := seedLedger(t, db)
	ctx := context.Background()
	posted, err := store.Post(ctx, feePosting(tenant, branch, cash, income, "scope-1"))
	if err != nil {
		t.Fatalf("post: %v", err)
	}

	// A second branch exists, but nothing is posted there.
	other := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	if err := setTenantContext(ctx, tx, tenant, other); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, 'other', 'Other Campus', 'Asia/Karachi', 'active')`,
		other, tenant); err != nil {
		t.Fatalf("seed other branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}

	if _, err := store.Get(ctx, tenant, other, posted.ID); !errors.Is(err, ErrUnknown) {
		t.Fatalf("Get from another branch error = %v, want ErrUnknown", err)
	}
	bal, err := store.Balance(ctx, tenant, other, cash, time.Time{})
	if err != nil {
		t.Fatalf("balances: %v", err)
	}
	if bal != 0 {
		t.Fatalf("balance in another branch = %d, want 0", bal)
	}
}

func TestPostgresUnknownAccountMapsToErrAccount(t *testing.T) {
	db := testsupport.Open(t, testsupport.URL(t))
	defer db.Close()
	store, err := NewPostgres(testsupport.URL(t))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	tenant, branch, cash, income := seedLedger(t, db)
	ctx := context.Background()

	// A UUID that is not an account violates the foreign key (SQLSTATE 23503).
	missing := feePosting(tenant, branch, cash, income, "missing-account")
	missing.Lines[0].AccountID = testsupport.UUID()
	if _, err := store.Post(ctx, missing); !errors.Is(err, ErrAccount) {
		t.Fatalf("unknown account error = %v, want ErrAccount", err)
	}

	// Text that is not a UUID fails to parse (SQLSTATE 22P02).
	invalid := feePosting(tenant, branch, cash, income, "invalid-account")
	invalid.Lines[1].AccountID = "not-a-uuid"
	if _, err := store.Post(ctx, invalid); !errors.Is(err, ErrAccount) {
		t.Fatalf("invalid account error = %v, want ErrAccount", err)
	}
	if n := countJournals(t, db, tenant); n != 0 {
		t.Fatalf("a refused posting left %d journal(s)", n)
	}
}

func TestPostgresUnbalancedRejectedInGo(t *testing.T) {
	db := testsupport.Open(t, testsupport.URL(t))
	defer db.Close()
	store, err := NewPostgres(testsupport.URL(t))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	tenant, branch, cash, income := seedLedger(t, db)
	bad := feePosting(tenant, branch, cash, income, "bad-1")
	bad.Lines[1].CreditMinor = 499999

	if _, err := store.Post(context.Background(), bad); !errors.Is(err, ErrUnbalanced) {
		t.Fatalf("unbalanced posting error = %v, want ErrUnbalanced", err)
	}
	if n := countJournals(t, db, tenant); n != 0 {
		t.Fatalf("a refused posting left %d journal(s)", n)
	}
}

func TestPostgresUnbalancedRejectedInSQL(t *testing.T) {
	db := testsupport.Open(t, testsupport.URL(t))
	defer db.Close()
	tenant, branch, cash, income := seedLedger(t, db)
	ctx := context.Background()

	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	var id string
	if err := tx.QueryRowContext(ctx, `
		INSERT INTO school.journals
		  (tenant_id, branch_id, currency, idempotency_key, posted_by)
		VALUES ($1::uuid, $2::uuid, 'PKR', 'sql-bad', gen_random_uuid())
		RETURNING id::text`, tenant, branch).Scan(&id); err != nil {
		t.Fatalf("insert journal: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.journal_lines
		  (tenant_id, journal_id, line_no, account_id, debit_minor, credit_minor)
		VALUES ($1::uuid, $2::uuid, 1, $3::uuid, 5, 0),
		       ($1::uuid, $2::uuid, 2, $4::uuid, 0, 4)`, tenant, id, cash, income); err != nil {
		t.Fatalf("insert lines: %v", err)
	}
	// The deferred trigger fires at commit; the database itself refuses the entry.
	err = tx.Commit()
	if err == nil || !strings.Contains(err.Error(), "unbalanced") {
		t.Fatalf("SQL unbalanced commit error = %v, want unbalanced", err)
	}
	if n := countJournals(t, db, tenant); n != 0 {
		t.Fatalf("a refused SQL entry left %d journal(s)", n)
	}
}

func TestPostgresDuplicateKeyReturnsFirst(t *testing.T) {
	db := testsupport.Open(t, testsupport.URL(t))
	defer db.Close()
	store, err := NewPostgres(testsupport.URL(t))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	tenant, branch, cash, income := seedLedger(t, db)
	ctx := context.Background()
	posting := feePosting(tenant, branch, cash, income, "retry-1")

	first, err := store.Post(ctx, posting)
	if err != nil {
		t.Fatalf("first post: %v", err)
	}
	second, err := store.Post(ctx, posting)
	if err != nil {
		t.Fatalf("retried post: %v", err)
	}
	if second.ID != first.ID {
		t.Fatalf("duplicate key returned id %s, want the first id %s", second.ID, first.ID)
	}
	if !second.PostedAt.Equal(first.PostedAt) {
		t.Fatalf("duplicate key changed posted_at: %v then %v", first.PostedAt, second.PostedAt)
	}
	if len(second.Lines) != 2 {
		t.Fatalf("duplicate key returned %d lines, want 2", len(second.Lines))
	}
	if n := countJournals(t, db, tenant); n != 1 {
		t.Fatalf("retry stored %d journals, want 1", n)
	}
}

func TestPostgresPostedRowsAreImmutable(t *testing.T) {
	db := testsupport.Open(t, testsupport.URL(t))
	defer db.Close()
	store, err := NewPostgres(testsupport.URL(t))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	tenant, branch, cash, income := seedLedger(t, db)
	ctx := context.Background()
	posted, err := store.Post(ctx, feePosting(tenant, branch, cash, income, "immutable-1"))
	if err != nil {
		t.Fatalf("post: %v", err)
	}

	// A refused statement aborts its transaction, so each attempt gets a fresh one.
	for _, statement := range []string{
		`UPDATE school.journals SET memo = 'changed' WHERE id = $1::uuid`,
		`DELETE FROM school.journal_lines WHERE journal_id = $1::uuid`,
	} {
		tx, err := db.BeginTx(ctx, nil)
		if err != nil {
			t.Fatalf("begin: %v", err)
		}
		if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
			_ = tx.Rollback()
			t.Fatalf("context: %v", err)
		}
		_, err = tx.ExecContext(ctx, statement, posted.ID)
		_ = tx.Rollback()
		if err == nil {
			t.Fatalf("statement was accepted: %s", statement)
		}
		if !strings.Contains(err.Error(), "append-only") {
			t.Fatalf("statement error = %v, want append-only", err)
		}
	}
}
