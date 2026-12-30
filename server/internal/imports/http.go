// HTTP routes for the student bulk import wizard (DAY-02).
//
// The tenant comes from the verified principal and the branch from the token's
// branch list. Both routes require students.write. Preview never writes; commit
// writes only valid new rows and is safe to repeat.
package imports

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

// Mount registers the analyze, preview, commit and undo routes.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/imports/students/analyze", s.analyze)
	mux.HandleFunc("POST /v1/imports/students/preview", s.preview)
	mux.HandleFunc("POST /v1/imports/students/commit", s.commit)
	mux.HandleFunc("POST /v1/imports/students/undo", s.undo)
}

type importBody struct {
	BranchID          string            `json:"branchId"`
	CSV               string            `json:"csv"`
	SpreadsheetBase64 string            `json:"spreadsheetBase64"`
	Mapping           map[string]string `json:"mapping"`
}

type undoImportBody struct {
	BranchID string `json:"branchId"`
	BundleID string `json:"bundleId"`
}

func (b importBody) table() (sheet, string, error) {
	csvText := b.CSV
	spreadsheet := strings.TrimSpace(b.SpreadsheetBase64)
	if strings.TrimSpace(csvText) != "" && spreadsheet != "" {
		return sheet{}, "", fmt.Errorf("%w: send csv or spreadsheetBase64, not both", ErrFile)
	}
	if spreadsheet != "" {
		raw, err := base64.StdEncoding.DecodeString(spreadsheet)
		if err != nil {
			return sheet{}, "", fmt.Errorf("%w: spreadsheetBase64 is not valid base64", ErrFile)
		}
		table, err := parseXLSX(raw)
		return table, "xlsx", err
	}
	if strings.TrimSpace(csvText) == "" {
		return sheet{}, "", fmt.Errorf("%w: csv or spreadsheetBase64 is required", ErrFile)
	}
	table, err := parseCSV(strings.NewReader(csvText))
	return table, "csv", err
}

func (s *Server) analyze(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.authorize(w, r); !ok {
		return
	}
	var body importBody
	if !decodeImport(w, r, &body) {
		return
	}
	if _, ok := branchScope(w, r, body.BranchID); !ok {
		return
	}
	table, format, err := body.table()
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, analysisFor(format, table, table.mergedCells))
}

func (s *Server) preview(w http.ResponseWriter, r *http.Request) {
	s.handle(w, r, false)
}

func (s *Server) commit(w http.ResponseWriter, r *http.Request) {
	s.handle(w, r, true)
}

func (s *Server) undo(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r)
	if !ok {
		return
	}
	var body undoImportBody
	if !decodeImport(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	if strings.TrimSpace(body.BundleID) == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "bundleId is required.")
		return
	}
	result, err := s.Importer.Undo(r.Context(), tenant, branch, subjectID(r), body.BundleID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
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
	table, _, err := body.table()
	if err != nil {
		s.fail(w, err)
		return
	}
	var report Report
	if commit {
		report, err = s.Importer.CommitTable(r.Context(), tenant, branch, subjectID(r), table, body.Mapping)
	} else {
		report, err = s.Importer.PreviewTable(r.Context(), tenant, branch, table, body.Mapping)
	}
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, report)
}

func subjectID(r *http.Request) string {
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
	case errors.Is(err, ErrBundle):
		writeProblem(w, http.StatusNotFound, "not_found", "The undo bundle was not found in this branch.")
	case errors.Is(err, ErrUndoConflict):
		writeProblem(w, http.StatusConflict, "bundle_already_undone", "The undo bundle was already undone.")
	case errors.Is(err, ErrUndoExpired):
		writeProblem(w, http.StatusConflict, "undo_window_expired", "The 24-hour undo window for this import has expired.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrFile):
		writeProblem(w, http.StatusBadRequest, "invalid_csv", err.Error())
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
