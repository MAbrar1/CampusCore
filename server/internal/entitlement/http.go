package entitlement

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	maxBodyBytes = 32 << 10

	ActionRead     = "platform.entitlement.read"
	ActionSimulate = "platform.entitlement.simulate"
	ActionPublish  = "platform.entitlement.publish"
)

// Server exposes the entitlement snapshot, its simulation and publication.
type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil {
		return nil, fmt.Errorf("entitlement: a service is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{svc: svc, log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}/entitlements", s.get)
	mux.HandleFunc("PUT /v1/platform/tenants/{tenantId}/entitlements", s.publish)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/entitlements/simulate", s.simulate)
}

type planBody struct {
	PlanCode    string          `json:"planCode"`
	Limits      Limits          `json:"limits"`
	Features    map[string]bool `json:"features"`
	Permissions []string        `json:"permissions"`
	Source      string          `json:"source"`
}

func (b planBody) plan() Plan {
	return Plan{Code: b.PlanCode, Limits: b.Limits, Features: b.Features, Permissions: b.Permissions}
}

func (s *Server) get(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionRead); !ok {
		return
	}
	snap, err := s.svc.Get(r.Context(), r.PathValue("tenantId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, snap)
}

func (s *Server) simulate(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionSimulate); !ok {
		return
	}
	body, ok := decodePlan(w, r)
	if !ok {
		return
	}
	sim, err := s.svc.Simulate(r.Context(), r.PathValue("tenantId"), body.plan())
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, sim)
}

func (s *Server) publish(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionPublish); !ok {
		return
	}
	body, ok := decodePlan(w, r)
	if !ok {
		return
	}
	snap, err := s.svc.Publish(r.Context(), r.PathValue("tenantId"), body.plan(), body.Source)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, snap)
}

func decodePlan(w http.ResponseWriter, r *http.Request) (planBody, bool) {
	var body planBody
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request",
			"Body must be a JSON object with planCode, limits, features and permissions.")
		return planBody{}, false
	}
	return body, true
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (*httpx.Principal, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, false
	}
	decision := policy.Decide(
		&policy.Principal{
			Subject: p.Subject, TenantID: p.TenantID,
			Permissions: p.Permissions, Platform: p.Platform,
		},
		action,
		policy.Resource{TenantID: p.TenantID},
		policy.Entitlements{},
		"",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return nil, false
	}
	return p, true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	var capErr *CapError
	switch {
	case errors.As(err, &capErr):
		// The cap is named so the console can say exactly what stopped the write.
		writeProblem(w, http.StatusConflict, "cap_exceeded", capErr.Error())
	case errors.Is(err, ErrNoSnapshot):
		writeProblem(w, http.StatusNotFound, "not_found", "No entitlement snapshot is published for this tenant.")
	case errors.Is(err, ErrSigningNotConfigured):
		writeProblem(w, http.StatusServiceUnavailable, "signing_not_configured",
			"Entitlement signing is not configured on this server.")
	case errors.Is(err, ErrSnapshotVersionConflict):
		writeProblem(w, http.StatusConflict, "version_conflict", "Another snapshot was published concurrently.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	default:
		s.log.Error("entitlement route failure", "error", err)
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
		"type":   "about:blank",
		"title":  http.StatusText(status),
		"status": status,
		"code":   code,
		"detail": detail,
	})
}
