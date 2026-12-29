// HTTP routes for go-live readiness and the parallel-run console
// (FAM-22: Z-02 and Z-03).
//
// Reads need golive.read. Gates and parallel-run days need golive.write;
// waiving a gate, owner sign-off, cut-over and variance explanations need
// golive.approve. Tenant identity comes from the verified
// principal and the branch from the request, checked against the token branch
// scope.
package golive

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"

	setup "campuscore/server/internal/customisation_studio"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const maxBodyBytes = 1 << 20

type Server struct {
	Service *Service
	log     *slog.Logger
}

func NewServer(store Store, readiness setup.Reader, logger *slog.Logger) (*Server, error) {
	if store == nil || readiness == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Service: &Service{Store: store, Readiness: readiness}, log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/go-live", s.overview)
	mux.HandleFunc("POST /v1/go-live/gates", s.updateGate)
	mux.HandleFunc("POST /v1/go-live/signoff", s.signOff)
	mux.HandleFunc("POST /v1/go-live/cutover", s.cutover)
	mux.HandleFunc("POST /v1/go-live/parallel-days", s.recordParallelDay)
	mux.HandleFunc("POST /v1/go-live/variances/{varianceId}/resolve", s.resolveVariance)
}

func (s *Server) overview(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	result, err := s.Service.Overview(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) updateGate(w http.ResponseWriter, r *http.Request) {
	tenant, ok := tenantScope(w, r)
	if !ok {
		return
	}
	var body GateInput
	if !decode(w, r, &body) {
		return
	}
	action := ActionWrite
	if strings.EqualFold(strings.TrimSpace(body.Status), GateWaived) {
		action = ActionApprove
	}
	if !s.allowed(w, r, tenant, action) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.UpdateGate(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) signOff(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body SignoffInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.SignOff(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) cutover(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body CutoverInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.Cutover(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) recordParallelDay(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body ParallelDayInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RecordParallelDay(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) resolveVariance(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body ResolveVarianceInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.ResolveVariance(r.Context(), tenant, branch, subject(r), r.PathValue("varianceId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

func tenantScope(w http.ResponseWriter, r *http.Request) (string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return "", false
	}
	return p.TenantID, true
}

func (s *Server) allowed(w http.ResponseWriter, r *http.Request, tenant, action string) bool {
	p := httpx.PrincipalFrom(r.Context())
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: tenant}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return false
	}
	return true
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (string, bool) {
	tenant, ok := tenantScope(w, r)
	if !ok {
		return "", false
	}
	if !s.allowed(w, r, tenant, action) {
		return "", false
	}
	return tenant, true
}

func branchScope(w http.ResponseWriter, r *http.Request, branchID string) (string, bool) {
	branch := strings.TrimSpace(branchID)
	if branch == "" || !isUUID(branch) {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required and must be a valid UUID.")
		return "", false
	}
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Admin {
		return branch, true
	}
	if len(p.Branches) == 0 {
		writeProblem(w, http.StatusForbidden, "branch_scope", "The token has no branch list for this branch.")
		return "", false
	}
	for _, allowed := range p.Branches {
		if strings.TrimSpace(allowed) == "*" || strings.EqualFold(allowed, branch) {
			return branch, true
		}
	}
	writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
	return "", false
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
	var ruleErr *RuleError
	switch {
	case errors.As(err, &ruleErr):
		writeProblem(w, http.StatusConflict, ruleErr.Code, ruleErr.Message)
	case errors.Is(err, ErrOpConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "state_conflict", "Go-live records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The go-live record was not found.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "go_live_not_configured", "The go-live service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("go-live route failure", "kind", fmt.Sprintf("%T", err))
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
