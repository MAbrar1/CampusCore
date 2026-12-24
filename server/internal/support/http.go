package support

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const maxBodyBytes = 16 << 10

// Server exposes the tenant-side grant/revoke/transparency routes and the platform-side
// access check. The access check is the only path that reaches tenant data.
type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil || svc.Store == nil {
		return nil, fmt.Errorf("support: a service with a store is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{svc: svc, log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/support/sessions", s.grant)
	mux.HandleFunc("GET /v1/support/sessions", s.list)
	mux.HandleFunc("POST /v1/support/sessions/{sessionId}/revoke", s.revoke)
	mux.HandleFunc("GET /v1/support/transparency", s.transparency)
	mux.HandleFunc("POST /v1/platform/support/access", s.access)
}

type sessionView struct {
	ID              string   `json:"id"`
	TenantID        string   `json:"tenantId"`
	OperatorSubject string   `json:"operatorSubject"`
	GrantedBy       string   `json:"grantedBy"`
	Scope           []string `json:"scope"`
	Reason          string   `json:"reason"`
	GrantedAt       string   `json:"grantedAt"`
	ExpiresAt       string   `json:"expiresAt"`
	RevokedAt       string   `json:"revokedAt,omitempty"`
	Active          bool     `json:"active"`
	MinutesLeft     int      `json:"minutesLeft"`
}

func (s *Server) view(session Session, now time.Time) sessionView {
	view := sessionView{
		ID: session.ID, TenantID: session.TenantID, OperatorSubject: session.OperatorSubject,
		GrantedBy: session.GrantedBySubject, Scope: session.Scope, Reason: session.Reason,
		GrantedAt: session.GrantedAt.Format(time.RFC3339), ExpiresAt: session.ExpiresAt.Format(time.RFC3339),
		Active: session.Active(now),
	}
	if session.RevokedAt != nil {
		view.RevokedAt = session.RevokedAt.Format(time.RFC3339)
	}
	if left := session.ExpiresAt.Sub(now); left > 0 {
		view.MinutesLeft = int(left.Minutes())
	}
	return view
}

func (s *Server) now() time.Time {
	return s.svc.now()
}

func (s *Server) principal(w http.ResponseWriter, r *http.Request) (*httpx.Principal, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, false
	}
	return p, true
}

func principalOf(p *httpx.Principal) Principal {
	return Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions, Platform: p.Platform}
}

func (s *Server) grant(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	var body struct {
		TenantID        string   `json:"tenantId"`
		OperatorSubject string   `json:"operatorSubject"`
		Scope           []string `json:"scope"`
		Minutes         int      `json:"minutes"`
		Reason          string   `json:"reason"`
	}
	if !decode(w, r, &body) {
		return
	}
	created, err := s.svc.Grant(r.Context(), principalOf(p), GrantInput{
		TenantID: body.TenantID, OperatorSubject: body.OperatorSubject,
		Scope: body.Scope, Minutes: body.Minutes, Reason: body.Reason,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, s.view(created, s.now()))
}

func (s *Server) list(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	tenantID := r.URL.Query().Get("tenantId")
	if tenantID == "" {
		tenantID = p.TenantID
	}
	sessions, err := s.svc.List(r.Context(), principalOf(p), tenantID)
	if err != nil {
		s.fail(w, err)
		return
	}
	now := s.now()
	out := make([]sessionView, 0, len(sessions))
	for _, session := range sessions {
		out = append(out, s.view(session, now))
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": out})
}

func (s *Server) revoke(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	tenantID := r.URL.Query().Get("tenantId")
	if tenantID == "" {
		tenantID = p.TenantID
	}
	revoked, err := s.svc.Revoke(r.Context(), principalOf(p), tenantID, r.PathValue("sessionId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, s.view(revoked, s.now()))
}

type transparencyView struct {
	Seq      uint64 `json:"seq"`
	Action   string `json:"action"`
	TargetID string `json:"targetId,omitempty"`
	Reason   string `json:"reason,omitempty"`
	Actor    string `json:"actor,omitempty"`
	At       string `json:"at"`
	Hash     string `json:"hash"`
	PrevHash string `json:"prevHash,omitempty"`
}

func (s *Server) transparency(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	tenantID := r.URL.Query().Get("tenantId")
	if tenantID == "" {
		tenantID = p.TenantID
	}
	events, err := s.svc.Transparency(r.Context(), principalOf(p), tenantID)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]transparencyView, 0, len(events))
	for _, e := range events {
		out = append(out, transparencyView{
			Seq: e.Seq, Action: e.Action, TargetID: e.TargetID, Reason: e.Reason,
			Actor: e.Actor, At: e.At.UTC().Format(time.RFC3339), Hash: e.Hash, PrevHash: e.PrevHash,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"events": out, "immutable": true})
}

// access is the guard a support action passes through. Without an active grant, or with an
// action outside its scope, the answer is 403 and a denial is logged for the tenant.
func (s *Server) access(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	if !p.Platform {
		writeProblem(w, http.StatusForbidden, "platform_only", "Support access requires a platform operator.")
		return
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, Permissions: p.Permissions, Platform: true},
		ActionAccess, policy.Resource{}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "This operator has no support access permission.")
		return
	}
	var body struct {
		TenantID string `json:"tenantId"`
		Action   string `json:"action"`
	}
	if !decode(w, r, &body) {
		return
	}
	session, err := s.svc.Check(r.Context(), p.Subject, body.TenantID, body.Action)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"sessionId": session.ID,
		"tenantId":  session.TenantID,
		"action":    body.Action,
		"scope":     session.Scope,
		"expiresAt": session.ExpiresAt.Format(time.RFC3339),
		"grantedBy": session.GrantedBySubject,
	})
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
	switch {
	case errors.Is(err, ErrForbidden), errors.Is(err, ErrNotTenantAdmin):
		writeProblem(w, http.StatusForbidden, "forbidden", "You do not have permission for this action.")
	case errors.Is(err, ErrNoGrant):
		writeProblem(w, http.StatusForbidden, "no_grant", "No active support grant covers this tenant.")
	case errors.Is(err, ErrOutOfScope):
		writeProblem(w, http.StatusForbidden, "out_of_scope", "The granted scope does not cover this action.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The support session does not exist for this tenant.")
	case errors.Is(err, ErrUnknownOperator):
		writeProblem(w, http.StatusNotFound, "unknown_operator", "No active support operator has that subject.")
	case errors.Is(err, ErrAuditUnavailable):
		writeProblem(w, http.StatusServiceUnavailable, "audit_unavailable", "Support access cannot be logged, so it is denied.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	default:
		s.log.Error("support route failure", "error", err)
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
