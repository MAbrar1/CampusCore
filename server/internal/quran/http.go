// HTTP routes for the Quran and Hifz progress family (FAM-06).
//
// Tenant identity comes from the verified principal and the branch from the
// token's branch list. Reads need marks.read; writes need marks.write.
package quran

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
	// ActionRead reads Quran progress and parent views.
	ActionRead = "marks.read"
	// ActionWrite records logs, assignments, revision plans and policy.
	ActionWrite  = "marks.write"
	maxBodyBytes = 1 << 20
)

// Server mounts the Quran routes.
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

// Mount registers the authenticated Quran routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/quran", s.overview)
	mux.HandleFunc("POST /v1/quran/logs", s.recordLog)
	mux.HandleFunc("GET /v1/quran/students/{studentId}/progress", s.progress)
	mux.HandleFunc("POST /v1/quran/assignments", s.assignQari)
	mux.HandleFunc("POST /v1/quran/revisions", s.saveRevision)
	mux.HandleFunc("POST /v1/quran/revisions/{revisionId}/review", s.reviewRevision)
	mux.HandleFunc("PUT /v1/quran/parent-policy", s.saveParentPolicy)
}

// MountParent registers the guardian route. It uses the opaque parent session
// token in X-Parent-Session, not a staff bearer token.
func (s *Server) MountParent(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/quran/parent/{studentId}", s.parentView)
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

func (s *Server) recordLog(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body LogInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	entry, err := s.Service.RecordLog(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, entry)
}

func (s *Server) progress(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.StudentProgress(r.Context(), tenant, branch, r.PathValue("studentId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) assignQari(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body AssignInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AssignQari(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) saveRevision(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body RevisionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	item, err := s.Service.SaveRevision(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, item)
}

func (s *Server) reviewRevision(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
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
	item, err := s.Service.ReviewRevision(r.Context(), tenant, branch, subject(r), r.PathValue("revisionId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, item)
}

func (s *Server) saveParentPolicy(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body ParentPolicyInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	policy, err := s.Service.SetParentPolicy(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, policy)
}

func (s *Server) parentView(w http.ResponseWriter, r *http.Request) {
	view, err := s.Service.ParentViewForGuardian(r.Context(), r.Header.Get("X-Parent-Session"),
		r.URL.Query().Get("guardianId"), r.PathValue("studentId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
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
		writeProblem(w, http.StatusNotFound, "not_found", "The Quran record does not exist in this branch.")
	case errors.Is(err, ErrParentSession):
		writeProblem(w, http.StatusUnauthorized, "parent_session_invalid", "The parent session is missing, expired or invalid.")
	case errors.Is(err, ErrParentScope):
		writeProblem(w, http.StatusForbidden, "scope_denied", "This child is not linked to your guardian profile.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required and must be valid ids.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "quran_not_configured", "The Quran service is not configured on this server.")
	default:
		s.log.Error("quran route failure", "kind", fmt.Sprintf("%T", err))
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
