// HTTP routes for the student bulk import wizard (DAY-02).
//
// The tenant comes from the verified principal and the branch from the token's
// branch list. Both routes require students.write. Preview never writes; commit
// writes only valid new rows and is safe to repeat.
package imports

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
	// ActionImport is the existing student write permission.
	ActionImport = "students.write"
	maxBodyBytes = 8 << 20
)

// Server mounts the import routes.
type Server struct {
	Importer *Importer
	log      *slog.Logger
}

// NewServer needs a store. A nil logger uses the default logger.
func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{
		Importer: &Importer{Store: store, ChunkSize: 500},
		log:      logger,
	}, nil
}

// Mount registers the preview, commit and undo routes.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/imports/students/preview", s.preview)
	mux.HandleFunc("POST /v1/imports/students/commit", s.commit)
	mux.HandleFunc("POST /v1/imports/students/undo", s.undo)
}

type importBody struct {
	BranchID string            `json:"branchId"`
	CSV      string            `json:"csv"`
	Mapping  map[string]string `json:"mapping"`
}

type undoBody struct {
	BranchID string `json:"branchId"`
	BundleID string `json:"bundleId"`
}

func (s *Server) preview(w http.ResponseWriter, r *http.Request) {
	s.handle(w, r, false)
}

func (s *Server) commit(w http.ResponseWriter, r *http.Request) {
	s.handle(w, r, true)
}

func (s *Server) handle(w http.ResponseWriter, r *http.Request, commit bool) {
	tenant, ok := s.authorize(w, r)
	if !ok {
		return
	}
	var body importBody
	if !decodeImport(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	var (
		report Report
		err    error
	)
	if commit {
		report, err = s.Importer.CommitAs(r.Context(), tenant, branch, subjectOf(r), strings.NewReader(body.CSV), body.Mapping)
	} else {
		report, err = s.Importer.Preview(r.Context(), tenant, branch, strings.NewReader(body.CSV), body.Mapping)
	}
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, report)
}

func (s *Server) undo(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r)
	if !ok {
		return
	}
	var body undoBody
	if !decodeImport(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Importer.Undo(r.Context(), tenant, branch, subjectOf(r), body.BundleID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func subjectOf(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request) (string, bool) {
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
		ActionImport, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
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

func decodeImport(w http.ResponseWriter, r *http.Request, dst any) bool {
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
	case errors.Is(err, ErrMapping):
		writeProblem(w, http.StatusBadRequest, "invalid_mapping", err.Error())
	case errors.Is(err, ErrFile):
		writeProblem(w, http.StatusBadRequest, "invalid_csv", err.Error())
	case errors.Is(err, ErrUndo):
		writeProblem(w, http.StatusBadRequest, "invalid_undo", err.Error())
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The import undo bundle was not found in this branch.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required and must be valid ids.")
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "imports_not_configured", "Student import is not configured on this server.")
	default:
		s.log.Error("student import failure", "error", err)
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
