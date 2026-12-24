// HTTP routes for student records (DAY-01, B-01 to B-04).
//
// The tenant comes from the verified principal and the branch from the token's
// list. A name change never writes the student directly: it creates a review
// and a second person decides it. The database repeats the one-pending rule
// and refuses a change to a decided review.
package students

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
	// ActionRead reads a student, guardians and identity review history.
	ActionRead = "students.read"
	// ActionWrite creates a student, links a guardian and requests a change.
	ActionWrite  = "students.write"
	maxBodyBytes = 1 << 20
)

// Server mounts the student routes.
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
	mux.HandleFunc("POST /v1/students", s.create)
	mux.HandleFunc("GET /v1/students", s.list)
	mux.HandleFunc("GET /v1/students/{studentId}", s.get)
	mux.HandleFunc("POST /v1/students/{studentId}/guardians", s.addGuardian)
	mux.HandleFunc("GET /v1/students/{studentId}/identity-changes", s.listReviews)
	mux.HandleFunc("POST /v1/students/{studentId}/identity-changes", s.requestChange)
	mux.HandleFunc("POST /v1/students/{studentId}/identity-changes/decision", s.decideChange)
}

type guardianBody struct {
	DisplayName  string         `json:"displayName"`
	PhoneE164    string         `json:"phoneE164"`
	Relationship string         `json:"relationship"`
	IsPrimary    bool           `json:"isPrimary"`
	Rights       GuardianRights `json:"rights"`
}

type createStudentBody struct {
	BranchID        string         `json:"branchId"`
	AdmissionNumber string         `json:"admissionNumber"`
	LegalName       string         `json:"legalName"`
	CallName        string         `json:"callName"`
	UrduName        string         `json:"urduName"`
	AcademicYear    string         `json:"academicYear"`
	ClassLabel      string         `json:"classLabel"`
	SectionLabel    string         `json:"sectionLabel"`
	RollNumber      string         `json:"rollNumber"`
	Guardians       []guardianBody `json:"guardians"`
}

type addGuardianBody struct {
	BranchID     string         `json:"branchId"`
	DisplayName  string         `json:"displayName"`
	PhoneE164    string         `json:"phoneE164"`
	Relationship string         `json:"relationship"`
	IsPrimary    bool           `json:"isPrimary"`
	Rights       GuardianRights `json:"rights"`
}

type requestChangeBody struct {
	BranchID     string  `json:"branchId"`
	BaseRevision int64   `json:"baseRevision"`
	LegalName    *string `json:"legalName"`
	CallName     *string `json:"callName"`
	UrduName     *string `json:"urduName"`
	Reason       string  `json:"reason"`
}

type decideChangeBody struct {
	BranchID string `json:"branchId"`
	ReviewID string `json:"reviewId"`
	Approve  bool   `json:"approve"`
	Reason   string `json:"reason"`
}

func (s *Server) create(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body createStudentBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	guardians := make([]GuardianInput, 0, len(body.Guardians))
	for _, g := range body.Guardians {
		guardians = append(guardians, GuardianInput{
			DisplayName: g.DisplayName, PhoneE164: g.PhoneE164,
			Relationship: g.Relationship, IsPrimary: g.IsPrimary, Rights: g.Rights,
		})
	}
	student, err := s.Service.CreateStudent(r.Context(), tenant, branch, subject(r), StudentInput{
		AdmissionNumber: body.AdmissionNumber, LegalName: body.LegalName,
		CallName: body.CallName, UrduName: body.UrduName,
		AcademicYear: body.AcademicYear, ClassLabel: body.ClassLabel,
		SectionLabel: body.SectionLabel, RollNumber: body.RollNumber,
		Guardians: guardians,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, student)
}

func (s *Server) list(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	students, err := s.Service.ListStudents(r.Context(), tenant, branch, r.URL.Query().Get("query"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": students})
}

func (s *Server) get(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	student, err := s.Service.GetStudent(r.Context(), tenant, branch, r.PathValue("studentId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, student)
}

func (s *Server) addGuardian(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body addGuardianBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	guardian, err := s.Service.AddGuardian(r.Context(), tenant, branch, subject(r),
		r.PathValue("studentId"), GuardianInput{
			DisplayName: body.DisplayName, PhoneE164: body.PhoneE164,
			Relationship: body.Relationship, IsPrimary: body.IsPrimary, Rights: body.Rights,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, guardian)
}

func (s *Server) listReviews(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	reviews, err := s.Service.ListIdentityReviews(r.Context(), tenant, branch, r.PathValue("studentId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": reviews})
}

func (s *Server) requestChange(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body requestChangeBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	review, err := s.Service.RequestIdentityChange(r.Context(), tenant, branch, subject(r),
		r.PathValue("studentId"), IdentityChangeInput{
			BaseRevision: body.BaseRevision, LegalName: body.LegalName,
			CallName: body.CallName, UrduName: body.UrduName, Reason: body.Reason,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, review)
}

func (s *Server) decideChange(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body decideChangeBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	review, err := s.Service.DecideIdentityChange(r.Context(), tenant, branch, subject(r),
		r.PathValue("studentId"), strings.TrimSpace(body.ReviewID), body.Approve, body.Reason)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, review)
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

// authorize checks authentication, tenant scope and permission. A platform
// principal cannot call a tenant student route.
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

// branchScope validates the requested branch against the token's branch list.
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
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	var conflict *ConflictError
	if errors.As(err, &conflict) {
		detail := "The record changed on another device. Refresh before you try again."
		if conflict.Reason == "review_already_pending" {
			detail = "An identity change is already waiting for review."
		}
		writeJSON(w, http.StatusConflict, map[string]any{
			"type": "about:blank", "title": http.StatusText(http.StatusConflict),
			"status": http.StatusConflict, "code": "identity_conflict", "detail": detail,
			"currentRevision": conflict.CurrentRevision, "pendingRequestId": conflict.PendingRequest,
		})
		return
	}
	switch {
	case errors.Is(err, ErrSelfReview):
		writeProblem(w, http.StatusForbidden, "self_review", "Another person must decide this change.")
	case errors.Is(err, ErrAlreadyDecided):
		writeProblem(w, http.StatusConflict, "already_decided", "This identity change already has a decision.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "identity_conflict", "The record changed on another device. Refresh before you try again.")
	case errors.Is(err, ErrNotFound), errors.Is(err, ErrReviewNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The student or identity review does not exist in this branch.")
	case errors.Is(err, ErrIdentity):
		code := "invalid_identity"
		if strings.Contains(err.Error(), "reason is required") {
			code = "reason_required"
		}
		writeProblem(w, http.StatusBadRequest, code, err.Error())
	case errors.Is(err, ErrPlacement):
		writeProblem(w, http.StatusBadRequest, "invalid_placement", err.Error())
	case errors.Is(err, ErrGuardian):
		writeProblem(w, http.StatusBadRequest, "invalid_guardian", err.Error())
	case errors.Is(err, ErrStudent):
		writeProblem(w, http.StatusBadRequest, "invalid_student", err.Error())
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "tenant, branch and actor are required.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "students_not_configured", "Student records are not configured on this server.")
	default:
		s.log.Error("student route failure", "error", err)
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
