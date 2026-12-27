package cost

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
)

type testAuth struct{}

func (testAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "manager":
		return &httpx.Principal{Subject: "operator-1", Platform: true, Roles: []string{"super_admin"}, Permissions: []string{"*"}}, nil
	case "reader":
		return &httpx.Principal{Subject: "reader-1", Platform: true, Roles: []string{"platform_auditor"}, Permissions: []string{ActionRead}}, nil
	case "tenant":
		return &httpx.Principal{Subject: "tenant-admin", TenantID: tenant1, Admin: true, Roles: []string{"tenant_admin"}, Permissions: []string{"*"}}, nil
	default:
		return nil, nil
	}
}

type testServer struct {
	handler http.Handler
}

func newHTTPServer(t *testing.T) *testServer {
	t.Helper()
	svc, _, _ := newTestService(t)
	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	return &testServer{handler: httpx.Chain(mux, log, testAuth{}, maxBodyBytes)}
}

func (ts *testServer) do(t *testing.T, role, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var buf bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&buf).Encode(body); err != nil {
			t.Fatal(err)
		}
	}
	req := httptest.NewRequest(method, path, &buf)
	if role != "" {
		req.Header.Set("X-Test-Role", role)
	}
	rr := httptest.NewRecorder()
	ts.handler.ServeHTTP(rr, req)
	return rr
}

func decodeBody(t *testing.T, rr *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var out map[string]any
	if err := json.Unmarshal(rr.Body.Bytes(), &out); err != nil {
		t.Fatalf("decode %q: %v", rr.Body.String(), err)
	}
	return out
}

func TestCostRoutesAuthAndPermissions(t *testing.T) {
	ts := newHTTPServer(t)
	if rr := ts.do(t, "", "GET", "/v1/platform/cost/targets", nil); rr.Code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated targets got %d", rr.Code)
	}
	rr := ts.do(t, "tenant", "GET", "/v1/platform/cost/targets", nil)
	if rr.Code != http.StatusForbidden {
		t.Fatalf("tenant role should be denied, got %d %s", rr.Code, rr.Body.String())
	}
	rr = ts.do(t, "reader", "GET", "/v1/platform/cost/targets", nil)
	if rr.Code != http.StatusOK {
		t.Fatalf("reader targets got %d %s", rr.Code, rr.Body.String())
	}
	if got := decodeBody(t, rr)["targets"].([]any); len(got) != 2 {
		t.Fatalf("want 2 targets, got %v", got)
	}
	body := map[string]any{
		"operationId": "cost-http-op-1", "tenantId": tenant1, "branchId": branch1,
		"month": "2026-12", "category": "sms", "provider": "sms-a", "metricKey": "sms_sent",
		"quantity": 10, "unit": "sms", "unitRateMinor": 250, "classification": "actual",
		"allocationMethod": "direct", "occurredAt": "2026-12-10T08:00:00Z",
	}
	if rr := ts.do(t, "reader", "POST", "/v1/platform/cost/meter-events", body); rr.Code != http.StatusForbidden {
		t.Fatalf("read-only operator should not write, got %d", rr.Code)
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/meter-events", body); rr.Code != http.StatusOK {
		t.Fatalf("manager meter write got %d %s", rr.Code, rr.Body.String())
	}
	rr = ts.do(t, "manager", "POST", "/v1/platform/cost/meter-events", body)
	if rr.Code != http.StatusOK || rr.Header().Get("Idempotent-Replayed") != "true" {
		t.Fatalf("replay got %d header=%q", rr.Code, rr.Header().Get("Idempotent-Replayed"))
	}
}

func TestCostRoutesStatementBudgetAndErrors(t *testing.T) {
	ts := newHTTPServer(t)
	meter := map[string]any{
		"operationId": "cost-http-op-2", "tenantId": tenant1, "branchId": branch1,
		"month": "2026-12", "category": "ai_ocr", "provider": "ocr-a", "metricKey": "pages",
		"quantity": 4, "unit": "pages", "unitRateMinor": 150, "classification": "estimated",
		"allocationMethod": "direct", "occurredAt": "2026-12-10T08:00:00Z",
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/meter-events", meter); rr.Code != http.StatusOK {
		t.Fatalf("meter create got %d %s", rr.Code, rr.Body.String())
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/active-students", map[string]any{
		"operationId": "cost-http-op-3", "tenantId": tenant1, "branchId": branch1,
		"month": "2026-12", "reason": "Monthly active count", "activeStudents": 200,
	}); rr.Code != http.StatusOK {
		t.Fatalf("active students got %d %s", rr.Code, rr.Body.String())
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/shared-pools", map[string]any{
		"operationId": "cost-http-op-4", "tenantId": tenant1, "month": "2026-12",
		"category": "cloud_compute_database", "provider": "cloud-a", "description": "Unused GPU pool",
		"totalMinor": 500, "classification": "actual", "basisMetricKey": "gpu_hours",
	}); rr.Code != http.StatusOK {
		t.Fatalf("pool create got %d %s", rr.Code, rr.Body.String())
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/budgets", map[string]any{
		"operationId": "cost-http-op-5", "tenantId": tenant1, "month": "2026-12",
		"reason": "December guardrail", "expectedVersion": 0, "softWarningMinor": 300,
		"hardCapMinor": 500, "autoThrottle": true, "throttleChannels": []string{"ai_ocr"},
	}); rr.Code != http.StatusOK {
		t.Fatalf("budget save got %d %s", rr.Code, rr.Body.String())
	}
	rr := ts.do(t, "reader", "GET", "/v1/platform/cost/statement?tenantId="+tenant1+"&branchId="+branch1+"&month=2026-12", nil)
	if rr.Code != http.StatusOK {
		t.Fatalf("statement got %d %s", rr.Code, rr.Body.String())
	}
	stmt := decodeBody(t, rr)
	if stmt["totalMinor"].(float64) != 600 || stmt["estimatedMinor"].(float64) != 600 ||
		stmt["unallocatedMinor"].(float64) != 500 || stmt["costPerActiveStudentMinor"].(float64) != 3 {
		t.Fatalf("unexpected statement %v", stmt)
	}
	rr = ts.do(t, "reader", "GET", "/v1/platform/cost/budgets?tenantId="+tenant1+"&month=2026-12", nil)
	if rr.Code != http.StatusOK {
		t.Fatalf("budgets got %d %s", rr.Code, rr.Body.String())
	}
	budgets := decodeBody(t, rr)["budgets"].([]any)
	if len(budgets) != 1 {
		t.Fatalf("want 1 budget, got %v", budgets)
	}
	first := budgets[0].(map[string]any)
	if first["level"] != "hard" || first["throttleActive"] != true {
		t.Fatalf("unexpected budget view %v", first)
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/budgets", map[string]any{
		"operationId": "cost-http-op-6", "tenantId": tenant1, "month": "2026-12",
		"reason": "Stale edit", "expectedVersion": 0, "softWarningMinor": 100, "hardCapMinor": 200,
	}); rr.Code != http.StatusConflict || decodeBody(t, rr)["code"] != "conflict" {
		t.Fatalf("stale budget should conflict, got %d %s", rr.Code, rr.Body.String())
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/budgets", map[string]any{
		"operationId": "cost-http-op-7", "tenantId": tenant1, "month": "2026-12",
		"reason": "Bad cap", "expectedVersion": 0, "softWarningMinor": 900, "hardCapMinor": 100,
	}); rr.Code != http.StatusBadRequest || decodeBody(t, rr)["code"] != "invalid_request" {
		t.Fatalf("invalid budget got %d %s", rr.Code, rr.Body.String())
	}
	if rr := ts.do(t, "reader", "GET", "/v1/platform/cost/statement?tenantId="+tenant1+"&branchId="+branch3+"&month=2026-12", nil); rr.Code != http.StatusNotFound {
		t.Fatalf("wrong branch should be 404, got %d %s", rr.Code, rr.Body.String())
	}
	if rr := ts.do(t, "manager", "POST", "/v1/platform/cost/meter-events", map[string]any{"unknown": true}); rr.Code != http.StatusBadRequest || !strings.Contains(rr.Body.String(), "invalid_request") {
		t.Fatalf("unknown field should be 400, got %d %s", rr.Code, rr.Body.String())
	}
}
