// HTTP routes for the teacher app (DAY-05).
//
// The tenant comes from the verified principal and the branch from the token's
// branch list. Marks publish appends a revision; an earlier revision is never
// edited. The database repeats the append-only rule and one revision per row.
package teacher

import (
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	// ActionRead reads the teacher today view and marks sheets.
	ActionRead = "marks.read"
	// ActionWrite publishes a marks revision.
	ActionWrite = "marks.write"

	maxBodyBytes = 1 << 20
)

// Server mounts the teacher routes.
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

// Mount registers the routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/teacher/today", s.today)
	mux.HandleFunc("GET /v1/teacher/marks", s.marks)
	mux.HandleFunc("POST /v1/teacher/marks", s.submitMarks)
}

type submitMarksBody struct {
	BranchID     string          `json:"branchId"`
	ClassGroupID string          `json:"classGroupId"`
	AssessmentID string          `json:"assessmentId"`
	Revision     int             `json:"revision"`
	Marks        map[string]*int `json:"marks"`
	Reason       string          `json:"reason"`
	OperationID  string          `json:"operationId"`
}

func (s *Server) today(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	day, err := s.Service.Today(r.Context(), tenant, branch, r.URL.Query().Get("date"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, day)
}

func (s *Server) marks(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	query := r.URL.Query()
	sheet, err := s.Service.Marks(r.Context(), tenant, branch,
		query.Get("classGroupId"), query.Get("assessmentId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, sheet)
}

func (s *Server) submitMarks(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body submitMarksBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	revision, err := s.Service.SubmitMarks(r.Context(), tenant, branch, subject(r), SubmitInput{
		BranchID: branch, ClassGroupID: body.ClassGroupID, AssessmentID: body.AssessmentID,
		Revision: body.Revision, Marks: body.Marks, Reason: body.Reason, OperationID: body.OperationID,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, revision)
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
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required and must be valid ids.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrRevisionConflict):
		writeProblem(w, http.StatusConflict, "revision_conflict", "The marks sheet changed. Load the latest revision before saving.")
	case errors.Is(err, ErrOperationConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used for another revision.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No such class assessment exists in this branch.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "teacher_not_configured", "The teacher app is not configured on this server.")
	default:
		s.log.Error("teacher route failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	})
}
