package desktop_workspace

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
	store.Counts = Counts{Students: 2, LedgerEntries: 1}
	srv := NewServer(store, slog.New(slog.NewTextHandler(io.Discard, nil)))
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func manager() *httpx.Principal {
	return &httpx.Principal{
		Subject: unitActor, TenantID: unitTenant, Branches: []string{unitBranch},
		Roles: []string{"accountant"}, Permissions: []string{ActionRead, ActionManage},
	}
}

func reader() *httpx.Principal {
	return &httpx.Principal{
		Subject: "auditor-1", TenantID: unitTenant, Branches: []string{unitBranch},
		Permissions: []string{ActionRead},
	}
}

func serve(handler http.Handler, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func TestHTTPStartResumeAndProgress(t *testing.T) {
	h := handlerFor(t, manager())
	body := `{"branchId":"` + unitBranch + `","deviceId":"` + unitDevice + `"}`
	rec := serve(h, http.MethodPost, "/v1/workspace/sign-in", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("start status %d: %s", rec.Code, rec.Body.String())
	}
	var started startSignInResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &started); err != nil {
		t.Fatal(err)
	}
	if started.Resumed || started.Session.RoleKey != "finance" || started.Session.Status != SignInActive {
		t.Fatalf("started = %+v", started)
	}
	rec = serve(h, http.MethodPost, "/v1/workspace/sign-in", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("resume status %d", rec.Code)
	}
	var resumed startSignInResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &resumed)
	if !resumed.Resumed || resumed.Session.ID != started.Session.ID {
		t.Fatalf("resumed = %+v", resumed)
	}
	rec = serve(h, http.MethodGet, "/v1/workspace/sign-in?branchId="+unitBranch+"&deviceId="+unitDevice, "")
	if rec.Code != http.StatusOK {
		t.Fatalf("get status %d: %s", rec.Code, rec.Body.String())
	}
	progress := `{"branchId":"` + unitBranch + `","deviceId":"` + unitDevice + `","stageIndex":1,"bytesDone":` +
		`100,"cursor":16,"status":"active","revision":1}`
	rec = serve(h, http.MethodPost, "/v1/workspace/sign-in/progress", progress)
	if rec.Code != http.StatusOK {
		t.Fatalf("progress status %d: %s", rec.Code, rec.Body.String())
	}
	var advanced startSignInResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &advanced)
	if advanced.Resumed || advanced.Session.StageIndex != 1 || advanced.Session.Revision != 2 {
		t.Fatalf("advanced = %+v", advanced)
	}
}

func TestHTTPPermissionsBranchAndDenials(t *testing.T) {
	readBody := `{"branchId":"` + unitBranch + `","deviceId":"` + unitDevice + `"}`
	if rec := serve(handlerFor(t, reader()), http.MethodPost, "/v1/workspace/sign-in", readBody); rec.Code != http.StatusForbidden {
		t.Fatalf("read-only write status = %d", rec.Code)
	}
	read := serve(handlerFor(t, reader()), http.MethodGet, "/v1/workspace/relocations?branchId="+unitBranch, "")
	if read.Code != http.StatusOK {
		t.Fatalf("read-only list status = %d: %s", read.Code, read.Body.String())
	}
	otherBranch := &httpx.Principal{
		Subject: "other", TenantID: unitTenant, Branches: []string{"44444444-4444-4444-8444-444444444444"},
		Permissions: []string{ActionRead, ActionManage},
	}
	if rec := serve(handlerFor(t, otherBranch), http.MethodGet, "/v1/workspace/sign-in?branchId="+unitBranch+"&deviceId="+unitDevice, ""); rec.Code != http.StatusForbidden {
		t.Fatalf("other branch status = %d", rec.Code)
	}
	platform := &httpx.Principal{Subject: "op", Platform: true, Permissions: []string{ActionRead, ActionManage}}
	if rec := serve(handlerFor(t, platform), http.MethodGet, "/v1/workspace/relocations?branchId="+unitBranch, ""); rec.Code != http.StatusForbidden {
		t.Fatalf("platform token status = %d", rec.Code)
	}
	if rec := serve(handlerFor(t, nil), http.MethodGet, "/v1/workspace/relocations?branchId="+unitBranch, ""); rec.Code != http.StatusUnauthorized {
		t.Fatalf("missing token status = %d", rec.Code)
	}
	if rec := serve(handlerFor(t, manager()), http.MethodPost, "/v1/workspace/sign-in", `{"branchId":"`+unitBranch+`","deviceId":"`+unitDevice+`","extra":1}`); rec.Code != http.StatusBadRequest {
		t.Fatalf("unknown field status = %d", rec.Code)
	}
}

func TestHTTPRelocationCreateReplayConflictAndList(t *testing.T) {
	h := handlerFor(t, manager())
	manifest := strings.Repeat("b", 64)
	body := `{"branchId":"` + unitBranch + `","operationId":"reloc-http-1","workspaceId":"ws-1","deviceId":"` +
		unitDevice + `","manifestSha256":"` + manifest + `","state":"switched","note":"verified"}`
	rec := serve(h, http.MethodPost, "/v1/workspace/relocations", body)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create status %d: %s", rec.Code, rec.Body.String())
	}
	var created relocationResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &created)
	if created.Replayed || created.Relocation.WorkspaceID != "ws-1" {
		t.Fatalf("created = %+v", created)
	}
	rec = serve(h, http.MethodPost, "/v1/workspace/relocations", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("replay status %d: %s", rec.Code, rec.Body.String())
	}
	if rec := serve(h, http.MethodPost, "/v1/workspace/relocations", strings.Replace(body, `"verified"`, `"changed"`, 1)); rec.Code != http.StatusConflict {
		t.Fatalf("changed replay status = %d", rec.Code)
	}
	list := serve(h, http.MethodGet, "/v1/workspace/relocations?branchId="+unitBranch, "")
	if list.Code != http.StatusOK {
		t.Fatalf("list status %d: %s", list.Code, list.Body.String())
	}
	var listed relocationListResponse
	_ = json.Unmarshal(list.Body.Bytes(), &listed)
	if len(listed.Relocations) != 1 {
		t.Fatalf("listed = %+v", listed.Relocations)
	}
}
