package students

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"campuscore/server/internal/httpx"
)

type fixedStudentAuth struct{ p *httpx.Principal }

func (a fixedStudentAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func studentPrincipal(subject string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{
		Subject: subject, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: permissions,
	}
}

func studentHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	srv, err := NewServer(store, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedStudentAuth{p}, 1<<20)
}

func sendStudent(t *testing.T, h http.Handler, method, path, body string) (int, map[string]any) {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = bytes.NewBufferString(body)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func TestStudentRoutesCreateReadReviewAndConflict(t *testing.T) {
	store := NewMemoryStore()
	registrar := studentPrincipal("registrar-1", ActionRead, ActionWrite)
	principal := studentPrincipal("principal-1", ActionRead, ActionWrite)
	reader := studentPrincipal("teacher-1", ActionRead)

	code, created := sendStudent(t, studentHandler(t, registrar, store), http.MethodPost, "/v1/students", `{
		"branchId":"branch-1","admissionNumber":"adm-1","legalName":"Legal Learner",
		"callName":"Call Learner","urduName":"اردو نام","academicYear":"2026-2027",
		"classLabel":"Grade 5","sectionLabel":"A","rollNumber":"12",
		"guardians":[{"displayName":"Guardian One","phoneE164":"+923001234567","relationship":"mother",
		  "isPrimary":true,"rights":{"fees":true,"results":true,"pickup":true,"emergencyCall":true,
		  "custody":true,"medical":true,"consent":true}}]
	}`)
	if code != http.StatusCreated || created["id"] == "" || created["legalName"] != "Legal Learner" {
		t.Fatalf("create status %d: %v", code, created)
	}
	studentID, _ := created["id"].(string)

	code, got := sendStudent(t, studentHandler(t, reader, store), http.MethodGet,
		"/v1/students/"+studentID+"?branchId=branch-1", "")
	if code != http.StatusOK || got["urduName"] != "اردو نام" || got["callName"] != "Call Learner" {
		t.Fatalf("get status %d: %v", code, got)
	}

	code, added := sendStudent(t, studentHandler(t, registrar, store), http.MethodPost,
		"/v1/students/"+studentID+"/guardians", `{
		"branchId":"branch-1","displayName":"Guardian Two","phoneE164":"+923009876543",
		"relationship":"father","rights":{"results":true,"emergencyCall":true}
	}`)
	if code != http.StatusCreated || added["displayName"] != "Guardian Two" {
		t.Fatalf("guardian status %d: %v", code, added)
	}

	// A change is a request, not a write to the student.
	code, change := sendStudent(t, studentHandler(t, registrar, store), http.MethodPost,
		"/v1/students/"+studentID+"/identity-changes",
		`{"branchId":"branch-1","baseRevision":1,"callName":"Preferred","reason":"preferred name"}`)
	if code != http.StatusCreated || change["state"] != StatePending {
		t.Fatalf("request status %d: %v", code, change)
	}
	reviewID, _ := change["id"].(string)

	// An empty reason is refused.
	code, _ = sendStudent(t, studentHandler(t, registrar, store), http.MethodPost,
		"/v1/students/"+studentID+"/identity-changes",
		`{"branchId":"branch-1","baseRevision":1,"callName":"Other","reason":" "}`)
	if code != http.StatusBadRequest {
		t.Fatalf("missing reason status %d", code)
	}

	// A second device on the same revision gets a conflict, not a merge.
	code, conflict := sendStudent(t, studentHandler(t, registrar, store), http.MethodPost,
		"/v1/students/"+studentID+"/identity-changes",
		`{"branchId":"branch-1","baseRevision":1,"legalName":"Other Legal","reason":"device two"}`)
	if code != http.StatusConflict || conflict["code"] != "identity_conflict" {
		t.Fatalf("conflict status %d: %v", code, conflict)
	}
	if conflict["pendingRequestId"] != reviewID {
		t.Fatalf("pendingRequestId = %v, want %s", conflict["pendingRequestId"], reviewID)
	}

	// A review cannot be decided through another student's path.
	code, wrongStudent := sendStudent(t, studentHandler(t, principal, store), http.MethodPost,
		"/v1/students/student-other/identity-changes/decision",
		`{"branchId":"branch-1","reviewId":"`+reviewID+`","approve":true}`)
	if code != http.StatusNotFound || wrongStudent["code"] != "not_found" {
		t.Fatalf("wrong student status %d: %v", code, wrongStudent)
	}

	// The requester cannot decide their own request.
	code, self := sendStudent(t, studentHandler(t, registrar, store), http.MethodPost,
		"/v1/students/"+studentID+"/identity-changes/decision",
		`{"branchId":"branch-1","reviewId":"`+reviewID+`","approve":true}`)
	if code != http.StatusForbidden || self["code"] != "self_review" {
		t.Fatalf("self review status %d: %v", code, self)
	}

	code, decided := sendStudent(t, studentHandler(t, principal, store), http.MethodPost,
		"/v1/students/"+studentID+"/identity-changes/decision",
		`{"branchId":"branch-1","reviewId":"`+reviewID+`","approve":true}`)
	if code != http.StatusOK || decided["state"] != StateApproved {
		t.Fatalf("decision status %d: %v", code, decided)
	}

	code, after := sendStudent(t, studentHandler(t, reader, store), http.MethodGet,
		"/v1/students/"+studentID+"?branchId=branch-1", "")
	if code != http.StatusOK || after["callName"] != "Preferred" || after["legalName"] != "Legal Learner" {
		t.Fatalf("after approval status %d: %v", code, after)
	}
	if revision, _ := after["profileRevision"].(float64); revision != 2 {
		t.Fatalf("revision = %v, want 2", after["profileRevision"])
	}

	code, reviews := sendStudent(t, studentHandler(t, reader, store), http.MethodGet,
		"/v1/students/"+studentID+"/identity-changes?branchId=branch-1", "")
	if code != http.StatusOK {
		t.Fatalf("reviews status %d: %v", code, reviews)
	}
	items, _ := reviews["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("reviews = %v", reviews)
	}

	code, list := sendStudent(t, studentHandler(t, reader, store), http.MethodGet,
		"/v1/students?branchId=branch-1&query=Legal", "")
	if code != http.StatusOK {
		t.Fatalf("list status %d: %v", code, list)
	}
	listed, _ := list["items"].([]any)
	if len(listed) != 1 {
		t.Fatalf("list = %v", list)
	}
}

func TestStudentRoutesIsolateOtherTenant(t *testing.T) {
	store := NewMemoryStore()
	tenantA := studentPrincipal("registrar-1", ActionRead, ActionWrite)
	tenantB := &httpx.Principal{
		Subject: "registrar-2", TenantID: "tenant-2", Branches: []string{testBranch},
		Permissions: []string{ActionRead, ActionWrite},
	}

	code, created := sendStudent(t, studentHandler(t, tenantA, store), http.MethodPost, "/v1/students", `{
		"branchId":"branch-1","admissionNumber":"adm-tenant-a","legalName":"Tenant A Learner",
		"callName":"Tenant A","academicYear":"2026-2027","classLabel":"Grade 5",
		"sectionLabel":"A","rollNumber":"12"
	}`)
	if code != http.StatusCreated {
		t.Fatalf("create status %d: %v", code, created)
	}
	studentID, _ := created["id"].(string)
	if studentID == "" {
		t.Fatalf("create returned no student id: %v", created)
	}

	code, got := sendStudent(t, studentHandler(t, tenantB, store), http.MethodGet,
		"/v1/students/"+studentID+"?branchId="+testBranch, "")
	if code != http.StatusNotFound || got["code"] != "not_found" {
		t.Fatalf("other tenant get status %d: %v", code, got)
	}
	if got["legalName"] == "Tenant A Learner" {
		t.Fatalf("other tenant response leaked the student: %v", got)
	}

	code, list := sendStudent(t, studentHandler(t, tenantB, store), http.MethodGet,
		"/v1/students?branchId="+testBranch, "")
	if code != http.StatusOK {
		t.Fatalf("other tenant list status %d: %v", code, list)
	}
	if items, ok := list["items"].([]any); !ok || len(items) != 0 {
		t.Fatalf("other tenant list leaked students: %v", list)
	}
}

func TestStudentRoutesRefuseMissingPermissionAndPlatformToken(t *testing.T) {
	store := NewMemoryStore()
	noPerm := studentPrincipal("nobody")
	code, _ := sendStudent(t, studentHandler(t, noPerm, store), http.MethodGet,
		"/v1/students?branchId=branch-1", "")
	if code != http.StatusForbidden {
		t.Fatalf("missing permission status %d", code)
	}

	platform := &httpx.Principal{
		Subject: "operator", Platform: true, Permissions: []string{"*"},
	}
	code, _ = sendStudent(t, studentHandler(t, platform, store), http.MethodGet,
		"/v1/students?branchId=branch-1", "")
	if code != http.StatusForbidden {
		t.Fatalf("platform token status %d", code)
	}

	// A token for another branch cannot read this branch.
	other := &httpx.Principal{
		Subject: "registrar-1", TenantID: testTenant, Branches: []string{"branch-2"},
		Permissions: []string{ActionRead},
	}
	code, _ = sendStudent(t, studentHandler(t, other, store), http.MethodGet,
		"/v1/students?branchId=branch-1", "")
	if code != http.StatusForbidden {
		t.Fatalf("other branch status %d", code)
	}
}
