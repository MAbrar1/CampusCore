package desktop_workspace

import (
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

const maxBodyBytes = 64 << 10

// Server exposes the desktop workspace routes.
type Server struct {
	Service *Service
	Log     *slog.Logger
}

func NewServer(store Store, log *slog.Logger) *Server {
	return &Server{Service: &Service{Store: store}, Log: log}
}

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/workspace/sign-in", s.startSignIn)
	mux.HandleFunc("GET /v1/workspace/sign-in", s.getSignIn)
	mux.HandleFunc("POST /v1/workspace/sign-in/progress", s.advanceSignIn)
	mux.HandleFunc("POST /v1/workspace/relocations", s.recordRelocation)
	mux.HandleFunc("GET /v1/workspace/relocations", s.listRelocations)
}

type startSignInRequest struct {
	BranchID string `json:"branchId"`
	DeviceID string `json:"deviceId"`
}

type startSignInResponse struct {
	Session SignInSession `json:"session"`
	Resumed bool          `json:"resumed"`
}

func (s *Server) startSignIn(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body startSignInRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	p := httpx.PrincipalFrom(r.Context())
	session, resumed, err := s.Service.StartSignIn(r.Context(), tenant, branch, p.Subject, p.Roles, body.DeviceID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, startSignInResponse{Session: session, Resumed: resumed})
}

func (s *Server) getSignIn(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	session, err := s.Service.GetSignIn(r.Context(), tenant, branch, r.URL.Query().Get("deviceId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, startSignInResponse{Session: session, Resumed: true})
}

type progressRequest struct {
	BranchID   string `json:"branchId"`
	DeviceID   string `json:"deviceId"`
	StageIndex int    `json:"stageIndex"`
	BytesDone  int64  `json:"bytesDone"`
	Cursor     int64  `json:"cursor"`
	Status     string `json:"status"`
	Revision   int64  `json:"revision"`
}

func (s *Server) advanceSignIn(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body progressRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	session, replayed, err := s.Service.AdvanceSignIn(r.Context(), tenant, branch, subject(r), body.DeviceID, ProgressInput{
		StageIndex: body.StageIndex, BytesDone: body.BytesDone, Cursor: body.Cursor,
		Status: body.Status, Revision: body.Revision,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, startSignInResponse{Session: session, Resumed: replayed})
}

type relocationRequest struct {
	BranchID       string `json:"branchId"`
	OperationID    string `json:"operationId"`
	WorkspaceID    string `json:"workspaceId"`
	DeviceID       string `json:"deviceId"`
	ManifestSHA256 string `json:"manifestSha256"`
	State          string `json:"state"`
	Note           string `json:"note"`
}

type relocationResponse struct {
	Relocation RelocationReport `json:"relocation"`
	Replayed   bool             `json:"replayed"`
}

func (s *Server) recordRelocation(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body relocationRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	report, replayed, err := s.Service.RecordRelocation(r.Context(), tenant, branch, subject(r), RelocationInput{
		OperationID: body.OperationID, WorkspaceID: body.WorkspaceID, DeviceID: body.DeviceID,
		ManifestSHA256: body.ManifestSHA256, State: body.State, Note: body.Note,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if replayed {
		status = http.StatusOK
	}
	writeJSON(w, status, relocationResponse{Relocation: report, Replayed: replayed})
}

type relocationListResponse struct {
	Relocations []RelocationReport `json:"relocations"`
}

func (s *Server) listRelocations(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	reports, err := s.Service.ListRelocations(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, relocationListResponse{Relocations: reports})
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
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

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func writeProblem(w http.ResponseWriter, status int, code, title string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": title, "status": status, "code": code,
	})
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", "The request is not valid.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The workspace sign-in session was not found.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "conflict", "The workspace state changed or conflicts with an earlier command.")
	default:
		if s != nil && s.Log != nil {
			s.Log.Error("desktop workspace request failed", "error_type", fmt.Sprintf("%T", err))
		}
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The workspace request could not be completed.")
	}
}
