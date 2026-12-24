// HTTP routes for consent, data-subject requests, policies and legal templates
// (FAM-14: O-05, O-06, O-04, O-08). Each section has its own permission and the
// overview strips sections the caller cannot read. Every request-desk read is
// access-logged. Tenant identity comes from the verified principal and the
// branch from the token's branch list.
package consent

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
	mux.HandleFunc("GET /v1/consent", s.overview)
	mux.HandleFunc("POST /v1/consent/records", s.recordConsent)
	mux.HandleFunc("POST /v1/consent/media-deletions/{deletionId}/complete", s.completeMediaDeletion)
	mux.HandleFunc("POST /v1/consent/dsr", s.createRequest)
	mux.HandleFunc("POST /v1/consent/dsr/{requestId}/events", s.appendRequestEvent)
	mux.HandleFunc("POST /v1/consent/policies", s.publishPolicy)
	mux.HandleFunc("POST /v1/consent/policies/{policyVersionId}/acknowledge", s.acknowledgePolicy)
	mux.HandleFunc("POST /v1/consent/legal/templates", s.createLegalTemplate)
	mux.HandleFunc("POST /v1/consent/legal/templates/{templateId}/reviews", s.reviewLegalTemplate)
}

type Sections struct {
	Consent bool
	DSR     bool
	Policy  bool
	Legal   bool
}

func (r Sections) any() bool { return r.Consent || r.DSR || r.Policy || r.Legal }

func (s *Server) overview(w http.ResponseWriter, r *http.Request) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return
	}
	sections := Sections{
		Consent: s.allowed(r, ActionConsentRead),
		DSR:     s.allowed(r, ActionDSRRead),
		Policy:  s.allowed(r, ActionPolicyRead),
		Legal:   s.allowed(r, ActionLegalRead),
	}
	if !sections.any() {
		writeProblem(w, http.StatusForbidden, "permission_denied", "You do not have permission for this action.")
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Overview(r.Context(), p.TenantID, branch, subject(r), Sections{
		Consent: sections.Consent, DSR: sections.DSR, Policy: sections.Policy, Legal: sections.Legal,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) recordConsent(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionConsentWrite)
	if !ok {
		return
	}
	var body ConsentInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RecordConsent(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) completeMediaDeletion(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionConsentWrite)
	if !ok {
		return
	}
	var body MediaCompleteInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.CompleteMediaDeletion(r.Context(), tenant, branch, subject(r), r.PathValue("deletionId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) createRequest(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionDSRWrite)
	if !ok {
		return
	}
	var body DSRInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.CreateRequest(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) appendRequestEvent(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionDSRWrite)
	if !ok {
		return
	}
	var body DSREventInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AppendRequestEvent(r.Context(), tenant, branch, subject(r), r.PathValue("requestId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) publishPolicy(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionPolicyWrite)
	if !ok {
		return
	}
	var body PolicyInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.PublishPolicy(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) acknowledgePolicy(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionPolicyRead)
	if !ok {
		return
	}
	var body AcknowledgeInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AcknowledgePolicy(r.Context(), tenant, branch, subject(r), r.PathValue("policyVersionId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) createLegalTemplate(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionLegalWrite)
	if !ok {
		return
	}
	var body LegalInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.CreateLegalTemplate(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) reviewLegalTemplate(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionLegalWrite)
	if !ok {
		return
	}
	var body LegalReviewInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.ReviewLegalTemplate(r.Context(), tenant, branch, subject(r), r.PathValue("templateId"), body)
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

func (s *Server) allowed(r *http.Request, action string) bool {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil || p.Platform || strings.TrimSpace(p.TenantID) == "" {
		return false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	return decision.Allow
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
		writeProblem(w, http.StatusConflict, "state_conflict", "Consent and governance records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The record was not found.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "consent_not_configured", "The consent service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("consent route failure", "kind", fmt.Sprintf("%T", err))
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
