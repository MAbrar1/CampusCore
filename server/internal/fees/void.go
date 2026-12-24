// Receipt void requests (C-35): request, decision and mirrored reversal.
//
// Nothing is deleted or edited. A cashier (or accountant) requests a void with
// a reason; a second person decides. Approval posts a reversal entry that
// mirrors the receipt, exactly like MON-05. A policy flag can restrict approval
// to the Owner or Super Admin, and a report flags many voids by one user.
package fees

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

const (
	VoidPending  = "pending"
	VoidApproved = "approved"
	VoidRejected = "rejected"

	VoidApprove = "approve"
	VoidReject  = "reject"

	defaultVoidFlagThreshold = 3
	defaultVoidWindowDays    = 30
)

var (
	ErrVoid               = errors.New("fees: invalid void request")
	ErrVoidReason         = errors.New("fees: a void needs a reason")
	ErrVoidDecision       = errors.New("fees: a void decision must be approve or reject")
	ErrVoidNotFound       = errors.New("fees: void request not found")
	ErrVoidAlreadyDecided = errors.New("fees: this void request is already decided")
	ErrVoidSelfDecision   = errors.New("fees: the approver cannot be the requester")
	ErrVoidApproverRole   = errors.New("fees: only the Owner or Super Admin may approve this void")
	ErrVoidRejectReason   = errors.New("fees: a rejected void needs a reason")
	ErrVoidStore          = errors.New("fees: void store is not configured")
	ErrVoidLedger         = errors.New("fees: void ledger is not configured")
)

// VoidRequest is one receipt void request and its decision trail.
type VoidRequest struct {
	ID             string
	TenantID       string
	BranchID       string
	ReceiptKey     string
	StudentID      string
	AmountMinor    int64
	Currency       string
	Reason         string
	RequestedBy    string
	RequestedAt    time.Time
	State          string
	DecidedBy      string
	DecisionReason string
	DecidedAt      time.Time
	ReversalKey    string
	ReversalID     string
}

// VoidPolicy is server policy, never client input.
type VoidPolicy struct {
	// OwnerApprovalOnly restricts the approver to the Owner or Super Admin.
	OwnerApprovalOnly bool
	// FlagThreshold is how many approved voids by one user in WindowDays raise
	// the anomaly flag. Zero uses the default of 3.
	FlagThreshold int
	// WindowDays is the anomaly window. Zero uses the default of 30 days.
	WindowDays int
}

func (p VoidPolicy) flagThreshold() int {
	if p.FlagThreshold <= 0 {
		return defaultVoidFlagThreshold
	}
	return p.FlagThreshold
}

func (p VoidPolicy) windowDays() int {
	if p.WindowDays <= 0 {
		return defaultVoidWindowDays
	}
	return p.WindowDays
}

// VoidApprover is the person deciding a void request.
type VoidApprover struct {
	UserID             string
	Roles              []string
	PlatformSuperAdmin bool
}

// AllowsApprover applies the Owner-only policy flag.
func (p VoidPolicy) AllowsApprover(a VoidApprover) bool {
	if !p.OwnerApprovalOnly {
		return true
	}
	if a.PlatformSuperAdmin {
		return true
	}
	for _, raw := range a.Roles {
		switch strings.ToLower(strings.TrimSpace(raw)) {
		case "owner", "tenant_owner", "tenant_admin", "super_admin":
			return true
		}
	}
	return false
}

// VoidRequestInput is one cashier's request.
type VoidRequestInput struct {
	ReceiptKey string
	Reason     string
}

// VoidLedger is the ledger part a void needs: read the receipt, append the
// mirror entry. It never updates or deletes an existing entry.
type VoidLedger interface {
	FindEntry(ctx context.Context, tenantID, branchID, key string) (ReversibleEntry, error)
	InsertReversal(ctx context.Context, tenantID, branchID, actorID string, r Reversal) (StoredReversal, error)
}

// VoidStore holds the request trail. Implementations are append-only in spirit:
// a request is created once and a decision is added once.
type VoidStore interface {
	Get(ctx context.Context, tenantID, branchID, requestID string) (VoidRequest, bool, error)
	Create(ctx context.Context, tenantID, branchID string, req VoidRequest) (VoidRequest, bool, error)
	Update(ctx context.Context, tenantID, branchID string, req VoidRequest) error
	List(ctx context.Context, tenantID, branchID string) ([]VoidRequest, error)
}

// VoidService runs the three steps: request, decision, mirrored reversal.
type VoidService struct {
	Store  VoidStore
	Ledger VoidLedger
	Policy VoidPolicy
	Now    func() time.Time
}

func (s *VoidService) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func voidRequestID(receiptKey string) string {
	return "void/" + strings.TrimSpace(receiptKey)
}

// Request saves a pending void request. The same receipt always maps to the
// same request, so a retry returns the stored request instead of a second one.
func (s *VoidService) Request(
	ctx context.Context, tenantID, branchID, actorID string, in VoidRequestInput,
) (VoidRequest, error) {
	if s == nil || s.Store == nil {
		return VoidRequest{}, ErrVoidStore
	}
	if s.Ledger == nil {
		return VoidRequest{}, ErrVoidLedger
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	key := strings.TrimSpace(in.ReceiptKey)
	if tenant == "" || branch == "" || actor == "" || key == "" {
		return VoidRequest{}, fmt.Errorf("%w: tenant, branch, actor and receipt key are required", ErrVoid)
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return VoidRequest{}, ErrVoidReason
	}
	id := voidRequestID(key)
	if existing, found, err := s.Store.Get(ctx, tenant, branch, id); err != nil {
		return VoidRequest{}, err
	} else if found {
		return existing, nil
	}
	original, err := s.Ledger.FindEntry(ctx, tenant, branch, key)
	if err != nil {
		return VoidRequest{}, err
	}
	if original.EntryType == EntryTypeReversal || strings.TrimSpace(original.ReversesEntryID) != "" {
		return VoidRequest{}, ErrReversalOriginal
	}
	req := VoidRequest{
		ID:          id,
		TenantID:    tenant,
		BranchID:    branch,
		ReceiptKey:  key,
		StudentID:   original.StudentID,
		AmountMinor: original.AmountMinor,
		Currency:    original.Currency,
		Reason:      reason,
		RequestedBy: actor,
		RequestedAt: s.now(),
		State:       VoidPending,
	}
	saved, _, err := s.Store.Create(ctx, tenant, branch, req)
	return saved, err
}

// Decide records a second person's decision. Approval posts the mirrored
// reversal entry before the request becomes approved, so a failed ledger write
// never shows an approved void without its entry.
func (s *VoidService) Decide(
	ctx context.Context, tenantID, branchID string, approver VoidApprover,
	requestID string, approve bool, decisionReason string,
) (VoidRequest, error) {
	if s == nil || s.Store == nil {
		return VoidRequest{}, ErrVoidStore
	}
	if s.Ledger == nil {
		return VoidRequest{}, ErrVoidLedger
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	id := strings.TrimSpace(requestID)
	approverID := strings.TrimSpace(approver.UserID)
	if tenant == "" || branch == "" || id == "" || approverID == "" {
		return VoidRequest{}, fmt.Errorf("%w: tenant, branch, request and approver are required", ErrVoid)
	}
	approver.UserID = approverID
	req, found, err := s.Store.Get(ctx, tenant, branch, id)
	if err != nil {
		return VoidRequest{}, err
	}
	if !found {
		return VoidRequest{}, fmt.Errorf("%w: %s", ErrVoidNotFound, id)
	}
	if req.State != VoidPending {
		return VoidRequest{}, ErrVoidAlreadyDecided
	}
	if approverID == strings.TrimSpace(req.RequestedBy) {
		return VoidRequest{}, ErrVoidSelfDecision
	}
	if !s.Policy.AllowsApprover(approver) {
		return VoidRequest{}, ErrVoidApproverRole
	}
	reason := strings.TrimSpace(decisionReason)
	if !approve && reason == "" {
		return VoidRequest{}, ErrVoidRejectReason
	}

	now := s.now()
	if approve {
		original, err := s.Ledger.FindEntry(ctx, tenant, branch, req.ReceiptKey)
		if err != nil {
			return VoidRequest{}, err
		}
		planned, err := PlanReversal(ReversalRequest{
			Original:           original,
			Reason:             req.Reason,
			RequestedBy:        req.RequestedBy,
			ApprovedBy:         approverID,
			ApprovalLimitMinor: 0,
			PostedAt:           now,
		})
		if err != nil {
			return VoidRequest{}, err
		}
		stored, err := s.Ledger.InsertReversal(ctx, tenant, branch, approverID, planned)
		if err != nil {
			return VoidRequest{}, err
		}
		req.State = VoidApproved
		req.ReversalKey = stored.Key
		req.ReversalID = stored.ID
	} else {
		req.State = VoidRejected
	}
	req.DecidedBy = approverID
	req.DecisionReason = reason
	req.DecidedAt = now
	if err := s.Store.Update(ctx, tenant, branch, req); err != nil {
		return VoidRequest{}, err
	}
	return req, nil
}

// List returns the full void trail, newest request first.
func (s *VoidService) List(ctx context.Context, tenantID, branchID string) ([]VoidRequest, error) {
	if s == nil || s.Store == nil {
		return nil, ErrVoidStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, fmt.Errorf("%w: tenant and branch are required", ErrVoid)
	}
	items, err := s.Store.List(ctx, tenant, branch)
	if err != nil {
		return nil, err
	}
	sortVoidRequests(items)
	return items, nil
}

// Report builds the trail report: per-user counts, reason chart and anomaly
// flags for many approved voids by one user.
func (s *VoidService) Report(ctx context.Context, tenantID, branchID string) (VoidReport, error) {
	items, err := s.List(ctx, tenantID, branchID)
	if err != nil {
		return VoidReport{}, err
	}
	return BuildVoidReport(items, s.now(), s.Policy), nil
}

// ParseVoidDecision reads the HTTP decision word.
func ParseVoidDecision(raw string) (bool, error) {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case VoidApprove:
		return true, nil
	case VoidReject:
		return false, nil
	default:
		return false, ErrVoidDecision
	}
}

// VoidReasonCount is one row of the reasons chart.
type VoidReasonCount struct {
	Reason string
	Count  int
}

// VoidUserCount is one user's void count and anomaly flag.
type VoidUserCount struct {
	UserID        string
	Count         int
	ApprovedCount int
	Flagged       bool
}

// VoidReport summarises the void trail.
type VoidReport struct {
	Total             int
	Pending           int
	Approved          int
	Rejected          int
	VoidedMinor       int64
	ByUser            []VoidUserCount
	ByReason          []VoidReasonCount
	FlaggedUsers      []string
	FlagThreshold     int
	WindowDays        int
	OwnerApprovalOnly bool
}

// BuildVoidReport computes counts and flags. Only approved voids inside the
// window count toward the anomaly flag; every request counts in the chart.
func BuildVoidReport(requests []VoidRequest, now time.Time, policy VoidPolicy) VoidReport {
	threshold := policy.flagThreshold()
	windowDays := policy.windowDays()
	since := now.UTC().AddDate(0, 0, -windowDays)
	report := VoidReport{
		FlagThreshold: threshold, WindowDays: windowDays,
		OwnerApprovalOnly: policy.OwnerApprovalOnly,
	}

	users := map[string]*VoidUserCount{}
	reasons := map[string]int{}
	for _, req := range requests {
		report.Total++
		switch req.State {
		case VoidApproved:
			report.Approved++
			if req.AmountMinor < 0 {
				report.VoidedMinor += -req.AmountMinor
			} else {
				report.VoidedMinor += req.AmountMinor
			}
		case VoidRejected:
			report.Rejected++
		case VoidPending:
			report.Pending++
		}
		user := strings.TrimSpace(req.RequestedBy)
		if user != "" {
			row := users[user]
			if row == nil {
				row = &VoidUserCount{UserID: user}
				users[user] = row
			}
			row.Count++
			if req.State == VoidApproved && !req.DecidedAt.Before(since) && !req.DecidedAt.After(now.UTC()) {
				row.ApprovedCount++
			}
		}
		if reason := strings.TrimSpace(req.Reason); reason != "" {
			reasons[reason]++
		}
	}

	userIDs := make([]string, 0, len(users))
	for id := range users {
		userIDs = append(userIDs, id)
	}
	sort.Strings(userIDs)
	for _, id := range userIDs {
		row := *users[id]
		if row.ApprovedCount >= threshold {
			row.Flagged = true
			report.FlaggedUsers = append(report.FlaggedUsers, id)
		}
		report.ByUser = append(report.ByUser, row)
	}

	reasonKeys := make([]string, 0, len(reasons))
	for reason := range reasons {
		reasonKeys = append(reasonKeys, reason)
	}
	sort.Slice(reasonKeys, func(i, j int) bool {
		if reasons[reasonKeys[i]] != reasons[reasonKeys[j]] {
			return reasons[reasonKeys[i]] > reasons[reasonKeys[j]]
		}
		return reasonKeys[i] < reasonKeys[j]
	})
	for _, reason := range reasonKeys {
		report.ByReason = append(report.ByReason, VoidReasonCount{Reason: reason, Count: reasons[reason]})
	}
	return report
}

func sortVoidRequests(items []VoidRequest) {
	sort.SliceStable(items, func(i, j int) bool {
		if !items[i].RequestedAt.Equal(items[j].RequestedAt) {
			return items[i].RequestedAt.After(items[j].RequestedAt)
		}
		return items[i].ID < items[j].ID
	})
}
