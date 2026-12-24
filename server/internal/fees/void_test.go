package fees

import (
	"context"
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

// voidLedger is an in-memory ledger for the void flow tests. It appends mirror
// rows and never changes the original, like the real append-only ledger.
type voidLedger struct {
	entries   map[string]ReversibleEntry
	reversals map[string]StoredReversal
	calls     int
}

func newVoidLedger() *voidLedger {
	l := &voidLedger{
		entries:   map[string]ReversibleEntry{},
		reversals: map[string]StoredReversal{},
	}
	l.addReceipt("tenant-1", "branch-1", "student-1", "receipt-key-1", 150000)
	return l
}

func (l *voidLedger) addReceipt(tenant, branch, student, key string, amount int64) {
	l.entries[key] = ReversibleEntry{
		ID: "entry-" + key, TenantID: tenant, BranchID: branch, StudentID: student,
		EntryType: "payment", AmountMinor: amount, Currency: "PKR", IdempotencyKey: key,
	}
}

func (l *voidLedger) FindEntry(_ context.Context, tenant, branch, key string) (ReversibleEntry, error) {
	if e, ok := l.entries[key]; ok && e.TenantID == tenant && e.BranchID == branch {
		return e, nil
	}
	return ReversibleEntry{}, fmtNotFound(key)
}

func (l *voidLedger) InsertReversal(
	_ context.Context, tenant, branch, actorID string, r Reversal,
) (StoredReversal, error) {
	l.calls++
	if existing, ok := l.reversals[r.Key]; ok {
		return existing, nil
	}
	stored := StoredReversal{
		ID: "reversal-" + r.ReversesEntryID, Key: r.Key, OriginalID: r.ReversesEntryID,
		OriginalKey: strings.TrimPrefix(r.Key, "reversal/"), StudentID: r.StudentID,
		AmountMinor: r.AmountMinor, Currency: r.Currency, Reason: r.Reason,
		ActorID: actorID, PostedAt: r.PostedAt, Created: true,
	}
	l.reversals[r.Key] = stored
	l.entries[r.Key] = ReversibleEntry{
		ID: stored.ID, TenantID: tenant, BranchID: branch, StudentID: r.StudentID,
		EntryType: EntryTypeReversal, AmountMinor: r.AmountMinor, Currency: r.Currency,
		IdempotencyKey: r.Key, ReversesEntryID: r.ReversesEntryID, PostedAt: r.PostedAt,
	}
	return stored, nil
}

func fmtNotFound(key string) error {
	return &originalNotFound{key: key}
}

type originalNotFound struct{ key string }

func (e *originalNotFound) Error() string { return "original not found: " + e.key }
func (e *originalNotFound) Unwrap() error { return ErrOriginalNotFound }

func voidService(ledger VoidLedger, clock *time.Time, policy VoidPolicy) *VoidService {
	return &VoidService{
		Store: NewMemoryVoidStore(), Ledger: ledger, Policy: policy,
		Now: func() time.Time { return *clock },
	}
}

func TestVoidRequestNeedsReasonAndIsIdempotent(t *testing.T) {
	ledger := newVoidLedger()
	now := time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC)
	svc := voidService(ledger, &now, VoidPolicy{})

	if _, err := svc.Request(context.Background(), "tenant-1", "branch-1", "cashier-1", VoidRequestInput{
		ReceiptKey: "receipt-key-1", Reason: "  ",
	}); !errors.Is(err, ErrVoidReason) {
		t.Fatalf("missing reason: %v", err)
	}

	first, err := svc.Request(context.Background(), "tenant-1", "branch-1", "cashier-1", VoidRequestInput{
		ReceiptKey: "receipt-key-1", Reason: "wrong class charged",
	})
	if err != nil {
		t.Fatal(err)
	}
	if first.State != VoidPending || first.AmountMinor != 150000 || first.StudentID != "student-1" {
		t.Fatalf("request = %+v", first)
	}
	if first.ID != "void/receipt-key-1" {
		t.Fatalf("id = %q", first.ID)
	}
	again, err := svc.Request(context.Background(), "tenant-1", "branch-1", "cashier-1", VoidRequestInput{
		ReceiptKey: "receipt-key-1", Reason: "wrong class charged",
	})
	if err != nil {
		t.Fatal(err)
	}
	if again.ID != first.ID || !again.RequestedAt.Equal(first.RequestedAt) {
		t.Fatalf("replay = %+v", again)
	}
	items, err := svc.List(context.Background(), "tenant-1", "branch-1")
	if err != nil || len(items) != 1 {
		t.Fatalf("list = %d, %v", len(items), err)
	}
}

func TestVoidApprovalPostsMirroredEntryAndKeepsOriginal(t *testing.T) {
	ledger := newVoidLedger()
	now := time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC)
	svc := voidService(ledger, &now, VoidPolicy{})

	req, err := svc.Request(context.Background(), "tenant-1", "branch-1", "cashier-1", VoidRequestInput{
		ReceiptKey: "receipt-key-1", Reason: "wrong class charged",
	})
	if err != nil {
		t.Fatal(err)
	}
	approved, err := svc.Decide(context.Background(), "tenant-1", "branch-1",
		VoidApprover{UserID: "owner-1", Roles: []string{"tenant_admin"}}, req.ID, true, "")
	if err != nil {
		t.Fatal(err)
	}
	if approved.State != VoidApproved || approved.DecidedBy != "owner-1" {
		t.Fatalf("approved = %+v", approved)
	}
	if approved.ReversalKey != ReversalKey("receipt-key-1") || approved.ReversalID == "" {
		t.Fatalf("reversal = %q / %q", approved.ReversalKey, approved.ReversalID)
	}
	original, err := ledger.FindEntry(context.Background(), "tenant-1", "branch-1", "receipt-key-1")
	if err != nil {
		t.Fatal(err)
	}
	if original.EntryType != "payment" || original.AmountMinor != 150000 {
		t.Fatalf("original changed: %+v", original)
	}
	reversal, err := ledger.FindEntry(context.Background(), "tenant-1", "branch-1", approved.ReversalKey)
	if err != nil {
		t.Fatal(err)
	}
	if reversal.EntryType != EntryTypeReversal || reversal.AmountMinor != -150000 ||
		reversal.ReversesEntryID != original.ID {
		t.Fatalf("reversal = %+v", reversal)
	}

	// A decided request cannot be decided again, so no second entry is posted.
	if _, err := svc.Decide(context.Background(), "tenant-1", "branch-1",
		VoidApprover{UserID: "owner-1"}, req.ID, true, ""); !errors.Is(err, ErrVoidAlreadyDecided) {
		t.Fatalf("second decision: %v", err)
	}
	if ledger.calls != 1 {
		t.Fatalf("ledger calls = %d", ledger.calls)
	}
}

func TestVoidDecisionRules(t *testing.T) {
	ledger := newVoidLedger()
	now := time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC)
	svc := voidService(ledger, &now, VoidPolicy{})

	req, err := svc.Request(context.Background(), "tenant-1", "branch-1", "cashier-1", VoidRequestInput{
		ReceiptKey: "receipt-key-1", Reason: "duplicate payment",
	})
	if err != nil {
		t.Fatal(err)
	}
	// The requester cannot approve their own request.
	if _, err := svc.Decide(context.Background(), "tenant-1", "branch-1",
		VoidApprover{UserID: "cashier-1"}, req.ID, true, ""); !errors.Is(err, ErrVoidSelfDecision) {
		t.Fatalf("self approval: %v", err)
	}
	// A rejection needs a reason and posts no ledger row.
	if _, err := svc.Decide(context.Background(), "tenant-1", "branch-1",
		VoidApprover{UserID: "owner-1"}, req.ID, false, " "); !errors.Is(err, ErrVoidRejectReason) {
		t.Fatalf("reject without reason: %v", err)
	}
	rejected, err := svc.Decide(context.Background(), "tenant-1", "branch-1",
		VoidApprover{UserID: "owner-1"}, req.ID, false, "receipt was valid")
	if err != nil {
		t.Fatal(err)
	}
	if rejected.State != VoidRejected || rejected.DecisionReason != "receipt was valid" {
		t.Fatalf("rejected = %+v", rejected)
	}
	if ledger.calls != 0 {
		t.Fatalf("rejection posted a ledger entry")
	}

	// Policy flag: approval stays with the Owner or Super Admin.
	ledger.addReceipt("tenant-1", "branch-1", "student-2", "receipt-key-2", 200000)
	strict := voidService(ledger, &now, VoidPolicy{OwnerApprovalOnly: true})
	second, err := strict.Request(context.Background(), "tenant-1", "branch-1", "cashier-1", VoidRequestInput{
		ReceiptKey: "receipt-key-2", Reason: "wrong student",
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := strict.Decide(context.Background(), "tenant-1", "branch-1",
		VoidApprover{UserID: "accountant-1", Roles: []string{"accountant"}}, second.ID, true, ""); !errors.Is(err, ErrVoidApproverRole) {
		t.Fatalf("non owner approval: %v", err)
	}
	if _, err := strict.Decide(context.Background(), "tenant-1", "branch-1",
		VoidApprover{UserID: "owner-1", Roles: []string{"tenant_admin"}}, second.ID, true, ""); err != nil {
		t.Fatalf("owner approval: %v", err)
	}
}

func TestVoidReportFlagsManyVoidsByOneUser(t *testing.T) {
	ledger := newVoidLedger()
	for i := 2; i <= 4; i++ {
		ledger.addReceipt("tenant-1", "branch-1", "student-1", "receipt-key-"+string(rune('0'+i)), 50000)
	}
	clock := time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC)
	svc := voidService(ledger, &clock, VoidPolicy{FlagThreshold: 3, WindowDays: 30, OwnerApprovalOnly: true})

	for i := 1; i <= 4; i++ {
		key := "receipt-key-1"
		if i > 1 {
			key = "receipt-key-" + string(rune('0'+i))
		}
		req, err := svc.Request(context.Background(), "tenant-1", "branch-1", "cashier-1", VoidRequestInput{
			ReceiptKey: key, Reason: "wrong class charged",
		})
		if err != nil {
			t.Fatal(err)
		}
		if _, err := svc.Decide(context.Background(), "tenant-1", "branch-1",
			VoidApprover{UserID: "owner-1", Roles: []string{"tenant_admin"}}, req.ID, true, ""); err != nil {
			t.Fatal(err)
		}
	}
	report, err := svc.Report(context.Background(), "tenant-1", "branch-1")
	if err != nil {
		t.Fatal(err)
	}
	if report.Total != 4 || report.Approved != 4 || report.VoidedMinor != 300000 ||
		!report.OwnerApprovalOnly {
		t.Fatalf("report = %+v", report)
	}
	if len(report.FlaggedUsers) != 1 || report.FlaggedUsers[0] != "cashier-1" {
		t.Fatalf("flagged = %v", report.FlaggedUsers)
	}
	if len(report.ByUser) != 1 || !report.ByUser[0].Flagged || report.ByUser[0].Count != 4 {
		t.Fatalf("by user = %+v", report.ByUser)
	}
	if len(report.ByReason) != 1 || report.ByReason[0].Count != 4 {
		t.Fatalf("by reason = %+v", report.ByReason)
	}
}

func TestVoidRoutesRequestDecideAndList(t *testing.T) {
	ledger := newVoidLedger()
	now := time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC)
	svc := voidService(ledger, &now, VoidPolicy{})
	feesSrv, err := NewServer(&fakeVoucherStore{}, nil, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	feesSrv.Voids = NewVoidServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	mux := http.NewServeMux()
	feesSrv.Mount(mux)

	handler := func(who *httpx.Principal) http.Handler {
		return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{who}, 1<<20)
	}
	requester := &httpx.Principal{
		Subject: "cashier-1", TenantID: "tenant-1", Branches: []string{"branch-1"},
		Permissions: []string{ActionVoidRequest, ActionVoucherRead},
	}
	approver := &httpx.Principal{
		Subject: "owner-1", TenantID: "tenant-1", Branches: []string{"branch-1"},
		Roles: []string{"tenant_admin"}, Permissions: []string{ActionReversalPost, ActionVoucherRead},
	}

	req := httptest.NewRequest(http.MethodPost, "/v1/fees/voids/requests",
		strings.NewReader(`{"branchId":"branch-1","receiptKey":"receipt-key-1","reason":"wrong class charged"}`))
	rec := httptest.NewRecorder()
	handler(requester).ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("request status %d: %s", rec.Code, rec.Body.String())
	}
	requestID := "void/receipt-key-1"

	req = httptest.NewRequest(http.MethodPost, "/v1/fees/voids/decisions",
		strings.NewReader(`{"branchId":"branch-1","requestId":"`+requestID+`","decision":"approve"}`))
	rec = httptest.NewRecorder()
	handler(requester).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("self decision status %d: %s", rec.Code, rec.Body.String())
	}

	req = httptest.NewRequest(http.MethodPost, "/v1/fees/voids/decisions",
		strings.NewReader(`{"branchId":"branch-1","requestId":"`+requestID+`","decision":"approve"}`))
	rec = httptest.NewRecorder()
	handler(approver).ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("decision status %d: %s", rec.Code, rec.Body.String())
	}
	if !strings.Contains(rec.Body.String(), `"state":"approved"`) {
		t.Fatalf("decision body: %s", rec.Body.String())
	}

	req = httptest.NewRequest(http.MethodGet, "/v1/fees/voids?branchId=branch-1", nil)
	rec = httptest.NewRecorder()
	handler(approver).ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("list status %d: %s", rec.Code, rec.Body.String())
	}
	if !strings.Contains(rec.Body.String(), `"void/receipt-key-1"`) ||
		!strings.Contains(rec.Body.String(), `"byReason"`) ||
		!strings.Contains(rec.Body.String(), `"ownerApprovalOnly":false`) {
		t.Fatalf("list body: %s", rec.Body.String())
	}
}
