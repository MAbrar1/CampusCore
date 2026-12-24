package syncapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"

	"campuscore/server/internal/httpx"
)

const (
	defaultPageSize = 100
	maxPageSize     = 500
)

var (
	// ErrStaleCursor means the client asks for a point after the stream's end. It must
	// take a fresh snapshot instead of silently skipping changes.
	ErrStaleCursor = errors.New("sync: cursor is ahead of the stream")
	// ErrBranchScope means a requested branch is outside the token's branch list.
	ErrBranchScope = errors.New("sync: branch is outside the token scope")
)

// PullRequest is the body of POST /v1/sync/pull.
type PullRequest struct {
	TenantID  string   `json:"tenantId"`
	DeviceID  string   `json:"deviceId"`
	Cursor    int64    `json:"cursor"`
	Limit     int      `json:"limit"`
	BranchIDs []string `json:"branchIds"`
}

// PullChange is one accepted change in commit order.
type PullChange struct {
	OperationID   string         `json:"operationId"`
	BranchID      string         `json:"branchId"`
	EntityType    string         `json:"entityType"`
	EntityID      string         `json:"entityId"`
	OperationType string         `json:"operationType"`
	Revision      int64          `json:"revision"`
	CommitIndex   int64          `json:"commitIndex"`
	Payload       map[string]any `json:"payload"`
}

// PullResponse is one bounded page. NextCursor is the commit index to send next.
type PullResponse struct {
	Changes    []PullChange `json:"changes"`
	NextCursor int64        `json:"nextCursor"`
	HasMore    bool         `json:"hasMore"`
}

func (s *Server) pull(w http.ResponseWriter, r *http.Request) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return
	}
	if p.Platform {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A platform principal cannot pull tenant changes.")
		return
	}

	var req PullRequest
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return
	}
	req.TenantID = strings.TrimSpace(req.TenantID)
	req.DeviceID = strings.TrimSpace(req.DeviceID)
	if !isUUID(req.TenantID) || !isUUID(req.DeviceID) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "tenantId and deviceId must be UUIDs.")
		return
	}
	if p.TenantID != req.TenantID {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "The token is not valid for this tenant.")
		return
	}
	if req.Cursor < 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_cursor", "cursor must be 0 or greater.")
		return
	}
	if req.Limit < 0 || req.Limit > maxPageSize {
		writeProblem(w, http.StatusBadRequest, "invalid_limit",
			fmt.Sprintf("limit must be 0 (server default) or between 1 and %d.", maxPageSize))
		return
	}
	active, err := s.svc.Store.DeviceActive(r.Context(), req.TenantID, req.DeviceID)
	if err != nil {
		s.log.Error("sync device lookup failed", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
		return
	}
	if !active {
		writeProblem(w, http.StatusForbidden, "device_denied",
			"The device is not enrolled and active for this tenant.")
		return
	}

	page, err := s.svc.Pull(r.Context(), p, req)
	switch {
	case errors.Is(err, ErrBranchScope):
		writeProblem(w, http.StatusForbidden, "branch_scope", "A requested branch is outside the token scope.")
		return
	case errors.Is(err, ErrStaleCursor):
		writeProblem(w, http.StatusConflict, "stale_cursor",
			"The cursor is ahead of the stream; take a fresh snapshot.")
		return
	case err != nil:
		s.log.Error("sync pull failed", "tenant", req.TenantID, "device", req.DeviceID, "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
		return
	}
	writeJSON(w, http.StatusOK, page)
}

// Pull reads one bounded page of accepted changes after the cursor.
func (s *Service) Pull(ctx context.Context, p *httpx.Principal, req PullRequest) (PullResponse, error) {
	branches, err := requestedBranches(p, req.BranchIDs)
	if err != nil {
		return PullResponse{}, err
	}
	max, err := s.Store.MaxCommit(ctx, req.TenantID)
	if err != nil {
		return PullResponse{}, err
	}
	if req.Cursor > max {
		return PullResponse{}, ErrStaleCursor
	}

	limit := req.Limit
	if limit <= 0 {
		limit = defaultPageSize
	}
	// Ask for one extra row to know whether another page exists without counting.
	changes, err := s.Store.PullChanges(ctx, req.TenantID, branches, req.Cursor, limit+1)
	if err != nil {
		return PullResponse{}, err
	}

	hasMore := len(changes) > limit
	if hasMore {
		changes = changes[:limit]
	}
	page := PullResponse{
		Changes:    make([]PullChange, 0, len(changes)),
		NextCursor: req.Cursor,
		HasMore:    hasMore,
	}
	for _, change := range changes {
		page.Changes = append(page.Changes, PullChange{
			OperationID: change.OperationID, BranchID: change.BranchID,
			EntityType: change.EntityType, EntityID: change.EntityID,
			OperationType: change.OperationType, Revision: change.Revision,
			CommitIndex: change.CommitIndex, Payload: change.Payload,
		})
		page.NextCursor = change.CommitIndex
	}
	if s.Logger != nil {
		s.Logger.Info("sync pull", "tenant", req.TenantID, "device", req.DeviceID,
			"cursor", req.Cursor, "changes", len(page.Changes), "hasMore", hasMore)
	}
	return page, nil
}

// requestedBranches returns the branches to query. A token with no branch list is
// tenant-wide; a list is authoritative, and a request may narrow it but never widen it.
func requestedBranches(p *httpx.Principal, requested []string) ([]string, error) {
	allowed := make([]string, 0, len(p.Branches))
	for _, branch := range p.Branches {
		branch = strings.TrimSpace(branch)
		if branch != "" {
			allowed = append(allowed, branch)
		}
	}
	if len(requested) == 0 {
		return allowed, nil
	}
	requested = append([]string(nil), requested...)
	for i := range requested {
		requested[i] = strings.TrimSpace(requested[i])
		if requested[i] == "" {
			return nil, ErrBranchScope
		}
		if p.Admin || len(allowed) == 0 {
			continue
		}
		ok := false
		for _, branch := range allowed {
			if branch == "*" || branch == requested[i] {
				ok = true
				break
			}
		}
		if !ok {
			return nil, ErrBranchScope
		}
	}
	return requested, nil
}
