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
	"slices"
	"strings"
	"time"
)

const (
	defaultMaxBodyBytes int64 = 1 << 20 // 1 MiB
	maxRequestIDLen           = 64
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
	Roles    []string
	// Permissions is the verified permission set from the token. Authorization decisions
	// come from here (policy.Decide), never from the presence of a role name.
	Permissions []string
	Admin       bool
	// Platform is true only for a verified platform role. Platform operators have no
	// tenant claim: the console sits above every school.
	Platform bool
}

func (p Principal) clone() Principal {
	return Principal{
		Subject:     p.Subject,
		TenantID:    p.TenantID,
		Branches:    slices.Clone(p.Branches),
		Roles:       slices.Clone(p.Roles),
		Permissions: slices.Clone(p.Permissions),
		Admin:       p.Admin,
		Platform:    p.Platform,
	}
}

// Authenticator verifies credentials and returns a Principal; nil means anonymous.
type Authenticator interface {
	Authenticate(r *http.Request) (*Principal, error)
}

func RequestID(ctx context.Context) string {
	if ctx == nil {
		return ""
	}
	s, _ := ctx.Value(keyRequestID).(string)
	return s
}

func PrincipalFrom(ctx context.Context) *Principal {
	if ctx == nil {
		return nil
	}
	p, _ := ctx.Value(keyPrincipal).(*Principal)
	if p == nil {
		return nil
	}
	cp := p.clone()
	return &cp
}

func newID() string {
	var b [12]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "000000000000000000000000"
	}
	return hex.EncodeToString(b[:])
}

func sanitizeRequestID(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" || len(trimmed) > maxRequestIDLen {
		return ""
	}
	for i := 0; i < len(trimmed); i++ {
		c := trimmed[i]
		isAlphaNum := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
		if !isAlphaNum && c != '-' && c != '_' && c != '.' {
			return ""
		}
	}
	return trimmed
}

type statusWriter struct {
	http.ResponseWriter
	status      int
	wroteHeader bool
	wroteBody   bool
}

func (w *statusWriter) WriteHeader(code int) {
	if w.wroteHeader {
		return
	}
	w.status = code
	w.wroteHeader = true
	w.ResponseWriter.WriteHeader(code)
}

func (w *statusWriter) Write(p []byte) (int, error) {
	if !w.wroteHeader {
		w.WriteHeader(http.StatusOK)
	}
	n, err := w.ResponseWriter.Write(p)
	if n > 0 {
		w.wroteBody = true
	}
	return n, err
}

func problem(w *statusWriter, status int, code, reqID string) {
	if w.wroteBody {
		return
	}
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type":       "about:blank",
		"title":      http.StatusText(status),
		"status":     status,
		"code":       code,
		"request_id": reqID,
	})
}

// Chain wraps h with the standard middleware. auth may be nil for public routers.
func Chain(h http.Handler, log *slog.Logger, auth Authenticator, maxBody int64) http.Handler {
	if h == nil {
		h = http.NotFoundHandler()
	}
	if log == nil {
		log = slog.Default()
	}
	bodyLimit := maxBody
	if bodyLimit <= 0 {
		bodyLimit = defaultMaxBodyBytes
	}

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reqID := sanitizeRequestID(r.Header.Get("X-Request-Id"))
		if reqID == "" {
			reqID = newID()
		}

		ctx := context.WithValue(r.Context(), keyRequestID, reqID)
		sw := &statusWriter{
			ResponseWriter: w,
			status:         http.StatusOK,
		}
		start := time.Now()

		hd := sw.Header()
		hd.Set("X-Request-Id", reqID)
		hd.Set("X-Content-Type-Options", "nosniff")
		hd.Set("X-Frame-Options", "DENY")
		hd.Set("Referrer-Policy", "no-referrer")
		hd.Set("Cache-Control", "no-store")
		hd.Set("Strict-Transport-Security", "max-age=63072000; includeSubDomains")

		defer func() {
			if rec := recover(); rec != nil {
				log.Error("panic recovered",
					"request_id", reqID,
					"method", r.Method,
					"path", r.URL.Path,
				)
				if !sw.wroteHeader {
					problem(sw, http.StatusInternalServerError, "internal_error", reqID)
				}
			}
			// Never log query strings, bodies, or Authorization headers.
			log.Info("request",
				"request_id", reqID,
				"method", r.Method,
				"path", r.URL.Path,
				"status", sw.status,
				"ms", time.Since(start).Milliseconds(),
			)
		}()

		if auth != nil {
			p, err := auth.Authenticate(r)
			if err != nil {
				problem(sw, http.StatusUnauthorized, "unauthenticated", reqID)
				return
			}
			if p != nil {
				cp := p.clone()
				ctx = context.WithValue(ctx, keyPrincipal, &cp)
			}
		}

		req := r.WithContext(ctx)
		if req.Body != nil {
			req.Body = http.MaxBytesReader(sw, req.Body, bodyLimit)
		}
		h.ServeHTTP(sw, req)
	})
}

// RequireTenant rejects requests lacking a verified tenant principal.
func RequireTenant(next http.Handler) http.Handler {
	if next == nil {
		next = http.NotFoundHandler()
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reqID := RequestID(r.Context())
		p := PrincipalFrom(r.Context())
		if p == nil {
			sw, ok := w.(*statusWriter)
			if !ok {
				sw = &statusWriter{ResponseWriter: w, status: http.StatusUnauthorized}
			}
			problem(sw, http.StatusUnauthorized, "unauthenticated", reqID)
			return
		}
		if strings.TrimSpace(p.TenantID) == "" {
			sw, ok := w.(*statusWriter)
			if !ok {
				sw = &statusWriter{ResponseWriter: w, status: http.StatusForbidden}
			}
			problem(sw, http.StatusForbidden, "tenant_required", reqID)
			return
		}
		next.ServeHTTP(w, r)
	})
}
