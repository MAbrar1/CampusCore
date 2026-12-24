package syncapi

import (
	"context"
	"net/http"
	"strconv"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	defaultProjectionSize = 200
	maxProjectionSize     = 500
)

// ProjectedStudent is one student row in the local fee-counter projection. It is
// a projection, not a domain read: the device keeps the row and answers search
// from it while offline.
type ProjectedStudent struct {
	ID              string    `json:"id"`
	BranchID        string    `json:"branchId"`
	Name            string    `json:"name"`
	AdmissionNumber string    `json:"admissionNumber"`
	ClassName       string    `json:"className,omitempty"`
	UpdatedAt       time.Time `json:"updatedAt"`
}

// StudentProjection is one bounded page. NextSince and NextID form the cursor for
// the following page; both are echoed so a device can store them without parsing
// the last row's time with its own clock.
type StudentProjection struct {
	Students  []ProjectedStudent `json:"students"`
	NextSince string             `json:"nextSince,omitempty"`
	NextID    string             `json:"nextId,omitempty"`
	HasMore   bool               `json:"hasMore"`
}

// projectionStudents serves GET /v1/sync/projection/students. A device pulls the
// student rows it needs for the fee counter; money never comes from this route.
//
// The route applies the same scope rules as the pull stream: the token's tenant,
// its branch list, and an active enrolled device.
func (s *Server) projectionStudents(w http.ResponseWriter, r *http.Request) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return
	}
	if p.Platform {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A platform principal cannot read tenant projections.")
		return
	}

	deviceID := strings.TrimSpace(r.URL.Query().Get("deviceId"))
	if !isUUID(deviceID) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "deviceId must be a UUID.")
		return
	}
	branchID := strings.TrimSpace(r.URL.Query().Get("branchId"))
	if branchID != "" && !isUUID(branchID) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "branchId must be a UUID.")
		return
	}
	if branchID != "" && !branchAllowed(p, branchID) {
		writeProblem(w, http.StatusForbidden, "branch_scope", "The branch is outside the token scope.")
		return
	}
	if !p.Admin && branchID == "" && len(p.Branches) > 0 {
		writeProblem(w, http.StatusBadRequest, "invalid_request",
			"branchId is required when the token is limited to branches.")
		return
	}

	var since time.Time
	if raw := strings.TrimSpace(r.URL.Query().Get("since")); raw != "" {
		parsed, err := time.Parse(time.RFC3339Nano, raw)
		if err != nil {
			writeProblem(w, http.StatusBadRequest, "invalid_cursor", "since must be RFC 3339.")
			return
		}
		since = parsed.UTC()
	}
	afterID := strings.TrimSpace(r.URL.Query().Get("afterId"))
	if afterID != "" && !isUUID(afterID) {
		writeProblem(w, http.StatusBadRequest, "invalid_cursor", "afterId must be a UUID.")
		return
	}
	limit := defaultProjectionSize
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed < 1 || parsed > maxProjectionSize {
			writeProblem(w, http.StatusBadRequest, "invalid_limit",
				"limit must be between 1 and "+strconv.Itoa(maxProjectionSize)+".")
			return
		}
		limit = parsed
	}

	active, err := s.svc.Store.DeviceActive(r.Context(), p.TenantID, deviceID)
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

	page, err := s.svc.Students(r.Context(), p.TenantID, branchID, since, afterID, limit)
	if err != nil {
		s.log.Error("student projection failed", "tenant", p.TenantID, "device", deviceID, "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
		return
	}
	writeJSON(w, http.StatusOK, page)
}

// Students reads one page after the cursor. The page carries the cursor of its
// last row, so a device that stores it resumes exactly once.
func (s *Service) Students(ctx context.Context, tenantID, branchID string, since time.Time, afterID string, limit int) (StudentProjection, error) {
	if limit <= 0 {
		limit = defaultProjectionSize
	}
	rows, err := s.Store.ProjectionStudents(ctx, tenantID, branchID, since, afterID, limit+1)
	if err != nil {
		return StudentProjection{}, err
	}
	hasMore := len(rows) > limit
	if hasMore {
		rows = rows[:limit]
	}
	page := StudentProjection{
		Students: make([]ProjectedStudent, 0, len(rows)),
		HasMore:  hasMore,
	}
	for _, row := range rows {
		page.Students = append(page.Students, row)
		page.NextSince = row.UpdatedAt.UTC().Format(time.RFC3339Nano)
		page.NextID = row.ID
	}
	if s.Logger != nil {
		s.Logger.Info("student projection", "tenant", tenantID, "branch", branchID,
			"students", len(page.Students), "hasMore", hasMore)
	}
	return page, nil
}
