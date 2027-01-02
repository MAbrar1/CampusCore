package crashreport

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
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

func testServer(t *testing.T, policy PolicyStore) (*Server, *http.ServeMux) {
	t.Helper()
	dir := t.TempDir()
	store, err := NewFileStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if policy == nil {
		policy = NewMemoryPolicyStore()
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
		StackTrace: "at login (C:\\Users\\Ali\\login.dart:1:2) at mixed (C:\\Users/Ali/app/x.dart:1:2) alice@example.com " +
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
	srv, mux := testServer(t, nil)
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
	_, mux := testServer(t, nil)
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

func TestFileStoreRotatesBySizeAndPrunesOldBackups(t *testing.T) {
	dir := t.TempDir()
	// A stale backup beyond the retention limit must be removed on open.
	stale := filepath.Join(dir, DefaultStoreFile+".9")
	if err := os.WriteFile(stale, []byte("old\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := NewFileStoreWithOptions(dir, StoreOptions{MaxBytes: 180, MaxBackups: 2})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(stale); !os.IsNotExist(err) {
		t.Fatalf("stale backup still exists: %v", err)
	}

	for i := 1; i <= 6; i++ {
		report := Report{
			BuildID: "9.0.0+1", ErrorType: "StateError",
			StackTrace: fmt.Sprintf("frame-%d-%s", i, strings.Repeat("x", 60)),
		}
		if err := store.Append("2026-12-31T10:00:00Z", report); err != nil {
			t.Fatalf("append %d: %v", i, err)
		}
	}

	read := func(path string) string {
		t.Helper()
		raw, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return string(raw)
	}
	current := read(store.Path())
	if !strings.Contains(current, "frame-6-") || strings.Contains(current, "frame-5-") {
		t.Fatalf("current file content = %s", current)
	}
	newest := read(store.BackupPath(1))
	if !strings.Contains(newest, "frame-5-") || strings.Contains(newest, "frame-4-") {
		t.Fatalf("backup 1 content = %s", newest)
	}
	oldest := read(store.BackupPath(2))
	if !strings.Contains(oldest, "frame-4-") || strings.Contains(oldest, "frame-3-") {
		t.Fatalf("backup 2 content = %s", oldest)
	}
	matches, err := filepath.Glob(store.Path() + ".*")
	if err != nil {
		t.Fatal(err)
	}
	if len(matches) != 2 {
		t.Fatalf("backup files = %v, want 2 files", matches)
	}
	if _, err := os.Stat(store.BackupPath(3)); !os.IsNotExist(err) {
		t.Fatalf("backup 3 should not exist: %v", err)
	}
	for _, path := range append([]string{store.Path()}, matches...) {
		raw := read(path)
		if strings.Contains(raw, "frame-1-") || strings.Contains(raw, "frame-2-") || strings.Contains(raw, "frame-3-") {
			t.Fatalf("pruned report still stored in %s: %s", path, raw)
		}
	}
}

func TestPolicyStoreDefaultsAllowedAndStoresPerTenant(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryPolicyStore()
	if allowed, err := store.Allowed(ctx, "tenant-a"); err != nil || !allowed {
		t.Fatalf("default policy = %v %v, want true", allowed, err)
	}
	if err := store.SetAllowed(ctx, "tenant-a", false); err != nil {
		t.Fatal(err)
	}
	if allowed, _ := store.Allowed(ctx, "tenant-a"); allowed {
		t.Fatal("tenant-a should be off")
	}
	if allowed, _ := store.Allowed(ctx, "tenant-b"); !allowed {
		t.Fatal("tenant-b should stay allowed")
	}
	if err := store.SetAllowed(ctx, "tenant-a", true); err != nil {
		t.Fatal(err)
	}
	if allowed, _ := store.Allowed(ctx, "tenant-a"); !allowed {
		t.Fatal("tenant-a should be on again")
	}
}

func TestPolicyBlocksDisabledTenantAndPolicyRoute(t *testing.T) {
	ctx := context.Background()
	policy := NewMemoryPolicyStore()
	if err := policy.SetAllowed(ctx, "tenant-off", false); err != nil {
		t.Fatal(err)
	}
	srv, mux := testServer(t, policy)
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
}

type failingPolicy struct{}

func (failingPolicy) Allowed(context.Context, string) (bool, error) {
	return false, errors.New("database down")
}
func (failingPolicy) SetAllowed(context.Context, string, bool) error {
	return errors.New("database down")
}

func TestPolicyLookupFailureFailsClosed(t *testing.T) {
	srv, mux := testServer(t, failingPolicy{})
	rec := call(mux, http.MethodPost, "/v1/crash-reports", "tenant-a", validBody(t, "frame"))
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("upload with failing policy status = %d body=%s", rec.Code, rec.Body.String())
	}
	if raw, _ := os.ReadFile(srv.store.Path()); len(raw) != 0 {
		t.Fatalf("failing policy still stored a report: %s", raw)
	}
	policy := call(mux, http.MethodGet, "/v1/crash-reports/policy", "tenant-a", "")
	if policy.Code != http.StatusServiceUnavailable {
		t.Fatalf("policy read with failing store status = %d", policy.Code)
	}
}
