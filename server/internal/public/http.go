// HTTP routes for the public website and result lookup family (FAM-16:
// Q-01, Q-02, Q-03, Q-04).
//
// Management routes under /v1/public need public.read to read and public.write
// to change; tenant identity comes from the verified principal and the branch
// from the token's branch list. Public website routes under /v1/website/ are
// anonymous by design: they return approved public fields only, use opaque
// expiring tokens and rate limits, and never expose personal or guardian data.
package public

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

const maxBodyBytes = 1 << 20

// Server mounts the public website management and anonymous public routes.
type Server struct {
	Service      *Service
	log          *slog.Logger
	LookupLimit  int
	LookupWindow time.Duration
	SubmitLimit  int
	SubmitWindow time.Duration
	rateMu       sync.Mutex
	rateHits     map[string]rateWindow
	rateNow      func() time.Time
}

type rateWindow struct {
	start time.Time
	count int
}

func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{
		Service: &Service{Store: store}, log: logger,
		LookupLimit: 20, LookupWindow: time.Minute,
		SubmitLimit: 10, SubmitWindow: time.Minute,
		rateHits: make(map[string]rateWindow),
	}, nil
}

// Mount registers the authenticated management routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/public", s.overview)
	mux.HandleFunc("POST /v1/public/site/publish", s.publishSite)
	mux.HandleFunc("POST /v1/public/site/unpublish", s.unpublishSite)
	mux.HandleFunc("POST /v1/public/pages", s.createPage)
	mux.HandleFunc("POST /v1/public/pages/{pageId}/publish", s.publishPage)
	mux.HandleFunc("POST /v1/public/pages/{pageId}/unpublish", s.unpublishPage)
	mux.HandleFunc("POST /v1/public/fee-disclosures", s.createFeeDisclosure)
	mux.HandleFunc("POST /v1/public/fee-disclosures/{disclosureId}/publish", s.publishFeeDisclosure)
	mux.HandleFunc("POST /v1/public/results", s.publishResult)
	mux.HandleFunc("POST /v1/public/credentials", s.issueCredential)
	mux.HandleFunc("POST /v1/public/credentials/{credentialId}/revoke", s.revokeCredential)
}

// MountPublic registers only the anonymous public website routes. It must not
// expose any management route.
func (s *Server) MountPublic(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/website/{tenantId}/{branchId}", s.publicSite)
	mux.HandleFunc("POST /v1/website/{tenantId}/{branchId}/admission-drafts", s.saveAdmissionDraft)
	mux.HandleFunc("POST /v1/website/{tenantId}/{branchId}/admissions", s.submitAdmission)
	mux.HandleFunc("POST /v1/website/{tenantId}/{branchId}/result-lookup", s.requestLookupToken)
	mux.HandleFunc("GET /v1/website/{tenantId}/{branchId}/result-lookup/{token}", s.lookupResult)
	mux.HandleFunc("GET /v1/website/{tenantId}/{branchId}/verify/{token}", s.verifyCredential)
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
	view, err := s.Service.Overview(r.Context(), tenant, branch, subject(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) publishSite(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body SiteInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.PublishSite(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) unpublishSite(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body UnpublishInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.UnpublishSite(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) createPage(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body PageInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.CreatePage(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) publishPage(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body PageActionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.PublishPage(r.Context(), tenant, branch, subject(r), r.PathValue("pageId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) unpublishPage(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body UnpublishInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.UnpublishPage(r.Context(), tenant, branch, subject(r), r.PathValue("pageId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) createFeeDisclosure(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body FeeDisclosureInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.CreateFeeDisclosure(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) publishFeeDisclosure(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body PageActionInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.PublishFeeDisclosure(r.Context(), tenant, branch, subject(r), r.PathValue("disclosureId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) publishResult(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body ResultInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.PublishResult(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) issueCredential(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body CredentialInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.IssueCredential(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) revokeCredential(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body UnpublishInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.RevokeCredential(r.Context(), tenant, branch, subject(r), r.PathValue("credentialId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

// Anonymous public website routes.

func (s *Server) publicSite(w http.ResponseWriter, r *http.Request) {
	view, err := s.Service.PublicSite(r.Context(), r.PathValue("tenantId"), r.PathValue("branchId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	w.Header().Set("Cache-Control", fmt.Sprintf("public, max-age=%d", view.CacheTtlSeconds))
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) saveAdmissionDraft(w http.ResponseWriter, r *http.Request) {
	var body AdmissionDraftInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.SaveAdmissionDraft(r.Context(), r.PathValue("tenantId"), r.PathValue("branchId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) submitAdmission(w http.ResponseWriter, r *http.Request) {
	tenant, branch := r.PathValue("tenantId"), r.PathValue("branchId")
	if !s.allow("submit|"+tenant+"|"+branch+"|"+r.RemoteAddr, s.SubmitLimit, s.SubmitWindow, 10) {
		s.rateLimited(w)
		return
	}
	var body AdmissionInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.SubmitAdmission(r.Context(), tenant, branch, body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) requestLookupToken(w http.ResponseWriter, r *http.Request) {
	tenant, branch := r.PathValue("tenantId"), r.PathValue("branchId")
	if !s.allow("lookup|"+tenant+"|"+branch+"|"+r.RemoteAddr, s.LookupLimit, s.LookupWindow, 20) {
		s.rateLimited(w)
		return
	}
	var body struct {
		RollNumber  string `json:"rollNumber"`
		DateOfBirth string `json:"dateOfBirth"`
	}
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.RequestLookupToken(r.Context(), tenant, branch, body.RollNumber, body.DateOfBirth)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) lookupResult(w http.ResponseWriter, r *http.Request) {
	tenant, branch := r.PathValue("tenantId"), r.PathValue("branchId")
	if !s.allow("lookup|"+tenant+"|"+branch+"|"+r.RemoteAddr, s.LookupLimit, s.LookupWindow, 20) {
		s.rateLimited(w)
		return
	}
	result, err := s.Service.LookupResult(r.Context(), tenant, branch, r.PathValue("token"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) verifyCredential(w http.ResponseWriter, r *http.Request) {
	// Always a minimal valid or invalid status; no personal data is returned.
	result, err := s.Service.VerifyCredentialToken(r.Context(), r.PathValue("tenantId"), r.PathValue("branchId"), r.PathValue("token"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) rateLimited(w http.ResponseWriter) {
	w.Header().Set("Retry-After", "60")
	writeProblem(w, http.StatusTooManyRequests, "rate_limited", "Too many attempts. Wait and try again.")
}

func (s *Server) allow(key string, limit int, window time.Duration, fallback int) bool {
	if limit <= 0 {
		limit = fallback
	}
	if window <= 0 {
		window = time.Minute
	}
	now := time.Now().UTC()
	if s.rateNow != nil {
		now = s.rateNow().UTC()
	}
	s.rateMu.Lock()
	defer s.rateMu.Unlock()
	if s.rateHits == nil {
		s.rateHits = make(map[string]rateWindow)
	}
	if len(s.rateHits) > 2048 {
		for k, v := range s.rateHits {
			if now.Sub(v.start) >= window {
				delete(s.rateHits, k)
			}
		}
	}
	entry := s.rateHits[key]
	if entry.start.IsZero() || now.Sub(entry.start) >= window {
		entry = rateWindow{start: now}
	}
	if entry.count >= limit {
		s.rateHits[key] = entry
		return false
	}
	entry.count++
	s.rateHits[key] = entry
	return true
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
	for _, permitted := range p.Branches {
		if strings.TrimSpace(permitted) == "*" || strings.EqualFold(permitted, branch) {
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
		writeProblem(w, http.StatusConflict, "state_conflict", "Public site records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No public record matches those details.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "public_not_configured", "The public website service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("public route failure", "kind", fmt.Sprintf("%T", err))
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
