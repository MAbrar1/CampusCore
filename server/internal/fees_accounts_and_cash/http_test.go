package fees_accounts_and_cash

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

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func handlerFor(t *testing.T, p *httpx.Principal) http.Handler {
	t.Helper()
	store := NewMemoryStore()
	store.SetDues(testTenant, testBranch, fixtureDues())
	srv, err := NewServer(store, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	srv.Service.Now = fixtureNow
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func manager(cashierID string) *httpx.Principal {
	return &httpx.Principal{
		Subject:     cashierID,
		TenantID:    testTenant,
		Branches:    []string{testBranch},
		Permissions: []string{ActionRead, ActionManage},
	}
}

func reader() *httpx.Principal {
	return &httpx.Principal{
		Subject:     "auditor-1",
		TenantID:    testTenant,
		Branches:    []string{testBranch},
		Permissions: []string{ActionRead},
	}
}

func serve(handler http.Handler, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func TestOverviewPermissionAndBranchChecks(t *testing.T) {
	readerHandler := handlerFor(t, reader())
	rec := serve(readerHandler, http.MethodGet, "/v1/fees/defaulters?branchId="+testBranch+"&asOf=2027-05-12", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("reader status %d: %s", rec.Code, rec.Body.String())
	}
	var view OverviewView
	if err := json.Unmarshal(rec.Body.Bytes(), &view); err != nil {
		t.Fatal(err)
	}
	if len(view.Families) != 2 {
		t.Fatalf("families = %+v", view.Families)
	}

	noPermission := &httpx.Principal{Subject: "teacher-1", TenantID: testTenant, Branches: []string{testBranch}}
	rec = serve(handlerFor(t, noPermission), http.MethodGet, "/v1/fees/defaulters?branchId="+testBranch, "")
	if rec.Code != http.StatusForbidden {
		t.Fatalf("no permission status %d: %s", rec.Code, rec.Body.String())
	}

	platform := &httpx.Principal{Subject: "operator-1", Platform: true, Permissions: []string{"*"}}
	rec = serve(handlerFor(t, platform), http.MethodGet, "/v1/fees/defaulters?branchId="+testBranch, "")
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "tenant_scope") {
		t.Fatalf("platform status %d: %s", rec.Code, rec.Body.String())
	}

	wrongBranch := manager("cashier-1")
	wrongBranch.Branches = []string{"branch-2"}
	rec = serve(handlerFor(t, wrongBranch), http.MethodGet, "/v1/fees/defaulters?branchId="+testBranch, "")
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "branch_scope") {
		t.Fatalf("wrong branch status %d: %s", rec.Code, rec.Body.String())
	}

	rec = serve(readerHandler, http.MethodGet, "/v1/fees/defaulters", "")
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("missing branch status %d: %s", rec.Code, rec.Body.String())
	}

	otherTenant := reader()
	otherTenant.TenantID = "tenant-2"
	rec = serve(handlerFor(t, otherTenant), http.MethodGet, "/v1/fees/defaulters?branchId="+testBranch, "")
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"families":[]`) {
		t.Fatalf("other tenant status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestRecordStageRouteReplayToneAndPermission(t *testing.T) {
	handler := handlerFor(t, manager("cashier-1"))
	body := `{"branchId":"branch-1","operationId":"http-reminder-1","studentId":"student-1","stage":"reminder"}`
	rec := serve(handler, http.MethodPost, "/v1/fees/defaulters/stages", body)
	if rec.Code != http.StatusCreated {
		t.Fatalf("created status %d: %s", rec.Code, rec.Body.String())
	}
	var result StageCommandResult
	if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	if result.Replayed || result.Event.Stage != StageReminder || result.Event.Message == "" {
		t.Fatalf("result = %+v", result)
	}
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/stages", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("replay status %d: %s", rec.Code, rec.Body.String())
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	if !result.Replayed {
		t.Fatalf("expected replayed result: %+v", result)
	}

	badTone := `{"branchId":"branch-1","operationId":"http-bad","studentId":"student-1","stage":"call","message":"Pay or we will shame you."}`
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/stages", badTone)
	if rec.Code != http.StatusBadRequest || !strings.Contains(rec.Body.String(), "unsafe_tone") {
		t.Fatalf("unsafe tone status %d: %s", rec.Code, rec.Body.String())
	}

	skipped := `{"branchId":"branch-1","operationId":"http-skip","studentId":"student-2","stage":"meeting"}`
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/stages", skipped)
	if rec.Code != http.StatusConflict || !strings.Contains(rec.Body.String(), "stage_skipped") {
		t.Fatalf("skipped status %d: %s", rec.Code, rec.Body.String())
	}

	rec = serve(handlerFor(t, reader()), http.MethodPost, "/v1/fees/defaulters/stages", body)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("read-only write status %d: %s", rec.Code, rec.Body.String())
	}
}

func TestPromiseRoutesCreateDecideAndRefuse(t *testing.T) {
	handler := handlerFor(t, manager("cashier-1"))
	create := `{"branchId":"branch-1","operationId":"http-promise-1","studentId":"student-1","amountMinor":60000,"currency":"PKR","promisedOn":"2027-05-20","note":"Two instalments"}`
	rec := serve(handler, http.MethodPost, "/v1/fees/defaulters/promises", create)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create status %d: %s", rec.Code, rec.Body.String())
	}
	var created PromiseCommandResult
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}
	if created.Promise.PromiseID == "" || created.Promise.State != PromiseOpen {
		t.Fatalf("created = %+v", created)
	}

	tooMuch := `{"branchId":"branch-1","operationId":"http-promise-2","studentId":"student-2","amountMinor":999999,"currency":"PKR","promisedOn":"2027-05-20"}`
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/promises", tooMuch)
	if rec.Code != http.StatusBadRequest || !strings.Contains(rec.Body.String(), "invalid_amount") {
		t.Fatalf("over balance status %d: %s", rec.Code, rec.Body.String())
	}

	keepBody := `{"branchId":"branch-1","operationId":"http-kept","decision":"kept","note":"Paid"}`
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/promises/"+created.Promise.PromiseID+"/decisions", keepBody)
	if rec.Code != http.StatusOK {
		t.Fatalf("kept status %d: %s", rec.Code, rec.Body.String())
	}
	var kept PromiseCommandResult
	if err := json.Unmarshal(rec.Body.Bytes(), &kept); err != nil {
		t.Fatal(err)
	}
	if kept.Promise.State != PromiseKept {
		t.Fatalf("kept = %+v", kept)
	}

	brokenNoNote := `{"branchId":"branch-1","operationId":"http-broken","decision":"broken"}`
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/promises/"+created.Promise.PromiseID+"/decisions", brokenNoNote)
	if rec.Code != http.StatusBadRequest || !strings.Contains(rec.Body.String(), "invalid_request") {
		t.Fatalf("broken without note status %d: %s", rec.Code, rec.Body.String())
	}

	second := `{"branchId":"branch-1","operationId":"http-broken-2","decision":"broken","note":"Missed date"}`
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/promises/"+created.Promise.PromiseID+"/decisions", second)
	if rec.Code != http.StatusConflict || !strings.Contains(rec.Body.String(), "promise_already_decided") {
		t.Fatalf("second decision status %d: %s", rec.Code, rec.Body.String())
	}

	unknown := `{"branchId":"branch-1","operationId":"http-missing","decision":"cancelled"}`
	rec = serve(handler, http.MethodPost, "/v1/fees/defaulters/promises/no-such-promise/decisions", unknown)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("unknown promise status %d: %s", rec.Code, rec.Body.String())
	}

	rec = serve(handlerFor(t, reader()), http.MethodPost, "/v1/fees/defaulters/promises", create)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("read-only promise status %d: %s", rec.Code, rec.Body.String())
	}
}
