package cost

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

const maxBodyBytes = 32 << 10

// Server exposes the platform cost routes. Platform scope and the permission
// decision are re-derived per request from the verified principal.
type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil {
		return nil, fmt.Errorf("cost: a service is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{svc: svc, log: logger}, nil
}

// Mount registers the platform cost routes. They sit behind the same
// authenticated chain as the rest of /v1/platform.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/platform/cost/targets", s.targets)
	mux.HandleFunc("GET /v1/platform/cost/statement", s.statement)
	mux.HandleFunc("GET /v1/platform/cost/budgets", s.budgets)
	mux.HandleFunc("POST /v1/platform/cost/meter-events", s.recordMeter)
	mux.HandleFunc("POST /v1/platform/cost/shared-pools", s.createPool)
	mux.HandleFunc("POST /v1/platform/cost/budgets", s.saveBudget)
	mux.HandleFunc("POST /v1/platform/cost/active-students", s.saveActiveStudents)
}

func (s *Server) targets(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionRead); !ok {
		return
	}
	targets, err := s.svc.Targets(r.Context())
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"targets": targets})
}

func (s *Server) statement(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionRead); !ok {
		return
	}
	q := r.URL.Query()
	stmt, err := s.svc.Statement(r.Context(), q.Get("tenantId"), q.Get("branchId"), q.Get("month"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, stmt)
}

func (s *Server) budgets(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r, ActionRead); !ok {
		return
	}
	q := r.URL.Query()
	views, err := s.svc.ListBudgets(r.Context(), q.Get("tenantId"), q.Get("branchId"), q.Get("month"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"budgets": views})
}

func (s *Server) recordMeter(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body MeterInput
	if !decode(w, r, &body) {
		return
	}
	ev, replayed, err := s.svc.RecordMeter(r.Context(), p.Subject, body)
	if err != nil {
		s.fail(w, err)
		return
	}
	if replayed {
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, http.StatusOK, map[string]any{"event": ev, "replayed": replayed})
}

func (s *Server) createPool(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body PoolInput
	if !decode(w, r, &body) {
		return
	}
	pool, replayed, err := s.svc.CreatePool(r.Context(), p.Subject, body)
	if err != nil {
		s.fail(w, err)
		return
	}
	if replayed {
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, http.StatusOK, map[string]any{"pool": pool, "replayed": replayed})
}

func (s *Server) saveBudget(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body BudgetInput
	if !decode(w, r, &body) {
		return
	}
	saved, replayed, err := s.svc.SaveBudget(r.Context(), p.Subject, body)
	if err != nil {
		s.fail(w, err)
		return
	}
	if replayed {
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, http.StatusOK, map[string]any{"budget": saved, "replayed": replayed})
}

func (s *Server) saveActiveStudents(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body ActiveStudentsInput
	if !decode(w, r, &body) {
		return
	}
	saved, err := s.svc.SaveActiveStudents(r.Context(), p.Subject, body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"activeStudents": saved})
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
		writeProblem(w, http.StatusForbidden, decision.Reason, "A platform operator with cost permission is required.")
		return nil, false
	}
	return p, true
}

func decode(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request",
			"Body must be a JSON object with known fields.")
		return false
	}
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The tenant or branch does not exist.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "conflict",
			"The budget changed since it was loaded. Refresh and try again.")
	default:
		s.log.Error("cost route failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error",
			"The request could not be completed.")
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
