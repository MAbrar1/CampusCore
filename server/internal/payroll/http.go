// HTTP routes for the payroll core family (FAM-09).
//
// Reads need payroll.read; setup and run writes need payroll.write; approval
// and release need payroll.approve. Tenant identity comes from the verified
// principal and the branch from the token's branch list.
package payroll

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"strings"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	ActionRead    = "payroll.read"
	ActionWrite   = "payroll.write"
	ActionApprove = "payroll.approve"

	maxBodyBytes = 1 << 20
)

// Server mounts the payroll routes.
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

// Mount registers the payroll routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/payroll", s.overview)
	mux.HandleFunc("GET /v1/payroll/advisory", s.advisory)
	mux.HandleFunc("POST /v1/payroll/salaries", s.setSalary)
	mux.HandleFunc("POST /v1/payroll/rules", s.setRules)
	mux.HandleFunc("POST /v1/payroll/runs", s.runPayroll)
	mux.HandleFunc("POST /v1/payroll/runs/{runId}/approve", s.approveRun)
	mux.HandleFunc("POST /v1/payroll/runs/{runId}/release", s.releaseRun)
	mux.HandleFunc("POST /v1/payroll/runs/{runId}/payslips/{staffId}/status", s.setPayslipStatus)
	mux.HandleFunc("POST /v1/payroll/runs/{runId}/payslips/{staffId}/confirm", s.confirmPayslip)
	mux.HandleFunc("POST /v1/payroll/runs/{runId}/payslips/{staffId}/open", s.openPayslip)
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
	view, err := s.Service.Overview(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) advisory(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	taxable := int64(0)
	if raw := strings.TrimSpace(r.URL.Query().Get("taxablePaisa")); raw != "" {
		parsed, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || parsed < 0 {
			writeProblem(w, http.StatusBadRequest, "invalid_request", "taxablePaisa must be a non-negative integer.")
			return
		}
		taxable = parsed
	}
	advisory, err := s.Service.Advisory(r.Context(), tenant, branch, r.URL.Query().Get("period"), taxable)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, advisory)
}

func (s *Server) setSalary(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body SalaryInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	profile, err := s.Service.SetSalary(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, profile)
}

func (s *Server) setRules(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body RulesInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	rules, err := s.Service.SetRules(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, rules)
}

func (s *Server) runPayroll(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body RunInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	run, err := s.Service.RunPayroll(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if body.DryRun {
		status = http.StatusOK
	}
	writeJSON(w, status, run)
}

func (s *Server) approveRun(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body ApprovalInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	run, err := s.Service.ApproveRun(r.Context(), tenant, branch, subject(r), r.PathValue("runId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, run)
}

func (s *Server) releaseRun(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body ReleaseInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	run, err := s.Service.ReleaseRun(r.Context(), tenant, branch, subject(r), r.PathValue("runId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, run)
}

func (s *Server) setPayslipStatus(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body PayslipStatusInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	line, err := s.Service.SetPayslipStatus(r.Context(), tenant, branch, subject(r), r.PathValue("runId"), r.PathValue("staffId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, line)
}

func (s *Server) confirmPayslip(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body PayslipConfirmInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	line, err := s.Service.ConfirmPayslip(r.Context(), tenant, branch, subject(r), r.PathValue("runId"), r.PathValue("staffId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, line)
}

func (s *Server) openPayslip(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	var body PayslipOpenInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	doc, err := s.Service.OpenPayslip(r.Context(), tenant, branch, subject(r), r.PathValue("runId"), r.PathValue("staffId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, doc)
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

func (s *Server) principal(r *http.Request) *httpx.Principal {
	return httpx.PrincipalFrom(r.Context())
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
		writeProblem(w, http.StatusNotFound, "not_found", "The payroll record does not exist in this branch.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required and must be valid ids.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "payroll_not_configured", "The payroll service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("payroll route failure", "kind", fmt.Sprintf("%T", err))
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
