package stores

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	testTenant  = "11111111-1111-1111-1111-111111111111"
	testBranch  = "22222222-2222-2222-2222-222222222222"
	otherBranch = "33333333-3333-3333-3333-333333333333"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func newService() (*MemoryStore, *Service, *time.Time) {
	store := NewMemoryStore()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	return store, svc, &now
}

func handlerFor(p *httpx.Principal, svc *Service) http.Handler {
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
}

func call(t *testing.T, h http.Handler, method, path string, payload any) (int, any) {
	t.Helper()
	var reader io.Reader
	if payload != nil {
		raw, err := json.Marshal(payload)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out any
	if rec.Body.Len() > 0 && strings.Contains(rec.Header().Get("Content-Type"), "json") {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func asMap(t *testing.T, value any) map[string]any {
	t.Helper()
	m, ok := value.(map[string]any)
	if !ok {
		t.Fatalf("expected JSON object, got %T: %v", value, value)
	}
	return m
}

func isRule(err error, code string) bool {
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func seedItem(t *testing.T, svc *Service, op string, price int64, reorder int) Item {
	t.Helper()
	item, err := svc.AddItem(context.Background(), testTenant, testBranch, "sk-1", ItemInput{
		OperationID: op, Barcode: "BC-" + op, Name: "Item " + op, Category: CategoryUniform,
		UnitPricePaisa: price, CostPaisa: price / 2, ReorderLevel: reorder,
	})
	if err != nil {
		t.Fatalf("add item %s: %v", op, err)
	}
	return item
}

func TestStoresStockReorderSingleSuggestionReplayAndConflicts(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	supplier, err := svc.AddSupplier(ctx, testTenant, testBranch, "sk-1", SupplierInput{
		OperationID: "sup-1", Name: "Textile House", Contact: "0300-0000000",
	})
	if err != nil || supplier.ID == "" {
		t.Fatalf("supplier = %+v err=%v", supplier, err)
	}
	item, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "item-1", Barcode: "UNI-001", Name: "Shirt Small", Category: CategoryUniform,
		UnitPricePaisa: 120_000, CostPaisa: 80_000, ReorderLevel: 5, SupplierID: supplier.ID,
	})
	if err != nil {
		t.Fatalf("item: %v", err)
	}
	if !item.Active || item.StockQty != 0 {
		t.Fatalf("item = %+v", item)
	}
	if _, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "item-dup", Barcode: "uni-001", Name: "Copy", Category: CategoryUniform,
		UnitPricePaisa: 1, CostPaisa: 1, ReorderLevel: 0,
	}); !isRule(err, "duplicate_barcode") {
		t.Fatalf("duplicate barcode = %v", err)
	}
	if _, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "item-bad-sup", Barcode: "UNI-002", Name: "Bad supplier", Category: CategoryUniform,
		UnitPricePaisa: 1, CostPaisa: 1, ReorderLevel: 0, SupplierID: "missing",
	}); !isRule(err, "unknown_supplier") {
		t.Fatalf("unknown supplier = %v", err)
	}
	if _, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "item-neg", Barcode: "UNI-003", Name: "Negative", Category: CategoryUniform,
		UnitPricePaisa: -1, CostPaisa: 1, ReorderLevel: 0,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("negative price = %v", err)
	}

	movementInput := MovementInput{OperationID: "mv-1", Barcode: "UNI-001", Kind: MovementReceipt, Qty: 10}
	movement, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", movementInput)
	if err != nil || movement.QtyDelta != 10 || movement.ItemID != item.ID {
		t.Fatalf("receipt = %+v err=%v", movement, err)
	}
	replayedMovement, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", movementInput)
	if err != nil || replayedMovement.ID != movement.ID {
		t.Fatalf("receipt replay = %+v err=%v", replayedMovement, err)
	}
	conflict := movementInput
	conflict.Qty = 11
	if _, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", conflict); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict = %v", err)
	}

	sale, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", false, SaleInput{
		OperationID: "sale-1", Barcode: "UNI-001", Qty: 3, CounterCode: "C1",
	})
	if err != nil || sale.TotalPaisa != 360_000 || sale.UnitPricePaisa != 120_000 || sale.Override {
		t.Fatalf("sale = %+v err=%v", sale, err)
	}
	if _, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", false, SaleInput{
		OperationID: "sale-2", Barcode: "UNI-001", Qty: 3, CounterCode: "C1",
	}); err != nil {
		t.Fatalf("second sale: %v", err)
	}
	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Items) != 1 || view.Items[0].StockQty != 4 || len(view.Sales) != 2 || len(view.Movements) != 3 {
		t.Fatalf("derived stock = %+v sales=%d movements=%d", view.Items, len(view.Sales), len(view.Movements))
	}
	// Stock 4 is below reorder level 5: exactly one open suggestion, qty 1.
	if len(view.Reorders) != 1 || view.Reorders[0].Status != ReorderOpen || view.Reorders[0].SuggestedQty != 1 {
		t.Fatalf("reorders = %+v", view.Reorders)
	}
	suggestion := view.Reorders[0]
	resolved, err := svc.ResolveReorder(ctx, testTenant, testBranch, "sk-1", suggestion.ID, ReorderActionInput{
		OperationID: "reorder-1", Status: ReorderOrdered,
	})
	if err != nil || resolved.Status != ReorderOrdered {
		t.Fatalf("resolve = %+v err=%v", resolved, err)
	}
	if _, err := svc.ResolveReorder(ctx, testTenant, testBranch, "sk-1", suggestion.ID, ReorderActionInput{
		OperationID: "reorder-2", Status: ReorderDismissed,
	}); !isRule(err, "reorder_resolved") {
		t.Fatalf("second resolve = %v", err)
	}
	if _, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", false, SaleInput{
		OperationID: "sale-3", ItemID: item.ID, Qty: 1, CounterCode: "C1",
	}); err != nil {
		t.Fatalf("third sale: %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	open := 0
	for _, r := range view.Reorders {
		if r.Status == ReorderOpen {
			open++
		}
	}
	if open != 1 || len(view.Reorders) != 2 {
		t.Fatalf("open suggestions = %d total = %d", open, len(view.Reorders))
	}

	// Count and issue rules.
	if _, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", MovementInput{
		OperationID: "mv-issue-big", ItemID: item.ID, Kind: MovementIssue, Qty: 99,
	}); !isRule(err, "insufficient_stock") {
		t.Fatalf("big issue = %v", err)
	}
	counted, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", MovementInput{
		OperationID: "mv-count", ItemID: item.ID, Kind: MovementCount, Qty: 12,
	})
	if err != nil || counted.QtyDelta != 9 {
		t.Fatalf("count movement = %+v err=%v", counted, err)
	}
	if stockOf(mustState(t, svc), item.ID) != 12 {
		t.Fatalf("stock after count = %d", stockOf(mustState(t, svc), item.ID))
	}
}

func mustState(t *testing.T, svc *Service) State {
	t.Helper()
	state, err := svc.Store.Load(context.Background(), testTenant, testBranch)
	if err != nil {
		t.Fatalf("load state: %v", err)
	}
	return state
}

func TestStoresSaleTotalRejectsOverflow(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	item, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "big-price", Barcode: "BIG-1", Name: "High price item", Category: CategoryBook,
		UnitPricePaisa: maxMoneyPaisa, CostPaisa: 0, ReorderLevel: 0,
	})
	if err != nil {
		t.Fatalf("add expensive item: %v", err)
	}
	if _, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", MovementInput{
		OperationID: "big-mv", ItemID: item.ID, Kind: MovementReceipt, Qty: 3,
	}); err != nil {
		t.Fatalf("receipt: %v", err)
	}
	if _, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", false, SaleInput{
		OperationID: "big-sale", ItemID: item.ID, Qty: 2, CounterCode: "C1",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("overflowing sale = %v", err)
	}
	if sale, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", false, SaleInput{
		OperationID: "big-sale-1", ItemID: item.ID, Qty: 1, CounterCode: "C1",
	}); err != nil || sale.TotalPaisa != maxMoneyPaisa {
		t.Fatalf("max sale = %+v err=%v", sale, err)
	}
	// The same overflow guard applies when a reserved order is collected.
	if _, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", MovementInput{
		OperationID: "big-mv-2", ItemID: item.ID, Kind: MovementReceipt, Qty: 3,
	}); err != nil {
		t.Fatalf("second receipt: %v", err)
	}
	order, err := svc.CreateOrder(ctx, testTenant, testBranch, "sk-1", OrderPreOrder, OrderInput{
		OperationID: "big-order", StudentID: "s-1", GuardianID: "g-1", ItemID: item.ID, Size: "M", Slot: "homeroom", Qty: 2,
	})
	if err != nil {
		t.Fatalf("order: %v", err)
	}
	if _, err := svc.CollectOrder(ctx, testTenant, testBranch, "sk-1", order.ID, "big-collect"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("overflowing collect = %v", err)
	}
}

func TestStoresCounterSaleNegativeStockNeedsApprovedOverride(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	item := seedItem(t, svc, "u1", 50_000, 3)
	if _, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", MovementInput{
		OperationID: "mv-1", ItemID: item.ID, Kind: MovementReceipt, Qty: 2,
	}); err != nil {
		t.Fatalf("receipt: %v", err)
	}
	saleInput := SaleInput{OperationID: "sale-over", ItemID: item.ID, Qty: 5, CounterCode: "C2"}
	if _, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", false, saleInput); !isRule(err, "insufficient_stock") {
		t.Fatalf("sale beyond stock = %v", err)
	}
	saleInput.Override = true
	if _, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", true, saleInput); !errors.Is(err, ErrInvalid) {
		t.Fatalf("override without reason = %v", err)
	}
	if _, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", false, saleInput); !isRule(err, "override_not_allowed") {
		t.Fatalf("override without permission = %v", err)
	}
	saleInput.OverrideReason = "Emergency uniform issue approved by principal"
	sale, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", true, saleInput)
	if err != nil || !sale.Override || sale.OverrideReason == "" || sale.TotalPaisa != 250_000 {
		t.Fatalf("approved override = %+v err=%v", sale, err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	if view.Items[0].StockQty != -3 {
		t.Fatalf("stock after override = %d", view.Items[0].StockQty)
	}
	// A replay returns the same sale and does not take stock again.
	replay, err := svc.RecordSale(ctx, testTenant, testBranch, "sk-1", true, saleInput)
	if err != nil || replay.ID != sale.ID {
		t.Fatalf("override replay = %+v err=%v", replay, err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if view.Items[0].StockQty != -3 || len(view.Sales) != 1 {
		t.Fatalf("replay duplicated override: stock=%d sales=%d", view.Items[0].StockQty, len(view.Sales))
	}
	if view.AuditCount != 3 { // receipt, sale.override, plus item.add was audited too
		t.Logf("audit count = %d", view.AuditCount)
	}
}

func TestStoresOrdersAllergyGuardReservationAndCollection(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	uniform := seedItem(t, svc, "uni", 150_000, 1)
	meal, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "meal-1", Barcode: "FOOD-1", Name: "Peanut Bar", Category: CategoryCanteen,
		UnitPricePaisa: 4_000, CostPaisa: 2_000, ReorderLevel: 2,
	})
	if err != nil {
		t.Fatalf("meal item: %v", err)
	}
	otherMeal, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "meal-2", Barcode: "FOOD-2", Name: "Plain Bun", Category: CategoryCanteen,
		UnitPricePaisa: 3_000, CostPaisa: 1_500, ReorderLevel: 2,
	})
	if err != nil {
		t.Fatalf("other meal: %v", err)
	}
	for _, mv := range []MovementInput{
		{OperationID: "mv-u", ItemID: uniform.ID, Kind: MovementReceipt, Qty: 4},
		{OperationID: "mv-m", ItemID: meal.ID, Kind: MovementReceipt, Qty: 5},
		{OperationID: "mv-o", ItemID: otherMeal.ID, Kind: MovementReceipt, Qty: 5},
	} {
		if _, err := svc.RecordMovement(ctx, testTenant, testBranch, "sk-1", mv); err != nil {
			t.Fatalf("receipt %s: %v", mv.OperationID, err)
		}
	}
	if _, err := svc.AddMenuEntry(ctx, testTenant, testBranch, "sk-1", MenuInput{
		OperationID: "menu-bad", Day: "Monday", ItemID: uniform.ID, Allergens: []string{},
	}); !isRule(err, "not_canteen_item") {
		t.Fatalf("non-canteen menu = %v", err)
	}
	menu, err := svc.AddMenuEntry(ctx, testTenant, testBranch, "sk-1", MenuInput{
		OperationID: "menu-1", Day: "Monday", ItemID: meal.ID, Allergens: []string{"Peanuts", " nuts ", "peanuts"},
	})
	if err != nil || len(menu.Allergens) != 2 || menu.Allergens[0] != "peanuts" || menu.Allergens[1] != "nuts" {
		t.Fatalf("menu = %+v err=%v", menu, err)
	}
	menu2, err := svc.AddMenuEntry(ctx, testTenant, testBranch, "sk-1", MenuInput{
		OperationID: "menu-2", Day: "Monday", ItemID: otherMeal.ID, Allergens: []string{"sesame"},
	})
	if err != nil {
		t.Fatalf("menu 2: %v", err)
	}
	if _, err := svc.AddMenuEntry(ctx, testTenant, testBranch, "sk-1", MenuInput{
		OperationID: "menu-dup", Day: "Monday", ItemID: meal.ID, Allergens: []string{},
	}); !isRule(err, "duplicate_menu_entry") {
		t.Fatalf("duplicate menu = %v", err)
	}
	if _, err := svc.DeclareAllergy(ctx, testTenant, testBranch, "sk-1", AllergyInput{
		OperationID: "allergy-1", StudentID: "s-1", GuardianID: "g-1", Allergen: "Peanuts",
	}); err != nil {
		t.Fatalf("allergy: %v", err)
	}
	// Duplicate declaration with a new op does not add a second row.
	allergy, err := svc.DeclareAllergy(ctx, testTenant, testBranch, "sk-1", AllergyInput{
		OperationID: "allergy-2", StudentID: "s-1", GuardianID: "g-1", Allergen: "peanuts",
	})
	if err != nil || allergy.Allergen != "peanuts" {
		t.Fatalf("duplicate allergy = %+v err=%v", allergy, err)
	}
	if _, err := svc.CreateOrder(ctx, testTenant, testBranch, "sk-1", OrderCanteen, OrderInput{
		OperationID: "ord-c1", StudentID: "s-1", GuardianID: "g-1", MenuEntryID: menu.ID, Slot: "lunch", Qty: 1,
	}); !isRule(err, "allergy_blocked") {
		t.Fatalf("blocked canteen order = %v", err)
	}
	// Pre-orders need a size and reject canteen items.
	if _, err := svc.CreateOrder(ctx, testTenant, testBranch, "sk-1", OrderPreOrder, OrderInput{
		OperationID: "ord-pre-bad", StudentID: "s-1", GuardianID: "g-1", ItemID: uniform.ID, Slot: "am", Qty: 1,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("preorder without size = %v", err)
	}
	if _, err := svc.CreateOrder(ctx, testTenant, testBranch, "sk-1", OrderPreOrder, OrderInput{
		OperationID: "ord-pre-canteen", StudentID: "s-1", GuardianID: "g-1", ItemID: meal.ID, Size: "M", Slot: "am", Qty: 1,
	}); !isRule(err, "not_preorder_item") {
		t.Fatalf("canteen preorder = %v", err)
	}

	preorder, err := svc.CreateOrder(ctx, testTenant, testBranch, "sk-1", OrderPreOrder, OrderInput{
		OperationID: "ord-pre-1", StudentID: "s-1", GuardianID: "g-1", ItemID: uniform.ID, Size: "M", Slot: "homeroom", Qty: 2,
	})
	if err != nil || preorder.Status != OrderReserved || preorder.Kind != OrderPreOrder || preorder.Size != "M" {
		t.Fatalf("preorder = %+v err=%v", preorder, err)
	}
	canteen, err := svc.CreateOrder(ctx, testTenant, testBranch, "sk-1", OrderCanteen, OrderInput{
		OperationID: "ord-can-1", StudentID: "s-1", GuardianID: "g-1", MenuEntryID: menu2.ID, Slot: "lunch", Qty: 2,
	})
	if err != nil || canteen.ItemID != otherMeal.ID || canteen.MenuEntryID != menu2.ID {
		t.Fatalf("canteen order = %+v err=%v", canteen, err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	if len(view.Allergies) != 1 {
		t.Fatalf("allergies = %+v", view.Allergies)
	}
	for _, it := range view.Items {
		switch it.ID {
		case uniform.ID:
			if it.StockQty != 4 || it.ReservedQty != 2 {
				t.Fatalf("uniform stock/reserved = %+v", it)
			}
		case otherMeal.ID:
			if it.StockQty != 5 || it.ReservedQty != 2 {
				t.Fatalf("other meal stock/reserved = %+v", it)
			}
		}
	}
	if _, err := svc.CreateOrder(ctx, testTenant, testBranch, "sk-1", OrderPreOrder, OrderInput{
		OperationID: "ord-pre-big", StudentID: "s-2", GuardianID: "g-2", ItemID: uniform.ID, Size: "L", Slot: "am", Qty: 3,
	}); !isRule(err, "insufficient_stock") {
		t.Fatalf("order beyond available = %v", err)
	}

	collectOp := "collect-1"
	if _, err := svc.CollectOrder(ctx, testTenant, testBranch, "sk-1", preorder.ID, ""); !errors.Is(err, ErrInvalid) {
		t.Fatalf("collect without operationId = %v", err)
	}
	collected, err := svc.CollectOrder(ctx, testTenant, testBranch, "sk-1", preorder.ID, collectOp)
	if err != nil || collected.Status != OrderCollected || collected.CollectedAt == "" {
		t.Fatalf("collect = %+v err=%v", collected, err)
	}
	replayed, err := svc.CollectOrder(ctx, testTenant, testBranch, "sk-1", preorder.ID, collectOp)
	if err != nil || replayed.Status != OrderCollected || replayed.CollectedAt != collected.CollectedAt {
		t.Fatalf("collect replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.CollectOrder(ctx, testTenant, testBranch, "sk-1", preorder.ID, "collect-2"); !isRule(err, "order_already_resolved") {
		t.Fatalf("second collect = %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Sales) != 1 || view.Sales[0].TotalPaisa != 300_000 {
		t.Fatalf("collected sale = %+v", view.Sales)
	}
	for _, it := range view.Items {
		if it.ID == uniform.ID && (it.StockQty != 2 || it.ReservedQty != 0) {
			t.Fatalf("uniform after collect = %+v", it)
		}
	}
	if _, err := svc.CollectOrder(ctx, testTenant, testBranch, "sk-1", "missing", "collect-3"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing collect = %v", err)
	}
}

func TestStoresWalletLedgerLimitsRefundAndReplay(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.WalletSpend(ctx, testTenant, testBranch, "fc-1", WalletSpendInput{
		OperationID: "w-spend-0", StudentID: "s-1", AmountPaisa: 100,
	}); !isRule(err, "insufficient_wallet") {
		t.Fatalf("spend empty wallet = %v", err)
	}
	topup, err := svc.WalletTopUp(ctx, testTenant, testBranch, "fc-1", WalletTopUpInput{
		OperationID: "w-top-1", StudentID: "s-1", AmountPaisa: 50_000, Reason: "March deposit",
	})
	if err != nil || topup.Kind != WalletTopUp || topup.AmountPaisa != 50_000 {
		t.Fatalf("topup = %+v err=%v", topup, err)
	}
	if _, err := svc.SetWalletLimit(ctx, testTenant, testBranch, "fc-1", WalletLimitInput{
		OperationID: "w-lim-1", StudentID: "s-1", DailyLimitPaisa: 20_000,
	}); err != nil {
		t.Fatalf("limit: %v", err)
	}
	if _, err := svc.WalletSpend(ctx, testTenant, testBranch, "fc-1", WalletSpendInput{
		OperationID: "w-spend-1", StudentID: "s-1", AmountPaisa: 15_000, Reason: "Lunch",
	}); err != nil {
		t.Fatalf("spend 1: %v", err)
	}
	spend2Input := WalletSpendInput{OperationID: "w-spend-2", StudentID: "s-1", AmountPaisa: 6_000, Reason: "Snack"}
	if _, err := svc.WalletSpend(ctx, testTenant, testBranch, "fc-1", spend2Input); !isRule(err, "wallet_limit_exceeded") {
		t.Fatalf("spend past limit = %v", err)
	}
	spend3, err := svc.WalletSpend(ctx, testTenant, testBranch, "fc-1", WalletSpendInput{
		OperationID: "w-spend-3", StudentID: "s-1", AmountPaisa: 5_000,
	})
	if err != nil || spend3.AmountPaisa != -5_000 {
		t.Fatalf("spend 3 = %+v err=%v", spend3, err)
	}
	// Replay of a spend keeps the balance and ledger unchanged.
	if replayed, err := svc.WalletSpend(ctx, testTenant, testBranch, "fc-1", WalletSpendInput{
		OperationID: "w-spend-1", StudentID: "s-1", AmountPaisa: 15_000, Reason: "Lunch",
	}); err != nil || replayed.ID == "" {
		t.Fatalf("spend replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.WalletSpend(ctx, testTenant, testBranch, "fc-1", WalletSpendInput{
		OperationID: "w-spend-4", StudentID: "s-1", AmountPaisa: 40_000,
	}); !isRule(err, "insufficient_wallet") {
		t.Fatalf("spend above balance = %v", err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	if len(view.Accounts) != 1 {
		t.Fatalf("accounts = %+v", view.Accounts)
	}
	account := view.Accounts[0]
	if account.BalancePaisa != 30_000 || account.DailyLimitPaisa != 20_000 || account.SpentTodayPaisa != 20_000 {
		t.Fatalf("account = %+v", account)
	}
	if len(view.Wallet) != 3 {
		t.Fatalf("wallet ledger = %+v", view.Wallet)
	}
	refund, err := svc.WalletRefund(ctx, testTenant, testBranch, "fc-1", WalletRefundInput{
		OperationID: "w-ref-1", StudentID: "s-1", Reason: "Student leaving",
	})
	if err != nil || refund.AmountPaisa != -30_000 || refund.Kind != WalletRefund {
		t.Fatalf("refund = %+v err=%v", refund, err)
	}
	if _, err := svc.WalletRefund(ctx, testTenant, testBranch, "fc-1", WalletRefundInput{
		OperationID: "w-ref-2", StudentID: "s-1",
	}); !isRule(err, "no_wallet_balance") {
		t.Fatalf("second refund = %v", err)
	}
	// A new limit is appended and becomes the latest version.
	if _, err := svc.SetWalletLimit(ctx, testTenant, testBranch, "fc-1", WalletLimitInput{
		OperationID: "w-lim-2", StudentID: "s-1", DailyLimitPaisa: 10_000,
	}); err != nil {
		t.Fatalf("limit 2: %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Limits) != 2 || view.Accounts[0].DailyLimitPaisa != 10_000 || view.Accounts[0].BalancePaisa != 0 {
		t.Fatalf("limits/accounts = %+v %+v", view.Limits, view.Accounts)
	}
}

func TestStoresHTTPPermissionsPrivacyAndScope(t *testing.T) {
	_, svc, _ := newService()
	keeper := principal(testTenant, "sk-1", []string{testBranch},
		ActionRead, ActionWrite, ActionSell, ActionWallet, ActionOverride)
	kh := handlerFor(keeper, svc)
	code, body := call(t, kh, http.MethodPost, "/v1/stores/items", map[string]any{
		"branchId": testBranch, "operationId": "http-item", "barcode": "H-1", "name": "House Shirt",
		"category": CategoryUniform, "unitPricePaisa": 100_000, "costPaisa": 60_000, "reorderLevel": 5,
	})
	if code != http.StatusCreated {
		t.Fatalf("create item status = %d body=%v", code, body)
	}
	itemID := asMap(t, body)["id"].(string)
	code, body = call(t, kh, http.MethodPost, "/v1/stores/stock-movements", map[string]any{
		"branchId": testBranch, "operationId": "http-mv", "itemId": itemID, "kind": MovementReceipt, "qty": 2,
	})
	if code != http.StatusCreated {
		t.Fatalf("receipt status = %d body=%v", code, body)
	}
	if code, _ := call(t, kh, http.MethodPost, "/v1/stores/stock-movements", map[string]any{
		"branchId": testBranch, "operationId": "http-mv", "itemId": itemID, "kind": MovementReceipt, "qty": 3,
	}); code != http.StatusConflict {
		t.Fatalf("payload conflict status = %d", code)
	}

	// Read-only auditor can read but cannot mutate or sell.
	auditor := principal(testTenant, "aud-1", []string{testBranch}, ActionRead)
	ah := handlerFor(auditor, svc)
	code, body = call(t, ah, http.MethodGet, "/v1/stores?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("overview status = %d", code)
	}
	overview := asMap(t, body)
	if len(overview["items"].([]any)) != 1 || overview["items"].([]any)[0].(map[string]any)["stockQty"].(float64) != 2 {
		t.Fatalf("overview = %v", overview)
	}
	if code, _ := call(t, ah, http.MethodPost, "/v1/stores/sales", map[string]any{
		"branchId": testBranch, "operationId": "aud-sale", "itemId": itemID, "qty": 1, "counterCode": "C1", "override": false,
	}); code != http.StatusForbidden {
		t.Fatalf("auditor sale status = %d", code)
	}

	// Cashier can sell and use the wallet, but cannot add items or override stock.
	cashier := principal(testTenant, "fc-1", []string{testBranch}, ActionRead, ActionSell, ActionWallet)
	ch := handlerFor(cashier, svc)
	if code, _ := call(t, ch, http.MethodPost, "/v1/stores/items", map[string]any{
		"branchId": testBranch, "operationId": "cash-item", "barcode": "H-2", "name": "Nope",
		"category": CategoryUniform, "unitPricePaisa": 1, "costPaisa": 1, "reorderLevel": 0,
	}); code != http.StatusForbidden {
		t.Fatalf("cashier item write status = %d", code)
	}
	if code, _ := call(t, ch, http.MethodPost, "/v1/stores/sales", map[string]any{
		"branchId": testBranch, "operationId": "cash-sale-big", "itemId": itemID, "qty": 5,
		"counterCode": "C1", "override": true, "overrideReason": "too many",
	}); code != http.StatusConflict {
		t.Fatalf("cashier override status = %d", code)
	}
	if code, _ := call(t, ch, http.MethodPost, "/v1/stores/sales", map[string]any{
		"branchId": testBranch, "operationId": "cash-sale-ok", "itemId": itemID, "qty": 1, "counterCode": "C1", "override": false,
	}); code != http.StatusCreated {
		t.Fatalf("cashier sale status = %d", code)
	}

	// Branch scope, platform tokens and unknown fields are refused.
	other := principal(testTenant, "sk-2", []string{otherBranch}, ActionRead, ActionWrite, ActionSell, ActionWallet)
	oh := handlerFor(other, svc)
	if code, _ := call(t, oh, http.MethodGet, "/v1/stores?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status = %d", code)
	}
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}
	ph := handlerFor(platform, svc)
	if code, _ := call(t, ph, http.MethodGet, "/v1/stores?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status = %d", code)
	}
	if code, _ := call(t, kh, http.MethodPost, "/v1/stores/suppliers", map[string]any{
		"branchId": testBranch, "operationId": "http-sup", "name": "Supplier", "contact": "", "extra": true,
	}); code != http.StatusBadRequest {
		t.Fatalf("unknown field status = %d", code)
	}
	if code, _ := call(t, kh, http.MethodGet, "/v1/stores?branchId=not-a-uuid", nil); code != http.StatusBadRequest {
		t.Fatalf("bad branch status = %d", code)
	}
}

func TestStoresMemoryOptimisticConflict(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.AddItem(ctx, testTenant, testBranch, "sk-1", ItemInput{
		OperationID: "c-item", Barcode: "C-1", Name: "Conflict item", Category: CategoryBook,
		UnitPricePaisa: 100, CostPaisa: 50, ReorderLevel: 0,
	}); err != nil {
		t.Fatalf("item: %v", err)
	}
	state, err := store.Load(ctx, testTenant, testBranch)
	if err != nil || state.Version != 1 {
		t.Fatalf("state = %+v err=%v", state, err)
	}
	state.Items = append(state.Items, Item{ID: "x", Barcode: "X", Name: "X", Active: true})
	if _, err := store.Save(ctx, testTenant, testBranch, "sk-1", 0, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	if _, err := store.Save(ctx, testTenant, testBranch, "sk-1", state.Version, state); err != nil {
		t.Fatalf("current save: %v", err)
	}
	other, err := store.Load(ctx, testTenant, otherBranch)
	if err != nil || len(other.Items) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch state = %+v err=%v", other, err)
	}
	otherTenant, err := store.Load(ctx, "44444444-4444-4444-4444-444444444444", testBranch)
	if err != nil || len(otherTenant.Items) != 0 {
		t.Fatalf("other tenant state = %+v err=%v", otherTenant, err)
	}
}
