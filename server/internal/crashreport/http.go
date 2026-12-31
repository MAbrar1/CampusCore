package crashreport

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
)

// Server exposes the crash upload and policy routes.
type Server struct {
	policy PolicyStore
	store  *FileStore
	log    *slog.Logger
	now    func() time.Time
}

// NewServer mounts crash routes. A store and policy store are required.
func NewServer(store *FileStore, policy PolicyStore, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrNoStore
	}
	if policy == nil {
		return nil, ErrPolicyStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{policy: policy, store: store, log: logger, now: time.Now}, nil
}

// Mount registers the routes on mux. Both routes require a verified tenant
// principal so a report or policy read is never anonymous.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/crash-reports", s.upload)
	mux.HandleFunc("GET /v1/crash-reports/policy", s.policyHandler)
}

func (s *Server) tenant(w http.ResponseWriter, r *http.Request) string {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return ""
	}
	tenantID := strings.TrimSpace(p.TenantID)
	if tenantID == "" {
		writeProblem(w, http.StatusForbidden, "tenant_required", "A tenant is required for crash reporting.")
		return ""
	}
	return tenantID
}

func (s *Server) upload(w http.ResponseWriter, r *http.Request) {
	tenantID := s.tenant(w, r)
	if tenantID == "" {
		return
	}
	allowed, err := s.policy.Allowed(r.Context(), tenantID)
	if err != nil {
		s.log.Error("crash report policy lookup failure")
		writeProblem(w, http.StatusServiceUnavailable, "policy_unavailable", "The crash reporting policy could not be read.")
		return
	}
	if !allowed {
		writeProblem(w, http.StatusForbidden, "policy_denied", "Crash reporting is off for this school.")
		return
	}
	var in Input
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, MaxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&in); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON crash report with known fields.")
		return
	}
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must contain one JSON object.")
		return
	}
	report, err := Normalize(in)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "The crash report format or version is not supported.")
		return
	}
	if err := s.store.Append(s.now().UTC().Format(time.RFC3339), report); err != nil {
		s.log.Error("crash report store failure")
		writeProblem(w, http.StatusServiceUnavailable, "unavailable", "The crash report could not be stored.")
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]any{"accepted": true})
}

func (s *Server) policyHandler(w http.ResponseWriter, r *http.Request) {
	tenantID := s.tenant(w, r)
	if tenantID == "" {
		return
	}
	allowed, err := s.policy.Allowed(r.Context(), tenantID)
	if err != nil {
		s.log.Error("crash report policy lookup failure")
		writeProblem(w, http.StatusServiceUnavailable, "policy_unavailable", "The crash reporting policy could not be read.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"allowed": allowed})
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
