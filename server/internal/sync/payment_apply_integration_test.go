//go:build integration

package syncapi

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/fees"
	"campuscore/server/internal/testsupport"
)

func seedLedgerScope(t *testing.T, db *sql.DB) (tenant, branch, student string) {
	t.Helper()
	tenant = testsupport.UUID()
	branch = testsupport.UUID()
	student = testsupport.UUID()
	if _, err := db.Exec(`
		INSERT INTO school.branches (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Ledger Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if _, err := db.Exec(`
		INSERT INTO school.students (id, tenant_id, branch_id, admission_number, legal_name, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 'Ledger Learner', 'active')`,
		student, tenant, branch, "adm-"+student[:8]); err != nil {
		t.Fatalf("seed student: %v", err)
	}
	return tenant, branch, student
}

func seedOpenCashDay(t *testing.T, db *sql.DB, tenant, branch string, date time.Time) string {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx,
		`SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`,
		tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	id := testsupport.UUID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.cash_days
		  (id, tenant_id, branch_id, counter_code, collector_user_id, business_date,
		   opening_float_minor, currency, state)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'C-IT', $4::uuid, $5, 0, 'PKR', 'open')`,
		id, tenant, branch, testsupport.UUID(), date.Format(time.DateOnly)); err != nil {
		t.Fatalf("seed open day: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return id
}

func paymentRecord(t *testing.T, tenant, branch, student string, collected time.Time) Record {
	t.Helper()
	operation := testsupport.UUID()
	payload, err := json.Marshal(map[string]any{
		"schemaVersion":  1,
		"reference":      "RC-" + operation[:8],
		"studentId":      student,
		"amountMinor":    150000,
		"currency":       "PKR",
		"method":         "cash",
		"lines":          []any{},
		"advanceMinor":   0,
		"collectedAt":    collected.UTC().Format(time.RFC3339),
		"idempotencyKey": operation,
	})
	if err != nil {
		t.Fatalf("payload: %v", err)
	}
	return Record{
		OperationID:   operation,
		BranchID:      branch,
		DeviceID:      testsupport.UUID(),
		ActorID:       testsupport.UUID(),
		EntityType:    "finance_ledger",
		EntityID:      "fee_receipt_" + operation,
		OperationType: "create",
		PayloadJSON:   payload,
		PayloadSHA256: sha256.Sum256(payload),
		Disposition:   DispositionAccepted,
		Revision:      1,
		CommitIndex:   1,
	}
}

func TestPostgresCommitPostsAnAcceptedPayment(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant, branch, student := seedLedgerScope(t, db)

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	store.Effects = PaymentLedger{}

	collected := time.Now().UTC().Add(-time.Hour)
	day := seedOpenCashDay(t, db, tenant, branch, collected)
	record := paymentRecord(t, tenant, branch, student, collected)
	if err := store.Commit(context.Background(), tenant, []Record{record}); err != nil {
		t.Fatalf("commit: %v", err)
	}

	var entryType, method, currency, cashDay string
	var amount int64
	err = db.QueryRow(`
		SELECT entry_type, amount_minor, currency, payment_method, cash_day_id::text
		FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND idempotency_key = $2`,
		tenant, fees.PaymentKey(record.OperationID)).Scan(&entryType, &amount, &currency, &method, &cashDay)
	if err != nil {
		t.Fatalf("read payment row: %v", err)
	}
	if entryType != "payment" || amount != 150000 || currency != "PKR" || method != fees.MethodCash {
		t.Fatalf("row = %s %d %s %s", entryType, amount, currency, method)
	}
	if cashDay != day {
		t.Fatalf("cash day = %s, want the open day %s", cashDay, day)
	}

	// A replay writes no second row and no second payment.
	if err := store.Commit(context.Background(), tenant, []Record{record}); err != nil {
		t.Fatalf("replay: %v", err)
	}
	var count int
	if err := db.QueryRow(`
		SELECT count(*) FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND idempotency_key = $2`,
		tenant, fees.PaymentKey(record.OperationID)).Scan(&count); err != nil {
		t.Fatalf("count: %v", err)
	}
	if count != 1 {
		t.Fatalf("payments = %d, want 1", count)
	}
}

func TestPostgresCommitRefusesAPaymentIntoAClosedDay(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant, branch, student := seedLedgerScope(t, db)

	closed := time.Date(2026, 1, 2, 9, 0, 0, 0, time.UTC)
	day := testsupport.UUID()
	if _, err := db.Exec(`
		INSERT INTO school.cash_days
		  (id, tenant_id, branch_id, counter_code, collector_user_id, business_date,
		   opening_float_minor, currency, state)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'C-IT', $4::uuid, $5, 0, 'PKR', 'closed')`,
		day, tenant, branch, testsupport.UUID(), closed.Format(time.DateOnly)); err != nil {
		t.Fatalf("seed closed day: %v", err)
	}

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	store.Effects = PaymentLedger{}

	record := paymentRecord(t, tenant, branch, student, closed.Add(time.Hour))
	err = store.Commit(context.Background(), tenant, []Record{record})
	if !errors.Is(err, fees.ErrClosedDay) {
		t.Fatalf("closed day error = %v, want ErrClosedDay", err)
	}

	// The whole transaction rolled back: no inbox row and no payment.
	var inbox, ledger int
	if err := db.QueryRow(`SELECT count(*) FROM school.sync_inbox WHERE tenant_id = $1::uuid AND operation_id = $2::uuid`,
		tenant, record.OperationID).Scan(&inbox); err != nil {
		t.Fatalf("inbox count: %v", err)
	}
	if err := db.QueryRow(`SELECT count(*) FROM school.fee_ledger_entries WHERE tenant_id = $1::uuid AND idempotency_key = $2`,
		tenant, fees.PaymentKey(record.OperationID)).Scan(&ledger); err != nil {
		t.Fatalf("ledger count: %v", err)
	}
	if inbox != 0 || ledger != 0 {
		t.Fatalf("inbox %d, ledger %d; both must be 0", inbox, ledger)
	}
}
