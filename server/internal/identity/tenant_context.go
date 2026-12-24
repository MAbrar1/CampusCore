package identity

import (
	"context"
	"encoding/json"
	"net/http"
	"slices"
	"strings"

	"campuscore/server/internal/httpx"
)

// TenantScope is the tenant/branch scope carried by a verified principal.
type TenantScope struct {
	TenantID string
	Branches []string
}

// ScopeFromPrincipal converts a verified principal into a tenant scope.
func ScopeFromPrincipal(p *httpx.Principal) (TenantScope, bool) {
	if p == nil {
		return TenantScope{}, false
	}
	tenant := strings.TrimSpace(p.TenantID)
	if tenant == "" {
		return TenantScope{}, false
	}
	return TenantScope{
		TenantID: tenant,
		Branches: slices.Clone(p.Branches),
	}, true
}

// TenantContextSetter is implemented by the database adapter. It runs the
// session-scoped statements (e.g. SET app.tenant_id = ...) that activate RLS.
type TenantContextSetter interface {
	SetTenantContext(ctx context.Context, scope TenantScope) error
}

func writeProblem(w http.ResponseWriter, status int, code string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type":       "about:blank",
		"title":      http.StatusText(status),
		"status":     status,
		"code":       code,
		"request_id": "",
	})
}

// TenantMiddleware ensures the database session carries the verified tenant
// scope before the handler runs. Anonymous requests pass through untouched.
func TenantMiddleware(setter TenantContextSetter) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		if next == nil {
			next = http.NotFoundHandler()
		}
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			p := httpx.PrincipalFrom(r.Context())
			if p != nil {
				scope, ok := ScopeFromPrincipal(p)
				if !ok {
					writeProblem(w, http.StatusForbidden, "tenant_required")
					return
				}
				if setter == nil {
					writeProblem(w, http.StatusServiceUnavailable, "tenant_context_unavailable")
					return
				}
				if err := setter.SetTenantContext(r.Context(), scope); err != nil {
					writeProblem(w, http.StatusServiceUnavailable, "tenant_context_unavailable")
					return
				}
			}
			next.ServeHTTP(w, r)
		})
	}
}
