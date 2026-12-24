package branch

// CON-03: only Super Admin provisions a branch. A Tenant Admin submits a request; the
// platform approves it, and the branch count is capped by the tenant entitlement.
// A branch belongs to exactly one tenant; retiring archives it and never deletes it.

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"campuscore/server/internal/audit"
)

const (
	// StatusProvisioning is set on creation; activation is a later prompt's concern.
	StatusProvisioning = "provisioning"
	StatusActive       = "active"
	StatusRetired      = "retired"

	statePending = "pending"

	// PermissionBranchRequest is the tenant-side permission to ask for a branch.
	PermissionBranchRequest = "branch.request"

	defaultLimit = 1
	maxNameLen   = 120
	maxCodeLen   = 40
)

var (
	ErrForbidden   = errors.New("branch: forbidden")
	ErrNotFound    = errors.New("branch: not found")
	ErrInvalid     = errors.New("branch: invalid input")
	ErrNoStore     = errors.New("branch: store not configured")
	ErrBranchLimit = errors.New("branch: plan limit reached")
	ErrNotPending  = errors.New("branch: request is not pending")
	ErrExists      = errors.New("branch: branch code already in use")
)

// Principal is the caller as verified by the API layer.
type Principal struct {
	Subject     string
	TenantID    string
	Permissions []string
	Platform    bool
}

func (p Principal) can(permission string) bool {
	if p.Platform {
		return true
	}
	for _, held := range p.Permissions {
		if strings.EqualFold(strings.TrimSpace(held), permission) {
			return true
		}
	}
	return false
}

// Branch is one row of platform.tenant_branches.
type Branch struct {
	ID         string
	TenantID   string
	Code       string
	Name       string
	Timezone   string
	Status     string
	AssignedBy string
	CreatedAt  time.Time
}

// Request is a tenant-initiated change request awaiting a platform decision.
type Request struct {
	ID             string
	TenantID       string
	RequestedBy    string
	Name           string
	Timezone       string
	Rationale      string
	State          string
	RequestedAt    time.Time
	DecidedBy      string
	DecisionReason string
	DecidedAt      time.Time
}

// RequestFilter narrows a request listing.
type RequestFilter struct {
	TenantID string
	State    string
}

// Store persists branches and change requests.
type Store interface {
	ListBranches(ctx context.Context, tenantID string) ([]Branch, error)
	GetBranch(ctx context.Context, tenantID, id string) (Branch, error)
	// CreateBranchWithinLimit counts active branches inside the same transaction and
	// refuses the insert when the plan limit is already reached.
	CreateBranchWithinLimit(ctx context.Context, b Branch, limit int) (Branch, error)
	RetireBranch(ctx context.Context, tenantID, id string) (Branch, error)
	CreateRequest(ctx context.Context, r Request) (Request, error)
	GetRequest(ctx context.Context, id string) (Request, error)
	ListRequests(ctx context.Context, f RequestFilter) ([]Request, error)
	DecideRequest(ctx context.Context, id, state, decidedBy, reason string, now time.Time) (Request, error)
}

// QuotaSource returns the branch limit granted to a tenant. 0 means "not configured",
// which the service reads as one branch (the first one) rather than unlimited.
type QuotaSource interface {
	BranchLimit(ctx context.Context, tenantID string) (int, error)
}

// StaticQuota is a fixed limit, used in tests and when no entitlement store is wired.
type StaticQuota int

func (q StaticQuota) BranchLimit(_ context.Context, _ string) (int, error) { return int(q), nil }

// Auditor records state changes (optional).
type Auditor interface {
	Append(ctx context.Context, e audit.Event) (audit.Event, error)
}

// Service enforces who may do what.
type Service struct {
	Store   Store
	Quota   QuotaSource
	Auditor Auditor
	Logger  *slog.Logger
	Now     func() time.Time
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) logger() *slog.Logger {
	if s.Logger != nil {
		return s.Logger
	}
	return slog.Default()
}

func (s *Service) limit(ctx context.Context, tenantID string) (int, error) {
	if s.Quota == nil {
		return defaultLimit, nil
	}
	limit, err := s.Quota.BranchLimit(ctx, tenantID)
	if err != nil {
		return 0, err
	}
	if limit <= 0 {
		return defaultLimit, nil
	}
	return limit, nil
}

// List returns the branches of a tenant. A tenant principal may only read its own.
func (s *Service) List(ctx context.Context, p Principal, tenantID string) ([]Branch, error) {
	if s.Store == nil {
		return nil, ErrNoStore
	}
	tid, err := s.scope(p, tenantID)
	if err != nil {
		return nil, err
	}
	return s.Store.ListBranches(ctx, tid)
}

// Provision creates a branch directly. Platform only; the tenant is never the caller.
func (s *Service) Provision(ctx context.Context, p Principal, tenantID, code, name, timezone string) (Branch, error) {
	if !p.Platform {
		return Branch{}, ErrForbidden
	}
	if s.Store == nil {
		return Branch{}, ErrNoStore
	}
	tid := strings.TrimSpace(tenantID)
	if !isUUID(tid) {
		return Branch{}, fmt.Errorf("%w: tenant id must be a uuid", ErrInvalid)
	}
	if !isUUID(strings.TrimSpace(p.Subject)) {
		return Branch{}, fmt.Errorf("%w: actor must be a platform user id", ErrInvalid)
	}

	b := Branch{
		TenantID:   tid,
		Code:       strings.TrimSpace(code),
		Name:       strings.TrimSpace(name),
		Timezone:   strings.TrimSpace(timezone),
		Status:     StatusProvisioning,
		AssignedBy: strings.TrimSpace(p.Subject),
	}
	if err := validateBranch(b); err != nil {
		return Branch{}, err
	}

	limit, err := s.limit(ctx, tid)
	if err != nil {
		return Branch{}, err
	}
	created, err := s.Store.CreateBranchWithinLimit(ctx, b, limit)
	if err != nil {
		return Branch{}, err
	}
	s.record(ctx, p.Subject, created.TenantID, "branch.create", created.ID, "console")
	return created, nil
}

// Retire archives a branch. History stays; nothing is deleted.
func (s *Service) Retire(ctx context.Context, p Principal, tenantID, branchID string) (Branch, error) {
	if !p.Platform {
		return Branch{}, ErrForbidden
	}
	if s.Store == nil {
		return Branch{}, ErrNoStore
	}
	tid := strings.TrimSpace(tenantID)
	if !isUUID(tid) || !isUUID(strings.TrimSpace(branchID)) {
		return Branch{}, fmt.Errorf("%w: tenant and branch ids must be uuids", ErrInvalid)
	}
	retired, err := s.Store.RetireBranch(ctx, tid, strings.TrimSpace(branchID))
	if err != nil {
		return Branch{}, err
	}
	s.record(ctx, p.Subject, retired.TenantID, "branch.retire", retired.ID, "console")
	return retired, nil
}

// SubmitRequest is the tenant path: ask the platform for a branch.
func (s *Service) SubmitRequest(ctx context.Context, p Principal, tenantID, name, timezone, rationale string) (Request, error) {
	if s.Store == nil {
		return Request{}, ErrNoStore
	}
	if !p.can(PermissionBranchRequest) {
		return Request{}, ErrForbidden
	}
	tid, err := s.scope(p, tenantID)
	if err != nil {
		return Request{}, err
	}
	r := Request{
		TenantID:    tid,
		RequestedBy: strings.TrimSpace(p.Subject),
		Name:        strings.TrimSpace(name),
		Timezone:    strings.TrimSpace(timezone),
		Rationale:   strings.TrimSpace(rationale),
		RequestedAt: s.now(),
	}
	if r.RequestedBy == "" {
		return Request{}, fmt.Errorf("%w: requester is required", ErrInvalid)
	}
	if err := validateRequested(r); err != nil {
		return Request{}, err
	}
	created, err := s.Store.CreateRequest(ctx, r)
	if err != nil {
		return Request{}, err
	}
	s.record(ctx, created.RequestedBy, created.TenantID, "branch.request", created.ID, "tenant request")
	return created, nil
}

// Decide approves or rejects a pending request. Approval provisions the branch in the
// same call; if the plan limit blocks it, the request stays pending and nothing is
// half-created.
func (s *Service) Decide(ctx context.Context, p Principal, requestID string, approve bool, reason string) (Request, Branch, error) {
	if !p.Platform {
		return Request{}, Branch{}, ErrForbidden
	}
	if s.Store == nil {
		return Request{}, Branch{}, ErrNoStore
	}
	id := strings.TrimSpace(requestID)
	if !isUUID(id) {
		return Request{}, Branch{}, fmt.Errorf("%w: request id must be a uuid", ErrInvalid)
	}
	if !isUUID(strings.TrimSpace(p.Subject)) {
		return Request{}, Branch{}, fmt.Errorf("%w: actor must be a platform user id", ErrInvalid)
	}

	req, err := s.Store.GetRequest(ctx, id)
	if err != nil {
		return Request{}, Branch{}, err
	}
	if strings.TrimSpace(req.State) != statePending {
		return Request{}, Branch{}, ErrNotPending
	}

	reason = strings.TrimSpace(reason)
	if !approve {
		if reason == "" {
			return Request{}, Branch{}, fmt.Errorf("%w: a rejection reason is required", ErrInvalid)
		}
		decided, err := s.Store.DecideRequest(ctx, id, "rejected", p.Subject, reason, s.now())
		if err != nil {
			return Request{}, Branch{}, err
		}
		s.record(ctx, p.Subject, decided.TenantID, "branch.request.reject", decided.ID, reason)
		return decided, Branch{}, nil
	}

	created, err := s.Provision(ctx, p, req.TenantID, autoCode(req.Name), req.Name, req.Timezone)
	if err != nil {
		return Request{}, Branch{}, err
	}
	if reason == "" {
		reason = "approved"
	}
	decided, err := s.Store.DecideRequest(ctx, id, "approved", p.Subject, reason, s.now())
	if err != nil {
		// The branch exists and is audited; the request could not be closed here, so the
		// caller sees the error and the pending record, not a silent half-success.
		return Request{}, created, err
	}
	s.record(ctx, p.Subject, decided.TenantID, "branch.request.approve", decided.ID, reason)
	return decided, created, nil
}

// ListRequests returns requests visible to the caller: the platform sees all, a tenant
// sees only its own.
func (s *Service) ListRequests(ctx context.Context, p Principal, filter RequestFilter) ([]Request, error) {
	if s.Store == nil {
		return nil, ErrNoStore
	}
	f := RequestFilter{State: strings.TrimSpace(filter.State)}
	if p.Platform {
		f.TenantID = strings.TrimSpace(filter.TenantID)
	} else {
		if strings.TrimSpace(p.TenantID) == "" {
			return nil, ErrForbidden
		}
		f.TenantID = p.TenantID
	}
	return s.Store.ListRequests(ctx, f)
}

// scope resolves the tenant a caller may act on.
func (s *Service) scope(p Principal, tenantID string) (string, error) {
	tid := strings.TrimSpace(tenantID)
	if p.Platform {
		if !isUUID(tid) {
			return "", fmt.Errorf("%w: tenant id must be a uuid", ErrInvalid)
		}
		return tid, nil
	}
	own := strings.TrimSpace(p.TenantID)
	if own == "" || (tid != "" && tid != own) {
		return "", ErrForbidden
	}
	if !isUUID(own) {
		return "", fmt.Errorf("%w: tenant id must be a uuid", ErrInvalid)
	}
	return own, nil
}

func validateBranch(b Branch) error {
	if len(b.Code) < 2 || len(b.Code) > maxCodeLen {
		return fmt.Errorf("%w: branch code must be 2-%d characters", ErrInvalid, maxCodeLen)
	}
	for _, r := range b.Code {
		ok := (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') || r == '-' || r == '_'
		if !ok {
			return fmt.Errorf("%w: branch code must be lower-case letters, digits, '-' or '_'", ErrInvalid)
		}
	}
	if n := len([]rune(b.Name)); n < 2 || n > maxNameLen {
		return fmt.Errorf("%w: branch name must be 2-%d characters", ErrInvalid, maxNameLen)
	}
	if len(strings.TrimSpace(b.Timezone)) < 3 {
		return fmt.Errorf("%w: timezone is required", ErrInvalid)
	}
	return nil
}

func validateRequested(r Request) error {
	if n := len([]rune(r.Name)); n < 2 || n > maxNameLen {
		return fmt.Errorf("%w: branch name must be 2-%d characters", ErrInvalid, maxNameLen)
	}
	if len(strings.TrimSpace(r.Timezone)) < 3 {
		return fmt.Errorf("%w: timezone is required", ErrInvalid)
	}
	if len([]rune(r.Rationale)) < 3 || len([]rune(r.Rationale)) > 500 {
		return fmt.Errorf("%w: rationale must be 3-500 characters", ErrInvalid)
	}
	return nil
}

// autoCode derives a branch code from the requested name plus a short random suffix.
func autoCode(name string) string {
	slug := strings.Builder{}
	for _, r := range strings.ToLower(name) {
		switch {
		case (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9'):
			slug.WriteRune(r)
		case r == ' ' || r == '-' || r == '_':
			if slug.Len() > 0 && !strings.HasSuffix(slug.String(), "-") {
				slug.WriteRune('-')
			}
		}
		if slug.Len() >= 18 {
			break
		}
	}
	base := strings.Trim(slug.String(), "-")
	if base == "" {
		base = "branch"
	}
	var buf [2]byte
	if _, err := rand.Read(buf[:]); err != nil {
		return base
	}
	return base + "-" + hex.EncodeToString(buf[:])
}

func (s *Service) record(ctx context.Context, actor, tenantID, action, targetID, reason string) {
	if s.Auditor == nil {
		return
	}
	if _, err := s.Auditor.Append(ctx, audit.Event{
		Actor:      strings.TrimSpace(actor),
		Tenant:     tenantID,
		Action:     action,
		TargetType: "branch",
		TargetID:   targetID,
		Reason:     reason,
		RequestID:  fmt.Sprintf("%s-%s", action, targetID),
		At:         s.now(),
	}); err != nil {
		s.logger().Warn("branch audit append failed", "branch_target", targetID, "tenant_id", tenantID, "error", err)
	}
}

func isUUID(s string) bool {
	if len(s) != 36 {
		return false
	}
	for i := 0; i < len(s); i++ {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if s[i] != '-' {
				return false
			}
			continue
		}
		c := s[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}

// MemoryStore is an in-process Store for tests and local wiring. It applies the same
// rules as the Postgres store: quota inside the create, archive instead of delete,
// one decision per request.
type MemoryStore struct {
	mu       sync.Mutex
	branches map[string]Branch
	requests map[string]Request
	seq      int
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		branches: make(map[string]Branch),
		requests: make(map[string]Request),
	}
}

func (m *MemoryStore) id(prefix string) string {
	m.seq++
	return fmt.Sprintf("%s-0000-0000-0000-%012d", prefix, m.seq)
}

func (m *MemoryStore) ListBranches(_ context.Context, tenantID string) ([]Branch, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Branch, 0)
	for _, b := range m.branches {
		if b.TenantID == tenantID {
			out = append(out, b)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].ID < out[j].ID
		}
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out, nil
}

func (m *MemoryStore) GetBranch(_ context.Context, tenantID, id string) (Branch, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b, ok := m.branches[id]
	if !ok || b.TenantID != tenantID {
		return Branch{}, ErrNotFound
	}
	return b, nil
}

func (m *MemoryStore) activeCountLocked(tenantID string) int {
	n := 0
	for _, b := range m.branches {
		if b.TenantID == tenantID && b.Status != StatusRetired {
			n++
		}
	}
	return n
}

func (m *MemoryStore) CreateBranchWithinLimit(_ context.Context, b Branch, limit int) (Branch, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.branches == nil {
		m.branches = make(map[string]Branch)
	}
	for _, existing := range m.branches {
		if existing.TenantID == b.TenantID && strings.EqualFold(existing.Code, b.Code) {
			return Branch{}, ErrExists
		}
	}
	if limit > 0 && m.activeCountLocked(b.TenantID) >= limit {
		return Branch{}, fmt.Errorf("%w: this plan allows %s active branch(es)", ErrBranchLimit, strconv.Itoa(limit))
	}
	b.ID = m.id("bbbbbbbb")
	m.branches[b.ID] = b
	return b, nil
}

func (m *MemoryStore) RetireBranch(_ context.Context, tenantID, id string) (Branch, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b, ok := m.branches[id]
	if !ok || b.TenantID != tenantID {
		return Branch{}, ErrNotFound
	}
	if b.Status == StatusRetired {
		return Branch{}, fmt.Errorf("%w: branch is already retired", ErrInvalid)
	}
	b.Status = StatusRetired
	m.branches[id] = b
	return b, nil
}

func (m *MemoryStore) CreateRequest(_ context.Context, r Request) (Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.requests == nil {
		m.requests = make(map[string]Request)
	}
	r.ID = m.id("cccccccc")
	r.State = statePending
	m.requests[r.ID] = r
	return r, nil
}

func (m *MemoryStore) GetRequest(_ context.Context, id string) (Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	r, ok := m.requests[id]
	if !ok {
		return Request{}, ErrNotFound
	}
	return r, nil
}

func (m *MemoryStore) ListRequests(_ context.Context, f RequestFilter) ([]Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Request, 0)
	for _, r := range m.requests {
		if f.TenantID != "" && r.TenantID != f.TenantID {
			continue
		}
		if f.State != "" && r.State != f.State {
			continue
		}
		out = append(out, r)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].RequestedAt.Equal(out[j].RequestedAt) {
			return out[i].ID < out[j].ID
		}
		return out[i].RequestedAt.After(out[j].RequestedAt)
	})
	return out, nil
}

func (m *MemoryStore) DecideRequest(_ context.Context, id, state, decidedBy, reason string, now time.Time) (Request, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	r, ok := m.requests[id]
	if !ok {
		return Request{}, ErrNotFound
	}
	if r.State != statePending {
		return Request{}, ErrNotPending
	}
	r.State = state
	r.DecidedBy = decidedBy
	r.DecisionReason = reason
	r.DecidedAt = now
	m.requests[id] = r
	return r, nil
}
