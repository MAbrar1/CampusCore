package device

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	maxBodyBytes = 32 << 10

	ActionRead      = "platform.device.read"
	ActionEnrol     = "platform.device.enrol"
	ActionLease     = "platform.device.lease"
	ActionRevoke    = "platform.device.revoke"
	ActionHeartbeat = "platform.device.heartbeat"
)

// Server exposes enrolment, lease issuance and revocation. A school device is enrolled by
// the platform; the device itself does not self-enrol.
type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil {
		return nil, fmt.Errorf("device: a service is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{svc: svc, log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}/devices", s.list)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/devices", s.enrol)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/devices/{deviceId}/lease", s.lease)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/devices/{deviceId}/revoke", s.revoke)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/devices/{deviceId}/heartbeat", s.heartbeat)
}

type deviceView struct {
	ID           string `json:"id"`
	TenantID     string `json:"tenantId"`
	BranchID     string `json:"branchId,omitempty"`
	Kind         string `json:"kind"`
	Status       string `json:"status"`
	Fingerprint  string `json:"fingerprint"`
	RegisteredAt string `json:"registeredAt"`
}

func view(d Device) deviceView {
	return deviceView{
		ID: d.ID, TenantID: d.TenantID, BranchID: d.BranchID, Kind: string(d.Kind),
		Status: string(d.Status), Fingerprint: d.Fingerprint,
		RegisteredAt: d.RegisteredAt.UTC().Format("2006-01-02T15:04:05Z07:00"),
	}
}

func (s *Server) list(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionRead); !ok {
		return
	}
	rows, err := s.svc.Store.List(r.Context(), r.PathValue("tenantId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]deviceView, 0, len(rows))
	for _, d := range rows {
		out = append(out, view(d))
	}
	writeJSON(w, http.StatusOK, map[string]any{"devices": out})
}

func (s *Server) enrol(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionEnrol)
	if !ok {
		return
	}
	var body struct {
		Kind      string `json:"kind"`
		BranchID  string `json:"branchId"`
		PublicKey string `json:"publicKey"`
	}
	if !decode(w, r, &body) {
		return
	}
	key, err := decodePublicKey(body.PublicKey)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_public_key", "publicKey must be base64 (standard or URL) of a raw ed25519 key.")
		return
	}
	created, err := s.svc.Enrol(r.Context(), Principal{
		Subject: p.Subject, Permissions: p.Permissions, Platform: p.Platform,
	}, EnrolInput{
		TenantID: r.PathValue("tenantId"), BranchID: body.BranchID,
		Kind: Kind(body.Kind), PublicKey: key,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, view(created))
}

func (s *Server) lease(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionLease)
	if !ok {
		return
	}
	token, claims, err := s.svc.IssueLease(r.Context(), Principal{
		Subject: p.Subject, Permissions: p.Permissions, Platform: p.Platform,
	}, r.PathValue("tenantId"), r.PathValue("deviceId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"lease":              token,
		"deviceId":           claims.Device,
		"tenantId":           claims.Tenant,
		"issuedAt":           claims.IssuedAt,
		"expiresAt":          claims.ExpiresAt,
		"maxOfflineHours":    claims.MaxOfflineHours,
		"entitlementVersion": claims.EntitlementVersion,
		"revocationEpoch":    claims.RevocationEpoch,
		"keyId":              claims.Kid,
	})
}

func (s *Server) revoke(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionRevoke)
	if !ok {
		return
	}
	revoked, epoch, err := s.svc.Revoke(r.Context(), Principal{
		Subject: p.Subject, Permissions: p.Permissions, Platform: p.Platform,
	}, r.PathValue("tenantId"), r.PathValue("deviceId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"device":          view(revoked),
		"revocationEpoch": epoch,
	})
}

func (s *Server) heartbeat(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionHeartbeat)
	if !ok {
		return
	}
	beat, err := s.svc.Heartbeat(r.Context(), Principal{
		Subject: p.Subject, Permissions: p.Permissions, Platform: p.Platform,
	}, r.PathValue("tenantId"), r.PathValue("deviceId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"deviceId":           beat.DeviceID,
		"tenantId":           beat.TenantID,
		"serverTime":         beat.ServerTime.Format("2006-01-02T15:04:05Z07:00"),
		"revocationEpoch":    beat.RevocationEpoch,
		"entitlementVersion": beat.EntitlementVersion,
		"maxOfflineHours":    beat.MaxOfflineHours,
	})
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (*httpx.Principal, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions, Platform: p.Platform},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return nil, false
	}
	return p, true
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

func decodePublicKey(value string) ([]byte, error) {
	value = strings.TrimSpace(value)
	if value == "" {
		return nil, errors.New("empty")
	}
	if raw, err := base64.StdEncoding.DecodeString(value); err == nil {
		return raw, nil
	}
	return base64.RawURLEncoding.DecodeString(value)
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrForbidden):
		writeProblem(w, http.StatusForbidden, "forbidden", "You do not have permission for this action.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The device does not exist for this tenant.")
	case errors.Is(err, ErrExists):
		writeProblem(w, http.StatusConflict, "device_exists", "This public key is already enrolled.")
	case errors.Is(err, ErrRevoked):
		writeProblem(w, http.StatusConflict, "device_revoked", err.Error())
	case errors.Is(err, ErrNoEntitlement):
		writeProblem(w, http.StatusConflict, "entitlement_missing", "Publish an entitlement snapshot before issuing leases.")
	case errors.Is(err, ErrNoSigningKey):
		writeProblem(w, http.StatusServiceUnavailable, "signing_not_configured", "Lease signing is not configured on this server.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	default:
		s.log.Error("device route failure", "error", err)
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
