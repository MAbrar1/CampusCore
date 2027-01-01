// HTTP routes for C-09 defaulter management.
//
// Reads need fees.defaulter.read and commands need fees.defaulter.manage.
// Tenant identity comes from the verified principal; the branch is checked
// against the token branch list. A platform principal cannot call these routes.
package fees_accounts_and_cash

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const maxBodyBytes = 512 << 10

type Server struct {
	Service *Service
	log     *slog.Logger
}

func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStoreClosed
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Service: &Service{Store: store}, log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/fees/defaulters", s.overview)
	mux.HandleFunc("POST /v1/fees/defaulters/stages", s.recordStage)
	mux.HandleFunc("POST /v1/fees/defaulters/promises", s.createPromise)
	mux.HandleFunc("POST /v1/fees/defaulters/promises/{promiseId}/decisions", s.decidePromise)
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
	asOf := s.Service.NowTime()
	if raw := strings.TrimSpace(r.URL.Query().Get("asOf")); raw != "" {
		parsed, err := time.Parse("2006-01-02", raw)
		if err != nil {
			writeProblem(w, http.StatusBadRequest, "invalid_date", "asOf must be YYYY-MM-DD.")
			return
		}
		asOf = parsed.UTC()
	}
	view, err := s.Service.Overview(r.Context(), tenant, branch, asOf)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

type stageRequest struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	Stage       string `json:"stage"`
	Message     string `json:"message"`
}

func (s *Server) recordStage(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body stageRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	ev, replayed, err := s.Service.RecordStage(r.Context(), tenant, branch, subject(r), StageInput{
		OperationID: body.OperationID, StudentID: body.StudentID, Stage: body.Stage, Message: body.Message,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if replayed {
		status = http.StatusOK
	}
	writeJSON(w, status, StageCommandResult{Event: StageEventViewOf(ev), Replayed: replayed})
}

type promiseRequest struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	PromisedOn  string `json:"promisedOn"`
	Note        string `json:"note"`
}

func (s *Server) createPromise(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body promiseRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	promise, replayed, err := s.Service.CreatePromise(r.Context(), tenant, branch, subject(r), PromiseInput{
		OperationID: body.OperationID, StudentID: body.StudentID, AmountMinor: body.AmountMinor,
		Currency: body.Currency, PromisedOn: body.PromisedOn, Note: body.Note,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if replayed {
		status = http.StatusOK
	}
	writeJSON(w, status, PromiseCommandResult{Promise: promise, Replayed: replayed})
}

type decisionRequest struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Decision    string `json:"decision"`
	Note        string `json:"note"`
}

func (s *Server) decidePromise(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body decisionRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	promiseID := strings.TrimSpace(r.PathValue("promiseId"))
	promise, replayed, err := s.Service.DecidePromise(r.Context(), tenant, branch, subject(r), promiseID, PromiseDecision{
		OperationID: body.OperationID, Decision: body.Decision, Note: body.Note,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, PromiseCommandResult{Promise: promise, Replayed: replayed})
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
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

// branchScope validates the requested branch against the token branch list.
func branchScope(w http.ResponseWriter, r *http.Request, branchID string) (string, bool) {
	branch := strings.TrimSpace(branchID)
	if branch == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required.")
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
	switch {
	case errors.Is(err, ErrOperationConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrStageSkipped):
		writeProblem(w, http.StatusConflict, "stage_skipped", "The next ladder stage is not due yet or must follow the earlier stage.")
	case errors.Is(err, ErrStageAlready):
		writeProblem(w, http.StatusConflict, "stage_already_recorded", "This ladder stage is already recorded for the student.")
	case errors.Is(err, ErrNoDues):
		writeProblem(w, http.StatusConflict, "no_overdue_dues", "The student has no overdue balance in this branch.")
	case errors.Is(err, ErrPromiseNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The promise-to-pay was not found.")
	case errors.Is(err, ErrPromiseDecided):
		writeProblem(w, http.StatusConflict, "promise_already_decided", "The promise-to-pay is already decided.")
	case errors.Is(err, ErrPromiseOpen):
		writeProblem(w, http.StatusConflict, "promise_already_open", "The student already has an open promise-to-pay.")
	case errors.Is(err, ErrPromiseAmount):
		writeProblem(w, http.StatusBadRequest, "invalid_amount", "The promise amount must be positive and not above the overdue balance.")
	case errors.Is(err, ErrUnsafeTone):
		writeProblem(w, http.StatusBadRequest, "unsafe_tone", "The message must not shame or threaten the family.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStoreClosed):
		writeProblem(w, http.StatusServiceUnavailable, "defaulters_not_configured", "The defaulter service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("defaulter route failure", "type", fmt.Sprintf("%T", err))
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
