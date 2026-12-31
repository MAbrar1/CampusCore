package trial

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

const maxBodyBytes = 32 << 10

const (
	ActionRead   = "platform.trial.read"
	ActionChange = "platform.trial.change"
)

// Server exposes PATCH/GET /v1/platform/tenants/{tenantId}/trial. Platform scope and the
// permission decision are re-derived per request from the verified principal.
type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil {
		return nil, fmt.Errorf("trial: a service is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{svc: svc, log: logger}, nil
}

// Mount registers the platform trial routes. The patterns are more specific than the
// console API's "/v1/" subtree, so an outer mux routes them here first.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}/trial", s.get)
	mux.HandleFunc("PATCH /v1/platform/tenants/{tenantId}/trial", s.patch)
	// Tenant-facing read used by the About dialog (AP-04). It carries only the
	// state summary of the caller's own tenant, never the platform audit trail.
	mux.HandleFunc("GET /v1/trial/state", s.tenantState)
}

// tenantTrialView is the small, safe trial shape a tenant session may read.
type tenantTrialView struct {
	State     State      `json:"state"`
	Mode      Mode       `json:"mode"`
	EndsAt    time.Time  `json:"endsAt"`
	GraceDays int        `json:"graceDays"`
	DaysLeft  int        `json:"daysLeft"`
	Version   int64      `json:"version"`
	StartsAt  *time.Time `json:"startsAt,omitempty"`
}

func (s *Server) tenantState(w http.ResponseWriter, r *http.Request) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_required", "A tenant session is required.")
		return
	}
	sum, err := s.svc.Get(r.Context(), strings.TrimSpace(p.TenantID))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, tenantTrialView{
		State: sum.State, Mode: sum.Mode, EndsAt: sum.EndsAt,
		GraceDays: sum.GraceDays, DaysLeft: sum.DaysLeft,
		Version: sum.Version, StartsAt: sum.StartedAt,
	})
}

type patchBody struct {
	Action         string `json:"action"`
	Reason         string `json:"reason"`
	IdempotencyKey string `json:"idempotencyKey"`
	Days           int    `json:"days"`
	ExportOffered  bool   `json:"exportOffered"`
	RetentionHours int    `json:"retentionHours"`
}

func (s *Server) get(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionRead); !ok {
		return
	}
	sum, err := s.svc.Get(r.Context(), r.PathValue("tenantId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, sum)
}

func (s *Server) patch(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionChange)
	if !ok {
		return
	}
	var body patchBody
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request",
			"Body must be a JSON object with action, reason, idempotencyKey and optional days.")
		return
	}
	body.Action = strings.TrimSpace(body.Action)
	body.Reason = strings.TrimSpace(body.Reason)
	if len(body.Reason) < 3 {
		writeProblem(w, http.StatusBadRequest, "reason_required", "A reason of at least 3 characters is required.")
		return
	}
	if body.RetentionHours < 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "retentionHours must be positive.")
		return
	}

	sum, replayed, err := s.svc.Change(r.Context(), Change{
		TenantID:      r.PathValue("tenantId"),
		Action:        body.Action,
		Reason:        body.Reason,
		Key:           strings.TrimSpace(body.IdempotencyKey),
		Actor:         p.Subject,
		Days:          body.Days,
		ExportOffered: body.ExportOffered,
		Retention:     time.Duration(body.RetentionHours) * time.Hour,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	if replayed {
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, http.StatusOK, sum)
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (*httpx.Principal, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, false
	}
	decision := policy.Decide(
		&policy.Principal{
			Subject:     p.Subject,
			TenantID:    p.TenantID,
			Permissions: p.Permissions,
			Platform:    p.Platform,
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

// fail maps domain errors to the contract's status codes. Invalid transitions are 409; a
// validation problem inside a valid transition is 400.
func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrTrialNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No trial is provisioned for this tenant.")
	case errors.Is(err, ErrActorUnknown):
		writeProblem(w, http.StatusForbidden, "actor_unknown", "Your platform operator account is not active.")
	case errors.Is(err, ErrBadTransition), errors.Is(err, ErrTerminal),
		errors.Is(err, ErrConcurrentChange):
		writeProblem(w, http.StatusConflict, "invalid_transition", err.Error())
	case errors.Is(err, ErrUnknownAction):
		writeProblem(w, http.StatusBadRequest, "unknown_action", err.Error())
	case errors.Is(err, ErrIdempotencyKey), errors.Is(err, ErrDaysOutOfRange),
		errors.Is(err, ErrGraceOutOfRange), errors.Is(err, ErrReasonRequired),
		errors.Is(err, ErrKeyRequired), errors.Is(err, ErrActorRequired),
		errors.Is(err, ErrExportRequired), errors.Is(err, ErrRetentionRequired),
		errors.Is(err, ErrRetentionNotPassed), errors.Is(err, ErrMissingScheduleAt):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	default:
		s.log.Error("trial route failure", "error", err)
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
