//go:build integration

package stores

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedStoresBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Stores Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "s"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresStoresPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedStoresBranch(t, owner, tenant)
	otherBranch := seedStoresBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	supplier, err := svc.AddSupplier(ctx, tenant, branch, "sk-1", SupplierInput{
		OperationID: "pg-sup", Name: "PG Supplier", Contact: "0300",
	})
	if err != nil {
		t.Fatalf("supplier: %v", err)
	}
	item, err := svc.AddItem(ctx, tenant, branch, "sk-1", ItemInput{
		OperationID: "pg-item", Barcode: "PG-1", Name: "PG Uniform", Category: CategoryUniform,
		UnitPricePaisa: 100_000, CostPaisa: 60_000, ReorderLevel: 5, SupplierID: supplier.ID,
	})
	if err != nil {
		t.Fatalf("item: %v", err)
	}
	if _, err := svc.RecordMovement(ctx, tenant, branch, "sk-1", MovementInput{
		OperationID: "pg-mv", ItemID: item.ID, Kind: MovementReceipt, Qty: 10,
	}); err != nil {
		t.Fatalf("receipt: %v", err)
	}
	saleInput := SaleInput{OperationID: "pg-sale", ItemID: item.ID, Qty: 2, CounterCode: "C1"}
	sale, err := svc.RecordSale(ctx, tenant, branch, "sk-1", false, saleInput)
	if err != nil {
		t.Fatalf("sale: %v", err)
	}
	if _, err := svc.WalletTopUp(ctx, tenant, branch, "fc-1", WalletTopUpInput{
		OperationID: "pg-top", StudentID: "s-1", AmountPaisa: 10_000,
	}); err != nil {
		t.Fatalf("topup: %v", err)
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
	if len(view.Suppliers) != 1 || len(view.Items) != 1 || view.Items[0].StockQty != 8 || len(view.Sales) != 1 || len(view.Accounts) != 1 || view.Accounts[0].BalancePaisa != 10_000 {
		t.Fatalf("persisted view = %+v", view)
	}

	replayed, err := (&Service{Store: restarted, Now: func() time.Time { return now }}).RecordSale(ctx, tenant, branch, "sk-1", false, saleInput)
	if err != nil || replayed.ID != sale.ID {
		t.Fatalf("sale replay after restart = %+v err=%v", replayed, err)
	}
	view, _ = (&Service{Store: restarted, Now: func() time.Time { return now }}).Overview(ctx, tenant, branch)
	if view.Items[0].StockQty != 8 || len(view.Sales) != 1 {
		t.Fatalf("replay duplicated sale: stock=%d sales=%d", view.Items[0].StockQty, len(view.Sales))
	}

	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "sk-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Items) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Items) != 0 {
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
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.stores_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.stores_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, otherBranch); err != nil {
		t.Fatalf("branch context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.stores_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-branch visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.stores_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM school.stores_state`); err == nil {
		t.Fatalf("runtime delete succeeded")
	}
}
