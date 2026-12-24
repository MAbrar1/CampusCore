//go:build integration

package fees

import (
	"context"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func TestPostgresReversalMirrorsAndReplays(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)

	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	plan := testPlan(tenant, branch)
	run, err := Generate(RunInput{
		Plan: plan, Period: period(t), Students: []Student{{ID: student}},
	})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	saved, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers)
	if err != nil {
		t.Fatalf("save: %v", err)
	}
	key := saved.Created[0].Key

	original, err := store.FindEntry(context.Background(), tenant, branch, key)
	if err != nil {
		t.Fatalf("find entry: %v", err)
	}
	if original.AmountMinor != 500000 || original.EntryType != "charge" || original.IdempotencyKey != key {
		t.Fatalf("original = %+v", original)
	}

	svc := &ReversalService{Store: store, ApprovalLimitMinor: 1000000, Now: func() time.Time {
		return time.Date(2026, 4, 11, 10, 0, 0, 0, time.UTC)
	}}
	actor := testsupport.UUID()
	first, err := svc.Reverse(context.Background(), tenant, branch, actor, ReverseInput{
		Key: key, Reason: "wrong class charged",
	})
	if err != nil {
		t.Fatalf("reverse: %v", err)
	}
	if !first.Created || first.AmountMinor != -500000 || first.OriginalID != original.ID {
		t.Fatalf("reversal = %+v", first)
	}
	if first.Key != ReversalKey(key) || first.OriginalKey != key {
		t.Fatalf("reversal keys = %+v", first)
	}

	// A retried approval returns the stored reversal, not a second row.
	again, err := svc.Reverse(context.Background(), tenant, branch, actor, ReverseInput{
		Key: key, Reason: "wrong class charged",
	})
	if err != nil {
		t.Fatalf("replay: %v", err)
	}
	if again.Created || again.ID != first.ID || again.AmountMinor != -500000 {
		t.Fatalf("replay = %+v", again)
	}

	// The original row is untouched: still a charge of the same amount.
	unchanged, err := store.FindEntry(context.Background(), tenant, branch, key)
	if err != nil {
		t.Fatalf("re-read original: %v", err)
	}
	if unchanged.AmountMinor != 500000 || unchanged.ID != original.ID {
		t.Fatalf("original changed: %+v", unchanged)
	}

	// A reversal of a reversal is refused by the policy, not stored.
	_, err = svc.Reverse(context.Background(), tenant, branch, actor, ReverseInput{
		Key: first.Key, Reason: "again",
	})
	if !errors.Is(err, ErrReversalOriginal) {
		t.Fatalf("reversal of a reversal error = %v", err)
	}

	// A reversal without a reason writes nothing.
	if _, err := svc.Reverse(context.Background(), tenant, branch, actor, ReverseInput{Key: key}); !errors.Is(err, ErrReversalReason) {
		t.Fatalf("missing reason error = %v", err)
	}
}

func TestPostgresReversalApprovalLimit(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()
	tenant := testsupport.UUID()
	branch := seedBranch(t, db, tenant)
	student := seedStudent(t, db, tenant, branch)
	store, err := NewPostgres(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	plan := testPlan(tenant, branch)
	run, err := Generate(RunInput{Plan: plan, Period: period(t), Students: []Student{{ID: student}}})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	saved, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers)
	if err != nil {
		t.Fatalf("save: %v", err)
	}
	key := saved.Created[0].Key

	svc := &ReversalService{Store: store, ApprovalLimitMinor: 100000}
	actor := testsupport.UUID()
	if _, err := svc.Reverse(context.Background(), tenant, branch, actor, ReverseInput{
		Key: key, Reason: "duplicate charge",
	}); !errors.Is(err, ErrReversalApproval) {
		t.Fatalf("no approver error = %v", err)
	}
	if _, err := svc.Reverse(context.Background(), tenant, branch, actor, ReverseInput{
		Key: key, Reason: "duplicate charge", ApprovedBy: " " + actor,
	}); !errors.Is(err, ErrReversalApprover) {
		t.Fatalf("same approver error = %v", err)
	}
	savedReversal, err := svc.Reverse(context.Background(), tenant, branch, actor, ReverseInput{
		Key: key, Reason: "duplicate charge", ApprovedBy: testsupport.UUID(),
	})
	if err != nil {
		t.Fatalf("approved reversal: %v", err)
	}
	if !savedReversal.Created {
		t.Fatal("approved reversal was not created")
	}
}
