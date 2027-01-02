// HTTP route for the DW-04 prioritized first-sync plan.
//
// The tenant comes from the verified principal, the branch must be inside the
// token branch list, the actor needs sync.read, and the tenant plan must have a
// published snapshot with the desktop_workspace feature enabled and sync.read
// allowed by its plan permissions. The route is read-only and changes no state,
// so it writes no audit event. Tenant and branch isolation also comes from
// row-level security on school.sync_inbox.
package desktopworkspace

import (
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strconv"
	"strings"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

type Server struct {
	Service *Service
	log     *slog.Logger
}

func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Service: &Service{Store: store}, log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/desktop-workspace/first-sync", s.firstSync)
}

func (s *Server) firstSync(w http.ResponseWriter, r *http.Request) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return
	}
	tenant := strings.TrimSpace(p.TenantID)

	branch := strings.TrimSpace(r.URL.Query().Get("branchId"))
	if branch == "" || !isUUID(branch) {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required and must be a valid UUID.")
		return
	}
	if !branchAllowed(p, branch) {
		writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
		return
	}

	// Permission first, without plan data yet, so the denial code is precise.
	base := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: tenant, Permissions: p.Permissions},
		ActionRead, policy.Resource{TenantID: tenant}, policy.Entitlements{}, "",
	)
	if !base.Allow {
		writeProblem(w, http.StatusForbidden, base.Reason, "You do not have permission for this action.")
		return
	}

	ent, err := s.Service.Store.Entitlement(r.Context(), tenant, branch)
	if err != nil {
		s.log.Error("desktop workspace entitlement lookup failed", "type", fmt.Sprintf("%T", err))
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
		return
	}
	if !ent.Present {
		writeProblem(w, http.StatusForbidden, "entitlement_missing", "This tenant has no published plan snapshot.")
		return
	}
	if !ent.Features[FeatureDesktopWorkspace] {
		writeProblem(w, http.StatusForbidden, "feature_disabled", "The desktop workspace feature is not enabled on this plan.")
		return
	}
	planDecision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: tenant, Permissions: p.Permissions},
		ActionRead, policy.Resource{TenantID: tenant},
		policy.Entitlements{PlanPermissions: ent.PlanPermissions, Features: ent.Features}, "",
	)
	if !planDecision.Allow {
		writeProblem(w, http.StatusForbidden, planDecision.Reason, "The tenant plan does not allow this action.")
		return
	}

	priority := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("priority")))
	if priority == "" {
		priority = PriorityToday
	}
	if !validPriority(priority) {
		writeProblem(w, http.StatusBadRequest, "invalid_priority", "priority must be today, fees, people or history.")
		return
	}
	var cursor int64
	if raw := strings.TrimSpace(r.URL.Query().Get("cursor")); raw != "" {
		parsed, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || parsed < 0 {
			writeProblem(w, http.StatusBadRequest, "invalid_cursor", "cursor must be 0 or greater.")
			return
		}
		cursor = parsed
	}
	limit := 0
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed < 1 || parsed > MaxLimit {
			writeProblem(w, http.StatusBadRequest, "invalid_limit", fmt.Sprintf("limit must be between 1 and %d.", MaxLimit))
			return
		}
		limit = parsed
	}

	page, err := s.Service.FirstSyncPage(r.Context(), tenant, branch, priority, cursor, limit)
	switch {
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", "The first-sync request is not valid.")
		return
	case err != nil:
		s.log.Error("desktop workspace first-sync failed", "type", fmt.Sprintf("%T", err))
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
		return
	}
	writeJSON(w, http.StatusOK, page)
}

// branchAllowed enforces the token branch list. A tenant-wide token needs
// Admin=true; an empty branch list is denied instead of widening scope.
func branchAllowed(p *httpx.Principal, branch string) bool {
	if p == nil {
		return false
	}
	if p.Admin {
		return true
	}
	if len(p.Branches) == 0 {
		return false
	}
	for _, allowed := range p.Branches {
		value := strings.TrimSpace(allowed)
		if value == "*" || strings.EqualFold(value, branch) {
			return true
		}
	}
	return false
}

func isUUID(value string) bool {
	if len(value) != 36 {
		return false
	}
	for i, r := range value {
		switch i {
		case 8, 13, 18, 23:
			if r != '-' {
				return false
			}
		default:
			if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'f') || (r >= 'A' && r <= 'F')) {
				return false
			}
		}
	}
	return true
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	})
}
