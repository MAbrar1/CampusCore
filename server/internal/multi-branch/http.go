// HTTP routes for multi-branch operations (FAM-20: MB-01, MB-03, MB-05,
// MB-07).
//
// The group document spans the tenant's branches, so every route needs a
// tenant token with an explicit permission and a group scope: an admin token,
// a wildcard branch in the branch list or the wildcard permission (with a
// branch list present). Tenant identity comes from the verified principal.
package multibranch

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

const maxBodyBytes = 1 << 20

// Server mounts the multi-branch routes.
type Server struct {
	Service *Service
	log     *slog.Logger
}

func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	service := &Service{Store: store}
	if directory, ok := store.(Directory); ok {
		service.Directory = directory
	}
	return &Server{Service: service, log: logger}, nil
}

// Mount registers the authenticated multi-branch routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/multi-branch", s.overview)
	mux.HandleFunc("POST /v1/multi-branch/branches", s.recordBranch)
	mux.HandleFunc("POST /v1/multi-branch/transfers", s.requestTransfer)
	mux.HandleFunc("POST /v1/multi-branch/transfers/{transferId}/approve", s.approveTransfer)
	mux.HandleFunc("POST /v1/multi-branch/transfers/{transferId}/reverse", s.reverseTransfer)
	mux.HandleFunc("POST /v1/multi-branch/inter-branch", s.requestInterBranch)
	mux.HandleFunc("POST /v1/multi-branch/inter-branch/{entryId}/approve", s.approveInterBranch)
	mux.HandleFunc("POST /v1/multi-branch/fee-structures", s.createFeeStructure)
	mux.HandleFunc("POST /v1/multi-branch/fee-structures/{structureId}/publish", s.publishFeeStructure)
	mux.HandleFunc("POST /v1/multi-branch/fee-structures/{structureId}/overrides", s.setFeeOverride)
	mux.HandleFunc("GET /v1/multi-branch/fee-structures/{structureId}/effective", s.resolveFee)
	mux.HandleFunc("POST /v1/multi-branch/delegation-matrix", s.setDelegation)
	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}/delegation-matrix", s.listDelegationPlatform)
	mux.HandleFunc("PUT /v1/platform/tenants/{tenantId}/delegation-matrix/{area}/lock", s.lockDelegationPlatform)
}

func (s *Server) overview(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	result, err := s.Service.Overview(r.Context(), tenant)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) recordBranch(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body BranchSnapshotInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.RecordBranch(r.Context(), tenant, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) requestTransfer(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body TransferInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.RequestTransfer(r.Context(), tenant, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) approveTransfer(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body TransferApproveInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.ApproveTransfer(r.Context(), tenant, subject(r), r.PathValue("transferId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) reverseTransfer(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body TransferReverseInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.ReverseTransfer(r.Context(), tenant, subject(r), r.PathValue("transferId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) requestInterBranch(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body InterBranchInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.RequestInterBranch(r.Context(), tenant, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) approveInterBranch(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionApprove)
	if !ok {
		return
	}
	var body InterBranchApproveInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.ApproveInterBranch(r.Context(), tenant, subject(r), r.PathValue("entryId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) createFeeStructure(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body FeeStructureInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.CreateFeeStructure(r.Context(), tenant, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) publishFeeStructure(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body PublishFeeInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.PublishFeeStructure(r.Context(), tenant, subject(r), r.PathValue("structureId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) setFeeOverride(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body FeeOverrideInput
	if !decode(w, r, &body) {
		return
	}
	result, err := s.Service.SetFeeOverride(r.Context(), tenant, subject(r), r.PathValue("structureId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) resolveFee(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	result, err := s.Service.ResolveFee(
		r.Context(), tenant, r.PathValue("structureId"),
		r.URL.Query().Get("branchId"), r.URL.Query().Get("date"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) setDelegation(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionWrite)
	if !ok {
		return
	}
	var body DelegationInput
	if !decode(w, r, &body) {
		return
	}
	row, err := s.Service.SetDelegation(r.Context(), tenant, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, row)
}

func (s *Server) listDelegationPlatform(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorizePlatform(w, r, ActionPlatformDelegationRead)
	if !ok {
		return
	}
	overview, err := s.Service.Overview(r.Context(), tenant)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rows": overview.DelegationMatrix})
}

func (s *Server) lockDelegationPlatform(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorizePlatform(w, r, ActionPlatformDelegationLock)
	if !ok {
		return
	}
	var body struct {
		Locked *bool  `json:"locked"`
		Reason string `json:"reason"`
	}
	if !decode(w, r, &body) {
		return
	}
	if body.Locked == nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "locked must be true or false.")
		return
	}
	row, err := s.Service.SetDelegationLock(r.Context(), tenant, subject(r), r.PathValue("area"), *body.Locked, body.Reason)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, row)
}

// authorizePlatform checks a platform operator (Super Admin or a platform role
// with the explicit permission) for a tenant's delegation matrix route.
func (s *Server) authorizePlatform(w http.ResponseWriter, r *http.Request, action string) (string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if !p.Platform {
		writeProblem(w, http.StatusForbidden, "platform_required", "A platform operator token is required.")
		return "", false
	}
	tenant := strings.TrimSpace(r.PathValue("tenantId"))
	if !isUUID(tenant) {
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant must be a UUID.")
		return "", false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: tenant, Permissions: p.Permissions, Platform: true},
		action, policy.Resource{TenantID: tenant}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "A platform operator with this permission is required.")
		return "", false
	}
	return tenant, true
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

// authorize checks the tenant token, the permission and the group scope. A
// token whose branch list is limited cannot read or change the group document
// unless it carries the wildcard permission (tenant admin) or the wildcard
// branch.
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
	if !p.Admin {
		if len(p.Branches) == 0 {
			writeProblem(w, http.StatusForbidden, "branch_scope", "Multi-branch operations need a token with an explicit branch list.")
			return "", false
		}
		group := false
		for _, branch := range p.Branches {
			if strings.TrimSpace(branch) == "*" {
				group = true
			}
		}
		for _, perm := range p.Permissions {
			if strings.TrimSpace(perm) == "*" {
				group = true
			}
		}
		if !group {
			writeProblem(w, http.StatusForbidden, "branch_scope", "Multi-branch operations need a group-scoped token.")
			return "", false
		}
	}
	return p.TenantID, true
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
	var ruleErr *RuleError
	switch {
	case errors.As(err, &ruleErr):
		writeProblem(w, http.StatusConflict, ruleErr.Code, ruleErr.Message)
	case errors.Is(err, ErrOpConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "state_conflict", "Multi-branch records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No multi-branch record matches those details.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant is required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "multi_branch_not_configured", "The multi-branch service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("multi-branch route failure", "kind", fmt.Sprintf("%T", err))
		}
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
