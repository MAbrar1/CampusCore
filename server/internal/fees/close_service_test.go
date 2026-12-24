package fees

import (
	"context"
	"errors"
	"testing"
	"time"
)

const (
	testCashierID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
	testOtherID   = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
)

type fakeCloseStore struct {
	day      CashDay
	dayErr   error
	opened   bool
	openErr  error
	openPlan OpenDayPlan
	cash     CashTotal
	cashErr  error

	handover   StoredHandover
	insertErr  error
	inserted   SlipPlan
	insertedOn string

	findHandover StoredHandover
	findErr      error
	byKey        StoredHandover
	byKeyErr     error
	receipt      StoredReceipt
	receiptErr   error
	received     ReceiptPlan

	dayByID    CashDay
	dayByIDErr error
	pending    []StoredHandover
	pendingErr error

	zone           string
	zoneErr        error
	reopened       CashDay
	reopenErr      error
	reopenOn       string
	reason         string
	reopenApprover string
	codeMatch      bool
	codeErr        error

	expenses        ExpenseTotals
	expensesErr     error
	categories      []ExpenseCategory
	insertedExpense ExpenseInput
	expenseResult   StoredExpense
	expenseErr      error
	decidedOn       string
	decision        string
	decisionReason  string
	expenseList     []StoredExpense

	pendingExpenses   []StoredExpense
	pendingExpenseErr error
	history           []CashDayHistory
	historyErr        error
	photoType         string
	photoBytes        int
	photoErr          error
	photoKey          string
	photoContent      string
	photoData         []byte
	photoReadErr      error
	approvers         []CashApprover
	approverErr       error
}

func (f *fakeCloseStore) OpenCashDay(_ context.Context, _, _, _ string, plan OpenDayPlan) (CashDay, bool, error) {
	f.openPlan = plan
	return f.day, f.opened, f.openErr
}

func (f *fakeCloseStore) FindCashDay(context.Context, string, string, string, time.Time) (CashDay, error) {
	return f.day, f.dayErr
}

func (f *fakeCloseStore) FindCashDayByID(_ context.Context, _, _, id string) (CashDay, error) {
	if f.dayByIDErr != nil {
		return CashDay{}, f.dayByIDErr
	}
	if f.dayByID.ID != "" {
		return f.dayByID, nil
	}
	return f.day, f.dayErr
}

func (f *fakeCloseStore) ListPendingHandovers(context.Context, string, string, []string) ([]StoredHandover, error) {
	return f.pending, f.pendingErr
}

func (f *fakeCloseStore) BranchTimezone(context.Context, string, string) (string, error) {
	if f.zoneErr != nil {
		return "", f.zoneErr
	}
	if f.zone == "" {
		return "UTC", nil
	}
	return f.zone, nil
}

func (f *fakeCloseStore) ReopenCashDay(_ context.Context, _, _, _, day, reason, _, approvedBy string) (CashDay, error) {
	f.reopenOn = day
	f.reason = reason
	f.reopenApprover = approvedBy
	return f.reopened, f.reopenErr
}

func (f *fakeCloseStore) InsertExpensePhoto(_ context.Context, _, _, _, contentType string, bytes []byte, key string) (string, error) {
	f.photoType = contentType
	f.photoBytes = len(bytes)
	f.photoKey = key
	return "photo-1", f.photoErr
}

func (f *fakeCloseStore) ExpensePhoto(context.Context, string, string, string) (string, []byte, error) {
	return f.photoContent, f.photoData, f.photoReadErr
}

func (f *fakeCloseStore) ListApprovers(context.Context, string, string) ([]CashApprover, error) {
	return f.approvers, f.approverErr
}

func (f *fakeCloseStore) ListPendingExpenses(context.Context, string, string) ([]StoredExpense, error) {
	return f.pendingExpenses, f.pendingExpenseErr
}

func (f *fakeCloseStore) CashDayHistory(context.Context, string, string, []string) ([]CashDayHistory, error) {
	return f.history, f.historyErr
}

func (f *fakeCloseStore) HandoverCodeMatches(context.Context, string, string, string, string) (bool, error) {
	return f.codeMatch, f.codeErr
}

func (f *fakeCloseStore) CashTotal(context.Context, string, string, string, time.Time) (CashTotal, error) {
	return f.cash, f.cashErr
}

func (f *fakeCloseStore) FindHandover(context.Context, string, string, string) (StoredHandover, error) {
	return f.findHandover, f.findErr
}

func (f *fakeCloseStore) FindHandoverByKey(context.Context, string, string, string) (StoredHandover, error) {
	return f.byKey, f.byKeyErr
}

func (f *fakeCloseStore) InsertHandover(_ context.Context, _, _, _, _ string, plan SlipPlan, day string) (StoredHandover, error) {
	f.inserted = plan
	f.insertedOn = day
	return f.handover, f.insertErr
}

func (f *fakeCloseStore) InsertHandoverReceipt(_ context.Context, _, _, _, _, _ string, _ []string, plan ReceiptPlan) (StoredReceipt, error) {
	f.received = plan
	return f.receipt, f.receiptErr
}

func (f *fakeCloseStore) ExpenseCategories(context.Context, string, string) ([]ExpenseCategory, error) {
	return f.categories, f.expensesErr
}

func (f *fakeCloseStore) InsertExpense(_ context.Context, _, _, _, _, _ string, in ExpenseInput) (StoredExpense, error) {
	f.insertedExpense = in
	return f.expenseResult, f.expenseErr
}

func (f *fakeCloseStore) DecideExpense(_ context.Context, _, _, _, expense, decision, reason string) (StoredExpense, error) {
	f.decidedOn = expense
	f.decision = decision
	f.decisionReason = reason
	return f.expenseResult, f.expenseErr
}

func (f *fakeCloseStore) ListExpenses(context.Context, string, string, string) ([]StoredExpense, error) {
	return f.expenseList, f.expensesErr
}

func (f *fakeCloseStore) CloseableExpenses(context.Context, string, string, string) (ExpenseTotals, error) {
	return f.expenses, f.expensesErr
}

func openCloseStore() *fakeCloseStore {
	return &fakeCloseStore{
		day: CashDay{
			ID: "day-1", CounterCode: "C-1", CollectorID: testCashierID,
			Currency: "PKR", State: "open",
			BusinessDate: time.Date(2026, 8, 14, 0, 0, 0, 0, time.UTC),
		},
		cash:     CashTotal{LinkedMinor: 1250000},
		expenses: ExpenseTotals{ApprovedMinor: 100000},
		handover: StoredHandover{ID: "slip-1", TotalMinor: 1650000, Created: true},
		byKeyErr: ErrHandoverAbsent,
	}
}

func closeService(store CloseStore) *CloseService {
	return &CloseService{Store: store, Now: func() time.Time {
		return time.Date(2026, 8, 14, 18, 0, 0, 0, time.UTC)
	}}
}

func serviceCloseRequest() CloseRequest {
	return CloseRequest{
		CounterCode:       "C-1",
		BusinessDate:      time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC),
		Currency:          "PKR",
		OpeningFloatMinor: 500000,
	}
}

func TestOpenStoresTheCollectorsDay(t *testing.T) {
	store := openCloseStore()
	store.opened = true

	day, created, err := closeService(store).Open(context.Background(),
		"tenant-1", "branch-1", testCashierID, OpenDayRequest{
			CounterCode:       "C-1",
			BusinessDate:      time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC),
			Currency:          "pkr",
			OpeningFloatMinor: 500000,
		})
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if !created || day.ID != "day-1" {
		t.Fatalf("day = %+v created %v", day, created)
	}
	if store.openPlan.CollectorID != testCashierID || store.openPlan.Currency != "PKR" {
		t.Fatalf("plan = %+v", store.openPlan)
	}
	if store.openPlan.BusinessDate != "2026-08-14" {
		t.Fatalf("date = %q", store.openPlan.BusinessDate)
	}
}

func TestOpenRefusesAFutureDayAndAnotherCashiersDay(t *testing.T) {
	future := OpenDayRequest{
		CounterCode:  "C-1",
		BusinessDate: time.Date(2026, 8, 16, 9, 0, 0, 0, time.UTC),
		Currency:     "PKR",
	}
	if _, _, err := closeService(openCloseStore()).Open(context.Background(),
		"tenant-1", "branch-1", testCashierID, future); !errors.Is(err, ErrCloseDate) {
		t.Fatalf("future day: %v", err)
	}

	store := openCloseStore()
	store.openErr = ErrDayOwned
	_, _, err := closeService(store).Open(context.Background(),
		"tenant-1", "branch-1", testCashierID, OpenDayRequest{
			CounterCode:  "C-1",
			BusinessDate: time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC),
			Currency:     "PKR",
		})
	if !errors.Is(err, ErrDayOwned) {
		t.Fatalf("owned day: %v", err)
	}
}

func TestCloseRefusesAnotherCashiersDay(t *testing.T) {
	store := openCloseStore()
	store.day.CollectorID = testOtherID

	_, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", serviceCloseRequest())
	if !errors.Is(err, ErrNotCollector) {
		t.Fatalf("err = %v, want ErrNotCollector", err)
	}
}

func TestCloseUsesTheLedgerCashNotTheClientFigure(t *testing.T) {
	store := openCloseStore()
	slip, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", serviceCloseRequest())
	if err != nil {
		t.Fatalf("close: %v", err)
	}
	if store.inserted.CashReceivedMinor != 1250000 {
		t.Fatalf("cash = %d, want the ledger's 1250000", store.inserted.CashReceivedMinor)
	}
	if store.inserted.TotalMinor != 1650000 {
		t.Fatalf("total = %d", store.inserted.TotalMinor)
	}
	if store.insertedOn != "day-1" {
		t.Fatalf("day = %q", store.insertedOn)
	}
	if store.inserted.CollectorID != testCashierID {
		t.Fatalf("collector = %q, want the day's owner", store.inserted.CollectorID)
	}
	if slip.ID != "slip-1" {
		t.Fatalf("slip = %+v", slip)
	}
}

func TestCloseRefusesAClientCashFigureThatDiffers(t *testing.T) {
	store := openCloseStore()
	wrong := int64(999)
	in := serviceCloseRequest()
	in.CashReceivedMinor = &wrong

	_, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", in)
	if !errors.Is(err, ErrCashMismatch) {
		t.Fatalf("err = %v, want ErrCashMismatch", err)
	}
	if store.inserted.TotalMinor != 0 {
		t.Fatal("a mismatched total was stored")
	}
}

func TestCloseRefusesUnlinkedCash(t *testing.T) {
	store := openCloseStore()
	store.cash = CashTotal{LinkedMinor: 1250000, UnlinkedCount: 2, UnlinkedMinor: 30000}

	_, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", serviceCloseRequest())
	if !errors.Is(err, ErrUnlinkedCash) {
		t.Fatalf("err = %v, want ErrUnlinkedCash", err)
	}
}

func TestCloseRefusesACurrencyTheDayDoesNotUse(t *testing.T) {
	store := openCloseStore()
	in := serviceCloseRequest()
	in.Currency = "USD"

	_, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", in)
	if !errors.Is(err, ErrClose) {
		t.Fatalf("err = %v, want ErrClose", err)
	}
}

func TestCloseRefusesADayThatIsNotOpen(t *testing.T) {
	store := openCloseStore()
	store.day.State = "closed"

	_, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", serviceCloseRequest())
	if !errors.Is(err, ErrDayNotOpen) {
		t.Fatalf("err = %v, want ErrDayNotOpen", err)
	}
}

func TestCloseReplayAfterTheDayClosedReturnsTheStoredSlip(t *testing.T) {
	store := openCloseStore()
	store.day.State = "closed"
	store.byKey = StoredHandover{ID: "slip-1", CashDayID: "day-1", TotalMinor: 1650000, Created: true}
	store.byKeyErr = nil

	slip, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", serviceCloseRequest())
	if err != nil {
		t.Fatalf("replay: %v", err)
	}
	if slip.Created || slip.ID != "slip-1" {
		t.Fatalf("slip = %+v", slip)
	}
}

func TestCloseNeedsAKey(t *testing.T) {
	_, err := closeService(openCloseStore()).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, " ", serviceCloseRequest())
	if !errors.Is(err, ErrClose) {
		t.Fatalf("err = %v, want ErrClose", err)
	}
}

func TestDayReturnsOnlyTheCollectorsCash(t *testing.T) {
	store := openCloseStore()
	day, cash, err := closeService(store).Day(context.Background(),
		"tenant-1", "branch-1", testCashierID, "day-1")
	if err != nil {
		t.Fatalf("day: %v", err)
	}
	if day.ID != "day-1" || cash.LinkedMinor != 1250000 {
		t.Fatalf("day = %+v cash = %+v", day, cash)
	}

	store.day.CollectorID = testOtherID
	if _, _, err := closeService(store).Day(context.Background(),
		"tenant-1", "branch-1", testCashierID, "day-1"); !errors.Is(err, ErrNotCollector) {
		t.Fatalf("other cashier = %v, want ErrNotCollector", err)
	}
}

func TestPendingHandoversReturnsTheInbox(t *testing.T) {
	store := openCloseStore()
	store.pending = []StoredHandover{{ID: "slip-1", SlipNo: "HS-1", TotalMinor: 1650000}}

	slips, err := closeService(store).PendingHandovers(context.Background(),
		"tenant-1", "branch-1", []string{"cash.receive"})
	if err != nil {
		t.Fatalf("pending: %v", err)
	}
	if len(slips) != 1 || slips[0].ID != "slip-1" {
		t.Fatalf("slips = %+v", slips)
	}
}

func TestOpenUsesTheBranchTimezoneForToday(t *testing.T) {
	store := openCloseStore()
	store.opened = true
	store.zone = "Asia/Karachi"
	// 20:00 UTC on 13 August is 01:00 on 14 August in Karachi. The next day is
	// therefore one day ahead, not two, and the one-day slack allows it.
	svc := &CloseService{Store: store, Now: func() time.Time {
		return time.Date(2026, 8, 13, 20, 0, 0, 0, time.UTC)
	}}
	_, _, err := svc.Open(context.Background(), "tenant-1", "branch-1", testCashierID,
		OpenDayRequest{
			CounterCode:  "C-1",
			BusinessDate: time.Date(2026, 8, 15, 0, 0, 0, 0, time.UTC),
			Currency:     "PKR",
		})
	if err != nil {
		t.Fatalf("open with the branch date: %v", err)
	}
	if store.openPlan.BusinessDate != "2026-08-15" {
		t.Fatalf("date = %q", store.openPlan.BusinessDate)
	}
}

func TestReopenNeedsAReasonAndPassesTheDay(t *testing.T) {
	store := openCloseStore()
	store.reopened = CashDay{ID: "day-1", State: "open", BusinessDate: time.Date(2026, 8, 14, 0, 0, 0, 0, time.UTC)}

	if _, err := closeService(store).Reopen(context.Background(), "tenant-1", "branch-1",
		testCashierID, "day-1", "reopen-1", ReopenRequest{Reason: "  "}); !errors.Is(err, ErrReopenReason) {
		t.Fatalf("blank reason = %v, want ErrReopenReason", err)
	}

	day, err := closeService(store).Reopen(context.Background(), "tenant-1", "branch-1",
		testCashierID, "day-1", "reopen-1", ReopenRequest{Reason: "the drawer was counted twice"})
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	if day.State != "open" || store.reopenOn != "day-1" {
		t.Fatalf("day = %+v reopened = %q", day, store.reopenOn)
	}
	if store.reason != "the drawer was counted twice" {
		t.Fatalf("reason = %q", store.reason)
	}
}

func TestReopenNeedsASecondPerson(t *testing.T) {
	store := openCloseStore()
	store.reopened = CashDay{ID: "day-1", State: "open"}
	base := ReopenRequest{Reason: "the drawer was counted twice", DualControl: true}

	if _, err := closeService(store).Reopen(context.Background(), "tenant-1", "branch-1",
		testCashierID, "day-1", "reopen-1", base); !errors.Is(err, ErrDualControl) {
		t.Fatalf("no approver = %v, want ErrDualControl", err)
	}

	same := base
	same.ApprovedBy = testCashierID
	if _, err := closeService(store).Reopen(context.Background(), "tenant-1", "branch-1",
		testCashierID, "day-1", "reopen-1", same); !errors.Is(err, ErrDualControl) {
		t.Fatalf("the actor as approver = %v, want ErrDualControl", err)
	}

	approved := base
	approved.ApprovedBy = testOtherID
	if _, err := closeService(store).Reopen(context.Background(), "tenant-1", "branch-1",
		testCashierID, "day-1", "reopen-1", approved); err != nil {
		t.Fatalf("reopen: %v", err)
	}
	if store.reopenApprover != testOtherID {
		t.Fatalf("approver = %q", store.reopenApprover)
	}
}

func TestExpensePhotoChecksTypeAndSize(t *testing.T) {
	store := openCloseStore()

	if _, err := closeService(store).UploadExpensePhoto(context.Background(),
		"tenant-1", "branch-1", testCashierID,
		ExpensePhoto{ContentType: "text/plain", Bytes: []byte("x")}, "key-1"); !errors.Is(err, ErrPhotoType) {
		t.Fatalf("text photo = %v, want ErrPhotoType", err)
	}
	if _, err := closeService(store).UploadExpensePhoto(context.Background(),
		"tenant-1", "branch-1", testCashierID,
		ExpensePhoto{ContentType: "image/jpeg"}, "key-1"); !errors.Is(err, ErrPhotoSize) {
		t.Fatalf("empty photo = %v, want ErrPhotoSize", err)
	}
	jpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}
	id, err := closeService(store).UploadExpensePhoto(context.Background(),
		"tenant-1", "branch-1", testCashierID,
		ExpensePhoto{ContentType: "application/octet-stream", Bytes: jpeg}, "one-key")
	if err != nil || id != "photo-1" || store.photoType != "image/jpeg" || store.photoBytes != len(jpeg) {
		t.Fatalf("upload = %q err %v type %q bytes %d", id, err, store.photoType, store.photoBytes)
	}
	if store.photoKey != "one-key" {
		t.Fatalf("idempotency key = %q, want one-key", store.photoKey)
	}
}

func TestVerifyCodeAnswersFromTheStore(t *testing.T) {
	store := openCloseStore()
	store.codeMatch = true
	valid, err := closeService(store).VerifyCode(context.Background(), "tenant-1", "branch-1", "HS-1", "ABCD2345")
	if err != nil {
		t.Fatalf("verify: %v", err)
	}
	if !valid {
		t.Fatal("a matching code answered no")
	}
	if _, err := closeService(store).VerifyCode(context.Background(), "tenant-1", "branch-1", " ", "ABCD2345"); err == nil {
		t.Fatal("an empty slip number was accepted")
	}
}

func TestReceiveUsesTheStoredSlip(t *testing.T) {
	store := openCloseStore()
	store.findHandover = StoredHandover{
		ID: "slip-1", ClosedBy: testCashierID, Currency: "PKR", TotalMinor: 1650000,
	}
	store.receipt = StoredReceipt{ID: "receipt-1", Created: true}
	store.codeMatch = true

	_, err := closeService(store).Receive(context.Background(),
		"tenant-1", "branch-1", testOtherID, "receive-key-1", "slip-1",
		[]string{"cash.receive"}, ReceiveRequest{
			CountedMinor: 1600000, VarianceReason: "short by 500", VerificationCode: "ABCD2345",
		})
	if err != nil {
		t.Fatalf("receive: %v", err)
	}
	if store.received.ExpectedMinor != 1650000 || store.received.VarianceMinor != -50000 {
		t.Fatalf("plan = %+v", store.received)
	}
	if store.received.Outcome != OutcomeAcceptedWithVariance {
		t.Fatalf("outcome = %s", store.received.Outcome)
	}
}

func TestReceiveRefusesTheCloser(t *testing.T) {
	store := openCloseStore()
	store.findHandover = StoredHandover{
		ID: "slip-1", ClosedBy: testCashierID, Currency: "PKR", TotalMinor: 1650000,
	}
	store.codeMatch = true

	_, err := closeService(store).Receive(context.Background(),
		"tenant-1", "branch-1", testCashierID, "receive-key-1", "slip-1",
		[]string{"cash.receive"}, ReceiveRequest{CountedMinor: 1650000, VerificationCode: "ABCD2345"})
	if !errors.Is(err, ErrClosePerson) {
		t.Fatalf("err = %v, want ErrClosePerson", err)
	}
}

func TestReceiveNeedsThePrintedCode(t *testing.T) {
	store := openCloseStore()
	store.findHandover = StoredHandover{
		ID: "slip-1", SlipNo: "HS-1", ClosedBy: testCashierID, Currency: "PKR", TotalMinor: 1650000,
	}

	if _, err := closeService(store).Receive(context.Background(),
		"tenant-1", "branch-1", testOtherID, "receive-key-1", "slip-1",
		[]string{"cash.receive"}, ReceiveRequest{CountedMinor: 1650000}); !errors.Is(err, ErrReceiptCode) {
		t.Fatalf("no code = %v, want ErrReceiptCode", err)
	}

	store.codeMatch = false
	if _, err := closeService(store).Receive(context.Background(),
		"tenant-1", "branch-1", testOtherID, "receive-key-1", "slip-1",
		[]string{"cash.receive"}, ReceiveRequest{CountedMinor: 1650000, VerificationCode: "WRONG999"}); !errors.Is(err, ErrReceiptCode) {
		t.Fatalf("wrong code = %v, want ErrReceiptCode", err)
	}
}

func TestCloseUsesTheExpenseTableNotTheBodyNumber(t *testing.T) {
	store := openCloseStore()
	store.expenses = ExpenseTotals{ApprovedMinor: 25000}
	in := serviceCloseRequest()

	if _, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", in); err != nil {
		t.Fatalf("close: %v", err)
	}
	if store.inserted.ExpensesMinor != 25000 {
		t.Fatalf("expenses = %d, want the table's 25000", store.inserted.ExpensesMinor)
	}
}

func TestCloseRefusesAnExpenseThatWaitsForApproval(t *testing.T) {
	store := openCloseStore()
	store.expenses = ExpenseTotals{ApprovedMinor: 25000, PendingCount: 1}

	_, err := closeService(store).Close(context.Background(),
		"tenant-1", "branch-1", testCashierID, "close-key-1", serviceCloseRequest())
	if !errors.Is(err, ErrExpensePending) {
		t.Fatalf("err = %v, want ErrExpensePending", err)
	}
	if store.inserted.TotalMinor != 0 {
		t.Fatal("a close with a pending expense was stored")
	}
}

func TestAddExpenseAndDecisionCheckTheInput(t *testing.T) {
	store := openCloseStore()
	store.expenseResult = StoredExpense{ID: "expense-1", AmountMinor: 75000}

	if _, err := closeService(store).AddExpense(context.Background(),
		"tenant-1", "branch-1", testCashierID, "day-1", "expense-key-1",
		ExpenseRequest{}); !errors.Is(err, ErrExpenseAmount) {
		t.Fatalf("zero amount = %v, want ErrExpenseAmount", err)
	}

	expense, err := closeService(store).AddExpense(context.Background(),
		"tenant-1", "branch-1", testCashierID, "day-1", "expense-key-1",
		ExpenseRequest{CategoryID: "cat-1", AmountMinor: 75000, Note: "tea for the guards"})
	if err != nil {
		t.Fatalf("add: %v", err)
	}
	if expense.ID != "expense-1" || store.insertedExpense.AmountMinor != 75000 {
		t.Fatalf("expense = %+v plan = %+v", expense, store.insertedExpense)
	}

	if _, err := closeService(store).DecideExpense(context.Background(),
		"tenant-1", "branch-1", testOtherID, "expense-1", "rejected", "  "); !errors.Is(err, ErrExpenseReason) {
		t.Fatalf("blank rejection reason = %v, want ErrExpenseReason", err)
	}

	if _, err := closeService(store).DecideExpense(context.Background(),
		"tenant-1", "branch-1", testOtherID, "expense-1", "approved", ""); err != nil {
		t.Fatalf("approve: %v", err)
	}
	if store.decidedOn != "expense-1" || store.decision != "approved" {
		t.Fatalf("decision = %q on %q", store.decision, store.decidedOn)
	}
}
