//go:build integration

package branch

import (
	"context"
	"errors"
	"testing"

	"campuscore/server/internal/testsupport"
)

func TestPostgresBranchQuotaRequestsAndRetirement(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)
	testsupport.SeedEntitlement(t, db, tenantID, "branches", `{"limit": 2}`)

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	svc := &Service{Store: store, Quota: store}
	ctx := context.Background()
	platform := Principal{Subject: operator, Platform: true}

	main, err := svc.Provision(ctx, platform, tenantID, "main", "Main Campus", "Asia/Karachi")
	if err != nil {
		t.Fatalf("first branch: %v", err)
	}
	// AssignedBy is the operator's platform user id, resolved from the verified subject.
	if main.Status != "provisioning" || main.AssignedBy == "" {
		t.Fatalf("first branch: %+v", main)
	}
	if _, err := svc.Provision(ctx, platform, tenantID, "north", "North Campus", "Asia/Karachi"); err != nil {
		t.Fatalf("second branch: %v", err)
	}

	// The plan allows two branches; the third must be refused inside the same transaction.
	if _, err := svc.Provision(ctx, platform, tenantID, "south", "South Campus", "Asia/Karachi"); !errors.Is(err, ErrBranchLimit) {
		t.Fatalf("third branch: %v", err)
	}
	rows, err := svc.List(ctx, platform, tenantID)
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 2 {
		t.Fatalf("a refused provision left a row: %d", len(rows))
	}

	// The tenant asks; only the platform decides.
	tenant := Principal{
		Subject: testsupport.UUID(), TenantID: tenantID,
		Permissions: []string{PermissionBranchRequest},
	}
	if _, err := svc.SubmitRequest(ctx, tenant, tenantID, "East Campus", "Asia/Karachi", "Enrolment growth"); err != nil {
		t.Fatalf("submit: %v", err)
	}
	if _, err := svc.SubmitRequest(ctx, Principal{Subject: tenant.Subject, TenantID: tenantID},
		tenantID, "West Campus", "Asia/Karachi", "No permission"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("request without permission: %v", err)
	}

	pending, err := svc.ListRequests(ctx, platform, RequestFilter{TenantID: tenantID, State: "pending"})
	if err != nil || len(pending) != 1 {
		t.Fatalf("pending: %v %d", err, len(pending))
	}

	// The quota is already full, so approving must fail as a limit, not create a third.
	if _, _, err := svc.Decide(ctx, platform, pending[0].ID, true, "approved"); !errors.Is(err, ErrBranchLimit) {
		t.Fatalf("approve over quota: %v", err)
	}

	// Retiring a branch frees a slot and archives, never deletes.
	retired, err := svc.Retire(ctx, platform, tenantID, main.ID)
	if err != nil {
		t.Fatalf("retire: %v", err)
	}
	if retired.Status != "retired" {
		t.Fatalf("retired status: %q", retired.Status)
	}

	decided, created, err := svc.Decide(ctx, platform, pending[0].ID, true, "slot free")
	if err != nil {
		t.Fatalf("approve: %v", err)
	}
	if decided.State != "approved" || created.Name != "East Campus" {
		t.Fatalf("decision: %+v branch: %+v", decided, created)
	}

	all, err := svc.List(ctx, platform, tenantID)
	if err != nil {
		t.Fatalf("list after retire: %v", err)
	}
	if len(all) != 3 {
		t.Fatalf("retired branch must stay readable: %d", len(all))
	}
	if _, _, err := svc.Decide(ctx, platform, pending[0].ID, true, "again"); !errors.Is(err, ErrNotPending) {
		t.Fatalf("double approve: %v", err)
	}
}
