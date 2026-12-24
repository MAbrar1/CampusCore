// HTTP routes for the academics family (FAM-03: E-01, E-03, E-04).
//
// The tenant comes from the verified principal and the branch from the token's
// branch list. Reads need marks.read and writes need marks.write (the existing
// academic permissions in the identity role table). No PII is written to logs.
package academics

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	// ActionRead reads diary, grading and report card routes.
	ActionRead = "marks.read"
	// ActionWrite saves grading, diary entries and report card batches.
	ActionWrite  = "marks.write"
	maxBodyBytes = 1 << 20
)

// Server mounts the academics routes.
type Server struct {
	Service      *Service
	log          *slog.Logger
	VerifyLimit  int
	VerifyWindow time.Duration
	verifyMu     sync.Mutex
	verifyHits   map[string]verifyWindow
	verifyNow    func() time.Time
}

// NewServer needs a store. A nil logger uses the default logger.
func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{
		Service: &Service{Store: store}, log: logger,
		VerifyLimit: 20, VerifyWindow: time.Minute,
		verifyHits: make(map[string]verifyWindow),
	}, nil
}

// Mount registers the routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/academics/grading", s.grading)
	mux.HandleFunc("PUT /v1/academics/grading", s.saveGrading)
	mux.HandleFunc("POST /v1/academics/grading/preview", s.previewGrade)
	mux.HandleFunc("GET /v1/academics/diary", s.listDiary)
	mux.HandleFunc("POST /v1/academics/diary", s.postDiary)
	mux.HandleFunc("POST /v1/academics/diary/{entryId}/read", s.markDiaryRead)
	mux.HandleFunc("GET /v1/academics/diary/reminders", s.diaryReminders)
	mux.HandleFunc("GET /v1/academics/parent/diary", s.parentDiary)
	mux.HandleFunc("POST /v1/academics/parent/diary/{entryId}/read", s.markParentDiaryRead)
	mux.HandleFunc("GET /v1/academics/report-cards", s.listReportCards)
	mux.HandleFunc("POST /v1/academics/report-cards/generate", s.generateReportCards)
	mux.HandleFunc("POST /v1/academics/report-cards/{cardId}/submit", s.reportCardAction("submit"))
	mux.HandleFunc("POST /v1/academics/report-cards/{cardId}/moderate", s.reportCardAction("moderate"))
	mux.HandleFunc("POST /v1/academics/report-cards/{cardId}/approve", s.reportCardAction("approve"))
	mux.HandleFunc("POST /v1/academics/report-cards/{cardId}/publish", s.reportCardAction("publish"))
	mux.HandleFunc("POST /v1/academics/report-cards/{cardId}/revise", s.reviseReportCard)
	mux.HandleFunc("GET /v1/academics/report-cards/verify/{token}", s.verifyReportCard)
}

type gradingBody struct {
	BranchID    string      `json:"branchId"`
	Preset      string      `json:"preset"`
	Scale       string      `json:"scale"`
	Bands       []GradeBand `json:"bands"`
	OperationID string      `json:"operationId"`
}

type previewBody struct {
	BranchID       string `json:"branchId"`
	PercentageX100 int    `json:"percentageX100"`
	MarksX100      *int   `json:"marksX100"`
	MaxMarksX100   *int   `json:"maxMarksX100"`
}

type diaryBody struct {
	BranchID     string   `json:"branchId"`
	ClassLabel   string   `json:"classLabel"`
	Subject      string   `json:"subject"`
	Title        string   `json:"title"`
	Body         string   `json:"body"`
	DueDate      string   `json:"dueDate"`
	Attachments  []string `json:"attachments"`
	VoiceNoteRef string   `json:"voiceNoteRef"`
	OperationID  string   `json:"operationId"`
}

type diaryReadBody struct {
	BranchID    string `json:"branchId"`
	StudentID   string `json:"studentId"`
	OperationID string `json:"operationId"`
}

type generateBody struct {
	BranchID    string         `json:"branchId"`
	Term        string         `json:"term"`
	ClassLabel  string         `json:"classLabel"`
	Template    string         `json:"template"`
	OperationID string         `json:"operationId"`
	Students    []StudentInput `json:"students"`
}

type reportActionBody struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}

type reviseBody struct {
	BranchID          string         `json:"branchId"`
	OperationID       string         `json:"operationId"`
	Reason            string         `json:"reason"`
	Template          string         `json:"template"`
	AttendancePresent int            `json:"attendancePresent"`
	AttendanceTotal   int            `json:"attendanceTotal"`
	Remarks           string         `json:"remarks"`
	Subjects          []SubjectInput `json:"subjects"`
}

type parentReadBody struct {
	GuardianID  string `json:"guardianId"`
	ChildID     string `json:"childId"`
	OperationID string `json:"operationId"`
}

func (s *Server) grading(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Grading(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) saveGrading(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body gradingBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	view, err := s.Service.SaveGrading(r.Context(), tenant, branch, subject(r), GradingInput{
		BranchID: branch, Preset: body.Preset, Scale: body.Scale,
		Bands: body.Bands, OperationID: body.OperationID,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) previewGrade(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	var body previewBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	preview, err := s.Service.PreviewGrade(r.Context(), tenant, branch, PreviewInput{
		BranchID: branch, PercentageX100: body.PercentageX100,
		MarksX100: body.MarksX100, MaxMarksX100: body.MaxMarksX100,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, preview)
}

func (s *Server) listDiary(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	page, err := s.Service.ListDiaryPage(r.Context(), tenant, branch, r.URL.Query().Get("classLabel"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) postDiary(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body diaryBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	entry, err := s.Service.PostDiary(r.Context(), tenant, branch, subject(r), DiaryInput{
		BranchID: branch, ClassLabel: body.ClassLabel, Subject: body.Subject,
		Title: body.Title, Body: body.Body, DueDate: body.DueDate,
		Attachments: body.Attachments, VoiceNoteRef: body.VoiceNoteRef,
		OperationID: body.OperationID,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, entry)
}

func (s *Server) markDiaryRead(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body diaryReadBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	entry, err := s.Service.MarkDiaryRead(r.Context(), tenant, branch, subject(r),
		r.PathValue("entryId"), DiaryReadInput{
			BranchID: branch, StudentID: body.StudentID, OperationID: body.OperationID,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, entry)
}

func (s *Server) diaryReminders(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.DiaryReminders(r.Context(), tenant, branch, r.URL.Query().Get("date"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) parentDiary(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	page, err := s.Service.ParentDiary(r.Context(), r.Header.Get("X-Parent-Session"),
		query.Get("guardianId"), query.Get("childId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *Server) markParentDiaryRead(w http.ResponseWriter, r *http.Request) {
	var body parentReadBody
	if !decode(w, r, &body) {
		return
	}
	entry, err := s.Service.MarkParentDiaryRead(r.Context(), r.Header.Get("X-Parent-Session"),
		body.GuardianID, body.ChildID, r.PathValue("entryId"), body.OperationID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, entry)
}

func (s *Server) listReportCards(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	query := r.URL.Query()
	items, err := s.Service.ListReportCards(r.Context(), tenant, branch,
		query.Get("classLabel"), query.Get("term"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) generateReportCards(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body generateBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	cards, err := s.Service.GenerateReportCards(r.Context(), tenant, branch, subject(r), GenerateInput{
		BranchID: branch, Term: body.Term, ClassLabel: body.ClassLabel,
		Template: body.Template, OperationID: body.OperationID, Students: body.Students,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"items": cards})
}

func (s *Server) reportCardAction(action string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		tenant, ok := s.authorize(w, r, ActionWrite)
		if !ok {
			return
		}
		var body reportActionBody
		if !decode(w, r, &body) {
			return
		}
		branch, ok := branchScope(w, r, body.BranchID)
		if !ok {
			return
		}
		items, err := s.Service.ReportCardAction(r.Context(), tenant, branch, subject(r),
			r.PathValue("cardId"), action, ReportCardActionInput{BranchID: branch, OperationID: body.OperationID})
		if err != nil {
			s.fail(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"items": items})
	}
}

func (s *Server) reviseReportCard(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body reviseBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	card, err := s.Service.ReviseReportCard(r.Context(), tenant, branch, subject(r), r.PathValue("cardId"), ReviseInput{
		OperationID: body.OperationID, Reason: body.Reason, Template: body.Template,
		AttendancePresent: body.AttendancePresent, AttendanceTotal: body.AttendanceTotal,
		Remarks: body.Remarks, Subjects: body.Subjects,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, card)
}

func (s *Server) verifyReportCard(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	key := strings.Join([]string{tenant, branch, subject(r), r.RemoteAddr}, "|")
	if !s.allowVerify(key) {
		w.Header().Set("Retry-After", "60")
		writeProblem(w, http.StatusTooManyRequests, "rate_limited", "Too many verification attempts. Wait and try again.")
		return
	}
	result, err := s.Service.VerifyReportCard(r.Context(), tenant, branch, r.PathValue("token"))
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
	case errors.Is(err, ErrOperationConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "conflict", "The record changed on another device. Refresh before you try again.")
	case errors.Is(err, ErrWorkflow):
		writeProblem(w, http.StatusConflict, "workflow_conflict", "This report card cannot move to that step. Refresh and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The academics record does not exist in this branch.")
	case errors.Is(err, ErrParentSession):
		writeProblem(w, http.StatusUnauthorized, "parent_session_invalid", "The parent session is missing, expired or invalid.")
	case errors.Is(err, ErrParentScope):
		writeProblem(w, http.StatusForbidden, "scope_denied", "This child is not linked to your guardian profile.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "academics_not_configured", "Academics are not configured on this server.")
	default:
		// Log the error type only: driver errors can include row values.
		s.log.Error("academics route failure", "kind", fmt.Sprintf("%T", err))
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
