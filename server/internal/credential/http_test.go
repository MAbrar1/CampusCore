package credential

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"campuscore/server/internal/httpx"
)

func randRead(b []byte) (int, error) { return rand.Read(b) }

func ed25519Generate() (ed25519.PublicKey, ed25519.PrivateKey, error) {
	return ed25519.GenerateKey(rand.Reader)
}

type credentialFakeAuth struct{ principal *httpx.Principal }

func (f credentialFakeAuth) Authenticate(*http.Request) (*httpx.Principal, error) {
	if f.principal == nil {
		return nil, nil
	}
	copy := *f.principal
	return &copy, nil
}

func credentialHandler(t *testing.T, svc *Service, tenant string, branches, permissions []string) http.Handler {
	t.Helper()
	srv, err := NewServer(svc, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	auth := credentialFakeAuth{principal: &httpx.Principal{
		Subject: "registrar-1", TenantID: tenant, Branches: branches, Permissions: permissions,
	}}
	return httpx.Chain(mux, slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)), auth, 1<<20)
}

func TestCredentialHTTPIssueReissueRevokeFlow(t *testing.T) {
	svc, _, fixed := testService(t)
	tenant := "tenant-1"
	handler := credentialHandler(t, svc, tenant, []string{"branch-1"}, []string{ActionWrite, ActionRead})

	body, _ := json.Marshal(map[string]any{
		"branchId": "branch-1", "subjectKind": "student", "subjectId": "student-1",
		"validForSeconds": 3600, "reason": "new admission",
	})
	req := httptest.NewRequest(http.MethodPost, "/v1/credentials/issue", bytes.NewReader(body))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("issue status %d: %s", rec.Code, rec.Body.String())
	}
	var issued IssueResult
	if err := json.Unmarshal(rec.Body.Bytes(), &issued); err != nil {
		t.Fatal(err)
	}
	if issued.Token == "" || issued.CredRef == "" || issued.State != StateIssued {
		t.Fatalf("issued = %+v", issued)
	}
	if _, err := Open(issued.Token, svc.Keys, tenant, "gate", fixed, nil); err != nil {
		t.Fatalf("open via http token: %v", err)
	}

	// A refusal for another branch keeps the server scope check in front.
	badBody, _ := json.Marshal(map[string]any{
		"branchId": "branch-2", "subjectKind": "student", "subjectId": "student-1",
		"validForSeconds": 3600,
	})
	req = httptest.NewRequest(http.MethodPost, "/v1/credentials/issue", bytes.NewReader(badBody))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("wrong branch status %d: %s", rec.Code, rec.Body.String())
	}

	// A principal without credentials.write is refused.
	denied := credentialHandler(t, svc, tenant, []string{"branch-1"}, []string{"credentials.read"})
	req = httptest.NewRequest(http.MethodPost, "/v1/credentials/issue", bytes.NewReader(body))
	rec = httptest.NewRecorder()
	denied.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("denied status %d: %s", rec.Code, rec.Body.String())
	}

	reissueBody, _ := json.Marshal(map[string]any{
		"branchId": "branch-1", "validForSeconds": 7200, "reason": "replacement card",
	})
	req = httptest.NewRequest(http.MethodPost, "/v1/credentials/"+issued.CredRef+"/reissue", bytes.NewReader(reissueBody))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("reissue status %d: %s", rec.Code, rec.Body.String())
	}
	var reissued IssueResult
	if err := json.Unmarshal(rec.Body.Bytes(), &reissued); err != nil {
		t.Fatal(err)
	}
	if reissued.Version != 2 || reissued.CredRef == issued.CredRef {
		t.Fatalf("reissued = %+v", reissued)
	}

	req = httptest.NewRequest(http.MethodGet, "/v1/credentials/"+issued.CredRef+"?branchId=branch-1", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("get status %d: %s", rec.Code, rec.Body.String())
	}
	var view CredentialView
	if err := json.Unmarshal(rec.Body.Bytes(), &view); err != nil {
		t.Fatal(err)
	}
	if view.State != StateReplaced || len(view.History) != 2 {
		t.Fatalf("view = %+v", view)
	}

	revokeBody, _ := json.Marshal(map[string]any{"branchId": "branch-1", "reason": "lost card"})
	req = httptest.NewRequest(http.MethodPost, "/v1/credentials/"+reissued.CredRef+"/revoke", bytes.NewReader(revokeBody))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("revoke status %d: %s", rec.Code, rec.Body.String())
	}

	// The gate permission alone can read the versioned revocation list.
	gateHandler := credentialHandler(t, svc, tenant, []string{"branch-1"}, []string{"gate.scan"})
	req = httptest.NewRequest(http.MethodGet, "/v1/credentials/revocations?branchId=branch-1&sinceVersion=0", nil)
	rec = httptest.NewRecorder()
	gateHandler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("revocations status %d: %s", rec.Code, rec.Body.String())
	}
	var list RevocationList
	if err := json.Unmarshal(rec.Body.Bytes(), &list); err != nil {
		t.Fatal(err)
	}
	if list.Version == 0 || len(list.RevokedRefs) != 2 {
		t.Fatalf("revocation list = %+v", list)
	}
}

func TestCredentialHTTPValidation(t *testing.T) {
	svc, _, _ := testService(t)
	handler := credentialHandler(t, svc, "tenant-1", []string{"branch-1"}, []string{ActionWrite, ActionRead})
	body, _ := json.Marshal(map[string]any{
		"branchId": "branch-1", "subjectKind": "student", "subjectId": "student-1",
		"validForSeconds": 3600, "unknown": true,
	})
	req := httptest.NewRequest(http.MethodPost, "/v1/credentials/issue", bytes.NewReader(body))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("unknown field status %d: %s", rec.Code, rec.Body.String())
	}
	req = httptest.NewRequest(http.MethodGet, "/v1/credentials/revocations?branchId=branch-1&sinceVersion=-1", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad sinceVersion status %d: %s", rec.Code, rec.Body.String())
	}
	emptyReq := httptest.NewRequest(http.MethodGet, "/v1/credentials/cred-missing?branchId=branch-1", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, emptyReq)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("missing credential status %d: %s", rec.Code, rec.Body.String())
	}
}
