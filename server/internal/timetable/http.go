// HTTP routes for the timetable and academic calendar family (FAM-04).
//
// Tenant identity comes from the verified principal and the branch from the
// token's branch list. Reads need marks.read and writes need marks.write. The
// ICS subscription route is a capability URL for phone calendars and contains
// no personal data.
package timetable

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
	// ActionRead reads timetable, calendar and assessment routes.
	ActionRead = "marks.read"
	// ActionWrite publishes timetables and saves calendars and assessments.
	ActionWrite  = "marks.write"
	maxBodyBytes = 1 << 20
)

// Server mounts the timetable routes.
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
	svc := &Service{Store: store}
	if parents, ok := store.(ParentDirectory); ok {
		svc.Parents = parents
	}
	return &Server{Service: svc, log: logger}, nil
}

// Mount registers the authenticated routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/timetable", s.timetable)
	mux.HandleFunc("POST /v1/timetable/publish", s.publishTimetable)
	mux.HandleFunc("GET /v1/timetable/calendar", s.calendar)
	mux.HandleFunc("PUT /v1/timetable/calendar", s.saveCalendar)
	mux.HandleFunc("POST /v1/timetable/calendar/closures", s.addClosure)
	mux.HandleFunc("GET /v1/timetable/calendar/teaching-days", s.teachingDays)
	mux.HandleFunc("GET /v1/timetable/calendar/timings", s.effectiveTiming)
	mux.HandleFunc("GET /v1/timetable/calendar/ics", s.calendarICS)
	mux.HandleFunc("GET /v1/timetable/assessments", s.assessments)
	mux.HandleFunc("PUT /v1/timetable/assessments", s.saveAssessments)
}

// MountPublic registers only the capability-token ICS route for phone
// calendar subscriptions. It must not expose any staff route.
func (s *Server) MountPublic(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/timetable/calendar/ics", s.calendarICS)
}

type publishBody struct {
	BranchID           string              `json:"branchId"`
	OperationID        string              `json:"operationId"`
	Days               []int               `json:"days"`
	Periods            []Period            `json:"periods"`
	Entries            []TimetableEntry    `json:"entries"`
	TeacherConstraints []TeacherConstraint `json:"teacherConstraints"`
}

type calendarBody struct {
	BranchID    string          `json:"branchId"`
	OperationID string          `json:"operationId"`
	Terms       []Term          `json:"terms"`
	Events      []CalendarEvent `json:"events"`
	Timings     Timings         `json:"timings"`
	Ramadan     RamadanWindow   `json:"ramadan"`
	WorkingDays []int           `json:"workingDays"`
}

type assessmentsBody struct {
	BranchID    string            `json:"branchId"`
	OperationID string            `json:"operationId"`
	Cycles      []AssessmentCycle `json:"cycles"`
}

type closureBody struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Date        string `json:"date"`
	Reason      string `json:"reason"`
}

func (s *Server) timetable(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Timetable(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) publishTimetable(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body publishBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	view, err := s.Service.PublishTimetable(r.Context(), tenant, branch, subject(r), PublishInput{
		OperationID: body.OperationID, Days: body.Days, Periods: body.Periods,
		Entries: body.Entries, TeacherConstraints: body.TeacherConstraints,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) calendar(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Calendar(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) saveCalendar(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body calendarBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	view, err := s.Service.SaveCalendar(r.Context(), tenant, branch, subject(r), CalendarInput{
		OperationID: body.OperationID,
		Calendar: Calendar{
			Terms: body.Terms, Events: body.Events, Timings: body.Timings,
			Ramadan: body.Ramadan, WorkingDays: body.WorkingDays,
		},
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) addClosure(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body closureBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.AddClosure(r.Context(), tenant, branch, subject(r), ClosureInput{
		OperationID: body.OperationID, Date: body.Date, Reason: body.Reason,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) teachingDays(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	result, err := s.Service.TeachingDays(r.Context(), tenant, branch, r.URL.Query().Get("from"), r.URL.Query().Get("to"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) effectiveTiming(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	window, err := s.Service.EffectiveTiming(r.Context(), tenant, branch, r.URL.Query().Get("date"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, window)
}

func (s *Server) calendarICS(w http.ResponseWriter, r *http.Request) {
	// The token travels in the query string because httpx logs request paths.
	payload, err := s.Service.CalendarICS(r.Context(), r.URL.Query().Get("token"))
	if err != nil {
		s.fail(w, err)
		return
	}
	w.Header().Set("Content-Type", "text/calendar; charset=utf-8")
	w.Header().Set("Content-Disposition", `inline; filename="academic-calendar.ics"`)
	w.Header().Set("Cache-Control", "private, no-store")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(payload))
}

func (s *Server) assessments(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Assessments(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) saveAssessments(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body assessmentsBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	view, err := s.Service.SaveAssessments(r.Context(), tenant, branch, subject(r), AssessmentsInput{
		OperationID: body.OperationID, Cycles: body.Cycles,
	})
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
	var clash *ClashError
	switch {
	case errors.As(err, &clash):
		writeProblem(w, http.StatusConflict, clash.Code, clash.Error())
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required and must be valid ids.")
	case errors.Is(err, ErrOperationConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "conflict", "The record changed on another device. Refresh before you try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The timetable record does not exist in this branch.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrNoticeDispatch):
		writeProblem(w, http.StatusBadGateway, "notice_dispatch_failed", "The timetable change was saved, but a parent notice could not be sent. Retry with the same operation id.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "timetable_not_configured", "The timetable service is not configured on this server.")
	default:
		// Log the error type only: driver errors can include row values.
		s.log.Error("timetable route failure", "kind", fmt.Sprintf("%T", err))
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
