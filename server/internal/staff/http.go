// HTTP routes for the staff records and leave family (FAM-07).
//
// Reads need staff.read; writes, leave decisions, alerts and staff documents
// need staff.write. Tenant identity comes from the verified principal and the
// branch from the token's branch list.
package staff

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

const (
	// ActionRead reads staff profiles, attendance, leave and requests.
	ActionRead = "staff.read"
	// ActionWrite maintains staff records, documents, leave and alerts.
	ActionWrite  = "staff.write"
	maxBodyBytes = 1 << 20
)

// Server mounts the staff routes.
type Server struct {
	Service *Service
	log     *slog.Logger
}

// NewServer needs a store. A nil logger uses the default logger.
func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Service: &Service{Store: store}, log: logger}, nil
}

// Mount registers the staff routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/staff", s.overview)
	mux.HandleFunc("POST /v1/staff/profiles", s.saveProfile)
	mux.HandleFunc("POST /v1/staff/profiles/{staffId}/documents", s.uploadDocument)
	mux.HandleFunc("GET /v1/staff/profiles/{staffId}/documents", s.listDocuments)
	mux.HandleFunc("POST /v1/staff/attendance", s.recordAttendance)
	mux.HandleFunc("POST /v1/staff/leaves", s.createLeave)
	mux.HandleFunc("POST /v1/staff/leaves/{leaveId}/decide", s.decideLeave)
	mux.HandleFunc("POST /v1/staff/requests", s.createRequest)
	mux.HandleFunc("POST /v1/staff/requests/{requestId}/decide", s.decideRequest)
	mux.HandleFunc("POST /v1/staff/alerts/contracts", s.runContractAlerts)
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
	// Sensitive document metadata is only visible together with staff.write.
	view, err := s.Service.Overview(r.Context(), tenant, branch, s.allowed(r, ActionWrite))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) saveProfile(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body ProfileInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	profile, err := s.Service.SaveProfile(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, profile)
}

func (s *Server) uploadDocument(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body DocumentInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	document, err := s.Service.UploadDocument(r.Context(), tenant, branch, subject(r), r.PathValue("staffId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, document)
}

func (s *Server) listDocuments(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	staffID := strings.TrimSpace(r.PathValue("staffId"))
	if !isUUID(staffID) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "staffId is required and must be a valid UUID.")
		return
	}
	view, err := s.Service.Overview(r.Context(), tenant, branch, true)
	if err != nil {
		s.fail(w, err)
		return
	}
	items := []Document{}
	for _, document := range view.Documents {
		if document.StaffID == staffID {
			items = append(items, document)
		}
	}
	writeJSON(w, http.StatusOK, items)
}

func (s *Server) recordAttendance(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body AttendanceInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	record, err := s.Service.RecordAttendance(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, record)
}

func (s *Server) createLeave(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body LeaveInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	leave, err := s.Service.CreateLeave(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, leave)
}

func (s *Server) decideLeave(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body DecisionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	leave, err := s.Service.DecideLeave(r.Context(), tenant, branch, subject(r), r.PathValue("leaveId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, leave)
}

func (s *Server) createRequest(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body SelfServiceInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	request, err := s.Service.CreateRequest(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, request)
}

func (s *Server) decideRequest(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body DecisionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	request, err := s.Service.DecideRequest(r.Context(), tenant, branch, subject(r), r.PathValue("requestId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, request)
}

func (s *Server) runContractAlerts(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body AlertRunInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	alerts, err := s.Service.RunContractAlerts(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, alerts)
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

func (s *Server) principal(r *http.Request) *httpx.Principal {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		return nil
	}
	return p
}

func (s *Server) allowed(r *http.Request, action string) bool {
	p := s.principal(r)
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
	p := s.principal(r)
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
	var rule *RuleError
	switch {
	case errors.As(err, &rule):
		writeProblem(w, http.StatusConflict, rule.Code, rule.Message)
	case errors.Is(err, ErrOpConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "conflict", "The record changed on another device. Refresh before you try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The staff record does not exist in this branch.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required and must be valid ids.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrVault), errors.Is(err, ErrVaultCrypto):
		writeProblem(w, http.StatusServiceUnavailable, "staff_vault_unavailable", "The staff vault is not available on this server.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "staff_not_configured", "The staff service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("staff route failure", "kind", fmt.Sprintf("%T", err))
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
