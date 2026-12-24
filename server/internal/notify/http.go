// HTTP routes for notices and the notification ladder (DAY-06, G-01 to G-03).
//
// The tenant comes from the verified principal and the branch from the token's
// branch list. Dispatch needs notices.write; the meter and reconciliation need
// notices.read and notices.write respectively. No route accepts a tenant id.
package notify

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
	// ActionRead reads the monthly cost meter.
	ActionRead = "notices.read"
	// ActionWrite dispatches a notice and reconciles an attempt.
	ActionWrite = "notices.write"

	maxBodyBytes = 1 << 20
)

// Server mounts the notice routes.
type Server struct {
	Service *Service
	log     *slog.Logger
}

// NewServer needs a configured service. A nil logger uses the default logger.
func NewServer(service *Service, logger *slog.Logger) (*Server, error) {
	if service == nil {
		return nil, ErrNotReady
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Service: service, log: logger}, nil
}

// Mount registers the routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/notices", s.dispatch)
	mux.HandleFunc("GET /v1/notices/meter", s.meter)
	mux.HandleFunc("POST /v1/notices/reconcile", s.reconcile)
}

type dispatchBody struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	RecipientID string `json:"recipientId"`
	Phone       string `json:"phone"`
	DeviceToken string `json:"deviceToken"`
	Category    string `json:"category"`
	Title       string `json:"title"`
	Body        string `json:"body"`
	ShortText   string `json:"shortText"`
}

type reconcileBody struct {
	BranchID          string `json:"branchId"`
	ProviderMessageID string `json:"providerMessageId"`
}

func (s *Server) dispatch(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body dispatchBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.Dispatch(r.Context(), Notice{
		TenantID: tenant, BranchID: branch, OperationID: body.OperationID,
		Recipient: Recipient{ID: body.RecipientID, Phone: body.Phone, DeviceToken: body.DeviceToken},
		Category:  body.Category, Title: body.Title, Body: body.Body, ShortText: body.ShortText,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) meter(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	if _, ok := branchScope(w, r, r.URL.Query().Get("branchId")); !ok {
		return
	}
	usage, err := s.Service.Meter(r.Context(), tenant, r.URL.Query().Get("month"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, usage)
}

func (s *Server) reconcile(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body reconcileBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	attempt, err := s.Service.Reconcile(r.Context(), tenant, branch, body.ProviderMessageID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, attempt)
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
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used for another notice.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No such notice attempt exists in this branch.")
	case errors.Is(err, ErrProvider):
		writeProblem(w, http.StatusBadGateway, "provider_error", "The notification provider did not answer.")
	case errors.Is(err, ErrBadProvider):
		writeProblem(w, http.StatusBadGateway, "provider_bad_response", "The notification provider sent an invalid result.")
	case errors.Is(err, ErrNotReady):
		writeProblem(w, http.StatusServiceUnavailable, "notices_not_configured", "Notification routes are not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("notify route failure", "error", err)
		}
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
