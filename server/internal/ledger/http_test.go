package ledger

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

	"campuscore/server/internal/httpx"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

type fakeStore struct {
	posted  []Posting
	journal Posted
	getErr  error
	balance int64
	err     error
}

func (f *fakeStore) Post(_ context.Context, p Posting) (Posted, error) {
	if f.err != nil {
		return Posted{}, f.err
	}
	f.posted = append(f.posted, p)
	if f.journal.ID != "" {
		return f.journal, nil
	}
	var lines []PostedLine
	for i, l := range p.Lines {
		lines = append(lines, PostedLine{LineNo: i + 1, AccountID: l.AccountID, DebitMinor: l.DebitMinor, CreditMinor: l.CreditMinor})
	}
	return Posted{
		ID: "journal-1", TenantID: p.TenantID, BranchID: p.BranchID, Currency: p.Currency,
		Memo: p.Memo, PostedBy: p.PostedBy, IdempotencyKey: p.IdempotencyKey,
		ReversesJournalID: p.ReversesJournalID,
		PostedAt:          time.Date(2026, 4, 1, 9, 0, 0, 0, time.UTC), Lines: lines,
	}, nil
}

func (f *fakeStore) Get(context.Context, string, string, string) (Posted, error) {
	return f.journal, f.getErr
}

func (f *fakeStore) Balance(context.Context, string, string, string, time.Time) (int64, error) {
	return f.balance, f.err
}

func handler(t *testing.T, p *httpx.Principal, store PostingStore) http.Handler {
	t.Helper()
	srv, err := NewServer(store, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func accountant() *httpx.Principal {
	return &httpx.Principal{
		Subject: "accountant-1", TenantID: "tenant-1",
		Branches:    []string{"branch-1"},
		Permissions: []string{ActionPost, ActionRead},
	}
}

const journalBody = `{
  "branchId":"branch-1","currency":"PKR","memo":"cash fee collection",
  "idempotencyKey":"je-1",
  "lines":[
    {"accountId":"1000","debitMinor":500000,"creditMinor":0},
    {"accountId":"4000","debitMinor":0,"creditMinor":500000}
  ]
}`

func TestPostStoresABalancedJournal(t *testing.T) {
	store := &fakeStore{}
	rec := httptest.NewRecorder()
	handler(t, accountant(), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/ledger/journals", strings.NewReader(journalBody)))
	if rec.Code != http.StatusCreated {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	if len(store.posted) != 1 {
		t.Fatalf("posted %d journals", len(store.posted))
	}
	if got := store.posted[0]; got.TenantID != "tenant-1" || got.PostedBy != "accountant-1" || got.BranchID != "branch-1" {
		t.Fatalf("posting scope = %+v", got)
	}
	var out journalView
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if out.ID != "journal-1" || len(out.Lines) != 2 {
		t.Fatalf("journal = %+v", out)
	}
}

func TestPostRefusesAnUnbalancedJournal(t *testing.T) {
	store := &fakeStore{err: ErrUnbalanced}
	rec := httptest.NewRecorder()
	handler(t, accountant(), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/ledger/journals", strings.NewReader(journalBody)))
	if rec.Code != http.StatusConflict {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestPostRefusesAPlatformTokenAndAMissingPermission(t *testing.T) {
	store := &fakeStore{}
	platform := &httpx.Principal{Subject: "operator-1", Platform: true, Permissions: []string{"*"}}
	rec := httptest.NewRecorder()
	handler(t, platform, store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/ledger/journals", strings.NewReader(journalBody)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("platform status %d", rec.Code)
	}

	reader := accountant()
	reader.Permissions = []string{ActionRead}
	rec = httptest.NewRecorder()
	handler(t, reader, store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/ledger/journals", strings.NewReader(journalBody)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("permission status %d", rec.Code)
	}
	if len(store.posted) != 0 {
		t.Fatal("a denied request posted a journal")
	}
}

func TestPostRefusesAnotherBranch(t *testing.T) {
	store := &fakeStore{}
	body := strings.Replace(journalBody, `"branchId":"branch-1"`, `"branchId":"branch-2"`, 1)
	rec := httptest.NewRecorder()
	handler(t, accountant(), store).ServeHTTP(rec,
		httptest.NewRequest(http.MethodPost, "/v1/ledger/journals", strings.NewReader(body)))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status %d", rec.Code)
	}
	if len(store.posted) != 0 {
		t.Fatal("a branch-scope refusal posted a journal")
	}
}

func TestGetAndBalance(t *testing.T) {
	store := &fakeStore{journal: Posted{
		ID: "journal-1", BranchID: "branch-1", Currency: "PKR", PostedBy: "accountant-1",
		IdempotencyKey: "je-1", PostedAt: time.Date(2026, 4, 1, 9, 0, 0, 0, time.UTC),
		Lines: []PostedLine{{LineNo: 1, AccountID: "1000", DebitMinor: 500000}},
	}}
	h := handler(t, accountant(), store)

	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/ledger/journals/journal-1?branchId=branch-1", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("get status %d: %s", rec.Code, rec.Body.String())
	}

	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/ledger/balance?branchId=branch-1&accountId=1000", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("balance status %d: %s", rec.Code, rec.Body.String())
	}
	var out struct {
		AccountID string `json:"accountId"`
		Minor     int64  `json:"debitMinusCreditMinor"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if out.AccountID != "1000" {
		t.Fatalf("balance = %+v", out)
	}
}

func TestGetReturnsNotFound(t *testing.T) {
	h := handler(t, accountant(), &fakeStore{getErr: ErrUnknown})
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/ledger/journals/journal-9?branchId=branch-1", nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestBalanceRefusesABadDate(t *testing.T) {
	h := handler(t, accountant(), &fakeStore{})
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/ledger/balance?branchId=branch-1&accountId=1000&asOf=yesterday", nil))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status %d", rec.Code)
	}
}

func TestBalanceReportsAnOverflow(t *testing.T) {
	h := handler(t, accountant(), &fakeStore{err: ErrOverflow})
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/v1/ledger/balance?branchId=branch-1&accountId=1000", nil))
	if rec.Code != http.StatusUnprocessableEntity {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
}
