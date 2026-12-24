// HTTP routes for gate scan and release (DAY-07, D-01).
//
// The tenant comes from the verified principal and the branch from the token's
// branch list. Gate routes require gate.scan, held by gate_officer and
// tenant_admin.
package gate

import (
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/credential"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const maxBodyBytes = 1 << 20

// Server mounts the gate routes.
type Server struct {
	Service *Service
	log     *slog.Logger
}

// NewServer needs a store and a credential keyring. A nil logger uses the
// default logger.
func NewServer(store Store, keys *credential.Keyring, audience string, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{
		Service: &Service{
			Store: store, Keys: keys, Audience: audience, MaxCacheAge: DefaultCache,
		},
		log: logger,
	}, nil
}

// Mount registers the routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/gate/scan", s.scan)
	mux.HandleFunc("POST /v1/gate/pickups", s.pickup)
	mux.HandleFunc("GET /v1/gate/collectors", s.collectors)
}

type scanBody struct {
	BranchID        string   `json:"branchId"`
	Token           string   `json:"token"`
	Direction       string   `json:"direction"`
	Method          string   `json:"method"`
	GateDeviceID    string   `json:"gateDeviceId"`
	DeviceTime      string   `json:"deviceTime"`
	CacheAgeSeconds int64    `json:"cacheAgeSeconds"`
	RevokedRefs     []string `json:"revokedRefs"`
	OperationID     string   `json:"operationId"`
}

type pickupBody struct {
	BranchID        string   `json:"branchId"`
	Token           string   `json:"token"`
	CollectorID     string   `json:"collectorId"`
	GateDeviceID    string   `json:"gateDeviceId"`
	DeviceTime      string   `json:"deviceTime"`
	CacheAgeSeconds int64    `json:"cacheAgeSeconds"`
	RevokedRefs     []string `json:"revokedRefs"`
	OperationID     string   `json:"operationId"`
}

func revokedSet(refs []string) map[string]bool {
	out := make(map[string]bool, len(refs))
	for _, ref := range refs {
		if trimmed := strings.TrimSpace(ref); trimmed != "" {
			out[trimmed] = true
		}
	}
	return out
}

func parseDeviceTime(w http.ResponseWriter, raw string) (time.Time, bool) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return time.Time{}, true
	}
	parsed, err := time.Parse(time.RFC3339Nano, trimmed)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_device_time", "deviceTime must be an RFC 3339 time.")
		return time.Time{}, false
	}
	return parsed.UTC(), true
}

func (s *Server) scan(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionGate)
	if !ok {
		return
	}
	var body scanBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	if body.CacheAgeSeconds < 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_cache_age", "cacheAgeSeconds must not be negative.")
		return
	}
	deviceTime, ok := parseDeviceTime(w, body.DeviceTime)
	if !ok {
		return
	}
	event, err := s.Service.Scan(r.Context(), tenant, ScanInput{
		BranchID: branch, Token: body.Token, Direction: body.Direction, Method: body.Method,
		GateDeviceID: body.GateDeviceID, DeviceTime: deviceTime,
		CacheAge:          time.Duration(body.CacheAgeSeconds) * time.Second,
		CachedRevocations: revokedSet(body.RevokedRefs), OperationID: body.OperationID,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, event)
}

func (s *Server) pickup(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionGate)
	if !ok {
		return
	}
	var body pickupBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	if body.CacheAgeSeconds < 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_cache_age", "cacheAgeSeconds must not be negative.")
		return
	}
	deviceTime, ok := parseDeviceTime(w, body.DeviceTime)
	if !ok {
		return
	}
	pickup, err := s.Service.Pickup(r.Context(), tenant, PickupInput{
		BranchID: branch, Token: body.Token, CollectorID: body.CollectorID,
		GateDeviceID: body.GateDeviceID, DeviceTime: deviceTime,
		CacheAge:          time.Duration(body.CacheAgeSeconds) * time.Second,
		CachedRevocations: revokedSet(body.RevokedRefs), OperationID: body.OperationID,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, pickup)
}

func (s *Server) collectors(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionGate)
	if !ok {
		return
	}
	query := r.URL.Query()
	branch, ok := branchScope(w, r, query.Get("branchId"))
	if !ok {
		return
	}
	list, err := s.Service.Collectors(r.Context(), tenant, branch, query.Get("studentId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, list)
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
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant, branch and operation id are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was used for another gate event.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No such gate record in this branch.")
	case errors.Is(err, ErrRevoked):
		writeProblem(w, http.StatusForbidden, "credential_revoked", "The credential is revoked. Do not release.")
	case errors.Is(err, ErrCredential):
		writeProblem(w, http.StatusForbidden, "invalid_credential", "The credential could not be verified.")
	case errors.Is(err, ErrNotReady):
		writeProblem(w, http.StatusServiceUnavailable, "gate_not_configured", "Gate credential keys are not configured on this server.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "gate_not_configured", "Gate is not configured on this server.")
	default:
		s.log.Error("gate failure", "error", err)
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
