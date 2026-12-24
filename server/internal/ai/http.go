// HTTP routes for the AI gateway and safeguards family (FAM-17: R-01, R-02,
// R-03). Every route needs a verified staff token and tenant scope; management
// routes need ai.manage, the gateway needs ai.use, review needs ai.review and
// reads need ai.read. Tenant identity comes from the verified principal and the
// branch from the token's branch list.
package ai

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

// Server mounts the AI governance routes.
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

// Mount registers the authenticated AI routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/ai", s.overview)
	mux.HandleFunc("POST /v1/ai/settings", s.configureSettings)
	mux.HandleFunc("POST /v1/ai/providers", s.upsertProvider)
	mux.HandleFunc("POST /v1/ai/skills", s.upsertSkill)
	mux.HandleFunc("POST /v1/ai/gateway/invoke", s.invoke)
	mux.HandleFunc("POST /v1/ai/drafts/{draftId}/review", s.reviewDraft)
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
	view, err := s.Service.Overview(r.Context(), tenant, branch, subject(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) configureSettings(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body SettingsInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.ConfigureSettings(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) upsertProvider(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body ProviderInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.UpsertProvider(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) upsertSkill(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body SkillInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.UpsertSkill(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) invoke(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionUse)
	if !ok {
		return
	}
	var body InvokeInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.Invoke(r.Context(), tenant, branch, caller(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) reviewDraft(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionReview)
	if !ok {
		return
	}
	var body ReviewInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.ReviewDraft(r.Context(), tenant, branch, subject(r), r.PathValue("draftId"), body)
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

func caller(r *http.Request) Caller {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		return Caller{}
	}
	return Caller{ID: strings.TrimSpace(p.Subject), Roles: append([]string(nil), p.Roles...)}
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return "", false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return "", false
	}
	return p.TenantID, true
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
	if p.Admin || len(p.Branches) == 0 {
		return branch, true
	}
	for _, permitted := range p.Branches {
		if strings.TrimSpace(permitted) == "*" || strings.EqualFold(permitted, branch) {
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
		writeProblem(w, http.StatusConflict, "state_conflict", "AI records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No AI record matches those details.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "ai_not_configured", "The AI service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("ai route failure", "kind", fmt.Sprintf("%T", err))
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
