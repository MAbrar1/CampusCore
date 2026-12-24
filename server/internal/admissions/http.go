// HTTP routes for the admissions pipeline (FAM-01, A-01 to A-05).
//
// The tenant comes from the verified principal and the branch from the token's
// branch list. Every command checks admissions.write or admissions.read; the
// service owns the duplicate-phone, stage-order, family and money rules.
package admissions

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

const (
	// ActionRead reads enquiries, history, scores, merit, quotes and packs.
	ActionRead = "admissions.read"
	// ActionWrite captures enquiries, changes stages, records scores, links
	// families and saves pack configurations.
	ActionWrite  = "admissions.write"
	maxBodyBytes = 1 << 20
)

// Server mounts the admissions routes.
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
	mux.HandleFunc("POST /v1/admissions/enquiries", s.createEnquiry)
	mux.HandleFunc("GET /v1/admissions/enquiries", s.listEnquiries)
	mux.HandleFunc("GET /v1/admissions/enquiries/{enquiryId}", s.getEnquiry)
	mux.HandleFunc("GET /v1/admissions/enquiries/{enquiryId}/history", s.stageHistory)
	mux.HandleFunc("POST /v1/admissions/enquiries/{enquiryId}/stage", s.changeStage)
	mux.HandleFunc("GET /v1/admissions/enquiries/{enquiryId}/scores", s.listScores)
	mux.HandleFunc("POST /v1/admissions/enquiries/{enquiryId}/scores", s.addScore)
	mux.HandleFunc("GET /v1/admissions/merit", s.merit)
	mux.HandleFunc("POST /v1/admissions/families", s.createFamily)
	mux.HandleFunc("GET /v1/admissions/families/{familyId}", s.getFamily)
	mux.HandleFunc("GET /v1/admissions/family-matches", s.familyMatches)
	mux.HandleFunc("POST /v1/admissions/quote", s.quote)
	mux.HandleFunc("GET /v1/admissions/pack", s.pack)
	mux.HandleFunc("PUT /v1/admissions/pack-config", s.savePackConfig)
	mux.HandleFunc("POST /v1/admissions/enquiries/{enquiryId}/follow-up", s.followUp)
	mux.HandleFunc("POST /v1/admissions/enquiries/{enquiryId}/convert", s.convert)
	mux.HandleFunc("GET /v1/admissions/reminders", s.reminders)
	mux.HandleFunc("GET /v1/admissions/return/{token}", s.returnLookup)
	// FAM-02 rules and screening routes.
	mux.HandleFunc("GET /v1/admissions/enquiries/{enquiryId}/documents", s.documents)
	mux.HandleFunc("POST /v1/admissions/enquiries/{enquiryId}/documents", s.confirmDocument)
	mux.HandleFunc("GET /v1/admissions/merit-rule", s.meritRule)
	mux.HandleFunc("PUT /v1/admissions/merit-rule", s.saveMeritRule)
	mux.HandleFunc("POST /v1/admissions/merit/publish", s.publishMerit)
	mux.HandleFunc("GET /v1/admissions/merit/published", s.publishedMerit)
	mux.HandleFunc("GET /v1/admissions/seats", s.seats)
	mux.HandleFunc("PUT /v1/admissions/seats", s.setSeatCapacity)
	mux.HandleFunc("POST /v1/admissions/waitlist", s.addWaitlist)
	mux.HandleFunc("POST /v1/admissions/waitlist/{entryId}/accept", s.acceptOffer)
	mux.HandleFunc("POST /v1/admissions/waitlist/{entryId}/decline", s.declineOffer)
	mux.HandleFunc("POST /v1/admissions/school-notes", s.addSchoolNote)
	mux.HandleFunc("GET /v1/admissions/school-notes", s.listSchoolNotes)
	mux.HandleFunc("POST /v1/admissions/screening", s.screen)
	mux.HandleFunc("GET /v1/admissions/screening", s.listScreenings)
}

type stageBody struct {
	BranchID string `json:"branchId"`
	ToStage  string `json:"toStage"`
	Reason   string `json:"reason"`
}

type scoreBody struct {
	BranchID    string `json:"branchId"`
	Kind        string `json:"kind"`
	ScoreX100   int    `json:"scoreX100"`
	DeviceID    string `json:"deviceId"`
	OperationID string `json:"operationId"`
}

type quoteBody struct {
	BranchID           string `json:"branchId"`
	ClassLabel         string `json:"classLabel"`
	Sibling            bool   `json:"sibling"`
	ScholarshipPercent int    `json:"scholarshipPercent"`
}

type followUpBody struct {
	BranchID   string     `json:"branchId"`
	FollowUpAt *time.Time `json:"followUpAt"`
	Note       string     `json:"note"`
}

type convertBody struct {
	BranchID string `json:"branchId"`
	Reason   string `json:"reason"`
}

type packConfigBody struct {
	BranchID       string     `json:"branchId"`
	ClassLabel     string     `json:"classLabel"`
	FormPriceMinor int64      `json:"formPriceMinor"`
	Currency       string     `json:"currency"`
	Books          []PackItem `json:"books"`
	Uniforms       []PackItem `json:"uniforms"`
}

func (s *Server) createEnquiry(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body EnquiryInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	enquiry, err := s.Service.CreateEnquiry(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, enquiry)
}

func (s *Server) listEnquiries(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.ListEnquiries(r.Context(), tenant, branch, r.URL.Query().Get("query"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) getEnquiry(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	enquiry, err := s.Service.GetEnquiry(r.Context(), tenant, branch, r.PathValue("enquiryId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, enquiry)
}

func (s *Server) stageHistory(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	history, err := s.Service.StageHistory(r.Context(), tenant, branch, r.PathValue("enquiryId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": history})
}

func (s *Server) changeStage(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body stageBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	enquiry, err := s.Service.ChangeStage(r.Context(), tenant, branch, subject(r),
		r.PathValue("enquiryId"), StageInput{ToStage: body.ToStage, Reason: body.Reason})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, enquiry)
}

func (s *Server) listScores(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	scores, err := s.Service.Scores(r.Context(), tenant, branch, r.PathValue("enquiryId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": scores})
}

func (s *Server) addScore(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body scoreBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	entry, err := s.Service.AddScore(r.Context(), tenant, branch, subject(r),
		r.PathValue("enquiryId"), ScoreInput{
			Kind: body.Kind, ScoreX100: body.ScoreX100,
			DeviceID: body.DeviceID, OperationID: body.OperationID,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, entry)
}

func (s *Server) merit(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	rows, err := s.Service.Merit(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": rows})
}

func (s *Server) createFamily(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body FamilyInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	family, err := s.Service.CreateFamily(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, family)
}

func (s *Server) getFamily(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	family, err := s.Service.GetFamily(r.Context(), tenant, branch, r.PathValue("familyId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, family)
}

func (s *Server) familyMatches(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	q := r.URL.Query()
	branch, ok := branchScope(w, r, q.Get("branchId"))
	if !ok {
		return
	}
	matches, err := s.Service.FamilyMatches(r.Context(), tenant, branch,
		q.Get("phone"), q.Get("cnic"), q.Get("address"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": matches})
}

func (s *Server) quote(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	var body quoteBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	quote, err := s.Service.Quote(r.Context(), tenant, branch, QuoteInput{
		ClassLabel: body.ClassLabel, Sibling: body.Sibling,
		ScholarshipPercent: body.ScholarshipPercent,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, quote)
}

func (s *Server) pack(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	q := r.URL.Query()
	branch, ok := branchScope(w, r, q.Get("branchId"))
	if !ok {
		return
	}
	pack, err := s.Service.AdmissionPack(r.Context(), tenant, branch,
		q.Get("classLabel"), q.Get("enquiryId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, pack)
}

func (s *Server) savePackConfig(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body packConfigBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	cfg, err := s.Service.SavePackConfig(r.Context(), tenant, branch, subject(r), PackConfig{
		ClassLabel: body.ClassLabel, FormPriceMinor: body.FormPriceMinor,
		Currency: body.Currency, Books: body.Books, Uniforms: body.Uniforms,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, cfg)
}

func (s *Server) followUp(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body followUpBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	enquiry, err := s.Service.SetFollowUp(r.Context(), tenant, branch, subject(r),
		r.PathValue("enquiryId"), FollowUpInput{FollowUpAt: body.FollowUpAt, Note: body.Note})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, enquiry)
}

func (s *Server) convert(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body convertBody
	if r.ContentLength == 0 {
		body = convertBody{}
	} else if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	enquiry, err := s.Service.ConvertToAdmission(r.Context(), tenant, branch, subject(r),
		r.PathValue("enquiryId"), body.Reason)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, enquiry)
}

func (s *Server) reminders(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.Reminders(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *Server) returnLookup(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	enquiry, err := s.Service.ReturnLookup(r.Context(), tenant, branch, r.PathValue("token"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, enquiry)
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

// authorize checks authentication, tenant scope and permission.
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
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	var dup *DuplicatePhoneError
	if errors.As(err, &dup) {
		existing := make([]map[string]string, 0, len(dup.Existing))
		for _, e := range dup.Existing {
			existing = append(existing, map[string]string{
				"id": e.ID, "reference": e.Reference, "childName": e.ChildName, "stage": e.Stage,
			})
		}
		writeJSON(w, http.StatusConflict, map[string]any{
			"type": "about:blank", "title": http.StatusText(http.StatusConflict),
			"status": http.StatusConflict, "code": "duplicate_phone",
			"detail":            "The guardian phone already has an enquiry. Link the existing family instead of creating a second record.",
			"existingEnquiries": existing,
		})
		return
	}
	switch {
	case errors.Is(err, ErrUnconfirmed):
		writeProblem(w, http.StatusUnprocessableEntity, "ocr_unconfirmed", "Every extracted OCR field must be checked and confirmed by a person.")
	case errors.Is(err, ErrNoSeat):
		writeProblem(w, http.StatusConflict, "no_seat", "No seat is available for this class.")
	case errors.Is(err, ErrReason):
		writeProblem(w, http.StatusBadRequest, "reason_required", "A reason is required for a stage change.")
	case errors.Is(err, ErrStageSkip):
		writeProblem(w, http.StatusConflict, "stage_skip", "A mandatory stage cannot be skipped.")
	case errors.Is(err, ErrOperationConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "conflict", "The record changed on another device. Refresh before you try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The admissions record does not exist in this branch.")
	case errors.Is(err, ErrNoFeePlan):
		writeProblem(w, http.StatusNotFound, "fee_plan_missing", "No fee plan is configured for this class.")
	case errors.Is(err, ErrFamily), errors.Is(err, ErrInvalid):
		code := "invalid_input"
		if errors.Is(err, ErrFamily) {
			code = "invalid_family"
		}
		writeProblem(w, http.StatusBadRequest, code, err.Error())
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "tenant, branch and actor are required.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "admissions_not_configured", "Admissions are not configured on this server.")
	default:
		// Log the error type only. Raw driver errors can include row values (PII).
		s.log.Error("admissions route failure", "kind", fmt.Sprintf("%T", err))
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
