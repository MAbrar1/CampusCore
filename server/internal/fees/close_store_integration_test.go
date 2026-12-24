//go:build integration

package fees

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedCashDay(t *testing.T, db *sql.DB, tenant, branch, collector string, date time.Time) string {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	id := testsupport.UUID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.cash_days
		  (id, tenant_id, branch_id, counter_code, collector_user_id, business_date,
		   opening_float_minor, currency, state)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'C-1', $4::uuid, $5, 500000, 'PKR', 'open')`,
		id, tenant, branch, collector, date.Format(time.DateOnly)); err != nil {
		t.Fatalf("seed day: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return id
}

// seedTenantUser makes an active tenant user. A receipt names one as its
// approver, and the trigger refuses a user who is not active.
func seedTenantUser(t *testing.T, db *sql.DB, tenant, id string) {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_users (id, tenant_id, subject_id, display_name, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Test User', 'active')`,
		id, tenant, "sub-"+id[:8]); err != nil {
		t.Fatalf("seed tenant user: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
}

func seedLedgerPayment(
	t *testing.T, db *sql.DB, tenant, branch, student, method, dayID string,
	amount int64, at time.Time, key string,
) {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	var day any
	if dayID != "" {
		day = dayID
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.fee_ledger_entries
		  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency, reference,
		   idempotency_key, actor_user_id, payment_method, posted_at, cash_day_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'payment', $4, 'PKR', $5, $6, $7::uuid, $8, $9, $10::uuid)`,
		tenant, branch, student, amount, key, key, testsupport.UUID(), method,
		at.UTC(), day); err != nil {
		t.Fatalf("seed payment: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
}

func TestPostgresCloseSumsTheShiftCashAndReplays(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	date := time.Date(2026, 5, 12, 0, 0, 0, 0, time.UTC)
	day := seedCashDay(t, db, tenant, branch, collector, date)

	// 1,500.00 in cash counts; 500.00 by card is in the ledger but not in the drawer.
	seedLedgerPayment(t, db, tenant, branch, student, MethodCash, day, 150000, date.Add(10*time.Hour), "cash-1")
	seedLedgerPayment(t, db, tenant, branch, student, MethodCard, day, 50000, date.Add(11*time.Hour), "card-1")

	// The store runs as the tenant runtime role, so every query passes through
	// the row-level security policies the API uses.
	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &CloseService{Store: store, Now: func() time.Time { return date.Add(20 * time.Hour) }}

	cash, err := store.CashTotal(context.Background(), tenant, branch, day, date)
	if err != nil {
		t.Fatalf("cash total: %v", err)
	}
	if cash.LinkedMinor != 150000 || cash.UnlinkedCount != 0 {
		t.Fatalf("cash = %+v, want 150000 and no unlinked", cash)
	}

	// Only the day's collector may close it.
	slip, err := svc.Close(context.Background(), tenant, branch, collector, "close-1", CloseRequest{
		CounterCode:       "C-1",
		BusinessDate:      date,
		OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("close: %v", err)
	}
	if !slip.Created || slip.TotalMinor != 650000 || slip.CashReceivedMinor != 150000 {
		t.Fatalf("slip = %+v", slip)
	}
	if slip.VerificationCode == "" || slip.SlipNo == "" {
		t.Fatalf("slip has no printed code: %+v", slip)
	}

	// The receiver's inbox sees the slip until a count is stored.
	pending, err := store.ListPendingHandovers(context.Background(), tenant, branch, []string{"cash.receive"})
	if err != nil {
		t.Fatalf("pending: %v", err)
	}
	if len(pending) != 1 || pending[0].ID != slip.ID || pending[0].TotalMinor != 650000 {
		t.Fatalf("pending = %+v", pending)
	}

	replay, err := svc.Close(context.Background(), tenant, branch, collector, "close-1", CloseRequest{
		CounterCode:       "C-1",
		BusinessDate:      date,
		OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("replay: %v", err)
	}
	if replay.Created || replay.ID != slip.ID || replay.VerificationCode != "" {
		t.Fatalf("replay = %+v", replay)
	}

	if _, err := svc.Close(context.Background(), tenant, branch, collector, "close-2", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	}); !errors.Is(err, ErrDayNotOpen) {
		t.Fatalf("second close = %v, want ErrDayNotOpen", err)
	}

	// Nothing can be added after the close: a late expense is refused.
	if _, err := store.InsertExpense(context.Background(), tenant, branch, collector, day,
		"late-expense", ExpenseInput{AmountMinor: 100}); !errors.Is(err, ErrDayNotOpen) {
		t.Fatalf("expense after close = %v, want ErrDayNotOpen", err)
	}

	// The person who raised the slip cannot receive it.
	if _, err := svc.Receive(context.Background(), tenant, branch, collector, "recv-1",
		slip.ID, []string{"cash.receive"}, ReceiveRequest{CountedMinor: 650000}); !errors.Is(err, ErrClosePerson) {
		t.Fatalf("closer receiving = %v, want ErrClosePerson", err)
	}

	receiver := testsupport.UUID()
	seedTenantUser(t, db, tenant, receiver)
	receipt, err := svc.Receive(context.Background(), tenant, branch, receiver, "recv-1",
		slip.ID, []string{"cash.receive"}, ReceiveRequest{
			CountedMinor: 650000, VerificationCode: slip.VerificationCode,
		})
	if err != nil {
		t.Fatalf("receive: %v", err)
	}
	if !receipt.Created || receipt.VarianceMinor != 0 || receipt.Outcome != OutcomeAccepted {
		t.Fatalf("receipt = %+v", receipt)
	}

	again, err := svc.Receive(context.Background(), tenant, branch, receiver, "recv-1",
		slip.ID, []string{"cash.receive"}, ReceiveRequest{
			CountedMinor: 650000, VerificationCode: slip.VerificationCode,
		})
	if err != nil {
		t.Fatalf("receipt replay: %v", err)
	}
	if again.Created || again.ID != receipt.ID {
		t.Fatalf("receipt replay = %+v", again)
	}

	pending, err = store.ListPendingHandovers(context.Background(), tenant, branch, []string{"cash.receive"})
	if err != nil {
		t.Fatalf("pending after receive: %v", err)
	}
	if len(pending) != 0 {
		t.Fatalf("pending after receive = %+v, want none", pending)
	}

	var state string
	if err := db.QueryRow(`SELECT state FROM school.cash_days WHERE id = $1::uuid`, day).Scan(&state); err != nil {
		t.Fatalf("read day: %v", err)
	}
	if state != "received" {
		t.Fatalf("day state = %s, want received", state)
	}
}

func TestPostgresOpenDayThenClose(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	date := time.Date(2026, 5, 14, 0, 0, 0, 0, time.UTC)

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &CloseService{Store: store, Now: func() time.Time { return date.Add(8 * time.Hour) }}

	// The open command replaces the seeded row, so the close works end to end.
	day, created, err := svc.Open(context.Background(), tenant, branch, collector, OpenDayRequest{
		CounterCode:       "C-1",
		BusinessDate:      date,
		Currency:          "PKR",
		OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if !created || day.ID == "" || day.State != "open" || day.CollectorID != collector {
		t.Fatalf("day = %+v created %v", day, created)
	}

	again, created, err := svc.Open(context.Background(), tenant, branch, collector, OpenDayRequest{
		CounterCode:       "C-1",
		BusinessDate:      date,
		Currency:          "PKR",
		OpeningFloatMinor: 500000,
	})
	if err != nil || created || again.ID != day.ID {
		t.Fatalf("replay = %+v created %v err %v", again, created, err)
	}

	if _, _, err := svc.Open(context.Background(), tenant, branch, testsupport.UUID(), OpenDayRequest{
		CounterCode:       "C-1",
		BusinessDate:      date,
		Currency:          "PKR",
		OpeningFloatMinor: 500000,
	}); !errors.Is(err, ErrDayOwned) {
		t.Fatalf("second cashier = %v, want ErrDayOwned", err)
	}

	seedLedgerPayment(t, db, tenant, branch, student, MethodCash, day.ID, 250000,
		date.Add(10*time.Hour), "open-1")

	slip, err := svc.Close(context.Background(), tenant, branch, collector, "close-open-1", CloseRequest{
		CounterCode:       "C-1",
		BusinessDate:      date,
		OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("close: %v", err)
	}
	if !slip.Created || slip.CashReceivedMinor != 250000 || slip.TotalMinor != 750000 {
		t.Fatalf("slip = %+v", slip)
	}

	// The close screen reads the day and the ledger cash again after a restart.
	read, cash, err := svc.Day(context.Background(), tenant, branch, collector, day.ID)
	if err != nil {
		t.Fatalf("read day: %v", err)
	}
	if read.ID != day.ID || cash.LinkedMinor != 250000 {
		t.Fatalf("day = %+v cash = %+v", read, cash)
	}
}

// The runtime role must see only its tenant and branch, and must not be able to
// write outside them. Without this, the store tests above could pass as the owner
// while the real API is blocked by a missing policy.
func TestPostgresRuntimeRoleIsScopedByRowLevelSecurity(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branchA := seedBranch(t, owner, tenant)
	branchB := seedBranch(t, owner, tenant)
	collector := testsupport.UUID()
	date := time.Date(2026, 5, 15, 0, 0, 0, 0, time.UTC)
	dayA := seedCashDay(t, owner, tenant, branchA, collector, date)
	seedCashDay(t, owner, tenant, branchB, collector, date)

	runtime := testsupport.RuntimeOpen(t, url)
	defer runtime.Close()
	var role string
	if err := runtime.QueryRow(`SELECT current_user`).Scan(&role); err != nil {
		t.Fatalf("role: %v", err)
	}
	if role != "cc_api_runtime" {
		t.Fatalf("current_user = %q, want cc_api_runtime; the test is not running under RLS", role)
	}

	// No tenant context: the policy hides every row instead of failing open.
	var withoutContext int
	if err := runtime.QueryRow(`SELECT count(*) FROM school.cash_days`).Scan(&withoutContext); err != nil {
		t.Fatalf("count without context: %v", err)
	}
	if withoutContext != 0 {
		t.Fatalf("rows without tenant context = %d, want 0", withoutContext)
	}

	ctx := context.Background()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branchA); err != nil {
		t.Fatalf("context: %v", err)
	}
	var visible int
	var onlyID string
	if err := tx.QueryRowContext(ctx, `SELECT count(*), coalesce(min(id::text), '') FROM school.cash_days`).
		Scan(&visible, &onlyID); err != nil {
		t.Fatalf("count in branch: %v", err)
	}
	if visible != 1 || onlyID != dayA {
		t.Fatalf("branch sees %d rows (%s), want only %s", visible, onlyID, dayA)
	}

	// A write aimed at the other branch fails the WITH CHECK policy.
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.cash_days
		  (tenant_id, branch_id, counter_code, collector_user_id, business_date,
		   opening_float_minor, currency, state)
		VALUES ($1::uuid, $2::uuid, 'C-9', $3::uuid, $4, 0, 'PKR', 'open')`,
		tenant, branchB, collector, date.Format(time.DateOnly))
	if err == nil {
		t.Fatal("the runtime role wrote a cash day in another branch")
	}

}

func TestPostgresReopenAndVerifyCode(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	reviewer := testsupport.UUID()
	approver := testsupport.UUID()
	seedTenantUser(t, db, tenant, reviewer)
	seedTenantUser(t, db, tenant, approver)
	date := time.Date(2026, 5, 16, 0, 0, 0, 0, time.UTC)
	day := seedCashDay(t, db, tenant, branch, collector, date)
	seedLedgerPayment(t, db, tenant, branch, student, MethodCash, day, 150000,
		date.Add(10*time.Hour), "reopen-cash-1")

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &CloseService{Store: store, Now: func() time.Time { return date.Add(20 * time.Hour) }}
	ctx := context.Background()

	zone, err := store.BranchTimezone(ctx, tenant, branch)
	if err != nil || zone != "Asia/Karachi" {
		t.Fatalf("zone = %q err %v, want Asia/Karachi", zone, err)
	}

	slip, err := svc.Close(ctx, tenant, branch, collector, "reopen-close-1", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("close: %v", err)
	}

	ok, err := store.HandoverCodeMatches(ctx, tenant, branch, slip.SlipNo, slip.VerificationCode)
	if err != nil || !ok {
		t.Fatalf("the printed code did not match: %v %v", ok, err)
	}
	ok, err = store.HandoverCodeMatches(ctx, tenant, branch, slip.SlipNo, "WRONG999")
	if err != nil || ok {
		t.Fatalf("a wrong code matched: %v %v", ok, err)
	}

	if _, err := store.ReopenCashDay(ctx, tenant, branch, reviewer, day,
		"the drawer was counted twice", "reopen-key-0", reviewer); err == nil {
		t.Fatal("a reopen approved by its own actor was stored")
	}

	opened, err := store.ReopenCashDay(ctx, tenant, branch, reviewer, day, "the drawer was counted twice", "reopen-key-1", approver)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	if opened.State != "open" {
		t.Fatalf("state = %s, want open", opened.State)
	}
	again, err := store.ReopenCashDay(ctx, tenant, branch, reviewer, day, "the drawer was counted twice", "reopen-key-1", approver)
	if err != nil || again.ID != day {
		t.Fatalf("reopen replay = %+v err %v", again, err)
	}

	// The superseded slip no longer waits for a count.
	pending, err := store.ListPendingHandovers(ctx, tenant, branch, []string{"cash.receive"})
	if err != nil {
		t.Fatalf("pending: %v", err)
	}
	if len(pending) != 0 {
		t.Fatalf("pending after reopen = %+v, want none", pending)
	}

	// A reopened day can be closed again; the old slip stays as history.
	second, err := svc.Close(ctx, tenant, branch, collector, "reopen-close-2", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("second close: %v", err)
	}
	if !second.Created || second.ID == slip.ID {
		t.Fatalf("second slip = %+v", second)
	}

	if _, err := svc.Receive(ctx, tenant, branch, reviewer, "reopen-recv-1", second.ID,
		[]string{"cash.receive"}, ReceiveRequest{
			CountedMinor: second.TotalMinor, VerificationCode: second.VerificationCode,
		}); err != nil {
		t.Fatalf("receive: %v", err)
	}
	if _, err := store.ReopenCashDay(ctx, tenant, branch, reviewer, day, "not allowed after a count", "reopen-key-2", approver); !errors.Is(err, ErrNotReopenable) {
		t.Fatalf("reopen of a received day = %v, want ErrNotReopenable", err)
	}
}

// seedExpenseCategory creates an active category with a per-entry cap.
func seedExpenseCategory(t *testing.T, db *sql.DB, tenant, branch string, capMinor int64) string {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	id := testsupport.UUID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.expense_categories
		  (id, tenant_id, branch_id, name, per_entry_cap_minor)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'Tea', $4)`,
		id, tenant, branch, capMinor); err != nil {
		t.Fatalf("seed category: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return id
}

func TestPostgresExpensesRespectCapsAndApproval(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	decider := testsupport.UUID()
	seedTenantUser(t, db, tenant, decider)
	category := seedExpenseCategory(t, db, tenant, branch, 50000)
	date := time.Date(2026, 5, 18, 0, 0, 0, 0, time.UTC)
	day := seedCashDay(t, db, tenant, branch, collector, date)
	seedLedgerPayment(t, db, tenant, branch, student, MethodCash, day, 150000,
		date.Add(10*time.Hour), "expense-cash-1")

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &CloseService{Store: store, Now: func() time.Time { return date.Add(20 * time.Hour) }}
	ctx := context.Background()

	categories, err := store.ExpenseCategories(ctx, tenant, branch)
	if err != nil || len(categories) != 1 || categories[0].PerEntryCapMinor == nil {
		t.Fatalf("categories = %+v err %v", categories, err)
	}

	// 750.00 is above the 500.00 cap, so it waits for a decision.
	expense, err := store.InsertExpense(ctx, tenant, branch, collector, day, "expense-1", ExpenseInput{
		CategoryID: category, AmountMinor: 75000, Note: "tea for the guards",
	})
	if err != nil {
		t.Fatalf("insert expense: %v", err)
	}
	if !expense.NeedsApproval || expense.CategoryLabel != "Tea" {
		t.Fatalf("expense = %+v", expense)
	}

	totals, err := store.CloseableExpenses(ctx, tenant, branch, day)
	if err != nil || totals.PendingCount != 1 || totals.ApprovedMinor != 0 {
		t.Fatalf("totals = %+v err %v", totals, err)
	}

	_, err = svc.Close(ctx, tenant, branch, collector, "expense-close-1", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	})
	if !errors.Is(err, ErrExpensePending) {
		t.Fatalf("close with a pending expense = %v, want ErrExpensePending", err)
	}

	// The person who entered the expense cannot approve it.
	if _, err := store.DecideExpense(ctx, tenant, branch, collector, expense.ID, "approved", ""); !errors.Is(err, ErrExpenseSelfDecide) {
		t.Fatalf("self decision = %v, want ErrExpenseSelfDecide", err)
	}

	approved, err := store.DecideExpense(ctx, tenant, branch, decider, expense.ID, "approved", "the guards were paid overtime")
	if err != nil {
		t.Fatalf("approve: %v", err)
	}
	if approved.Decision != "approved" {
		t.Fatalf("decision = %+v", approved)
	}

	totals, err = store.CloseableExpenses(ctx, tenant, branch, day)
	if err != nil || totals.PendingCount != 0 || totals.ApprovedMinor != 75000 {
		t.Fatalf("totals after approval = %+v err %v", totals, err)
	}

	slip, err := svc.Close(ctx, tenant, branch, collector, "expense-close-2", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("close: %v", err)
	}
	if slip.ExpensesMinor != 75000 || slip.TotalMinor != 575000 {
		t.Fatalf("slip = %+v", slip)
	}

	// The receipt names the active tenant user as approver, not only a token id.
	seedTenantUser(t, db, tenant, collector)
	receiver := testsupport.UUID()
	seedTenantUser(t, db, tenant, receiver)
	receipt, err := svc.Receive(ctx, tenant, branch, receiver, "expense-recv-1", slip.ID,
		[]string{"cash.receive"}, ReceiveRequest{
			CountedMinor: slip.TotalMinor, VerificationCode: slip.VerificationCode,
		})
	if err != nil {
		t.Fatalf("receive: %v", err)
	}
	if receipt.ApproverID != receiver {
		t.Fatalf("approver = %q, want %q", receipt.ApproverID, receiver)
	}
}

func TestPostgresClosedDayGuardRefusesABackDatedReceipt(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	date := time.Date(2026, 5, 17, 0, 0, 0, 0, time.UTC)
	seedCashDay(t, db, tenant, branch, collector, date)

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &CloseService{Store: store, Now: func() time.Time { return date.Add(20 * time.Hour) }}
	if _, err := svc.Close(context.Background(), tenant, branch, collector, "guard-close-1", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	}); err != nil {
		t.Fatalf("close: %v", err)
	}

	// A second cash receipt for the closed branch date must be refused by the
	// database trigger, even when it arrives from another writer.
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.fee_ledger_entries
		  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency, reference,
		   idempotency_key, actor_user_id, payment_method, posted_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'payment', 10000, 'PKR', 'late cash',
		        'guard-late-1', $4::uuid, 'cash', $5)`,
		tenant, branch, student, testsupport.UUID(), date.Add(10*time.Hour))
	if err == nil || sqlStateOf(err) != "CC001" {
		t.Fatalf("back-dated receipt = %v, want CC001", err)
	}
}

func TestPostgresCashTotalUsesTheBranchDate(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	date := time.Date(2026, 5, 13, 0, 0, 0, 0, time.UTC)
	day := seedCashDay(t, db, tenant, branch, collector, date)

	// 00:30 on 13 May in Karachi is 19:30 UTC on 12 May. The UTC date would put
	// this cash on the wrong shift.
	seedLedgerPayment(t, db, tenant, branch, student, MethodCash, "", 25000,
		time.Date(2026, 5, 12, 19, 30, 0, 0, time.UTC), "branch-date-1")

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	total, err := store.CashTotal(context.Background(), tenant, branch, day, date)
	if err != nil {
		t.Fatalf("cash total: %v", err)
	}
	if total.UnlinkedCount != 1 || total.UnlinkedMinor != 25000 {
		t.Fatalf("cash = %+v, want the payment on the Karachi date", total)
	}
}

func TestPostgresCloseRefusesUnlinkedCash(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	date := time.Date(2026, 5, 13, 0, 0, 0, 0, time.UTC)
	day := seedCashDay(t, db, tenant, branch, collector, date)

	// One cash payment has no cash day: the close must not ignore it.
	seedLedgerPayment(t, db, tenant, branch, student, MethodCash, "", 25000, date.Add(9*time.Hour), "unlinked-1")

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &CloseService{Store: store, Now: func() time.Time { return date.Add(20 * time.Hour) }}

	total, err := store.CashTotal(context.Background(), tenant, branch, day, date)
	if err != nil {
		t.Fatalf("cash total: %v", err)
	}
	if total.LinkedMinor != 0 || total.UnlinkedCount != 1 || total.UnlinkedMinor != 25000 {
		t.Fatalf("cash = %+v", total)
	}

	_, err = svc.Close(context.Background(), tenant, branch, collector, "close-1", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	})
	if !errors.Is(err, ErrUnlinkedCash) {
		t.Fatalf("close = %v, want ErrUnlinkedCash", err)
	}
}

// seedBranchUser creates a tenant user with an active branch role, so the user
// appears in the approver picker. The inactive case proves the filter.
func seedBranchUser(t *testing.T, db *sql.DB, tenant, branch, name, status string) string {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	user := testsupport.UUID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_users (id, tenant_id, subject_id, display_name, status)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5)`,
		user, tenant, "sub-"+user[:8], name, status); err != nil {
		t.Fatalf("seed tenant user: %v", err)
	}
	role := testsupport.UUID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.roles (id, tenant_id, role_code, display_label)
		VALUES ($1::uuid, $2::uuid, $3, 'Cashier' )`,
		role, tenant, "cashier-"+role[:8]); err != nil {
		t.Fatalf("seed role: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.user_branch_roles
		  (tenant_id, branch_id, user_id, role_id, granted_by)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid)`,
		tenant, branch, user, role, testsupport.UUID()); err != nil {
		t.Fatalf("seed branch role: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return user
}

func TestPostgresPendingExpensesAndHistoryReads(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	otherBranch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	collector := testsupport.UUID()
	decider := testsupport.UUID()
	receiver := testsupport.UUID()
	seedTenantUser(t, db, tenant, decider)
	seedTenantUser(t, db, tenant, receiver)
	category := seedExpenseCategory(t, db, tenant, branch, 50000)
	otherCategory := seedExpenseCategory(t, db, tenant, otherBranch, 50000)
	date := time.Date(2026, 5, 19, 0, 0, 0, 0, time.UTC)
	day := seedCashDay(t, db, tenant, branch, collector, date)
	otherDay := seedCashDay(t, db, tenant, otherBranch, collector, date)
	seedLedgerPayment(t, db, tenant, branch, student, MethodCash, day, 150000,
		date.Add(10*time.Hour), "reads-cash-1")

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &CloseService{Store: store, Now: func() time.Time { return date.Add(20 * time.Hour) }}
	ctx := context.Background()

	// An open day never appears in the history.
	history, err := store.CashDayHistory(ctx, tenant, branch, []string{"cash.history"})
	if err != nil {
		t.Fatalf("history of open days: %v", err)
	}
	if len(history) != 0 {
		t.Fatalf("open day in history: %+v", history)
	}

	expense, err := store.InsertExpense(ctx, tenant, branch, collector, day, "pending-expense-1", ExpenseInput{
		CategoryID: category, AmountMinor: 75000, Note: "tea for the guards",
	})
	if err != nil {
		t.Fatalf("insert expense: %v", err)
	}
	if _, err := store.InsertExpense(ctx, tenant, otherBranch, collector, otherDay, "pending-expense-2", ExpenseInput{
		CategoryID: otherCategory, AmountMinor: 75000,
	}); err != nil {
		t.Fatalf("insert other branch expense: %v", err)
	}

	pending, err := store.ListPendingExpenses(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("pending expenses: %v", err)
	}
	if len(pending) != 1 || pending[0].ID != expense.ID {
		t.Fatalf("pending = %+v, want only this branch's expense", pending)
	}
	if pending[0].CounterCode != "C-1" || pending[0].BusinessDate != "2026-05-19" {
		t.Fatalf("pending context = %+v", pending[0])
	}
	if pending[0].PhotoFileID != "" {
		t.Fatalf("unexpected photo = %q", pending[0].PhotoFileID)
	}

	if _, err := store.DecideExpense(ctx, tenant, branch, decider, expense.ID, "approved", ""); err != nil {
		t.Fatalf("approve: %v", err)
	}
	pending, err = store.ListPendingExpenses(ctx, tenant, branch)
	if err != nil || len(pending) != 0 {
		t.Fatalf("pending after approval = %+v err %v", pending, err)
	}

	slip, err := svc.Close(ctx, tenant, branch, collector, "reads-close-1", CloseRequest{
		CounterCode: "C-1", BusinessDate: date, OpeningFloatMinor: 500000,
	})
	if err != nil {
		t.Fatalf("close: %v", err)
	}
	receipt, err := svc.Receive(ctx, tenant, branch, receiver, "reads-recv-1", slip.ID,
		[]string{"cash.receive"}, ReceiveRequest{
			CountedMinor: slip.TotalMinor - 5000, VarianceReason: "short by 50",
			Outcome: OutcomeDisputed, VerificationCode: slip.VerificationCode,
		})
	if err != nil {
		t.Fatalf("receive: %v", err)
	}

	// An auditor with only cash.history reads the closed day and its approver.
	history, err = store.CashDayHistory(ctx, tenant, branch, []string{"cash.history"})
	if err != nil {
		t.Fatalf("history: %v", err)
	}
	if len(history) != 1 {
		t.Fatalf("history = %+v, want one day", history)
	}
	row := history[0]
	if row.CashDayID != day || row.SlipNo != slip.SlipNo || row.State != "disputed" {
		t.Fatalf("history row = %+v", row)
	}
	if row.TotalMinor != slip.TotalMinor || row.CountedMinor != slip.TotalMinor-5000 || row.VarianceMinor != -5000 {
		t.Fatalf("history amounts = %+v", row)
	}
	if row.ApproverID != receiver || row.Outcome != OutcomeDisputed || row.Reason != "short by 50" {
		t.Fatalf("history outcome/approver = %+v", row)
	}
	if row.ApproverName != "Test User" {
		t.Fatalf("history approver name = %q, want the display name", row.ApproverName)
	}
	if receipt.ApproverID != receiver {
		t.Fatalf("receipt approver = %q", receipt.ApproverID)
	}

	// The audit policy lets cash.history read a receipt but never write one.
	auditorReceiptChecks(t, url, tenant, branch, "cash.history", slip.ID, func(count int, insertErr error) {
		if count != 1 {
			t.Fatalf("cash.history saw %d receipts, want 1", count)
		}
		if insertErr == nil {
			t.Fatal("cash.history wrote a receipt")
		}
	})
}

// auditorReceiptChecks runs the auditor's two receipt checks in one transaction
// under the runtime role, so the row policy is proven and not assumed.
func auditorReceiptChecks(
	t *testing.T, url, tenant, branch, permissions, slipID string,
	check func(count int, insertErr error),
) {
	t.Helper()
	runtime := testsupport.RuntimeOpen(t, url)
	defer runtime.Close()
	ctx := context.Background()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT set_config('app.permissions', $1, true)`, permissions); err != nil {
		t.Fatalf("permissions: %v", err)
	}
	var count int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.cash_handover_receipts`).Scan(&count); err != nil {
		t.Fatalf("count receipts: %v", err)
	}
	_, insertErr := tx.ExecContext(ctx, `
		INSERT INTO school.cash_handover_receipts
		  (tenant_id, branch_id, handover_id, received_by, approver_user_id,
		   counted_minor, expected_minor, outcome, reason, idempotency_key)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $4::uuid, 0, 0, 'accepted', NULL, 'auditor-write-1')`,
		tenant, branch, slipID, testsupport.UUID())
	check(count, insertErr)
}

func TestPostgresPhotoIdempotencyAndRead(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	otherBranch := seedBranch(t, db, tenant)
	uploader := testsupport.UUID()
	seedTenantUser(t, db, tenant, uploader)

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	ctx := context.Background()
	jpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}

	first, err := store.InsertExpensePhoto(ctx, tenant, branch, uploader, "image/jpeg", jpeg, "photo-key-1")
	if err != nil {
		t.Fatalf("insert photo: %v", err)
	}
	again, err := store.InsertExpensePhoto(ctx, tenant, branch, uploader, "image/jpeg", jpeg, "photo-key-1")
	if err != nil || again != first {
		t.Fatalf("photo retry = %q err %v, want %q", again, err, first)
	}
	other, err := store.InsertExpensePhoto(ctx, tenant, branch, uploader, "image/jpeg", jpeg, "photo-key-2")
	if err != nil || other == first {
		t.Fatalf("second key photo = %q err %v", other, err)
	}

	contentType, data, err := store.ExpensePhoto(ctx, tenant, branch, first)
	if err != nil || contentType != "image/jpeg" || len(data) != len(jpeg) {
		t.Fatalf("read photo = %q %d err %v", contentType, len(data), err)
	}
	if _, _, err := store.ExpensePhoto(ctx, tenant, otherBranch, first); !errors.Is(err, ErrPhotoAbsent) {
		t.Fatalf("other branch read = %v, want ErrPhotoAbsent", err)
	}
}

func TestPostgresApproversListsOnlyActiveBranchUsers(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	otherBranch := seedBranch(t, db, tenant)
	active := seedBranchUser(t, db, tenant, branch, "Sana Principal", "active")
	seedBranchUser(t, db, tenant, branch, "Old User", "disabled")
	seedBranchUser(t, db, tenant, otherBranch, "Other Branch", "active")

	store, err := NewPostgres(testsupport.RuntimeURL(t, url))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	rows, err := store.ListApprovers(context.Background(), tenant, branch)
	if err != nil {
		t.Fatalf("approvers: %v", err)
	}
	if len(rows) != 1 || rows[0].ID != active || rows[0].DisplayName != "Sana Principal" {
		t.Fatalf("approvers = %+v", rows)
	}
}
