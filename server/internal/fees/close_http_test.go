package fees

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
)

func cashHandler(t *testing.T, p *httpx.Principal, store CloseStore) http.Handler {
	t.Helper()
	srv, err := NewCashServer(store, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func cashPrincipal(permissions ...string) *httpx.Principal {
	return &httpx.Principal{
		Subject:     testCashierID,
		TenantID:    "tenant-1",
		Branches:    []string{"branch-1"},
		Permissions: permissions,
	}
}

const closeBody = `{
  "branchId":"branch-1","counterCode":"C-1","businessDate":"2026-08-14",
  	"currency":"PKR","openingFloatMinor":500000,
  "idempotencyKey":"close-key-1"
}`

func TestOpenRouteCreatesTheDay(t *testing.T) {
	store := openCloseStore()
	store.opened = true
	handler := cashHandler(t, cashPrincipal(ActionCashClose), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/cash/days",
		strings.NewReader(`{"branchId":"branch-1","counterCode":"C-1","businessDate":"2026-08-14","currency":"PKR","openingFloatMinor":500000}`)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if store.openPlan.CollectorID != testCashierID {
		t.Fatalf("collector = %q", store.openPlan.CollectorID)
	}
}

func TestOpenRouteNeedsItsPermission(t *testing.T) {
	handler := cashHandler(t, cashPrincipal(), openCloseStore())

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/cash/days",
		strings.NewReader(`{"branchId":"branch-1","counterCode":"C-1","businessDate":"2026-08-14","currency":"PKR","openingFloatMinor":0}`)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestDayRouteReturnsTheLedgerCash(t *testing.T) {
	store := openCloseStore()
	handler := cashHandler(t, cashPrincipal(ActionCashClose), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/cash/days/day-1?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out dayCashView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if out.ID != "day-1" || out.LedgerCashMinor != 1250000 || out.UnlinkedCount != 0 {
		t.Fatalf("view = %+v", out)
	}
}

func TestHandoverListNeedsTheReceiverPermission(t *testing.T) {
	store := openCloseStore()
	store.pending = []StoredHandover{{ID: "slip-1", SlipNo: "HS-1", TotalMinor: 1650000}}
	handler := cashHandler(t, cashPrincipal(ActionCashReceive), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/cash/handovers?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out handoverListView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if len(out.Items) != 1 || out.Items[0].SlipNo != "HS-1" {
		t.Fatalf("items = %+v", out.Items)
	}
}

func TestHandoverListRefusesACashierWithoutReceive(t *testing.T) {
	handler := cashHandler(t, cashPrincipal(ActionCashClose), openCloseStore())

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/cash/handovers?branchId=branch-1", nil))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestCloseRouteStoresASlipFromTheLedgerCash(t *testing.T) {
	store := openCloseStore()
	handler := cashHandler(t, cashPrincipal(ActionCashClose), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/cash/handovers",
		strings.NewReader(closeBody)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if store.inserted.TotalMinor != 1650000 {
		t.Fatalf("total = %d", store.inserted.TotalMinor)
	}
	var out handoverView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if out.ID != "slip-1" || out.Replayed {
		t.Fatalf("view = %+v", out)
	}
}

func TestCloseRouteNeedsItsPermission(t *testing.T) {
	handler := cashHandler(t, cashPrincipal(ActionCashReceive), openCloseStore())

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/cash/handovers",
		strings.NewReader(closeBody)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestCloseRouteRefusesAClientTotalThatDiffers(t *testing.T) {
	handler := cashHandler(t, cashPrincipal(ActionCashClose), openCloseStore())
	body := strings.Replace(closeBody, `"idempotencyKey"`, `"cashReceivedMinor":1,"idempotencyKey"`, 1)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/cash/handovers",
		strings.NewReader(body)))
	if rec.Code != http.StatusConflict {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestReceiveRouteUsesTheStoredSlip(t *testing.T) {
	store := openCloseStore()
	store.findHandover = StoredHandover{
		ID: "slip-1", ClosedBy: testOtherID, Currency: "PKR", TotalMinor: 1650000,
	}
	store.receipt = StoredReceipt{ID: "receipt-1", HandoverID: "slip-1", Created: true}
	store.codeMatch = true
	handler := cashHandler(t, cashPrincipal(ActionCashReceive), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost,
		"/v1/cash/handovers/slip-1/receive",
		strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"recv-1","countedMinor":1650000,"verificationCode":"ABCD2345"}`)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if store.received.ExpectedMinor != 1650000 {
		t.Fatalf("expected = %d", store.received.ExpectedMinor)
	}
}

func TestReceiveRouteRefusesTheCloser(t *testing.T) {
	store := openCloseStore()
	store.findHandover = StoredHandover{
		ID: "slip-1", ClosedBy: testCashierID, Currency: "PKR", TotalMinor: 1650000,
	}
	store.codeMatch = true
	handler := cashHandler(t, cashPrincipal(ActionCashReceive), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost,
		"/v1/cash/handovers/slip-1/receive",
		strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"recv-1","countedMinor":1650000,"verificationCode":"ABCD2345"}`)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestReopenRouteNeedsItsPermissionAndAReason(t *testing.T) {
	store := openCloseStore()
	store.reopened = CashDay{ID: "day-1", State: "open"}

	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashClose), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/days/day-1/reopen",
			strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"reopen-1","reason":"wrong counter"}`)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("cash.close reopened a day: %d", rec.Code)
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashReopen), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/days/day-1/reopen",
			strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"reopen-1","reason":" "}`)))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("blank reason: %d %s", rec.Code, rec.Body.String())
	}

	// cash.reopen is a high-risk action: one person cannot do it alone.
	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashReopen), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/days/day-1/reopen",
			strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"reopen-1","reason":"wrong counter"}`)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("reopen without a second person: %d %s", rec.Code, rec.Body.String())
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashReopen), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/days/day-1/reopen",
			strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"reopen-1","reason":"wrong counter","approvedBy":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"}`)))
	if rec.Code != http.StatusOK {
		t.Fatalf("reopen: %d %s", rec.Code, rec.Body.String())
	}
	if store.reopenOn != "day-1" || store.reason != "wrong counter" || store.reopenApprover != testOtherID {
		t.Fatalf("store = %q/%q/%q", store.reopenOn, store.reason, store.reopenApprover)
	}
}

func TestVerifyCodeRouteAnswersYesOrNo(t *testing.T) {
	store := openCloseStore()
	store.codeMatch = true
	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashReceive), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/handovers/verify-code",
			strings.NewReader(`{"branchId":"branch-1","slipNo":"HS-1","code":"ABCD2345"}`)))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out verifyCodeView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if !out.Valid {
		t.Fatal("a matching code answered no")
	}

	store.codeMatch = false
	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashReceive), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/handovers/verify-code",
			strings.NewReader(`{"branchId":"branch-1","slipNo":"HS-1","code":"WRONG999"}`)))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if out.Valid {
		t.Fatal("a wrong code answered yes")
	}
}

func TestReceiveRouteRefusesAWrongCode(t *testing.T) {
	store := openCloseStore()
	store.findHandover = StoredHandover{
		ID: "slip-1", SlipNo: "HS-1", ClosedBy: testOtherID, Currency: "PKR", TotalMinor: 1650000,
	}
	store.codeMatch = false
	handler := cashHandler(t, cashPrincipal(ActionCashReceive), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost,
		"/v1/cash/handovers/slip-1/receive",
		strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"recv-1","countedMinor":1650000,"verificationCode":"WRONG999"}`)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if store.received.Outcome != "" {
		t.Fatal("a receipt with a wrong code reached the store")
	}
}

func TestExpenseRoutesRecordAndList(t *testing.T) {
	store := openCloseStore()
	store.categories = []ExpenseCategory{{ID: "cat-1", Name: "Tea", RequiresPhoto: false}}
	store.expenseResult = StoredExpense{
		ID: "expense-1", CashDayID: "day-1", CategoryLabel: "Tea", AmountMinor: 75000,
		Currency: "PKR", EnteredBy: testCashierID, NeedsApproval: true,
	}
	store.expenseList = []StoredExpense{store.expenseResult}

	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpense), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/expense-categories?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("categories %d: %s", rec.Code, rec.Body.String())
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpense), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/days/day-1/expenses",
			strings.NewReader(`{"branchId":"branch-1","idempotencyKey":"exp-1","categoryId":"cat-1","amountMinor":75000,"note":"tea"}`)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("add %d: %s", rec.Code, rec.Body.String())
	}
	if store.insertedExpense.AmountMinor != 75000 || store.insertedExpense.CategoryID != "cat-1" {
		t.Fatalf("plan = %+v", store.insertedExpense)
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpense), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/days/day-1/expenses?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("list %d: %s", rec.Code, rec.Body.String())
	}
}

func TestExpenseDecisionNeedsItsOwnPermission(t *testing.T) {
	store := openCloseStore()
	store.expenseResult = StoredExpense{ID: "expense-1", Decision: "approved"}
	body := `{"branchId":"branch-1","decision":"approved"}`

	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpense), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/expenses/expense-1/decision", strings.NewReader(body)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("cash.close decided an expense: %d", rec.Code)
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpenseDecide), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/cash/expenses/expense-1/decision", strings.NewReader(body)))
	if rec.Code != http.StatusOK {
		t.Fatalf("decision %d: %s", rec.Code, rec.Body.String())
	}
	if store.decidedOn != "expense-1" || store.decision != "approved" {
		t.Fatalf("decision = %q on %q", store.decision, store.decidedOn)
	}
}

func TestPendingExpensesRouteNeedsApprovalPermission(t *testing.T) {
	store := openCloseStore()
	store.pendingExpenses = []StoredExpense{{
		ID: "expense-1", CashDayID: "day-1", CounterCode: "C-1",
		BusinessDate: "2026-08-14", CategoryLabel: "Tea", AmountMinor: 75000,
		Currency: "PKR", NeedsApproval: true, EnteredBy: testCashierID,
	}}

	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpense), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/expenses/pending?branchId=branch-1", nil))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("cash.close read the approval list: %d", rec.Code)
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpenseDecide), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/expenses/pending?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out struct {
		Items []expenseView `json:"items"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if len(out.Items) != 1 || out.Items[0].CounterCode != "C-1" || out.Items[0].BusinessDate != "2026-08-14" {
		t.Fatalf("items = %+v", out.Items)
	}
}

func TestHistoryRouteNeedsCashHistoryAndNeverWrites(t *testing.T) {
	store := openCloseStore()
	store.history = []CashDayHistory{{
		CashDayID: "day-1", CounterCode: "C-1", BusinessDate: "2026-08-14",
		Currency: "PKR", State: "disputed", SlipNo: "HS-1",
		TotalMinor: 1650000, CountedMinor: 1600000, VarianceMinor: -50000,
		Outcome: OutcomeDisputed, Reason: "short by 500", ApproverID: testOtherID,
		ApproverName: "Sana Principal",
	}}

	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashClose), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/days?branchId=branch-1", nil))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("cash.close read the history: %d", rec.Code)
	}

	handler := cashHandler(t, cashPrincipal(ActionCashHistory), store)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/cash/days?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out struct {
		Items []cashHistoryView `json:"items"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if len(out.Items) != 1 || out.Items[0].VarianceMinor != -50000 || out.Items[0].ApproverID != testOtherID {
		t.Fatalf("items = %+v", out.Items)
	}
	if out.Items[0].ApproverName != "Sana Principal" {
		t.Fatalf("approver name = %q, want the display name", out.Items[0].ApproverName)
	}

	// An auditor with only cash.history can read, but every write route refuses.
	writes := []struct {
		path string
		body string
	}{
		{"/v1/cash/handovers/slip-1/receive", `{"branchId":"branch-1","idempotencyKey":"recv-1","countedMinor":1650000,"verificationCode":"ABCD2345"}`},
		{"/v1/cash/expenses/expense-1/decision", `{"branchId":"branch-1","decision":"approved"}`},
		{"/v1/cash/handovers", closeBody},
		{"/v1/cash/days/day-1/reopen", `{"branchId":"branch-1","idempotencyKey":"reopen-1","reason":"wrong day","approvedBy":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"}`},
	}
	for _, write := range writes {
		rec = httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, write.path, strings.NewReader(write.body)))
		if rec.Code != http.StatusForbidden {
			t.Fatalf("cash.history wrote %s: %d %s", write.path, rec.Code, rec.Body.String())
		}
	}
}

func TestExpensePhotoRouteServesTheStoredImage(t *testing.T) {
	store := openCloseStore()
	store.photoContent = "image/jpeg"
	store.photoData = []byte{0xFF, 0xD8, 0xFF}

	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashHistory), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/expense-photos/photo-1?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("auditor photo read %d: %s", rec.Code, rec.Body.String())
	}
	if rec.Header().Get("Content-Type") != "image/jpeg" || rec.Body.Len() != 3 {
		t.Fatalf("content-type %q body %d", rec.Header().Get("Content-Type"), rec.Body.Len())
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashReopen), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/expense-photos/photo-1?branchId=branch-1", nil))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("cash.reopen read a photo: %d", rec.Code)
	}

	store.photoReadErr = ErrPhotoAbsent
	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashExpenseDecide), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/expense-photos/photo-9?branchId=branch-1", nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("missing photo %d: %s", rec.Code, rec.Body.String())
	}
}

func TestApproversRouteListsTheBranchUsersForReopen(t *testing.T) {
	store := openCloseStore()
	store.approvers = []CashApprover{{ID: testOtherID, DisplayName: "Sana Principal"}}

	rec := httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashClose), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/approvers?branchId=branch-1", nil))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("cash.close listed approvers: %d", rec.Code)
	}

	rec = httptest.NewRecorder()
	cashHandler(t, cashPrincipal(ActionCashReopen), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodGet, "/v1/cash/approvers?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if !strings.Contains(rec.Body.String(), "Sana Principal") {
		t.Fatalf("body = %s", rec.Body.String())
	}
}

func TestCloseRouteRefusesAClosedDay(t *testing.T) {
	store := openCloseStore()
	store.day.State = "closed"
	handler := cashHandler(t, cashPrincipal(ActionCashClose), store)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/cash/handovers",
		strings.NewReader(closeBody)))
	if rec.Code != http.StatusConflict {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}
