package brand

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

type fakeAuth struct{ principal *httpx.Principal }

func (f fakeAuth) Authenticate(*http.Request) (*httpx.Principal, error) {
	if f.principal == nil {
		return nil, nil
	}
	copy := *f.principal
	return &copy, nil
}

func handlerFor(t *testing.T, store Store, principal *httpx.Principal) http.Handler {
	t.Helper()
	srv, err := NewServer(store, slog.New(slog.NewJSONHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewJSONHandler(io.Discard, nil)), fakeAuth{principal: principal}, 1<<20)
}

func brandBody(name, primary string) []byte {
	body, _ := json.Marshal(map[string]any{
		"nameLatin": name, "nameUrdu": "النور پبلک سکول",
		"logoUrl": "tenant/logo.png", "primaryColor": primary,
		"receiptFooter": "Fee receipt footer", "idFooter": "ID card footer",
	})
	return body
}

func TestHTTPPublishContrastRollbackFlow(t *testing.T) {
	store := NewMemoryStore()
	admin := &httpx.Principal{
		Subject: "tenant-admin", TenantID: "tenant-1", Permissions: []string{"settings.read", "settings.write"},
	}
	handler := handlerFor(t, store, admin)

	// Low contrast is refused with the ratio shown and does not save a version.
	req := httptest.NewRequest(http.MethodPost, "/v1/brand/versions", bytes.NewReader(brandBody("Al Noor", "#F0CF7A")))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnprocessableEntity {
		t.Fatalf("low contrast status %d: %s", rec.Code, rec.Body.String())
	}
	var problem struct {
		Code     string          `json:"code"`
		Detail   string          `json:"detail"`
		Contrast *ContrastReport `json:"contrast"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &problem); err != nil {
		t.Fatal(err)
	}
	if problem.Code != "brand_contrast_failed" || problem.Contrast == nil || problem.Contrast.Passed ||
		len(problem.Contrast.Checks) != 2 ||
		!strings.Contains(problem.Detail, "#F0CF7A") || !strings.Contains(problem.Detail, ":1") {
		t.Fatalf("contrast problem = %+v", problem)
	}

	// A passing colour publishes version 1.
	req = httptest.NewRequest(http.MethodPost, "/v1/brand/versions", bytes.NewReader(brandBody("Al Noor", "#0B6B58")))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("publish status %d: %s", rec.Code, rec.Body.String())
	}
	var first Version
	if err := json.Unmarshal(rec.Body.Bytes(), &first); err != nil {
		t.Fatal(err)
	}
	if first.Version != 1 || !first.Active || first.TenantID != "tenant-1" || first.PublishedBy != "tenant-admin" {
		t.Fatalf("first = %+v", first)
	}

	// Publish version 2, then roll back to version 1.
	req = httptest.NewRequest(http.MethodPost, "/v1/brand/versions", bytes.NewReader(brandBody("Al Noor Academy", "#064E3B")))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("publish 2 status %d: %s", rec.Code, rec.Body.String())
	}
	rollbackBody, _ := json.Marshal(map[string]any{"version": 1})
	req = httptest.NewRequest(http.MethodPost, "/v1/brand/rollback", bytes.NewReader(rollbackBody))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("rollback status %d: %s", rec.Code, rec.Body.String())
	}
	var rolled Version
	if err := json.Unmarshal(rec.Body.Bytes(), &rolled); err != nil {
		t.Fatal(err)
	}
	if rolled.Version != 1 || !rolled.Active || rolled.NameLatin != "Al Noor" {
		t.Fatalf("rolled = %+v", rolled)
	}

	req = httptest.NewRequest(http.MethodGet, "/v1/brand/active", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("active status %d: %s", rec.Code, rec.Body.String())
	}
	var active Version
	if err := json.Unmarshal(rec.Body.Bytes(), &active); err != nil {
		t.Fatal(err)
	}
	if active.Version != 1 || active.NameLatin != "Al Noor" {
		t.Fatalf("active = %+v", active)
	}

	req = httptest.NewRequest(http.MethodGet, "/v1/brand/versions", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("list status %d: %s", rec.Code, rec.Body.String())
	}
	var list struct {
		Versions []Version `json:"versions"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &list); err != nil {
		t.Fatal(err)
	}
	if len(list.Versions) != 2 || !list.Versions[0].Active || list.Versions[1].Active {
		t.Fatalf("list = %+v", list.Versions)
	}
}

func TestHTTPBrandRoutesRequireTenantAndPermissions(t *testing.T) {
	store := NewMemoryStore()
	reader := &httpx.Principal{
		Subject: "reader", TenantID: "tenant-1", Permissions: []string{"settings.read"},
	}
	handler := handlerFor(t, store, reader)
	req := httptest.NewRequest(http.MethodPost, "/v1/brand/versions", bytes.NewReader(brandBody("Al Noor", "#0B6B58")))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("reader publish status %d: %s", rec.Code, rec.Body.String())
	}
	req = httptest.NewRequest(http.MethodGet, "/v1/brand/versions", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"versions":[]`) {
		t.Fatalf("reader list status %d: %s", rec.Code, rec.Body.String())
	}

	platform := &httpx.Principal{Subject: "operator", Platform: true, Permissions: []string{"*"}}
	req = httptest.NewRequest(http.MethodGet, "/v1/brand/active", nil)
	rec = httptest.NewRecorder()
	handlerFor(t, store, platform).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "tenant_scope") {
		t.Fatalf("platform active status %d: %s", rec.Code, rec.Body.String())
	}

	req = httptest.NewRequest(http.MethodGet, "/v1/brand/active", nil)
	rec = httptest.NewRecorder()
	handlerFor(t, store, nil).ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous status %d: %s", rec.Code, rec.Body.String())
	}
}
