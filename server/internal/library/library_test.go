package library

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

func TestLibraryCatalogueIssueReturnFinesAndReminderOnce(t *testing.T) {
	_, svc, now := newService()
	ctx := context.Background()
	book, err := svc.AddBook(ctx, testTenant, testBranch, "lib-1", BookInput{
		OperationID: "book-1", Title: "Clean Code", Author: "Author A", QRCode: "QR-001", TotalCopies: 1,
	})
	if err != nil || book.ID == "" || book.AvailableQty != 1 {
		t.Fatalf("book = %+v err=%v", book, err)
	}
	if _, err := svc.AddBook(ctx, testTenant, testBranch, "lib-1", BookInput{
		OperationID: "book-dup", Title: "Copy", QRCode: "qr-001", TotalCopies: 1,
	}); !isRule(err, "duplicate_qr_code") {
		t.Fatalf("duplicate qr = %v", err)
	}
	if _, err := svc.AddBook(ctx, testTenant, testBranch, "lib-1", BookInput{
		OperationID: "book-bad", Title: "Bad", QRCode: "QR-BAD", TotalCopies: 0,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("zero copies = %v", err)
	}
	issueInput := IssueInput{OperationID: "issue-1", QRCode: "qr-001", StudentID: "s-1", GuardianID: "g-1"}
	loan, err := svc.IssueBook(ctx, testTenant, testBranch, "lib-1", issueInput)
	if err != nil || loan.BookID != book.ID || loan.DueAt != "2027-03-24T08:00:00Z" {
		t.Fatalf("issue = %+v err=%v", loan, err)
	}
	replayed, err := svc.IssueBook(ctx, testTenant, testBranch, "lib-1", issueInput)
	if err != nil || replayed.ID != loan.ID {
		t.Fatalf("issue replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.IssueBook(ctx, testTenant, testBranch, "lib-1", IssueInput{
		OperationID: "issue-2", BookID: book.ID, StudentID: "s-2", GuardianID: "g-2",
	}); !isRule(err, "book_unavailable") {
		t.Fatalf("issue unavailable = %v", err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	if len(view.Loans) != 1 || view.Books[0].AvailableQty != 0 {
		t.Fatalf("view after issue = %+v", view)
	}

	// A policy with no fine posts reminders but no fines.
	*now = time.Date(2027, 4, 10, 8, 0, 0, 0, time.UTC)
	if result, err := svc.RunOverdue(ctx, testTenant, testBranch, "lib-1", ActionInput{OperationID: "overdue-1"}); err != nil || result.Reminders != 1 || result.Fines != 0 {
		t.Fatalf("overdue without fine policy = %+v err=%v", result, err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Reminders) != 1 || len(view.Fines) != 0 {
		t.Fatalf("reminder/fines without fine policy = %+v %+v", view.Reminders, view.Fines)
	}

	// A second book under a fine policy gets one fine and one reminder.
	policy, err := svc.SetPolicy(ctx, testTenant, testBranch, "lib-1", PolicyInput{
		OperationID: "policy-1", LoanDays: 7, GraceDays: 1, FinePerDayPaisa: 5_000, MaxFinePaisa: 10_000,
	})
	if err != nil || policy.LoanDays != 7 || policy.FinePerDayPaisa != 5_000 {
		t.Fatalf("policy = %+v err=%v", policy, err)
	}
	book2, err := svc.AddBook(ctx, testTenant, testBranch, "lib-1", BookInput{
		OperationID: "book-2", Title: "Refactoring", QRCode: "QR-002", TotalCopies: 2,
	})
	if err != nil {
		t.Fatalf("book 2: %v", err)
	}
	loan2, err := svc.IssueBook(ctx, testTenant, testBranch, "lib-1", IssueInput{
		OperationID: "issue-3", BookID: book2.ID, StudentID: "s-3", GuardianID: "g-3",
	})
	if err != nil || loan2.DueAt != "2027-04-17T08:00:00Z" {
		t.Fatalf("loan 2 = %+v err=%v", loan2, err)
	}
	*now = time.Date(2027, 4, 25, 8, 0, 0, 0, time.UTC) // 7 days after due+grace
	result, err := svc.RunOverdue(ctx, testTenant, testBranch, "lib-1", ActionInput{OperationID: "overdue-2"})
	// The first loan was already reminded, but both overdue loans now get one fine each.
	if err != nil || result.Reminders != 1 || result.Fines != 2 {
		t.Fatalf("overdue with fine policy = %+v err=%v", result, err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Fines) != 2 {
		t.Fatalf("fines = %+v", view.Fines)
	}
	fineByLoan := map[string]int64{}
	for _, fine := range view.Fines {
		fineByLoan[fine.LoanID] = fine.AmountPaisa
	}
	if fineByLoan[loan1ID(loan.ID)] != 10_000 || fineByLoan[loan2.ID] != 10_000 {
		t.Fatalf("fine amounts = %+v", fineByLoan)
	}
	// Re-running the check adds no second reminder or fine.
	if result, err := svc.RunOverdue(ctx, testTenant, testBranch, "lib-1", ActionInput{OperationID: "overdue-3"}); err != nil || result.Reminders != 0 || result.Fines != 0 {
		t.Fatalf("second overdue run = %+v err=%v", result, err)
	}
	// Replay of the original operation id adds nothing.
	if _, err := svc.RunOverdue(ctx, testTenant, testBranch, "lib-1", ActionInput{OperationID: "overdue-2"}); err != nil {
		t.Fatalf("overdue replay: %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Reminders) != 2 || len(view.Fines) != 2 {
		t.Fatalf("duplicates after replay: reminders=%d fines=%d", len(view.Reminders), len(view.Fines))
	}
	if view.Fines[0].CreatedAt == "" || view.Reminders[0].GuardianID != "g-1" {
		t.Fatalf("fine/reminder fields = %+v %+v", view.Fines[0], view.Reminders[0])
	}

	returnInput := ActionInput{OperationID: "return-1"}
	returned, err := svc.ReturnLoan(ctx, testTenant, testBranch, "lib-1", loan2.ID, returnInput)
	if err != nil || returned.ReturnedAt == "" {
		t.Fatalf("return = %+v err=%v", returned, err)
	}
	replayedReturn, err := svc.ReturnLoan(ctx, testTenant, testBranch, "lib-1", loan2.ID, returnInput)
	if err != nil || replayedReturn.ReturnedAt != returned.ReturnedAt {
		t.Fatalf("return replay = %+v err=%v", replayedReturn, err)
	}
	if _, err := svc.ReturnLoan(ctx, testTenant, testBranch, "lib-1", loan2.ID, ActionInput{OperationID: "return-2"}); !isRule(err, "loan_already_returned") {
		t.Fatalf("second return = %v", err)
	}
	if _, err := svc.ReturnLoan(ctx, testTenant, testBranch, "lib-1", "missing", ActionInput{OperationID: "return-3"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing return = %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if view.Books[1].AvailableQty != 2 {
		t.Fatalf("book 2 availability after return = %+v", view.Books[1])
	}
	// Returning an overdue book posts its fine once if not posted yet.
	*now = time.Date(2027, 5, 1, 8, 0, 0, 0, time.UTC)
	if _, err := svc.ReturnLoan(ctx, testTenant, testBranch, "lib-1", loan.ID, ActionInput{OperationID: "return-overdue"}); err != nil {
		t.Fatalf("return overdue: %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Fines) != 2 {
		t.Fatalf("overdue return duplicated a fine: %+v", view.Fines)
	}
}

func loan1ID(id string) string { return id }

func TestLibraryVisitorsPassIDGuardianAuthorizationAndBlocklist(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.PreRegisterVisitor(ctx, testTenant, testBranch, "lib-1", VisitorInput{
		OperationID: "vis-bad", VisitorName: "Ali", HostName: "Ms Khan", Purpose: "Pickup", StudentID: "s-1", GuardianID: "g-1",
	}); !isRule(err, "guardian_authorization_required") {
		t.Fatalf("student visitor without guardian authorization = %v", err)
	}
	visitorInput := VisitorInput{
		OperationID: "vis-1", VisitorName: "Ali Raza", VisitorContact: "0300-1111", HostName: "Ms Khan",
		Purpose: "Parent meeting", StudentID: "s-1", GuardianID: "g-1", GuardianAuthorized: true,
	}
	visit, err := svc.PreRegisterVisitor(ctx, testTenant, testBranch, "lib-1", visitorInput)
	if err != nil || visit.Status != VisitPreRegistered || len(visit.PassCode) != 8 {
		t.Fatalf("pre-register = %+v err=%v", visit, err)
	}
	replayed, err := svc.PreRegisterVisitor(ctx, testTenant, testBranch, "lib-1", visitorInput)
	if err != nil || replayed.ID != visit.ID || replayed.PassCode != visit.PassCode {
		t.Fatalf("pre-register replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.CheckInVisitor(ctx, testTenant, testBranch, "gate-1", visit.ID, CheckInInput{
		OperationID: "in-wrong", PassCode: "BADCODE1", IDChecked: true,
	}); !isRule(err, "invalid_pass_code") {
		t.Fatalf("wrong pass = %v", err)
	}
	if _, err := svc.CheckInVisitor(ctx, testTenant, testBranch, "gate-1", visit.ID, CheckInInput{
		OperationID: "in-noid", PassCode: visit.PassCode, IDChecked: false,
	}); !isRule(err, "id_check_required") {
		t.Fatalf("missing ID check = %v", err)
	}
	checkInInput := CheckInInput{OperationID: "in-1", PassCode: strings.ToLower(visit.PassCode), IDChecked: true}
	checkedIn, err := svc.CheckInVisitor(ctx, testTenant, testBranch, "gate-1", visit.ID, checkInInput)
	if err != nil || checkedIn.Status != VisitCheckedIn || checkedIn.CheckedInAt == "" || !checkedIn.IDChecked {
		t.Fatalf("check-in = %+v err=%v", checkedIn, err)
	}
	replayedIn, err := svc.CheckInVisitor(ctx, testTenant, testBranch, "gate-1", visit.ID, checkInInput)
	if err != nil || replayedIn.CheckedInAt != checkedIn.CheckedInAt {
		t.Fatalf("check-in replay = %+v err=%v", replayedIn, err)
	}
	if _, err := svc.CheckInVisitor(ctx, testTenant, testBranch, "gate-1", visit.ID, CheckInInput{
		OperationID: "in-2", PassCode: visit.PassCode, IDChecked: true,
	}); !isRule(err, "visit_already_checked_in") {
		t.Fatalf("second check-in = %v", err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	if len(view.HostNotices) != 1 || view.HostNotices[0].VisitID != visit.ID {
		t.Fatalf("host notices = %+v", view.HostNotices)
	}
	checkOut, err := svc.CheckOutVisitor(ctx, testTenant, testBranch, "gate-1", visit.ID, ActionInput{OperationID: "out-1"})
	if err != nil || checkOut.Status != VisitCheckedOut || checkOut.CheckedOutAt == "" {
		t.Fatalf("check-out = %+v err=%v", checkOut, err)
	}
	if _, err := svc.CheckOutVisitor(ctx, testTenant, testBranch, "gate-1", visit.ID, ActionInput{OperationID: "out-2"}); !isRule(err, "visit_not_checked_in") {
		t.Fatalf("second check-out = %v", err)
	}
	if _, err := svc.CheckOutVisitor(ctx, testTenant, testBranch, "gate-1", "missing", ActionInput{OperationID: "out-3"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing check-out = %v", err)
	}

	// Blocklist refuses check-in and duplicate blocklist entries stay single.
	entry, err := svc.AddBlocklistEntry(ctx, testTenant, testBranch, "lib-1", BlocklistInput{
		OperationID: "block-1", Name: "Blocked Person", Reason: "Previous incident",
	})
	if err != nil || entry.ID == "" {
		t.Fatalf("blocklist = %+v err=%v", entry, err)
	}
	if again, err := svc.AddBlocklistEntry(ctx, testTenant, testBranch, "lib-1", BlocklistInput{
		OperationID: "block-2", Name: "blocked person", Reason: "Duplicate",
	}); err != nil || again.ID != entry.ID {
		t.Fatalf("blocklist duplicate = %+v err=%v", again, err)
	}
	blocked, err := svc.PreRegisterVisitor(ctx, testTenant, testBranch, "lib-1", VisitorInput{
		OperationID: "vis-blocked", VisitorName: "Blocked Person", HostName: "Ms Khan", Purpose: "Meeting",
	})
	if err != nil {
		t.Fatalf("pre-register blocked name: %v", err)
	}
	if _, err := svc.CheckInVisitor(ctx, testTenant, testBranch, "gate-1", blocked.ID, CheckInInput{
		OperationID: "in-blocked", PassCode: blocked.PassCode, IDChecked: true,
	}); !isRule(err, "visitor_blocked") {
		t.Fatalf("blocked check-in = %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Blocklist) != 1 || len(view.Visits) != 2 {
		t.Fatalf("visitor view = blocklist %d visits %d", len(view.Blocklist), len(view.Visits))
	}
}

func TestLibraryHTTPPermissionsSectionStrippingScopeAndConflicts(t *testing.T) {
	_, svc, _ := newService()
	librarian := principal(testTenant, "lib-1", []string{testBranch},
		ActionRead, ActionWrite, ActionVisitors, ActionVisitEdit)
	lh := handlerFor(librarian, svc)
	code, body := call(t, lh, http.MethodPost, "/v1/library/books", map[string]any{
		"branchId": testBranch, "operationId": "http-book", "title": "Maths 9", "author": "Board",
		"qrCode": "HTTP-QR-1", "totalCopies": 1,
	})
	if code != http.StatusCreated {
		t.Fatalf("add book status = %d body=%v", code, body)
	}
	bookID := asMap(t, body)["id"].(string)
	code, body = call(t, lh, http.MethodPost, "/v1/library/issues", map[string]any{
		"branchId": testBranch, "operationId": "http-issue", "bookId": bookID, "studentId": "s-1", "guardianId": "g-1",
	})
	if code != http.StatusCreated {
		t.Fatalf("issue status = %d body=%v", code, body)
	}
	if code, _ := call(t, lh, http.MethodPost, "/v1/library/visitors", map[string]any{
		"branchId": testBranch, "operationId": "http-vis", "visitorName": "Sara", "hostName": "Ms Khan", "purpose": "Meeting",
	}); code != http.StatusCreated {
		t.Fatalf("visitor status = %d", code)
	}
	code, body = call(t, lh, http.MethodGet, "/v1/library?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("overview status = %d", code)
	}
	full := asMap(t, body)
	if len(full["books"].([]any)) != 1 || len(full["loans"].([]any)) != 1 || len(full["visits"].([]any)) != 1 {
		t.Fatalf("full overview = %v", full)
	}

	// A visitor-only principal sees visitors and no library sections.
	gate := principal(testTenant, "gate-1", []string{testBranch}, ActionVisitors, ActionVisitEdit)
	gh := handlerFor(gate, svc)
	code, body = call(t, gh, http.MethodGet, "/v1/library?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("gate overview status = %d", code)
	}
	gateView := asMap(t, body)
	if len(gateView["visits"].([]any)) != 1 || len(gateView["books"].([]any)) != 0 || len(gateView["loans"].([]any)) != 0 {
		t.Fatalf("gate overview leaked library data: %v", gateView)
	}
	if code, _ := call(t, gh, http.MethodPost, "/v1/library/books", map[string]any{
		"branchId": testBranch, "operationId": "gate-book", "title": "Nope", "qrCode": "G-1", "totalCopies": 1,
	}); code != http.StatusForbidden {
		t.Fatalf("gate add book status = %d", code)
	}
	if code, _ := call(t, gh, http.MethodPost, "/v1/library/visitors", map[string]any{
		"branchId": testBranch, "operationId": "gate-vis", "visitorName": "Visitor Two", "hostName": "Ms Khan", "purpose": "Meeting",
	}); code != http.StatusCreated {
		t.Fatalf("gate pre-register status = %d", code)
	}

	// A library-only principal sees library sections and no visitor data.
	reader := principal(testTenant, "aud-1", []string{testBranch}, ActionRead)
	rh := handlerFor(reader, svc)
	code, body = call(t, rh, http.MethodGet, "/v1/library?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("reader overview status = %d", code)
	}
	readerView := asMap(t, body)
	if len(readerView["books"].([]any)) != 1 || len(readerView["visits"].([]any)) != 0 || len(readerView["blocklist"].([]any)) != 0 {
		t.Fatalf("reader overview leaked visitor data: %v", readerView)
	}
	if code, _ := call(t, rh, http.MethodPost, "/v1/library/books", map[string]any{
		"branchId": testBranch, "operationId": "aud-book", "title": "Nope", "qrCode": "A-1", "totalCopies": 1,
	}); code != http.StatusForbidden {
		t.Fatalf("auditor add book status = %d", code)
	}
	if code, _ := call(t, rh, http.MethodPost, "/v1/library/overdue-check", map[string]any{
		"branchId": testBranch, "operationId": "aud-overdue",
	}); code != http.StatusForbidden {
		t.Fatalf("auditor overdue status = %d", code)
	}

	// Branch mismatch, platform token, unknown field and operation conflict.
	other := principal(testTenant, "lib-2", []string{otherBranch}, ActionRead, ActionWrite, ActionVisitors, ActionVisitEdit)
	oh := handlerFor(other, svc)
	if code, _ := call(t, oh, http.MethodGet, "/v1/library?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status = %d", code)
	}
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}
	ph := handlerFor(platform, svc)
	if code, _ := call(t, ph, http.MethodGet, "/v1/library?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status = %d", code)
	}
	if code, _ := call(t, lh, http.MethodPost, "/v1/library/books", map[string]any{
		"branchId": testBranch, "operationId": "http-book-2", "title": "Bad", "qrCode": "Q-2", "totalCopies": 1, "extra": true,
	}); code != http.StatusBadRequest {
		t.Fatalf("unknown field status = %d", code)
	}
	if code, _ := call(t, lh, http.MethodPost, "/v1/library/issues", map[string]any{
		"branchId": testBranch, "operationId": "http-issue", "bookId": bookID, "studentId": "s-2", "guardianId": "g-2",
	}); code != http.StatusConflict {
		t.Fatalf("operation conflict status = %d", code)
	}
	if code, _ := call(t, lh, http.MethodPost, "/v1/library/policy", map[string]any{
		"branchId": testBranch, "operationId": "http-policy", "loanDays": 10, "graceDays": 0,
		"finePerDayPaisa": 0, "maxFinePaisa": 0,
	}); code != http.StatusOK {
		t.Fatalf("policy status = %d", code)
	}
	if code, _ := call(t, lh, http.MethodPost, "/v1/library/policy", map[string]any{
		"branchId": testBranch, "operationId": "http-policy", "loanDays": 11, "graceDays": 0,
		"finePerDayPaisa": 0, "maxFinePaisa": 0,
	}); code != http.StatusConflict {
		t.Fatalf("policy operation conflict status = %d", code)
	}
}

func TestLibraryMemoryOptimisticConflict(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.AddBook(ctx, testTenant, testBranch, "lib-1", BookInput{
		OperationID: "c-book", Title: "Conflict Book", QRCode: "C-1", TotalCopies: 1,
	}); err != nil {
		t.Fatalf("book: %v", err)
	}
	state, err := store.Load(ctx, testTenant, testBranch)
	if err != nil || state.Version != 1 {
		t.Fatalf("state = %+v err=%v", state, err)
	}
	if _, err := store.Save(ctx, testTenant, testBranch, "lib-1", 0, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := store.Load(ctx, testTenant, otherBranch)
	if err != nil || len(other.Books) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch state = %+v err=%v", other, err)
	}
}
