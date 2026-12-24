package fees

import (
	"errors"
	"testing"
	"time"
)

func originalEntry() ReversibleEntry {
	return ReversibleEntry{
		ID:             "entry-1",
		TenantID:       "tenant-1",
		BranchID:       "branch-1",
		StudentID:      "student-1",
		EntryType:      "charge",
		AmountMinor:    620000,
		Currency:       "PKR",
		IdempotencyKey: "tenant-1/branch-1/2026-04/student-1",
	}
}

func TestReversalMirrorsTheOriginal(t *testing.T) {
	at := time.Date(2026, 4, 11, 10, 30, 0, 0, time.UTC)
	reversal, err := PlanReversal(ReversalRequest{
		Original:    originalEntry(),
		Reason:      "  wrong class charged  ",
		RequestedBy: "cashier-1",
		ApprovedBy:  "manager-1",
		PostedAt:    at,
	})
	if err != nil {
		t.Fatal(err)
	}
	if reversal.EntryType != EntryTypeReversal {
		t.Fatalf("entry type = %q", reversal.EntryType)
	}
	if reversal.AmountMinor != -620000 {
		t.Fatalf("amount = %d, want the mirrored -620000", reversal.AmountMinor)
	}
	if reversal.ReversesEntryID != "entry-1" {
		t.Fatalf("reverses = %q", reversal.ReversesEntryID)
	}
	if reversal.Reason != "wrong class charged" {
		t.Fatalf("reason = %q", reversal.Reason)
	}
	if reversal.Currency != "PKR" || reversal.StudentID != "student-1" {
		t.Fatalf("scope = %+v", reversal)
	}
	if !reversal.PostedAt.Equal(at) {
		t.Fatalf("posted at = %v", reversal.PostedAt)
	}
	if reversal.Key != "reversal/tenant-1/branch-1/2026-04/student-1" {
		t.Fatalf("key = %q", reversal.Key)
	}
}

func TestReversalNeedsAReason(t *testing.T) {
	for _, reason := range []string{"", "   "} {
		_, err := PlanReversal(ReversalRequest{
			Original: originalEntry(), Reason: reason, RequestedBy: "cashier-1",
		})
		if !errors.Is(err, ErrReversalReason) {
			t.Fatalf("reason %q: %v", reason, err)
		}
	}
}

func TestReversalAboveTheLimitNeedsASecondApprover(t *testing.T) {
	req := ReversalRequest{
		Original:           originalEntry(),
		Reason:             "duplicate charge",
		RequestedBy:        "cashier-1",
		ApprovalLimitMinor: 500000,
	}
	if _, err := PlanReversal(req); !errors.Is(err, ErrReversalApproval) {
		t.Fatalf("no approver: %v", err)
	}

	req.ApprovedBy = "approver-1"
	if _, err := PlanReversal(req); err != nil {
		t.Fatalf("with approver: %v", err)
	}

	req.ApprovalLimitMinor = 620000
	if _, err := PlanReversal(req); err != nil {
		t.Fatalf("at the limit: %v", err)
	}

	// No configured limit fails closed instead of skipping the second person.
	req.ApprovalLimitMinor = 0
	if _, err := PlanReversal(ReversalRequest{
		Original: originalEntry(), Reason: "typo", RequestedBy: "cashier-1",
	}); !errors.Is(err, ErrReversalApproval) {
		t.Fatalf("no policy limit: %v", err)
	}
	if _, err := PlanReversal(ReversalRequest{
		Original: originalEntry(), Reason: "typo", RequestedBy: "cashier-1", ApprovedBy: "manager-1",
	}); err != nil {
		t.Fatalf("no policy limit with an approver: %v", err)
	}
}

func TestApproverCannotBeTheCashier(t *testing.T) {
	_, err := PlanReversal(ReversalRequest{
		Original:           originalEntry(),
		Reason:             "duplicate charge",
		RequestedBy:        "cashier-1",
		ApprovedBy:         " cashier-1 ",
		ApprovalLimitMinor: 100000,
	})
	if !errors.Is(err, ErrReversalApprover) {
		t.Fatalf("same approver: %v", err)
	}
}

func TestReversalCannotBeReversed(t *testing.T) {
	reversed := originalEntry()
	reversed.EntryType = EntryTypeReversal
	reversed.ReversesEntryID = "entry-0"
	_, err := PlanReversal(ReversalRequest{
		Original: reversed, Reason: "again", RequestedBy: "cashier-1",
	})
	if !errors.Is(err, ErrReversalOriginal) {
		t.Fatalf("reversing a reversal: %v", err)
	}

	unknown := originalEntry()
	unknown.EntryType = "settled"
	if _, err := PlanReversal(ReversalRequest{
		Original: unknown, Reason: "again", RequestedBy: "cashier-1",
	}); !errors.Is(err, ErrReversalOriginal) {
		t.Fatalf("unknown entry type: %v", err)
	}
}

func TestReversalRefusesAZeroOrMissingEntry(t *testing.T) {
	zero := originalEntry()
	zero.AmountMinor = 0
	if _, err := PlanReversal(ReversalRequest{
		Original: zero, Reason: "nothing", RequestedBy: "cashier-1",
	}); !errors.Is(err, ErrReversalAmount) {
		t.Fatalf("zero amount: %v", err)
	}

	noKey := originalEntry()
	noKey.IdempotencyKey = " "
	if _, err := PlanReversal(ReversalRequest{
		Original: noKey, Reason: "nothing", RequestedBy: "cashier-1",
	}); !errors.Is(err, ErrReversal) {
		t.Fatalf("missing key: %v", err)
	}
}
