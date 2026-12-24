//go:build integration

package fees

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedStudent(t *testing.T, db *sql.DB, tenant, branch string) string {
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
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Test Learner', 'active')`,
		id, tenant, branch, "adm-"+id[:8]); err != nil {
		t.Fatalf("seed student: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return id
}

func seedBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func testPlan(tenant, branch string) Plan {
	return Plan{
		ID: testsupport.UUID(), TenantID: tenant, BranchID: branch, Version: 1,
		Currency: "PKR", Cycle: "monthly",
		Heads: []Head{{Code: "tuition", Name: "Tuition", Amount: pkr(500000)}},
	}
}

func period(t *testing.T) Period {
	t.Helper()
	p, err := NewPeriod(2026, time.April)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func TestPostgresSaveRestartCreatesNoDuplicate(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	studentA := seedStudent(t, db, tenant, branch)
	studentB := seedStudent(t, db, tenant, branch)

	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	plan := testPlan(tenant, branch)
	run, err := Generate(RunInput{
		Plan: plan, Period: period(t),
		Students: []Student{{ID: studentA}, {ID: studentB}},
	})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}

	first, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers)
	if err != nil {
		t.Fatalf("save: %v", err)
	}
	if len(first.Created) != 2 || len(first.Existing) != 0 {
		t.Fatalf("first save created %d, existing %d", len(first.Created), len(first.Existing))
	}
	firstID, firstAt := first.Created[0].ID, first.Created[0].PostedAt
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	// A new process opens the same database and reruns the same period.
	restarted, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("restart store: %v", err)
	}
	defer restarted.Close()
	second, err := restarted.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers)
	if err != nil {
		t.Fatalf("rerun save: %v", err)
	}
	if len(second.Created) != 0 || len(second.Existing) != 2 {
		t.Fatalf("rerun created %d, existing %d", len(second.Created), len(second.Existing))
	}
	for _, v := range second.Existing {
		if v.Amount.Minor != 500000 {
			t.Fatalf("existing amount = %d, want 500000", v.Amount.Minor)
		}
	}
	if second.Existing[0].ID != firstID || !second.Existing[0].PostedAt.Equal(firstAt) {
		t.Fatalf("rerun returned a different row: %+v", second.Existing[0])
	}

	rows, err := restarted.List(context.Background(), tenant, branch, period(t))
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 2 {
		t.Fatalf("stored %d vouchers, want 2", len(rows))
	}
}

func TestPostgresKeepsVoucherHeadsAndDiscounts(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)

	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	plan := testPlan(tenant, branch)
	plan.Heads = []Head{
		{Code: "tuition", Name: "Tuition", Amount: pkr(500000)},
		{Code: "exam", Name: "Exam fee", Class: "Grade 7", Amount: pkr(50000)},
	}
	plan.Concessions = []Concession{{Kind: KindStaffChild, Percent: 10}}
	run, err := Generate(RunInput{
		Plan: plan, Period: period(t),
		Students: []Student{{
			ID: student, Class: "Grade 7", Concessions: []string{KindStaffChild},
		}},
	})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	if run.Vouchers[0].Total.Minor != 495000 {
		t.Fatalf("total = %d, want 495000", run.Vouchers[0].Total.Minor)
	}
	if _, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers); err != nil {
		t.Fatalf("save: %v", err)
	}
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	// A reprint reads the stored breakdown, not the plan that produced it.
	restarted, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("restart store: %v", err)
	}
	defer restarted.Close()
	got, err := restarted.Get(context.Background(), tenant, branch, run.Vouchers[0].Key)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if len(got.Lines) != 2 || len(got.Discounts) != 1 {
		t.Fatalf("stored %d heads and %d discounts, want 2 and 1", len(got.Lines), len(got.Discounts))
	}
	if got.Lines[0].Code != "tuition" || got.Lines[0].Name != "Tuition" || got.Lines[0].Amount.Minor != 500000 {
		t.Fatalf("first head = %+v", got.Lines[0])
	}
	if got.Lines[1].Code != "exam" || got.Lines[1].Amount.Minor != 50000 {
		t.Fatalf("second head = %+v", got.Lines[1])
	}
	if got.Discounts[0].Kind != KindStaffChild || got.Discounts[0].Amount.Minor != 55000 {
		t.Fatalf("discount = %+v", got.Discounts[0])
	}
	if got.Amount.Minor != 495000 {
		t.Fatalf("stored total = %d, want 495000", got.Amount.Minor)
	}

	rows, err := restarted.List(context.Background(), tenant, branch, period(t))
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 1 || len(rows[0].Lines) != 2 || len(rows[0].Discounts) != 1 {
		t.Fatalf("list returned %+v", rows)
	}
}

func TestPostgresLegacyChargeWithoutDetails(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	// A charge written before migration 005: a real total, no detail rows.
	key := VoucherKey(tenant, branch, period(t), student)
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		_ = tx.Rollback()
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.fee_ledger_entries
		  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency,
		   reference, idempotency_key, actor_user_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'charge', 500000, 'PKR', $4, $4, $5::uuid)`,
		tenant, branch, student, key, testsupport.UUID()); err != nil {
		_ = tx.Rollback()
		t.Fatalf("insert legacy charge: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}

	got, err := store.Get(ctx, tenant, branch, key)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if !got.DetailsMissing || len(got.Lines) != 0 || len(got.Discounts) != 0 {
		t.Fatalf("legacy charge returned missing=%v lines=%d discounts=%d",
			got.DetailsMissing, len(got.Lines), len(got.Discounts))
	}
	if got.Amount.Minor != 500000 {
		t.Fatalf("legacy amount = %d, want 500000", got.Amount.Minor)
	}

	// A reprint refuses instead of printing a blank receipt.
	if _, err := store.Reprint(ctx, tenant, branch, key); !errors.Is(err, ErrDetailsMissing) {
		t.Fatalf("legacy reprint error = %v, want ErrDetailsMissing", err)
	}

	rows, err := store.List(ctx, tenant, branch, period(t))
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 1 || !rows[0].DetailsMissing {
		t.Fatalf("list did not flag the legacy row: %+v", rows)
	}

	// A new save without heads is refused before any SQL runs, so no more
	// incomplete vouchers can be written.
	incomplete := Voucher{
		Key: key, TenantID: tenant, BranchID: branch, StudentID: student,
		Period: period(t), Currency: "PKR", Total: pkr(1),
	}
	if _, err := store.Save(ctx, tenant, branch, testsupport.UUID(), []Voucher{incomplete}); !errors.Is(err, ErrVoucher) {
		t.Fatalf("headless save error = %v, want ErrVoucher", err)
	}
}

func TestPostgresRerunKeepsFirstAmount(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	plan := testPlan(tenant, branch)
	in := RunInput{Plan: plan, Period: period(t), Students: []Student{{ID: student}}}
	first, err := Generate(in)
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	if _, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), first.Vouchers); err != nil {
		t.Fatalf("save: %v", err)
	}

	// A later plan version charges more, but the voucher is already posted.
	plan.Version = 2
	plan.Heads[0].Amount = pkr(900000)
	later, err := Generate(in)
	if err != nil {
		t.Fatalf("regenerate: %v", err)
	}
	result, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), later.Vouchers)
	if err != nil {
		t.Fatalf("save again: %v", err)
	}
	if len(result.Created) != 0 || len(result.Existing) != 1 {
		t.Fatalf("created %d, existing %d", len(result.Created), len(result.Existing))
	}
	if result.Existing[0].Amount.Minor != 500000 {
		t.Fatalf("existing amount = %d, want the first 500000", result.Existing[0].Amount.Minor)
	}
}

func TestPostgresZeroVoucherIsNotStored(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	plan := testPlan(tenant, branch)
	plan.Concessions = []Concession{{Kind: KindScholarship, Fixed: pkr(500000)}}
	run, err := Generate(RunInput{
		Plan: plan, Period: period(t),
		Students: []Student{{ID: student, Concessions: []string{KindScholarship}}},
	})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	if run.Vouchers[0].Total.Minor != 0 {
		t.Fatalf("total = %d, want 0", run.Vouchers[0].Total.Minor)
	}
	result, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers)
	if err != nil {
		t.Fatalf("save: %v", err)
	}
	if result.SkippedZero != 1 || len(result.Created) != 0 {
		t.Fatalf("skipped %d, created %d", result.SkippedZero, len(result.Created))
	}
	rows, err := store.List(context.Background(), tenant, branch, period(t))
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 0 {
		t.Fatalf("zero voucher was stored: %+v", rows)
	}
}

func TestPostgresListIsBranchAndPeriodScoped(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	other := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	plan := testPlan(tenant, branch)
	in := RunInput{Plan: plan, Period: period(t), Students: []Student{{ID: student}}}
	run, err := Generate(in)
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	if _, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers); err != nil {
		t.Fatalf("save: %v", err)
	}

	otherPeriod, err := NewPeriod(2026, time.May)
	if err != nil {
		t.Fatal(err)
	}
	rows, err := store.List(context.Background(), tenant, branch, otherPeriod)
	if err != nil {
		t.Fatalf("list other period: %v", err)
	}
	if len(rows) != 0 {
		t.Fatalf("other period returned %d rows", len(rows))
	}
	rows, err = store.List(context.Background(), tenant, other, period(t))
	if err != nil {
		t.Fatalf("list other branch: %v", err)
	}
	if len(rows) != 0 {
		t.Fatalf("other branch returned %d rows", len(rows))
	}
}

func TestPostgresRefusesMismatchedKeyAndUnknownStudent(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	plan := testPlan(tenant, branch)
	run, err := Generate(RunInput{
		Plan: plan, Period: period(t), Students: []Student{{ID: student}},
	})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}

	bad := run.Vouchers[0]
	bad.Key = strings.Replace(bad.Key, period(t).Key(), "2026-05", 1)
	if _, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), []Voucher{bad}); !errors.Is(err, ErrVoucher) {
		t.Fatalf("mismatched key error = %v", err)
	}

	unknown := run.Vouchers[0]
	unknown.StudentID = testsupport.UUID()
	unknown.Key = VoucherKey(tenant, branch, period(t), unknown.StudentID)
	if _, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), []Voucher{unknown}); !errors.Is(err, ErrStudent) {
		t.Fatalf("unknown student error = %v", err)
	}
	rows, err := store.List(context.Background(), tenant, branch, period(t))
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 0 {
		t.Fatalf("a refused save left %d row(s)", len(rows))
	}
}

func TestPostgresChargeCannotBeChanged(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	plan := testPlan(tenant, branch)
	run, err := Generate(RunInput{
		Plan: plan, Period: period(t), Students: []Student{{ID: student}},
	})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	saved, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers)
	if err != nil {
		t.Fatalf("save: %v", err)
	}

	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	_, err = tx.ExecContext(ctx,
		`UPDATE school.fee_ledger_entries SET amount_minor = 1 WHERE id = $1::uuid`, saved.Created[0].ID)
	if err == nil || !strings.Contains(err.Error(), "append-only") {
		t.Fatalf("UPDATE error = %v, want append-only", err)
	}
}
