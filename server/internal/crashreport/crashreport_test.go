package crashreport

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
)

type headerAuth struct{}

func (headerAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	tenant := strings.TrimSpace(r.Header.Get("X-Test-Tenant"))
	if tenant == "" {
		return nil, nil
	}
	return &httpx.Principal{Subject: "device-1", TenantID: tenant}, nil
}

func testServer(t *testing.T, policy Policy) (*Server, *http.ServeMux) {
	t.Helper()
	dir := t.TempDir()
	store, err := NewFileStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := NewServer(store, policy, slog.New(slog.NewTextHandler(ioDiscard{}, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return srv, mux
}

type ioDiscard struct{}

func (ioDiscard) Write(p []byte) (int, error) { return len(p), nil }

func call(mux *http.ServeMux, method, path, tenant string, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, bytes.NewBufferString(body))
	if tenant != "" {
		req.Header.Set("X-Test-Tenant", tenant)
	}
	rec := httptest.NewRecorder()
	httpx.Chain(mux, slog.New(slog.NewTextHandler(ioDiscard{}, nil)), headerAuth{}, MaxBodyBytes).ServeHTTP(rec, req)
	return rec
}

func validBody(t *testing.T, stack string) string {
	t.Helper()
	raw, err := json.Marshal(Input{
		Format: Format, Version: Version, BuildID: "9.0.0+1",
		ErrorType: "StateError", StackTrace: stack,
	})
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func TestNormalizeRedactsAndSanitizes(t *testing.T) {
	report, err := Normalize(Input{
		Format: Format, Version: Version, BuildID: "bad build id",
		ErrorType: "StudentAliException",
		StackTrace: "at login (C:\\Users\\Ali\\login.dart:1:2) alice@example.com " +
			"Bearer token123 Password=hunter2 123456789 " + strings.Repeat("ab ", 2500),
	})
	if err != nil {
		t.Fatal(err)
	}
	if report.BuildID != "unknown" {
		t.Fatalf("buildId = %q", report.BuildID)
	}
	if report.ErrorType != "OtherError" {
		t.Fatalf("errorType = %q", report.ErrorType)
	}
	for _, leaked := range []string{"Ali", "alice@example.com", "token123", "hunter2", "123456789"} {
		if strings.Contains(report.StackTrace, leaked) {
			t.Fatalf("leaked %q in %q", leaked, report.StackTrace)
		}
	}
	if !strings.Contains(report.StackTrace, redactedHome) || !strings.Contains(report.StackTrace, redactedEmail) {
		t.Fatalf("missing redaction markers: %q", report.StackTrace)
	}
	if len([]rune(strings.TrimSuffix(report.StackTrace, truncatedStackLabel))) != MaxStackTraceRunes {
		t.Fatalf("stack was not capped: %d", len([]rune(report.StackTrace)))
	}
	if _, err := Normalize(Input{Format: "wrong", Version: 1}); err == nil {
		t.Fatal("wrong format accepted")
	}
	if _, err := Normalize(Input{Format: Format, Version: 2}); err == nil {
		t.Fatal("wrong version accepted")
	}
}

func TestUploadStoresRedactedReport(t *testing.T) {
	srv, mux := testServer(t, Policy{GlobalAllowed: true})
	rec := call(mux, http.MethodPost, "/v1/crash-reports", "tenant-a",
		validBody(t, "at pay (C:\\Users\\Ali\\fees.dart:1:2) alice@example.com"))
	if rec.Code != http.StatusAccepted {
		t.Fatalf("status = %d body=%s", rec.Code, rec.Body.String())
	}
	raw, err := os.ReadFile(srv.store.Path())
	if err != nil {
		t.Fatal(err)
	}
	line := string(raw)
	if strings.Contains(line, "Ali") || strings.Contains(line, "alice@example.com") || strings.Contains(line, "tenant-a") {
		t.Fatalf("stored line leaked data: %s", line)
	}
	var stored struct {
		ReceivedAt string `json:"receivedAt"`
		Report
	}
	if err := json.Unmarshal([]byte(strings.TrimSpace(line)), &stored); err != nil {
		t.Fatal(err)
	}
	if stored.BuildID != "9.0.0+1" || stored.ErrorType != "StateError" || stored.ReceivedAt == "" {
		t.Fatalf("stored report = %+v", stored)
	}
}

func TestUploadRejectsBadRequests(t *testing.T) {
	_, mux := testServer(t, Policy{GlobalAllowed: true})
	cases := []struct {
		name, tenant, body string
		want               int
	}{
		{"anonymous", "", validBody(t, "frame"), http.StatusUnauthorized},
		{"unknown field", "tenant-a", `{"format":"campuscore.crash-report","version":1,"buildId":"9.0.0+1","errorType":"StateError","stackTrace":"x","email":"a@b.c"}`, http.StatusBadRequest},
		{"trailing object", "tenant-a", validBody(t, "x") + `{"extra":1}`, http.StatusBadRequest},
		{"bad format", "tenant-a", `{"format":"other","version":1,"buildId":"9.0.0+1","errorType":"StateError","stackTrace":"x"}`, http.StatusBadRequest},
	}
	for _, tc := range cases {
		rec := call(mux, http.MethodPost, "/v1/crash-reports", tc.tenant, tc.body)
		if rec.Code != tc.want {
			t.Errorf("%s: status = %d, want %d", tc.name, rec.Code, tc.want)
		}
	}
	big := validBody(t, strings.Repeat("x", MaxBodyBytes+100))
	rec := call(mux, http.MethodPost, "/v1/crash-reports", "tenant-a", big)
	if rec.Code != http.StatusBadRequest {
		t.Errorf("oversized: status = %d", rec.Code)
	}
}

func TestPolicyBlocksDisabledTenantAndPolicyRoute(t *testing.T) {
	srv, mux := testServer(t, Policy{
		GlobalAllowed:   true,
		DisabledTenants: map[string]bool{"tenant-off": true},
	})
	blocked := call(mux, http.MethodPost, "/v1/crash-reports", "tenant-off", validBody(t, "frame"))
	if blocked.Code != http.StatusForbidden {
		t.Fatalf("disabled upload status = %d", blocked.Code)
	}
	if raw, _ := os.ReadFile(srv.store.Path()); len(raw) != 0 {
		t.Fatalf("disabled tenant stored a report: %s", raw)
	}
	off := call(mux, http.MethodGet, "/v1/crash-reports/policy", "tenant-off", "")
	if off.Code != http.StatusOK || !strings.Contains(off.Body.String(), `"allowed":false`) {
		t.Fatalf("disabled policy = %d %s", off.Code, off.Body.String())
	}
	on := call(mux, http.MethodGet, "/v1/crash-reports/policy", "tenant-a", "")
	if on.Code != http.StatusOK || !strings.Contains(on.Body.String(), `"allowed":true`) {
		t.Fatalf("allowed policy = %d %s", on.Code, on.Body.String())
	}
	globalOff, mux2 := testServer(t, Policy{GlobalAllowed: false})
	_ = globalOff
	rec := call(mux2, http.MethodGet, "/v1/crash-reports/policy", "tenant-a", "")
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"allowed":false`) {
		t.Fatalf("global off policy = %d %s", rec.Code, rec.Body.String())
	}
}
