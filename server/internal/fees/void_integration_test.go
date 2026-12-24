//go:build integration

package fees

import (
	"context"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func TestPostgresVoidRequestsAppendReversalAndAuditTrail(t *testing.T) {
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

	run, err := Generate(RunInput{
		Plan: testPlan(tenant, branch), Period: period(t), Students: []Student{{ID: student}},
	})
	if err != nil {
		t.Fatalf("generate: %v", err)
	}
	saved, err := store.Save(context.Background(), tenant, branch, testsupport.UUID(), run.Vouchers)
	if err != nil {
		t.Fatalf("save: %v", err)
	}
	key := saved.Created[0].Key

	now := time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC)
	svc := &VoidService{
		Store: NewAuditVoidStore(store), Ledger: store,
		Policy: VoidPolicy{OwnerApprovalOnly: true},
		Now:    func() time.Time { return now },
	}
	requester := testsupport.UUID()
	approver := testsupport.UUID()

	req, err := svc.Request(context.Background(), tenant, branch, requester, VoidRequestInput{
		ReceiptKey: key, Reason: "wrong class charged",
	})
	if err != nil {
		t.Fatalf("request: %v", err)
	}
	if req.State != VoidPending || req.AmountMinor != 500000 {
		t.Fatalf("request = %+v", req)
	}
	// A replay returns the same request from the audit trail.
	again, err := svc.Request(context.Background(), tenant, branch, requester, VoidRequestInput{
		ReceiptKey: key, Reason: "wrong class charged",
	})
	if err != nil || again.ID != req.ID {
		t.Fatalf("replay = %+v, %v", again, err)
	}

	// The owner-only flag refuses an approver without the owner role.
	if _, err := svc.Decide(context.Background(), tenant, branch,
		VoidApprover{UserID: approver, Roles: []string{"accountant"}}, req.ID, true, ""); !errors.Is(err, ErrVoidApproverRole) {
		t.Fatalf("non owner error = %v", err)
	}
	approved, err := svc.Decide(context.Background(), tenant, branch,
		VoidApprover{UserID: approver, Roles: []string{"tenant_admin"}}, req.ID, true, "")
	if err != nil {
		t.Fatalf("approve: %v", err)
	}
	if approved.State != VoidApproved || approved.ReversalKey != ReversalKey(key) {
		t.Fatalf("approved = %+v", approved)
	}

	original, err := store.FindEntry(context.Background(), tenant, branch, key)
	if err != nil || original.AmountMinor != 500000 {
		t.Fatalf("original = %+v, %v", original, err)
	}
	reversal, err := store.FindEntry(context.Background(), tenant, branch, ReversalKey(key))
	if err != nil || reversal.AmountMinor != -500000 || reversal.ReversesEntryID != original.ID {
		t.Fatalf("reversal = %+v, %v", reversal, err)
	}

	items, err := svc.List(context.Background(), tenant, branch)
	if err != nil || len(items) != 1 || items[0].State != VoidApproved || items[0].RequestedBy != requester {
		t.Fatalf("list = %+v, %v", items, err)
	}
	report, err := svc.Report(context.Background(), tenant, branch)
	if err != nil || report.Approved != 1 || report.VoidedMinor != 500000 {
		t.Fatalf("report = %+v, %v", report, err)
	}
}
