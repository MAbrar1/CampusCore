package admissions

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

type fixedAdmissionsAuth struct{ p *httpx.Principal }

func (a fixedAdmissionsAuth) Authenticate(*http.Request) (*httpx.Principal, error) {
	return a.p, nil
}

func admissionsPrincipal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{
		Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions,
	}
}

func admissionsHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(store, log)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAdmissionsAuth{p}, 1<<20)
}

func sendAdmissions(t *testing.T, h http.Handler, method, path, body string) (int, map[string]any) {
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

func TestAdmissionsRoutesPermissionsScopeAndFlow(t *testing.T) {
	store := NewMemoryStore()
	store.AddFeePlan(testTenant, testBranch, FeePlan{
		Name: "Tuition", ClassLabel: "Grade 7", AmountMinor: 500000, Frequency: "monthly",
	})
	officer := admissionsPrincipal(testTenant, "officer-1", []string{testBranch}, ActionRead, ActionWrite)
	reader := admissionsPrincipal(testTenant, "teacher-1", []string{testBranch}, ActionRead)
	noPerm := admissionsPrincipal(testTenant, "no-perm", []string{testBranch})
	otherBranch := admissionsPrincipal(testTenant, "officer-2", []string{"branch-other"}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "plat-1", Platform: true, Permissions: []string{"*"}}

	createBody := `{"branchId":"` + testBranch + `","childName":"Route Child","guardianName":"Guardian Route",
		"guardianPhone":"+923001234500","source":"walk_in","classLabel":"Grade 7","operationId":"route-op-1"}`
	if code, _ := sendAdmissions(t, admissionsHandler(t, reader, store), http.MethodPost,
		"/v1/admissions/enquiries", createBody); code != http.StatusForbidden {
		t.Fatalf("read-only create status %d", code)
	}
	if code, _ := sendAdmissions(t, admissionsHandler(t, noPerm, store), http.MethodGet,
		"/v1/admissions/enquiries?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("no permission status %d", code)
	}
	if code, _ := sendAdmissions(t, admissionsHandler(t, platform, store), http.MethodGet,
		"/v1/admissions/enquiries?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("platform token status %d", code)
	}
	if code, _ := sendAdmissions(t, admissionsHandler(t, otherBranch, store), http.MethodGet,
		"/v1/admissions/enquiries?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("other branch status %d", code)
	}

	h := admissionsHandler(t, officer, store)
	code, created := sendAdmissions(t, h, http.MethodPost, "/v1/admissions/enquiries", createBody)
	if code != http.StatusCreated || created["id"] == "" || created["reference"] == "" {
		t.Fatalf("create status %d: %v", code, created)
	}
	enquiryID, _ := created["id"].(string)

	// Replay the same operation id returns the same row.
	code, replay := sendAdmissions(t, h, http.MethodPost, "/v1/admissions/enquiries", createBody)
	if code != http.StatusCreated || replay["id"] != enquiryID {
		t.Fatalf("replay status %d: %v", code, replay)
	}

	// Duplicate phone is refused with 409 and the existing reference.
	code, dup := sendAdmissions(t, h, http.MethodPost, "/v1/admissions/enquiries",
		`{"branchId":"`+testBranch+`","childName":"Second Child","guardianName":"Guardian Route",
		  "guardianPhone":"+923001234500","source":"phone","classLabel":"Grade 7"}`)
	if code != http.StatusConflict || dup["code"] != "duplicate_phone" {
		t.Fatalf("duplicate status %d: %v", code, dup)
	}
	if items, _ := dup["existingEnquiries"].([]any); len(items) != 1 {
		t.Fatalf("existingEnquiries = %v", dup["existingEnquiries"])
	}

	// Skipping a stage is blocked; a valid stage change succeeds.
	code, skip := sendAdmissions(t, h, http.MethodPost,
		"/v1/admissions/enquiries/"+enquiryID+"/stage",
		`{"branchId":"`+testBranch+`","toStage":"result","reason":"skip"}`)
	if code != http.StatusConflict || skip["code"] != "stage_skip" {
		t.Fatalf("stage skip status %d: %v", code, skip)
	}
	code, moved := sendAdmissions(t, h, http.MethodPost,
		"/v1/admissions/enquiries/"+enquiryID+"/stage",
		`{"branchId":"`+testBranch+`","toStage":"test","reason":"test booked"}`)
	if code != http.StatusOK || moved["stage"] != StageTest {
		t.Fatalf("stage change status %d: %v", code, moved)
	}
	code, history := sendAdmissions(t, h, http.MethodGet,
		"/v1/admissions/enquiries/"+enquiryID+"/history?branchId="+testBranch, "")
	if code != http.StatusOK || len(history["items"].([]any)) != 1 {
		t.Fatalf("history status %d: %v", code, history)
	}

	// Score entry and merit list.
	code, score := sendAdmissions(t, h, http.MethodPost,
		"/v1/admissions/enquiries/"+enquiryID+"/scores",
		`{"branchId":"`+testBranch+`","kind":"test","scoreX100":8500,"deviceId":"pc-1","operationId":"score-op-1"}`)
	if code != http.StatusCreated || score["scoreX100"].(float64) != 8500 {
		t.Fatalf("score status %d: %v", code, score)
	}
	code, merit := sendAdmissions(t, h, http.MethodGet,
		"/v1/admissions/merit?branchId="+testBranch, "")
	if code != http.StatusOK || len(merit["items"].([]any)) != 1 {
		t.Fatalf("merit status %d: %v", code, merit)
	}

	// Quote, family matches, pack config and pack.
	code, quote := sendAdmissions(t, h, http.MethodPost, "/v1/admissions/quote",
		`{"branchId":"`+testBranch+`","classLabel":"Grade 7","sibling":true,"scholarshipPercent":10}`)
	if code != http.StatusOK || quote["payableMonthlyMinor"].(float64) != float64(500000-100000) {
		t.Fatalf("quote status %d: %v", code, quote)
	}
	code, matches := sendAdmissions(t, h, http.MethodGet,
		"/v1/admissions/family-matches?branchId="+testBranch+"&phone=%2B923001234500", "")
	if code != http.StatusOK || len(matches["items"].([]any)) != 1 {
		t.Fatalf("matches status %d: %v", code, matches)
	}
	code, _ = sendAdmissions(t, h, http.MethodPut, "/v1/admissions/pack-config",
		`{"branchId":"`+testBranch+`","classLabel":"Grade 7","formPriceMinor":25000,
		  "books":[{"name":"Maths","quantity":1}],"uniforms":[{"name":"Uniform","quantity":1}]}`)
	if code != http.StatusOK {
		t.Fatalf("pack config status %d", code)
	}
	code, pack := sendAdmissions(t, h, http.MethodGet,
		"/v1/admissions/pack?branchId="+testBranch+"&enquiryId="+enquiryID, "")
	if code != http.StatusOK || pack["formPriceMinor"].(float64) != 25000 ||
		pack["childName"] != "Route Child" {
		t.Fatalf("pack status %d: %v", code, pack)
	}

	// Unknown enquiry is 404.
	if code, _ := sendAdmissions(t, h, http.MethodGet,
		"/v1/admissions/enquiries/missing?branchId="+testBranch, ""); code != http.StatusNotFound {
		t.Fatalf("missing enquiry status %d", code)
	}
}
