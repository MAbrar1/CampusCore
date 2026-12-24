// HTTP routes for the attendance register (DAY-03, D-01 and D-02).
//
// Marking appends one event; reading returns the derived register with the full
// history for every student. The tenant comes from the verified principal and
// the branch from the token's branch list.
package attendance

import (
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	// ActionMark records attendance events.
	ActionMark = "attendance.write"
	// ActionRead reads the derived register and history.
	ActionRead = "attendance.read"

	maxBodyBytes = 1 << 20
)

// Server mounts the attendance routes.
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
	mux.HandleFunc("POST /v1/attendance/events", s.mark)
	mux.HandleFunc("GET /v1/attendance/register", s.register)
	mux.HandleFunc("GET /v1/attendance/roster", s.roster)
}

type markBody struct {
	BranchID     string `json:"branchId"`
	ClassGroupID string `json:"classGroupId"`
	SessionDate  string `json:"sessionDate"`
	SessionCode  string `json:"sessionCode"`
	StudentID    string `json:"studentId"`
	Status       string `json:"status"`
	Reason       string `json:"reason"`
	Source       string `json:"source"`
	EventAt      string `json:"eventAt"`
	OperationID  string `json:"operationId"`
}

func (s *Server) mark(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionMark)
	if !ok {
		return
	}
	var body markBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	var eventAt time.Time
	if raw := strings.TrimSpace(body.EventAt); raw != "" {
		parsed, err := time.Parse(time.RFC3339Nano, raw)
		if err != nil {
			writeProblem(w, http.StatusBadRequest, "invalid_event_at", "eventAt must be an RFC 3339 time.")
			return
		}
		eventAt = parsed.UTC()
	}
	principal := httpx.PrincipalFrom(r.Context())
	result, err := s.Service.Mark(r.Context(), tenant, MarkInput{
		BranchID: branch, ClassGroupID: body.ClassGroupID,
		SessionDate: body.SessionDate, SessionCode: body.SessionCode,
		StudentID: body.StudentID, Status: body.Status,
		ActorUserID: principal.Subject, Reason: body.Reason, Source: body.Source,
		EventAt: eventAt, OperationID: body.OperationID,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) register(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	register, err := s.Service.Register(r.Context(), tenant, branch, r.URL.Query().Get("sessionId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, register)
}

func (s *Server) roster(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	query := r.URL.Query()
	roster, err := s.Service.Roster(r.Context(), tenant, branch, query.Get("classGroupId"), query.Get("date"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, roster)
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
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used for another mark.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No such attendance record in this branch.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "attendance_not_configured", "Attendance is not configured on this server.")
	default:
		s.log.Error("attendance failure", "error", err)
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
