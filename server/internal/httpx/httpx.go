// Package httpx provides the API middleware chain: request id, panic
// recovery, security headers, body limit, privacy-safe access logging and a
// tenant context that handlers must require before touching tenant data.
package httpx

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"log/slog"
	"net/http"
	"time"
)

type ctxKey int

const (
	keyRequestID ctxKey = iota
	keyPrincipal
)

// Principal is produced only by a verified Authenticator, never from client input.
type Principal struct {
	Subject  string
	TenantID string
	Branches []string
	Admin    bool
}

// Authenticator verifies credentials and returns a Principal; nil means anonymous.
type Authenticator interface {
	Authenticate(r *http.Request) (*Principal, error)
}

func RequestID(ctx context.Context) string { s, _ := ctx.Value(keyRequestID).(string); return s }

func PrincipalFrom(ctx context.Context) *Principal {
	p, _ := ctx.Value(keyPrincipal).(*Principal)
	return p
}

func newID() string {
	b := make([]byte, 12)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

type statusWriter struct {
	http.ResponseWriter
	status int
}

func (w *statusWriter) WriteHeader(c int) { w.status = c; w.ResponseWriter.WriteHeader(c) }

func problem(w http.ResponseWriter, status int, code, id string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{"type": "about:blank", "title": http.StatusText(status), "status": status, "code": code, "request_id": id})
}

// Chain wraps h with the standard middleware. auth may be nil for public routers.
func Chain(h http.Handler, log *slog.Logger, auth Authenticator, maxBody int64) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id := newID()
		ctx := context.WithValue(r.Context(), keyRequestID, id)
		sw := &statusWriter{ResponseWriter: w, status: 200}
		start := time.Now()
		hd := sw.Header()
		hd.Set("X-Request-Id", id)
		hd.Set("X-Content-Type-Options", "nosniff")
		hd.Set("Referrer-Policy", "no-referrer")
		hd.Set("Cache-Control", "no-store")
		hd.Set("Strict-Transport-Security", "max-age=63072000; includeSubDomains")
		defer func() {
			if rec := recover(); rec != nil {
				log.Error("panic recovered", "request_id", id, "path", r.URL.Path)
				if sw.status == 200 {
					problem(sw, http.StatusInternalServerError, "internal_error", id)
				}
			}
			// Never log query strings, bodies or Authorization headers.
			log.Info("request", "request_id", id, "method", r.Method, "path", r.URL.Path,
				"status", sw.status, "ms", time.Since(start).Milliseconds())
		}()
		if auth != nil {
			p, err := auth.Authenticate(r)
			if err != nil {
				problem(sw, http.StatusUnauthorized, "unauthenticated", id)
				return
			}
			if p != nil {
				ctx = context.WithValue(ctx, keyPrincipal, p)
			}
		}
		r.Body = http.MaxBytesReader(sw, r.Body, maxBody)
		h.ServeHTTP(sw, r.WithContext(ctx))
	})
}

// RequireTenant rejects requests lacking a verified tenant principal.
func RequireTenant(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if p := PrincipalFrom(r.Context()); p == nil || p.TenantID == "" {
			problem(w, http.StatusForbidden, "tenant_required", RequestID(r.Context()))
			return
		}
		next.ServeHTTP(w, r)
	})
}
