package brand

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
	// ActionRead lists brand versions and reads the active version.
	ActionRead = "settings.read"
	// ActionPublish publishes and rolls back tenant brand versions.
	ActionPublish = "settings.write"

	maxBodyBytes = 1 << 20
)

// Server mounts the tenant branding routes.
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

// Mount registers the brand routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/brand/active", s.active)
	mux.HandleFunc("GET /v1/brand/versions", s.list)
	mux.HandleFunc("POST /v1/brand/versions", s.publish)
	mux.HandleFunc("POST /v1/brand/rollback", s.rollback)
}

type publishBody struct {
	NameLatin     string `json:"nameLatin"`
	NameUrdu      string `json:"nameUrdu"`
	LogoURL       string `json:"logoUrl"`
	PrimaryColor  string `json:"primaryColor"`
	ReceiptFooter string `json:"receiptFooter"`
	IDFooter      string `json:"idFooter"`
}

type rollbackBody struct {
	Version int `json:"version"`
}

func (s *Server) active(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	version, err := s.Service.Active(r.Context(), tenant)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, version)
}

func (s *Server) list(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	versions, err := s.Service.List(r.Context(), tenant)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"versions": versions})
}

func (s *Server) publish(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionPublish)
	if !ok {
		return
	}
	var body publishBody
	if !decode(w, r, &body) {
		return
	}
	principal := httpx.PrincipalFrom(r.Context())
	published, err := s.Service.Publish(r.Context(), PublishInput{
		TenantID: tenant, NameLatin: body.NameLatin, NameUrdu: body.NameUrdu,
		LogoURL: body.LogoURL, PrimaryColor: body.PrimaryColor,
		ReceiptFooter: body.ReceiptFooter, IDFooter: body.IDFooter,
		Actor: principal.Subject,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, published)
}

func (s *Server) rollback(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionPublish)
	if !ok {
		return
	}
	var body rollbackBody
	if !decode(w, r, &body) {
		return
	}
	principal := httpx.PrincipalFrom(r.Context())
	version, err := s.Service.Rollback(r.Context(), tenant, body.Version, principal.Subject)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, version)
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.", nil)
		return "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.", nil)
		return "", false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.", nil)
		return "", false
	}
	return p.TenantID, true
}

func decode(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.", nil)
		return false
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must contain one JSON object.", nil)
		return false
	}
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	var contrastErr *ContrastError
	switch {
	case errors.As(err, &contrastErr):
		writeProblem(w, http.StatusUnprocessableEntity, "brand_contrast_failed", contrastErr.Detail, &contrastErr.Report)
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error(), nil)
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "brand_not_found", "No such brand version for this tenant.", nil)
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "brand_not_configured", "Branding is not configured on this server.", nil)
	default:
		s.log.Error("brand failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.", nil)
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeProblem(w http.ResponseWriter, status int, code, detail string, contrast *ContrastReport) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	body := map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	}
	if contrast != nil {
		body["contrast"] = contrast
	}
	_ = json.NewEncoder(w).Encode(body)
}
