package branch

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/audit"
)

const (
	testTenant = "11111111-1111-1111-1111-111111111111"
	testOther  = "33333333-3333-3333-3333-333333333333"
	testAdmin  = "22222222-2222-2222-2222-222222222222"
)

type branchAuditor struct{ events []audit.Event }

func (a *branchAuditor) Append(_ context.Context, e audit.Event) (audit.Event, error) {
	a.events = append(a.events, e)
	return e, nil
}

func (a *branchAuditor) actions() []string {
	out := make([]string, 0, len(a.events))
	for _, e := range a.events {
		out = append(out, e.Action)
	}
	return out
}

func newService(t *testing.T, limit int) (*Service, *MemoryStore, *branchAuditor) {
	t.Helper()
	store := NewMemoryStore()
	rec := &branchAuditor{}
	svc := &Service{
		Store:   store,
		Quota:   StaticQuota(limit),
		Auditor: rec,
		Now:     func() time.Time { return time.Date(2026, 12, 11, 10, 0, 0, 0, time.UTC) },
	}
	return svc, store, rec
}

func platform() Principal {
	return Principal{Subject: testAdmin, Platform: true}
}

func tenantAdmin(tenant string) Principal {
	return Principal{Subject: "tenant-user", TenantID: tenant, Permissions: []string{PermissionBranchRequest}}
}

func TestProvisionStopsAtPlanLimit(t *testing.T) {
	svc, _, rec := newService(t, 1)
	ctx := context.Background()

	if _, err := svc.Provision(ctx, platform(), testTenant, "main", "Main Campus", "Asia/Karachi"); err != nil {
		t.Fatalf("first branch: %v", err)
	}
	_, err := svc.Provision(ctx, platform(), testTenant, "north", "North Campus", "Asia/Karachi")
	if !errors.Is(err, ErrBranchLimit) {
		t.Fatalf("over limit: got %v want ErrBranchLimit", err)
	}
	if !strings.Contains(err.Error(), "1 active branch") {
		t.Fatalf("limit message should name the allowance: %v", err)
	}
	if got := rec.actions(); len(got) != 1 || got[0] != "branch.create" {
		t.Fatalf("audit actions: got %v want [branch.create]", got)
	}
}

func TestProvisionTenantIsolationAndRoles(t *testing.T) {
	svc, _, _ := newService(t, 3)
	ctx := context.Background()

	if _, err := svc.Provision(ctx, tenantAdmin(testTenant), testTenant, "main", "Main Campus", "Asia/Karachi"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("tenant provision: got %v want ErrForbidden", err)
	}
	if _, err := svc.Provision(ctx, platform(), testTenant, "Main", "Main Campus", "Asia/Karachi"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("upper-case code: got %v want ErrInvalid", err)
	}
	if _, err := svc.Provision(ctx, platform(), "not-a-uuid", "main", "Main Campus", "Asia/Karachi"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad tenant: got %v want ErrInvalid", err)
	}

	if _, err := svc.Provision(ctx, platform(), testTenant, "main", "Main Campus", "Asia/Karachi"); err != nil {
		t.Fatalf("valid create: %v", err)
	}
	if _, err := svc.Provision(ctx, platform(), testTenant, "main", "Duplicate", "Asia/Karachi"); !errors.Is(err, ErrExists) {
		t.Fatalf("duplicate code: got %v want ErrExists", err)
	}

	rows, err := svc.List(ctx, platform(), testTenant)
	if err != nil || len(rows) != 1 {
		t.Fatalf("list: %v (%d rows)", err, len(rows))
	}
	if _, err := svc.List(ctx, tenantAdmin(testOther), testTenant); !errors.Is(err, ErrForbidden) {
		t.Fatalf("cross-tenant list: got %v want ErrForbidden", err)
	}
}

func TestRetireIsArchiveOnly(t *testing.T) {
	svc, _, rec := newService(t, 2)
	ctx := context.Background()

	created, err := svc.Provision(ctx, platform(), testTenant, "main", "Main Campus", "Asia/Karachi")
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	retired, err := svc.Retire(ctx, platform(), testTenant, created.ID)
	if err != nil {
		t.Fatalf("retire: %v", err)
	}
	if retired.Status != StatusRetired {
		t.Fatalf("status: got %q want %q", retired.Status, StatusRetired)
	}
	if _, err := svc.Retire(ctx, platform(), testTenant, created.ID); !errors.Is(err, ErrInvalid) {
		t.Fatalf("second retire: got %v want ErrInvalid", err)
	}

	// The archived branch still exists and its record is readable.
	rows, err := svc.List(ctx, platform(), testTenant)
	if err != nil || len(rows) != 1 {
		t.Fatalf("archived branch missing: %v (%d rows)", err, len(rows))
	}
	if got := rec.actions(); len(got) != 2 || got[1] != "branch.retire" {
		t.Fatalf("audit actions: got %v", got)
	}
}

func TestRequestApproveFlowProvisionsBranch(t *testing.T) {
	svc, _, rec := newService(t, 2)
	ctx := context.Background()

	req, err := svc.SubmitRequest(ctx, tenantAdmin(testTenant), testTenant, "North Campus", "Asia/Karachi", "Enrolment growth")
	if err != nil {
		t.Fatalf("submit: %v", err)
	}
	if req.State != "pending" || req.TenantID != testTenant {
		t.Fatalf("request: %+v", req)
	}

	pending, err := svc.ListRequests(ctx, platform(), RequestFilter{State: "pending"})
	if err != nil || len(pending) != 1 {
		t.Fatalf("platform pending list: %v (%d)", err, len(pending))
	}

	decided, created, err := svc.Decide(ctx, platform(), req.ID, true, "approved by console")
	if err != nil {
		t.Fatalf("approve: %v", err)
	}
	if decided.State != "approved" || decided.DecidedBy != testAdmin {
		t.Fatalf("decision: %+v", decided)
	}
	if created.TenantID != testTenant || created.Name != "North Campus" || created.Code == "" {
		t.Fatalf("created branch: %+v", created)
	}
	if !strings.HasPrefix(created.Code, "north-campus-") {
		t.Fatalf("auto code should derive from the name: %q", created.Code)
	}

	want := []string{"branch.request", "branch.create", "branch.request.approve"}
	if got := rec.actions(); strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("audit actions: got %v want %v", got, want)
	}

	if _, _, err := svc.Decide(ctx, platform(), req.ID, true, "again"); !errors.Is(err, ErrNotPending) {
		t.Fatalf("double decision: got %v want ErrNotPending", err)
	}
}

func TestApprovalBlockedByLimitLeavesRequestPending(t *testing.T) {
	svc, _, _ := newService(t, 1)
	ctx := context.Background()

	if _, err := svc.Provision(ctx, platform(), testTenant, "main", "Main Campus", "Asia/Karachi"); err != nil {
		t.Fatalf("first branch: %v", err)
	}
	req, err := svc.SubmitRequest(ctx, tenantAdmin(testTenant), testTenant, "North Campus", "Asia/Karachi", "Need a second site")
	if err != nil {
		t.Fatalf("submit: %v", err)
	}
	if _, _, err := svc.Decide(ctx, platform(), req.ID, true, "ok"); !errors.Is(err, ErrBranchLimit) {
		t.Fatalf("approve over limit: got %v want ErrBranchLimit", err)
	}

	rows, err := svc.ListRequests(ctx, platform(), RequestFilter{TenantID: testTenant, State: "pending"})
	if err != nil || len(rows) != 1 {
		t.Fatalf("request must stay pending: %v (%d)", err, len(rows))
	}
}

func TestRejectRequiresReasonAndStaysTenantScoped(t *testing.T) {
	svc, _, _ := newService(t, 2)
	ctx := context.Background()

	req, err := svc.SubmitRequest(ctx, tenantAdmin(testTenant), testTenant, "North Campus", "Asia/Karachi", "Enrolment growth")
	if err != nil {
		t.Fatalf("submit: %v", err)
	}

	// A tenant sees only its own requests and cannot decide.
	own, err := svc.ListRequests(ctx, tenantAdmin(testTenant), RequestFilter{})
	if err != nil || len(own) != 1 {
		t.Fatalf("tenant list: %v (%d)", err, len(own))
	}
	if _, _, err := svc.Decide(ctx, tenantAdmin(testTenant), req.ID, true, "self"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("tenant decide: got %v want ErrForbidden", err)
	}
	if _, _, err := svc.Decide(ctx, platform(), req.ID, false, ""); !errors.Is(err, ErrInvalid) {
		t.Fatalf("reject without reason: got %v want ErrInvalid", err)
	}

	decided, _, err := svc.Decide(ctx, platform(), req.ID, false, "Plan cap reached this term")
	if err != nil {
		t.Fatalf("reject: %v", err)
	}
	if decided.State != "rejected" || decided.DecisionReason == "" {
		t.Fatalf("decision: %+v", decided)
	}
}

func TestRequestNeedsPermissionAndRationale(t *testing.T) {
	svc, _, _ := newService(t, 2)
	ctx := context.Background()

	noPerm := Principal{Subject: "u", TenantID: testTenant}
	if _, err := svc.SubmitRequest(ctx, noPerm, testTenant, "North Campus", "Asia/Karachi", "growth"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("missing permission: got %v want ErrForbidden", err)
	}
	if _, err := svc.SubmitRequest(ctx, tenantAdmin(testTenant), testTenant, "North Campus", "Asia/Karachi", ""); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty rationale: got %v want ErrInvalid", err)
	}
	if _, err := svc.SubmitRequest(ctx, tenantAdmin(testTenant), testTenant, "X", "Asia/Karachi", "growth"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("short name: got %v want ErrInvalid", err)
	}
}

func TestRetiredBranchesFreeTheQuota(t *testing.T) {
	svc, _, _ := newService(t, 1)
	ctx := context.Background()

	first, err := svc.Provision(ctx, platform(), testTenant, "main", "Main Campus", "Asia/Karachi")
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if _, err := svc.Retire(ctx, platform(), testTenant, first.ID); err != nil {
		t.Fatalf("retire: %v", err)
	}
	if _, err := svc.Provision(ctx, platform(), testTenant, "north", "North Campus", "Asia/Karachi"); err != nil {
		t.Fatalf("create after retire: %v", err)
	}
}
