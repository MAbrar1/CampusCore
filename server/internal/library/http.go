// HTTP routes for library circulation and visitor management (FAM-12).
//
// Library reads need library.read; catalogue, policy and circulation changes
// need library.write. Visitor reads need visitors.read and visitor changes
// need visitors.write. Tenant identity comes from the verified principal and
// the branch from the token's branch list.
package library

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
	mux.HandleFunc("GET /v1/library", s.overview)
	mux.HandleFunc("POST /v1/library/books", s.addBook)
	mux.HandleFunc("POST /v1/library/policy", s.setPolicy)
	mux.HandleFunc("POST /v1/library/issues", s.issueBook)
	mux.HandleFunc("POST /v1/library/loans/{loanId}/return", s.returnLoan)
	mux.HandleFunc("POST /v1/library/overdue-check", s.runOverdue)
	mux.HandleFunc("POST /v1/library/visitors", s.preRegisterVisitor)
	mux.HandleFunc("POST /v1/library/visitors/{visitId}/checkin", s.checkInVisitor)
	mux.HandleFunc("POST /v1/library/visitors/{visitId}/checkout", s.checkOutVisitor)
	mux.HandleFunc("POST /v1/library/blocklist", s.addBlocklistEntry)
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
	canLibrary := s.allowed(r, ActionRead)
	canVisitors := s.allowed(r, ActionVisitors)
	if !canLibrary && !canVisitors {
		writeProblem(w, http.StatusForbidden, "permission_denied", "You do not have permission for this action.")
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Overview(r.Context(), p.TenantID, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	if !canLibrary {
		view.Books = []Book{}
		view.Loans = []Loan{}
		view.Fines = []Fine{}
		view.Reminders = []Reminder{}
		view.Policy = Policy{}
		view.AuditCount = 0
	}
	if !canVisitors {
		view.Visits = []Visit{}
		view.HostNotices = []HostNotice{}
		view.Blocklist = []BlocklistEntry{}
		if canLibrary {
			view.AuditCount = len(view.Fines) + len(view.Reminders)
		}
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) addBook(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body BookInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AddBook(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) setPolicy(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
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
	result, err := s.Service.SetPolicy(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) issueBook(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body IssueInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.IssueBook(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) returnLoan(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body ActionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.ReturnLoan(r.Context(), tenant, branch, subject(r), r.PathValue("loanId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) runOverdue(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body ActionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RunOverdue(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) preRegisterVisitor(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionVisitEdit)
	if !ok {
		return
	}
	var body VisitorInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.PreRegisterVisitor(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) checkInVisitor(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionVisitEdit)
	if !ok {
		return
	}
	var body CheckInInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.CheckInVisitor(r.Context(), tenant, branch, subject(r), r.PathValue("visitId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) checkOutVisitor(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionVisitEdit)
	if !ok {
		return
	}
	var body ActionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.CheckOutVisitor(r.Context(), tenant, branch, subject(r), r.PathValue("visitId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) addBlocklistEntry(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionVisitEdit)
	if !ok {
		return
	}
	var body BlocklistInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AddBlocklistEntry(r.Context(), tenant, branch, subject(r), body)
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
		writeProblem(w, http.StatusConflict, "state_conflict", "Library records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The library record was not found.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "library_not_configured", "The library service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("library route failure", "kind", fmt.Sprintf("%T", err))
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
