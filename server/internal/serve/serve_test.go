package serve

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
)

func get(mux *http.ServeMux, p string) int {
	rr := httptest.NewRecorder()
	mux.ServeHTTP(rr, httptest.NewRequest("GET", p, nil))
	return rr.Code
}

func TestReadiness(t *testing.T) {
	m := http.NewServeMux()
	Health(m, "x", nil)
	if get(m, "/healthz") != 200 || get(m, "/readyz") != 503 {
		t.Fatal("no adapters must be not-ready")
	}
	m2 := http.NewServeMux()
	Health(m2, "x", map[string]Checker{"db": func(context.Context) error { return errors.New("down") }})
	if get(m2, "/readyz") != 503 {
		t.Fatal("failed checker must be 503")
	}
	m3 := http.NewServeMux()
	Health(m3, "x", map[string]Checker{"db": func(context.Context) error { return nil }})
	if get(m3, "/readyz") != 200 {
		t.Fatal("passing checkers must be ready")
	}
}
