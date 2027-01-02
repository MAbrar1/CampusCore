// HTTP routes for the offline platform layer (OF-03, OF-08, OF-15).
//
// Every route needs a tenant token with the offline permission. Branch routes
// also need the branch inside the token scope, belonging to the tenant and
// covered by a published plan entitlement with offline_platform enabled.
package offlineplatform

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const maxBodyBytes = 1 << 20

// Server mounts the offline platform routes.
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
	mux.HandleFunc("GET /v1/offline/tiers", s.tierRegistry)
	mux.HandleFunc("POST /v1/offline/ocr-confirmations", s.confirmOCR)
	mux.HandleFunc("GET /v1/offline/ocr-confirmations", s.listOCR)
	mux.HandleFunc("POST /v1/offline/self-tests", s.submitSelfTest)
	mux.HandleFunc("GET /v1/offline/self-tests/latest", s.latestSelfTest)
}

func (s *Server) tierRegistry(w http.ResponseWriter, r *http.Request) {
	if _, _, ok := s.authorize(w, r, ActionRead); !ok {
		return
	}
	writeJSON(w, http.StatusOK, s.Service.TierRegistry())
}

func (s *Server) confirmOCR(w http.ResponseWriter, r *http.Request) {
	p, tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body OCRConfirmInput
	if !decode(w, r, &body) {
		return
	}
	if !branchAllowed(p, body.BranchID) {
		writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
		return
	}
	row, created, err := s.Service.ConfirmOCR(r.Context(), tenant, p.Subject, body)
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusOK
	if created {
		status = http.StatusCreated
	}
	writeJSON(w, status, row)
}

func (s *Server) listOCR(w http.ResponseWriter, r *http.Request) {
	p, tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchQuery(w, r, p)
	if !ok {
		return
	}
	rows, err := s.Service.ListOCRConfirmations(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rows": rows})
}

func (s *Server) submitSelfTest(w http.ResponseWriter, r *http.Request) {
	p, tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body SelfTestInput
	if !decode(w, r, &body) {
		return
	}
	if !branchAllowed(p, body.BranchID) {
		writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
		return
	}
	report, created, err := s.Service.SubmitSelfTest(r.Context(), tenant, p.Subject, body)
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusOK
	if created {
		status = http.StatusCreated
	}
	writeJSON(w, status, report)
}

func (s *Server) latestSelfTest(w http.ResponseWriter, r *http.Request) {
	p, tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchQuery(w, r, p)
	if !ok {
		return
	}
	report, err := s.Service.LatestSelfTest(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"report": report})
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (*httpx.Principal, string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return nil, "", false
	}
	tenant := strings.TrimSpace(p.TenantID)
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: tenant, Permissions: p.Permissions},
		action, policy.Resource{TenantID: tenant}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return nil, "", false
	}
	return p, tenant, true
}

func branchQuery(w http.ResponseWriter, r *http.Request, p *httpx.Principal) (string, bool) {
	branch := strings.TrimSpace(r.URL.Query().Get("branchId"))
	if !isUUID(branch) {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required and must be a valid UUID.")
		return "", false
	}
	if !branchAllowed(p, branch) {
		writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
		return "", false
	}
	return branch, true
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
	value := strings.TrimSpace(branch)
	for _, allowed := range p.Branches {
		item := strings.TrimSpace(allowed)
		if item == "*" || strings.EqualFold(item, value) {
			return true
		}
	}
	return false
}

func decode(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return false
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must contain one JSON object.")
		return false
	}
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrEntitlementMissing):
		writeProblem(w, http.StatusForbidden, "entitlement_missing", "This tenant has no published plan snapshot.")
	case errors.Is(err, ErrFeatureDisabled):
		writeProblem(w, http.StatusForbidden, "feature_disabled", "The offline platform feature is not enabled on this plan.")
	case errors.Is(err, ErrEntitlementDenied):
		writeProblem(w, http.StatusForbidden, "plan_denied", "The tenant plan does not allow this action.")
	case errors.Is(err, ErrUnknownBranch):
		writeProblem(w, http.StatusForbidden, "unknown_branch", "The branch does not belong to this tenant.")
	case errors.Is(err, ErrOperationConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch must be valid UUIDs.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "offline_store_unavailable", "The offline platform store is not configured.")
	default:
		if s.log != nil {
			s.log.Error("offline platform route failure", "kind", fmt.Sprintf("%T", err))
		}
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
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
