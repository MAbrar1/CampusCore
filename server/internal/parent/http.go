package parent

import (
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
)

const (
	maxBodyBytes     = 1 << 20
	parentSessionHdr = "X-Parent-Session"
)

// Server mounts the parent activation and child home routes.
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

// Mount registers the parent routes on the API mux. These routes do not use a
// staff bearer token: activation has no session yet, and home uses the opaque
// parent session token in X-Parent-Session.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/parent/activate", s.activate)
	mux.HandleFunc("GET /v1/parent/home", s.home)
}

type activateBody struct {
	SchoolCode     string `json:"schoolCode"`
	ActivationCode string `json:"activationCode"`
	Pin            string `json:"pin"`
}

func (s *Server) activate(w http.ResponseWriter, r *http.Request) {
	var body activateBody
	if !decode(w, r, &body) {
		return
	}
	session, err := s.Service.Activate(r.Context(), ActivateInput{
		SchoolCode:     body.SchoolCode,
		ActivationCode: body.ActivationCode,
		PIN:            body.Pin,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, session)
}

func (s *Server) home(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	home, err := s.Service.Home(
		r.Context(),
		r.Header.Get(parentSessionHdr),
		query.Get("guardianId"),
		query.Get("childId"),
	)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, home)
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
	case errors.Is(err, ErrActivation):
		writeProblem(w, http.StatusUnauthorized, "activation_invalid", "The activation code or PIN is not valid.")
	case errors.Is(err, ErrSession):
		writeProblem(w, http.StatusUnauthorized, "parent_session_invalid", "The parent session is missing, expired or invalid.")
	case errors.Is(err, ErrGuardianScope):
		writeProblem(w, http.StatusForbidden, "scope_denied", "This child is not linked to your guardian profile.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No such record in this parent session.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "parent_not_configured", "The parent routes are not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("parent failure", "error", err)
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

var _ = strings.TrimSpace
