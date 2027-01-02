// Package desktopworkspace implements the DW-04 first-sync priority API.
//
// The route returns one branch's accepted sync changes in priority order:
// today, fees, people, then history. Each priority has its own commit cursor so
// a new PC can stop and continue without skipping records. The route is
// read-only and returns no tenant or student data outside the verified token.
package desktopworkspace

import (
	"context"
	"errors"
	"strings"
)

const (
	// ActionRead is the permission needed to read the first-sync plan.
	ActionRead = "sync.read"
	// FeatureDesktopWorkspace is the plan feature that enables this route.
	FeatureDesktopWorkspace = "desktop_workspace"

	DefaultLimit = 100
	MaxLimit     = 500

	PriorityToday   = "today"
	PriorityFees    = "fees"
	PriorityPeople  = "people"
	PriorityHistory = "history"
)

var (
	ErrInvalid = errors.New("desktop workspace: invalid request")
	ErrStore   = errors.New("desktop workspace: store is not configured")
)

// PriorityOrder is the canonical first-sync order.
var PriorityOrder = []string{
	PriorityToday,
	PriorityFees,
	PriorityPeople,
	PriorityHistory,
}

// Entitlement is the tenant plan data this route checks. Present is false when
// the tenant has no published entitlement snapshot, which fails closed.
type Entitlement struct {
	Present         bool
	PlanCode        string
	PlanPermissions []string
	Features        map[string]bool
}

// Change is one accepted sync operation returned by the first-sync route.
type Change struct {
	TenantID      string         `json:"-"`
	OperationID   string         `json:"operationId"`
	BranchID      string         `json:"branchId"`
	EntityType    string         `json:"entityType"`
	EntityID      string         `json:"entityId"`
	OperationType string         `json:"operationType"`
	Revision      int64          `json:"revision"`
	CommitIndex   int64          `json:"commitIndex"`
	Payload       map[string]any `json:"payload"`
	PayloadBytes  int64          `json:"-"`
}

// Bucket is the total count and size estimate for one priority.
type Bucket struct {
	Priority       string `json:"priority"`
	Count          int    `json:"count"`
	EstimatedBytes int64  `json:"estimatedBytes"`
}

// Page is one resumable page in a single priority bucket, with the complete
// bucket plan so the client can show the size estimate before history.
type Page struct {
	BranchID       string   `json:"branchId"`
	Priority       string   `json:"priority"`
	Changes        []Change `json:"changes"`
	NextCursor     int64    `json:"nextCursor"`
	HasMore        bool     `json:"hasMore"`
	NextPriority   string   `json:"nextPriority,omitempty"`
	Completed      bool     `json:"completed"`
	Buckets        []Bucket `json:"buckets"`
	EstimatedBytes int64    `json:"estimatedBytes"`
}

// Store reads the tenant entitlement, the bucket plan and one priority page.
type Store interface {
	Entitlement(ctx context.Context, tenantID, branchID string) (Entitlement, error)
	FirstSyncPlan(ctx context.Context, tenantID, branchID string) (map[string]Bucket, error)
	FirstSyncChanges(ctx context.Context, tenantID, branchID, priority string, after int64, limit int) ([]Change, error)
}

// Service applies the first-sync paging rules over a store.
type Service struct {
	Store Store
}

// PriorityForEntityType maps an entity type to its first-sync bucket. It uses
// the same rules as the client planner: unknown types are history, so a new
// entity type never delays today's work.
func PriorityForEntityType(entityType string) string {
	value := strings.ToLower(strings.TrimSpace(entityType))
	if value == "" {
		return PriorityHistory
	}
	for _, keyword := range []string{"timetable", "attendance", "class", "lesson", "schedule", "today"} {
		if strings.Contains(value, keyword) {
			return PriorityToday
		}
	}
	for _, keyword := range []string{"fee", "voucher", "payment", "receipt", "ledger", "defaulter"} {
		if strings.Contains(value, keyword) {
			return PriorityFees
		}
	}
	for _, keyword := range []string{"student", "guardian", "family", "staff", "teacher"} {
		if strings.Contains(value, keyword) {
			return PriorityPeople
		}
	}
	return PriorityHistory
}

func validPriority(value string) bool {
	for _, priority := range PriorityOrder {
		if value == priority {
			return true
		}
	}
	return false
}

// FirstSyncPage returns one bounded page for priority after a commit cursor.
func (s *Service) FirstSyncPage(ctx context.Context, tenantID, branchID, priority string, cursor int64, limit int) (Page, error) {
	if s == nil || s.Store == nil {
		return Page{}, ErrStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return Page{}, ErrInvalid
	}
	priority = strings.ToLower(strings.TrimSpace(priority))
	if priority == "" {
		priority = PriorityToday
	}
	if !validPriority(priority) {
		return Page{}, ErrInvalid
	}
	if cursor < 0 {
		return Page{}, ErrInvalid
	}
	if limit == 0 {
		limit = DefaultLimit
	}
	if limit < 1 || limit > MaxLimit {
		return Page{}, ErrInvalid
	}

	plan, err := s.Store.FirstSyncPlan(ctx, tenant, branch)
	if err != nil {
		return Page{}, err
	}
	buckets := make([]Bucket, 0, len(PriorityOrder))
	byPriority := make(map[string]Bucket, len(PriorityOrder))
	var totalBytes int64
	for _, name := range PriorityOrder {
		bucket := plan[name]
		bucket.Priority = name
		buckets = append(buckets, bucket)
		byPriority[name] = bucket
		totalBytes += bucket.EstimatedBytes
	}

	changes, err := s.Store.FirstSyncChanges(ctx, tenant, branch, priority, cursor, limit+1)
	if err != nil {
		return Page{}, err
	}
	hasMore := len(changes) > limit
	if hasMore {
		changes = changes[:limit]
	}
	if changes == nil {
		changes = []Change{}
	}
	nextCursor := cursor
	if len(changes) > 0 {
		nextCursor = changes[len(changes)-1].CommitIndex
	}
	page := Page{
		BranchID:       branch,
		Priority:       priority,
		Changes:        changes,
		NextCursor:     nextCursor,
		HasMore:        hasMore,
		Buckets:        buckets,
		EstimatedBytes: totalBytes,
	}
	if !hasMore {
		for i, name := range PriorityOrder {
			if name != priority {
				continue
			}
			for _, later := range PriorityOrder[i+1:] {
				if byPriority[later].Count > 0 {
					page.NextPriority = later
					break
				}
			}
			break
		}
		page.Completed = page.NextPriority == ""
	}
	return page, nil
}
