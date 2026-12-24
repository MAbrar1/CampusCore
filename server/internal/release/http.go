package release

import (
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
)

const maxBody = 64 << 10

type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil || svc.Store == nil {
		return nil, fmt.Errorf("release: a service with a store is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{svc: svc, log: logger}, nil
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/platform/releases", s.publish)
	mux.HandleFunc("GET /v1/platform/releases", s.list)
	mux.HandleFunc("POST /v1/platform/releases/{releaseId}/kill", s.kill)
	mux.HandleFunc("POST /v1/platform/releases/{releaseId}/rollout", s.rollout)
	mux.HandleFunc("GET /v1/releases/manifest", s.manifest)
}

type releaseView struct {
	ID                  string `json:"id"`
	Component           string `json:"component"`
	Version             string `json:"version"`
	Channel             string `json:"channel"`
	ArtifactSHA256      string `json:"artifactSha256"`
	Signature           string `json:"signature"`
	MinSupportedVersion string `json:"minSupportedVersion,omitempty"`
	Killed              bool   `json:"killed"`
	PublishedAt         string `json:"publishedAt"`
}

func (s *Server) view(r Release) releaseView {
	return releaseView{
		ID: r.ID, Component: string(r.Component), Version: r.Version,
		Channel: string(r.Channel), ArtifactSHA256: hex.EncodeToString(r.ArtifactSHA256),
		Signature: hex.EncodeToString(r.Signature), MinSupportedVersion: r.MinSupportedVersion,
		Killed: r.Killed, PublishedAt: r.PublishedAt.UTC().Format(time.RFC3339),
	}
}

func (s *Server) now() time.Time { return s.svc.now() }

func (s *Server) principal(w http.ResponseWriter, r *http.Request) (*httpx.Principal, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, false
	}
	return p, true
}

func principalOf(p *httpx.Principal) Principal {
	return Principal{Subject: p.Subject, Permissions: p.Permissions, Platform: p.Platform}
}

func (s *Server) publish(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	var body struct {
		Component           string `json:"component"`
		Version             string `json:"version"`
		Channel             string `json:"channel"`
		ArtifactSHA256      string `json:"artifactSha256"`
		Signature           string `json:"signature"`
		MinSupportedVersion string `json:"minSupportedVersion"`
	}
	if !decode(w, r, &body) {
		return
	}
	sha, err := hex.DecodeString(strings.TrimSpace(body.ArtifactSHA256))
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "artifactSha256 must be hex.")
		return
	}
	sig, err := hex.DecodeString(strings.TrimSpace(body.Signature))
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "signature must be hex.")
		return
	}
	created, err := s.svc.Publish(r.Context(), principalOf(p), PublishInput{
		Component:      Component(strings.TrimSpace(body.Component)),
		Version:        body.Version,
		Channel:        Channel(strings.TrimSpace(body.Channel)),
		ArtifactSHA256: sha, Signature: sig,
		MinSupportedVersion: body.MinSupportedVersion,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, s.view(created))
}

func (s *Server) list(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	component := Component(strings.TrimSpace(r.URL.Query().Get("component")))
	channel := Channel(strings.TrimSpace(r.URL.Query().Get("channel")))
	releases, err := s.svc.List(r.Context(), principalOf(p), component, channel)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]releaseView, 0, len(releases))
	for _, rel := range releases {
		out = append(out, s.view(rel))
	}
	writeJSON(w, http.StatusOK, map[string]any{"releases": out})
}

func (s *Server) kill(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	killed, err := s.svc.Kill(r.Context(), principalOf(p), r.PathValue("releaseId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, s.view(killed))
}

func (s *Server) rollout(w http.ResponseWriter, r *http.Request) {
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	var body struct {
		TenantID string `json:"tenantId"`
		Percent  int    `json:"percent"`
	}
	if !decode(w, r, &body) {
		return
	}
	if err := s.svc.SetRollout(r.Context(), principalOf(p), r.PathValue("releaseId"), body.TenantID, body.Percent); err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) manifest(w http.ResponseWriter, r *http.Request) {
	component := Component(strings.TrimSpace(r.URL.Query().Get("component")))
	channel := Channel(strings.TrimSpace(r.URL.Query().Get("channel")))
	tenantID := strings.TrimSpace(r.URL.Query().Get("tenantId"))
	rel, err := s.svc.Manifest(r.Context(), component, channel, tenantID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, s.view(rel))
}

func decode(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBody))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return false
	}
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrForbidden):
		writeProblem(w, http.StatusForbidden, "forbidden", "You do not have permission for this action.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The release does not exist.")
	case errors.Is(err, ErrUnsigned):
		writeProblem(w, http.StatusBadRequest, "unsigned", "A release signature is required.")
	case errors.Is(err, ErrBadSignature):
		writeProblem(w, http.StatusBadRequest, "bad_signature", "The release signature does not verify.")
	case errors.Is(err, ErrNoManifest):
		writeProblem(w, http.StatusNotFound, "no_manifest", "No signed manifest is available for this component and channel.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrDuplicate):
		writeProblem(w, http.StatusConflict, "duplicate", "That version has already been published.")
	case errors.Is(err, ErrNoStore):
		writeProblem(w, http.StatusServiceUnavailable, "unavailable", "Release store is not configured.")
	default:
		s.log.Error("release route failure", "error", err)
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
