package fees

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/customisation_studio"
	"campuscore/server/internal/httpx"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

type fakeVoucherStore struct {
	saved  int
	result SaveResult
	getErr error
}

func (f *fakeVoucherStore) Save(_ context.Context, _, _, _ string, vouchers []Voucher) (SaveResult, error) {
	f.saved += len(vouchers)
	if f.result.Created == nil && len(vouchers) > 0 {
		v := vouchers[0]
		f.result.Created = []StoredVoucher{{
			ID: "voucher-1", Key: v.Key, Number: v.Number, StudentID: v.StudentID,
			Amount: v.Total, PostedAt: time.Date(2026, 4, 1, 9, 0, 0, 0, time.UTC),
			Lines: v.Lines, Discounts: v.Discounts,
		}}
	}
	return f.result, nil
}

func (f *fakeVoucherStore) List(context.Context, string, string, Period) ([]StoredVoucher, error) {
	return nil, nil
}

func (f *fakeVoucherStore) Get(context.Context, string, string, string) (StoredVoucher, error) {
	return StoredVoucher{}, f.getErr
}

type fakeReversalStore struct {
	entry   ReversibleEntry
	created bool
	calls   int
}

func (f *fakeReversalStore) FindEntry(context.Context, string, string, string) (ReversibleEntry, error) {
	return f.entry, nil
}

func (f *fakeReversalStore) InsertReversal(_ context.Context, _, _, _ string, r Reversal) (StoredReversal, error) {
	f.calls++
	return StoredReversal{
		ID: "reversal-1", Key: r.Key, OriginalID: r.ReversesEntryID,
		OriginalKey: strings.TrimPrefix(r.Key, "reversal/"), StudentID: r.StudentID,
		AmountMinor: r.AmountMinor, Currency: r.Currency, Reason: r.Reason,
		PostedAt: time.Date(2026, 4, 11, 10, 0, 0, 0, time.UTC), Created: f.created,
	}, nil
}

func testHandler(t *testing.T, p *httpx.Principal, vouchers VoucherStore, reversals *ReversalService) http.Handler {
	t.Helper()
	srv, err := NewServer(vouchers, reversals, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func cashier() *httpx.Principal {
	return &httpx.Principal{
		Subject:  "cashier-1",
		TenantID: "tenant-1",
		Branches: []string{"branch-1"},
		Permissions: []string{
			ActionVoucherRead, ActionVoucherGenerate, ActionReversalPost,
		},
	}
}

const generateBody = `{
  "branchId":"branch-1","period":"2026-04",
  "plan":{"id":"plan-1","version":1,"currency":"PKR","cycle":"monthly",
    "heads":[{"code":"tuition","name":"Tuition","amountMinor":500000}]},
  "students":[{"id":"student-1","class":"Grade 5"}]
}`

func TestGenerateSavesAndReturnsTheVoucher(t *testing.T) {
	store := &fakeVoucherStore{}
	handler := testHandler(t, cashier(), store, nil)

	req := httptest.NewRequest(http.MethodPost, "/v1/fees/vouchers", strings.NewReader(generateBody))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)

	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if store.saved != 1 {
		t.Fatalf("saved %d vouchers, want 1", store.saved)
	}
	var out struct {
		Created []voucherView `json:"created"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if len(out.Created) != 1 {
		t.Fatalf("created %d: %s", len(out.Created), rec.Body.String())
	}
	got := out.Created[0]
	if got.TotalMinor != 500000 || got.StudentID != "student-1" || got.Period != "2026-04" {
		t.Fatalf("voucher = %+v", got)
	}
	if len(got.Lines) != 1 || got.Lines[0].Code != "tuition" {
		t.Fatalf("lines = %+v", got.Lines)
	}
	if got.Key != VoucherKey("tenant-1", "branch-1", Period{Year: 2026, Month: 4}, "student-1") {
		t.Fatalf("key = %q", got.Key)
	}
}

func TestGenerateRefusesMissingPermissionAndPlatformTokens(t *testing.T) {
	store := &fakeVoucherStore{}
	noPerm := cashier()
	noPerm.Permissions = []string{"fees.voucher.read"}
	handler := testHandler(t, noPerm, store, nil)
	req := httptest.NewRequest(http.MethodPost, "/v1/fees/vouchers", strings.NewReader(generateBody))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("no permission status = %d", rec.Code)
	}
	if store.saved != 0 {
		t.Fatal("a denied request saved a voucher")
	}

	platform := &httpx.Principal{Subject: "operator-1", Platform: true, Permissions: []string{"*"}}
	handler = testHandler(t, platform, store, nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/vouchers", strings.NewReader(generateBody)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("platform status = %d", rec.Code)
	}
}

func TestGenerateRefusesAnotherBranchAndABadPeriod(t *testing.T) {
	store := &fakeVoucherStore{}
	handler := testHandler(t, cashier(), store, nil)

	other := strings.Replace(generateBody, `"branchId":"branch-1"`, `"branchId":"branch-2"`, 1)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/vouchers", strings.NewReader(other)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("other branch status = %d", rec.Code)
	}

	bad := strings.Replace(generateBody, `"period":"2026-04"`, `"period":"April"`, 1)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/vouchers", strings.NewReader(bad)))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad period status = %d", rec.Code)
	}
	if store.saved != 0 {
		t.Fatal("a refused request saved a voucher")
	}
}

func TestGetReturnsNotFoundForAMissingVoucher(t *testing.T) {
	handler := testHandler(t, cashier(), &fakeVoucherStore{getErr: ErrVoucher}, nil)
	req := httptest.NewRequest(http.MethodGet,
		"/v1/fees/vouchers/branch-1/2026-04/student-1", nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func reversalStore() (*fakeReversalStore, *ReversalService) {
	original := ReversibleEntry{
		ID: "entry-1", TenantID: "tenant-1", BranchID: "branch-1", StudentID: "student-1",
		EntryType: "charge", AmountMinor: 500000, Currency: "PKR",
		IdempotencyKey: "tenant-1/branch-1/2026-04/student-1",
		PostedAt:       time.Date(2026, 4, 1, 9, 0, 0, 0, time.UTC),
	}
	store := &fakeReversalStore{entry: original, created: true}
	svc := &ReversalService{Store: store, ApprovalLimitMinor: 1000000, Now: func() time.Time {
		return time.Date(2026, 4, 11, 10, 0, 0, 0, time.UTC)
	}}
	return store, svc
}

const reverseBody = `{
  "branchId":"branch-1","key":"tenant-1/branch-1/2026-04/student-1",
  "reason":"wrong class charged"
}`

func TestReversePostsAMirroredEntry(t *testing.T) {
	store, svc := reversalStore()
	handler := testHandler(t, cashier(), &fakeVoucherStore{}, svc)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/reversals", strings.NewReader(reverseBody)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out reversalView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if out.AmountMinor != -500000 || out.OriginalKey != "tenant-1/branch-1/2026-04/student-1" {
		t.Fatalf("reversal = %+v", out)
	}
	if out.Replayed || out.Reason != "wrong class charged" {
		t.Fatalf("reversal = %+v", out)
	}
	if store.calls != 1 {
		t.Fatalf("inserted %d times, want 1", store.calls)
	}
}

func TestReverseReplaysAnEarlierReversal(t *testing.T) {
	store, svc := reversalStore()
	store.created = false
	handler := testHandler(t, cashier(), &fakeVoucherStore{}, svc)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/reversals", strings.NewReader(reverseBody)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d", rec.Code)
	}
	if rec.Header().Get("Idempotent-Replayed") != "true" {
		t.Fatalf("replay header = %q", rec.Header().Get("Idempotent-Replayed"))
	}
	var out reversalView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if !out.Replayed {
		t.Fatal("replayed flag is false")
	}
}

func TestReverseAboveTheLimitNeedsAnApprover(t *testing.T) {
	_, svc := reversalStore()
	svc.ApprovalLimitMinor = 100000
	handler := testHandler(t, cashier(), &fakeVoucherStore{}, svc)

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/reversals", strings.NewReader(reverseBody)))
	if rec.Code != http.StatusConflict {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}

	approved := strings.Replace(reverseBody, `"reason"`, `"approvedBy":"manager-1","reason"`, 1)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/reversals", strings.NewReader(approved)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("approved status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestReverseNeedsAReason(t *testing.T) {
	_, svc := reversalStore()
	handler := testHandler(t, cashier(), &fakeVoucherStore{}, svc)
	body := `{"branchId":"branch-1","key":"tenant-1/branch-1/2026-04/student-1"}`
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/reversals", strings.NewReader(body)))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestReverseWithoutAServiceIs503(t *testing.T) {
	handler := testHandler(t, cashier(), &fakeVoucherStore{}, nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/reversals", strings.NewReader(reverseBody)))
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status %d", rec.Code)
	}
}

type fakeVoucherNumbers struct {
	next  string
	kind  string
	calls int
}

func (f *fakeVoucherNumbers) NextDocumentNumber(_ context.Context, _, _, _, kind string) (string, error) {
	f.calls++
	f.kind = kind
	return f.next, nil
}

type fakeSetupConfig struct {
	config customisationstudio.Config
	err    error
}

func (f fakeSetupConfig) Config(context.Context, string, string) (customisationstudio.Config, error) {
	return f.config, f.err
}

func TestGenerateUsesSavedVoucherNumberAndLateFee(t *testing.T) {
	store := &fakeVoucherStore{}
	srv, err := NewServer(store, nil, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	srv.Setup = fakeSetupConfig{config: customisationstudio.Config{LateFee: customisationstudio.LateFeeRule{
		Enabled: true, GraceDays: 5, AmountMinor: 25000, Frequency: customisationstudio.LateFeeOneTime,
	}}}
	srv.Numbers = &fakeVoucherNumbers{next: "VCH-2026-0001"}
	srv.Now = func() time.Time { return time.Date(2026, 5, 1, 9, 0, 0, 0, time.UTC) }
	mux := http.NewServeMux()
	srv.Mount(mux)
	handler := httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{cashier()}, 1<<20)
	body := strings.Replace(generateBody, `"students":`, `"dueOn":"2026-04-10","students":`, 1)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/fees/vouchers", strings.NewReader(body)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var out struct {
		Created []voucherView `json:"created"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if len(out.Created) != 1 {
		t.Fatalf("created %+v", out.Created)
	}
	got := out.Created[0]
	if got.Number != "VCH-2026-0001" || got.LateFeeMinor != 25000 || got.TotalMinor != 525000 || got.GrossMinor != 525000 {
		t.Fatalf("voucher = %+v", got)
	}
	if len(got.Lines) != 2 || got.Lines[1].Code != LateFeeLineCode || got.Lines[1].AmountMinor != 25000 {
		t.Fatalf("lines = %+v", got.Lines)
	}
}

func TestParsePeriodKey(t *testing.T) {
	p, err := ParsePeriodKey("2026-04")
	if err != nil || p.Year != 2026 || p.Month != time.April {
		t.Fatalf("period = %+v, %v", p, err)
	}
	for _, bad := range []string{"", "2026", "2026-13", "2026-4", "April 2026"} {
		if _, err := ParsePeriodKey(bad); err == nil {
			t.Fatalf("%q parsed", bad)
		}
	}
}
