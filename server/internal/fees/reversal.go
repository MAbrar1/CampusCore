// Reversals fix a wrong fee entry by posting a mirrored entry, never by editing
// or deleting the original.
//
// The original row stays visible and the reversal points at it with
// ReversesEntryID, so an auditor can follow both. A reversal needs a reason, and
// an amount above the branch policy limit needs a second approver who is not the
// cashier. This file is pure: it decides and mirrors, and the caller stores the
// result in the append-only ledger.
package fees

import (
	"errors"
	"fmt"
	"strings"
	"time"

	"campuscore/server/internal/money"
)

// EntryTypeReversal is the entry type of a compensating entry. The tenant schema
// already accepts it, and it must carry reverses_entry_id.
const EntryTypeReversal = "reversal"

var (
	ErrReversal         = errors.New("fees: invalid reversal")
	ErrReversalReason   = errors.New("fees: a reversal needs a reason")
	ErrReversalApproval = errors.New("fees: this reversal needs a second approver")
	ErrReversalApprover = errors.New("fees: the approver cannot be the cashier")
	ErrReversalOriginal = errors.New("fees: this entry cannot be reversed")
	ErrReversalAmount   = errors.New("fees: a reversal must mirror a non-zero amount")
)

// ReversibleEntry is the stored ledger entry a reversal mirrors.
type ReversibleEntry struct {
	ID              string
	TenantID        string
	BranchID        string
	StudentID       string
	EntryType       string
	AmountMinor     int64
	Currency        string
	IdempotencyKey  string
	ReversesEntryID string
	PostedAt        time.Time
}

// ReversalRequest is what a cashier asks for, and what an approver signs.
type ReversalRequest struct {
	Original ReversibleEntry
	Reason   string
	// RequestedBy is the cashier who found the mistake.
	RequestedBy string
	// ApprovedBy is the second approver. It is required only above the policy
	// limit, and it must differ from RequestedBy.
	ApprovedBy string
	// ApprovalLimitMinor is the branch policy limit in minor units. An amount at
	// or below it needs no second approver. Zero or less means no limit is
	// configured, which fails closed: every reversal then needs a second approver.
	ApprovalLimitMinor int64
	PostedAt           time.Time
}

// Reversal is the compensating entry to post. Its amount is the negative of the
// original, so the student balance nets to zero.
type Reversal struct {
	Key             string
	TenantID        string
	BranchID        string
	StudentID       string
	EntryType       string
	AmountMinor     int64
	Currency        string
	Reason          string
	RequestedBy     string
	ApprovedBy      string
	ReversesEntryID string
	PostedAt        time.Time
}

// ReversalKey is the idempotency key of one reversal. It derives from the
// original key, so a retried request carries the same key and the ledger accepts
// one reversal for one original.
func ReversalKey(originalKey string) string {
	return "reversal/" + strings.TrimSpace(originalKey)
}

// PlanReversal checks the request and mirrors the original entry.
//
// The checks are refused with a named error, so a caller can tell a missing
// reason from a missing approver. The original is never changed: only a new
// entry is returned.
func PlanReversal(req ReversalRequest) (Reversal, error) {
	original := req.Original
	key := strings.TrimSpace(original.IdempotencyKey)
	if strings.TrimSpace(original.ID) == "" || key == "" {
		return Reversal{}, fmt.Errorf("%w: the original entry needs an id and a key", ErrReversal)
	}
	if original.EntryType == EntryTypeReversal || strings.TrimSpace(original.ReversesEntryID) != "" {
		return Reversal{}, fmt.Errorf("%w: a reversal cannot be reversed", ErrReversalOriginal)
	}
	switch original.EntryType {
	case "charge", "payment", "discount", "waiver", "refund", "adjustment":
	default:
		return Reversal{}, fmt.Errorf("%w: entry type %q", ErrReversalOriginal, original.EntryType)
	}
	if original.AmountMinor == 0 {
		return Reversal{}, ErrReversalAmount
	}
	if !money.ValidCurrency(original.Currency) {
		return Reversal{}, fmt.Errorf("%w: currency %q", ErrReversal, original.Currency)
	}

	reason := strings.TrimSpace(req.Reason)
	if reason == "" {
		return Reversal{}, ErrReversalReason
	}
	requestedBy := strings.TrimSpace(req.RequestedBy)
	if requestedBy == "" {
		return Reversal{}, fmt.Errorf("%w: the cashier is required", ErrReversal)
	}
	approvedBy := strings.TrimSpace(req.ApprovedBy)
	// A limit that was never configured is a missing control, not a free pass.
	// Until policy sets one, every reversal needs a second approver.
	if req.ApprovalLimitMinor <= 0 || original.AmountMinor > req.ApprovalLimitMinor {
		if approvedBy == "" {
			return Reversal{}, ErrReversalApproval
		}
	}
	if approvedBy != "" && approvedBy == requestedBy {
		return Reversal{}, ErrReversalApprover
	}

	return Reversal{
		Key:             ReversalKey(key),
		TenantID:        original.TenantID,
		BranchID:        original.BranchID,
		StudentID:       original.StudentID,
		EntryType:       EntryTypeReversal,
		AmountMinor:     -original.AmountMinor,
		Currency:        original.Currency,
		Reason:          reason,
		RequestedBy:     requestedBy,
		ApprovedBy:      approvedBy,
		ReversesEntryID: original.ID,
		PostedAt:        req.PostedAt.UTC(),
	}, nil
}
