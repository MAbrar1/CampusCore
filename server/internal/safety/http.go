// HTTP routes for incidents, child protection, counselling and the health room
// (FAM-13: N-03, N-04, N-05, N-06). Each section has its own purpose-bound
// read and write permission; the overview strips sections the caller cannot
// read. Tenant identity comes from the verified principal and the branch from
// the token's branch list.
package safety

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
	mux.HandleFunc("GET /v1/safety", s.overview)
	mux.HandleFunc("POST /v1/safety/incidents", s.recordIncident)
	mux.HandleFunc("POST /v1/safety/incidents/{incidentId}/followups", s.addIncidentFollowUp)
	mux.HandleFunc("POST /v1/safety/protection/cases", s.openProtectionCase)
	mux.HandleFunc("POST /v1/safety/protection/cases/{caseId}/steps", s.addProtectionStep)
	mux.HandleFunc("POST /v1/safety/counselling/sessions", s.recordCounsellingSession)
	mux.HandleFunc("POST /v1/safety/health/consent", s.recordHealthConsent)
	mux.HandleFunc("POST /v1/safety/health/visits", s.recordHealthVisit)
	mux.HandleFunc("POST /v1/safety/health/medications", s.recordMedication)
	mux.HandleFunc("POST /v1/safety/health/reminders", s.addHealthReminder)
	mux.HandleFunc("POST /v1/safety/health/cards", s.recordEmergencyCard)
	mux.HandleFunc("POST /v1/safety/health/outbreaks", s.flagOutbreak)
}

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
	allowed := Sections{
		Incidents:   s.allowed(r, ActionIncidentsRead),
		Protection:  s.allowed(r, ActionProtectionRead),
		Counselling: s.allowed(r, ActionCounsellingRead),
		Health:      s.allowed(r, ActionHealthRead),
	}
	if !allowed.any() {
		writeProblem(w, http.StatusForbidden, "permission_denied", "You do not have permission for this action.")
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Overview(r.Context(), p.TenantID, branch, subject(r), allowed)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) recordIncident(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionIncidentsWrite)
	if !ok {
		return
	}
	var body IncidentInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RecordIncident(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) addIncidentFollowUp(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionIncidentsWrite)
	if !ok {
		return
	}
	var body FollowUpInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AddIncidentFollowUp(r.Context(), tenant, branch, subject(r), r.PathValue("incidentId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) openProtectionCase(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionProtectionWrite)
	if !ok {
		return
	}
	var body ProtectionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.OpenProtectionCase(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) addProtectionStep(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionProtectionWrite)
	if !ok {
		return
	}
	var body ProtectionStepInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AddProtectionStep(r.Context(), tenant, branch, subject(r), r.PathValue("caseId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) recordCounsellingSession(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionCounsellingWrite)
	if !ok {
		return
	}
	var body CounsellingInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RecordCounsellingSession(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) recordHealthConsent(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionHealthWrite)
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
	result, err := s.Service.RecordHealthConsent(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) recordHealthVisit(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionHealthWrite)
	if !ok {
		return
	}
	var body HealthVisitInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RecordHealthVisit(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) recordMedication(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionHealthWrite)
	if !ok {
		return
	}
	var body MedicationInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RecordMedication(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) addHealthReminder(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionHealthWrite)
	if !ok {
		return
	}
	var body ReminderInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AddHealthReminder(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) recordEmergencyCard(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionHealthWrite)
	if !ok {
		return
	}
	var body EmergencyCardInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RecordEmergencyCard(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) flagOutbreak(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionHealthWrite)
	if !ok {
		return
	}
	var body OutbreakInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.FlagOutbreak(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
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
		writeProblem(w, http.StatusConflict, "state_conflict", "Safety records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The safety record was not found.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "safety_not_configured", "The safety service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("safety route failure", "kind", fmt.Sprintf("%T", err))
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
