package httpx

import (
	"bytes"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

type fakeAuth struct {
	p   *Principal
	err error
}

func (f fakeAuth) Authenticate(*http.Request) (*Principal, error) { return f.p, f.err }

func serve(h http.Handler, a Authenticator, buf *bytes.Buffer, req *http.Request) *httptest.ResponseRecorder {
	rr := httptest.NewRecorder()
	Chain(h, slog.New(slog.NewJSONHandler(buf, nil)), a, 1024).ServeHTTP(rr, req)
	return rr
}

func TestPanicRecoveredWithoutLeak(t *testing.T) {
	var buf bytes.Buffer
	h := http.HandlerFunc(func(http.ResponseWriter, *http.Request) { panic("secret internals") })
	rr := serve(h, nil, &buf, httptest.NewRequest("GET", "/x", nil))
	if rr.Code != 500 || strings.Contains(rr.Body.String(), "secret") || strings.Contains(buf.String(), "secret") {
		t.Fatalf("code=%d body=%s log=%s", rr.Code, rr.Body.String(), buf.String())
	}
}

func TestHeadersAndNoQueryLogging(t *testing.T) {
	var buf bytes.Buffer
	h := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok")) })
	req := httptest.NewRequest("GET", "/v1/x?token=SECRET&phone=0300", nil)
	req.Header.Set("Authorization", "Bearer SECRET")
	rr := serve(h, nil, &buf, req)
	if rr.Header().Get("X-Content-Type-Options") != "nosniff" || rr.Header().Get("X-Request-Id") == "" {
		t.Fatal("missing headers")
	}
	if strings.Contains(buf.String(), "SECRET") || strings.Contains(buf.String(), "0300") {
		t.Fatalf("sensitive data logged: %s", buf.String())
	}
}

func TestRequireTenant(t *testing.T) {
	var buf bytes.Buffer
	ok := RequireTenant(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(204) }))
	// No credentials at all is 401 (unauthenticated), not 403.
	if rr := serve(ok, nil, &buf, httptest.NewRequest("GET", "/", nil)); rr.Code != 401 {
		t.Fatalf("anonymous got %d", rr.Code)
	}
	// Authenticated but outside any tenant is 403 (tenant_required).
	noTenant := fakeAuth{p: &Principal{Subject: "u"}}
	if rr := serve(ok, noTenant, &buf, httptest.NewRequest("GET", "/", nil)); rr.Code != 403 {
		t.Fatalf("principal without tenant got %d", rr.Code)
	}
	a := fakeAuth{p: &Principal{Subject: "u", TenantID: "t"}}
	if rr := serve(ok, a, &buf, httptest.NewRequest("GET", "/", nil)); rr.Code != 204 {
		t.Fatalf("tenant got %d", rr.Code)
	}
}

func TestAuthFailure(t *testing.T) {
	var buf bytes.Buffer
	rr := serve(http.NotFoundHandler(), fakeAuth{err: errors.New("bad")}, &buf, httptest.NewRequest("GET", "/", nil))
	if rr.Code != 401 {
		t.Fatalf("got %d", rr.Code)
	}
}

func TestBodyLimit(t *testing.T) {
	var buf bytes.Buffer
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b := make([]byte, 4096)
		if _, err := r.Body.Read(b); err != nil && err.Error() != "EOF" {
			w.WriteHeader(413)
		}
	})
	req := httptest.NewRequest("POST", "/", strings.NewReader(strings.Repeat("a", 5000)))
	if rr := serve(h, nil, &buf, req); rr.Code != 413 {
		t.Fatalf("got %d", rr.Code)
	}
}
