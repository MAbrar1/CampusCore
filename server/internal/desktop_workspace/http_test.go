package desktopworkspace

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
)

const (
	testTenant = "11111111-1111-7111-8111-111111111111"
	testBranch = "33333333-3333-7333-8333-333333333333"
	testOther  = "55555555-5555-7555-8555-555555555555"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func reader() *httpx.Principal {
	return &httpx.Principal{
		Subject:     "44444444-4444-7444-8444-444444444444",
		TenantID:    testTenant,
		Branches:    []string{testBranch},
		Permissions: []string{ActionRead},
	}
}

func testStore() *MemoryStore {
	ent := Entitlement{
		Present:         true,
		PlanCode:        "standard",
		PlanPermissions: []string{ActionRead},
		Features:        map[string]bool{FeatureDesktopWorkspace: true},
	}
	return &MemoryStore{
		Entitlements: map[string]Entitlement{testTenant: ent},
		Changes: []Change{
			{TenantID: testTenant, OperationID: "op-history", BranchID: testBranch, EntityType: "audit_log", EntityID: "h1", OperationType: "create", Revision: 1, CommitIndex: 1, Payload: map[string]any{"n": 1}, PayloadBytes: 10},
			{TenantID: testTenant, OperationID: "op-student", BranchID: testBranch, EntityType: "student", EntityID: "s1", OperationType: "create", Revision: 1, CommitIndex: 2, Payload: map[string]any{"n": 2}, PayloadBytes: 20},
			{TenantID: testTenant, OperationID: "op-fee", BranchID: testBranch, EntityType: "fee_voucher", EntityID: "f1", OperationType: "create", Revision: 1, CommitIndex: 3, Payload: map[string]any{"n": 3}, PayloadBytes: 30},
			{TenantID: testTenant, OperationID: "op-class-1", BranchID: testBranch, EntityType: "timetable", EntityID: "c1", OperationType: "create", Revision: 1, CommitIndex: 4, Payload: map[string]any{"n": 4}, PayloadBytes: 40},
			{TenantID: testTenant, OperationID: "op-class-2", BranchID: testBranch, EntityType: "attendance_event", EntityID: "c2", OperationType: "append", Revision: 1, CommitIndex: 5, Payload: map[string]any{"n": 5}, PayloadBytes: 50},
			{TenantID: testTenant, OperationID: "op-other-branch", BranchID: testOther, EntityType: "timetable", EntityID: "x", OperationType: "create", Revision: 1, CommitIndex: 6, Payload: map[string]any{}, PayloadBytes: 5},
			{TenantID: testOther, OperationID: "op-other-tenant", BranchID: testBranch, EntityType: "timetable", EntityID: "y", OperationType: "create", Revision: 1, CommitIndex: 7, Payload: map[string]any{}, PayloadBytes: 5},
		},
	}
}

func handlerFor(t *testing.T, store Store, p *httpx.Principal) http.Handler {
	t.Helper()
	srv, err := NewServer(store, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func get(handler http.Handler, path string) *httptest.ResponseRecorder {
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	handler.ServeHTTP(rec, req)
	return rec
}

func TestFirstSyncRouteOrdersPagesAndIsolatesScope(t *testing.T) {
	handler := handlerFor(t, testStore(), reader())

	rec := get(handler, "/v1/desktop-workspace/first-sync?branchId="+testBranch+"&limit=1")
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var page Page
	if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
		t.Fatal(err)
	}
	if page.Priority != PriorityToday || len(page.Changes) != 1 ||
		page.Changes[0].EntityID != "c1" || page.NextCursor != 4 ||
		!page.HasMore || page.NextPriority != "" || page.Completed {
		t.Fatalf("first page = %+v", page)
	}
	if page.EstimatedBytes != 150 || len(page.Buckets) != 4 ||
		page.Buckets[0].Priority != PriorityToday || page.Buckets[0].Count != 2 ||
		page.Buckets[0].EstimatedBytes != 90 {
		t.Fatalf("plan = %+v", page.Buckets)
	}

	rec = get(handler, "/v1/desktop-workspace/first-sync?branchId="+testBranch+"&priority=today&cursor=4&limit=10")
	if rec.Code != http.StatusOK {
		t.Fatalf("second page status %d: %s", rec.Code, rec.Body.String())
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
		t.Fatal(err)
	}
	if len(page.Changes) != 1 || page.Changes[0].EntityID != "c2" ||
		page.HasMore || page.NextPriority != PriorityFees || page.Completed {
		t.Fatalf("second page = %+v", page)
	}

	rec = get(handler, "/v1/desktop-workspace/first-sync?branchId="+testBranch+"&priority=history")
	if rec.Code != http.StatusOK {
		t.Fatalf("history status %d: %s", rec.Code, rec.Body.String())
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
		t.Fatal(err)
	}
	if len(page.Changes) != 1 || page.Changes[0].EntityID != "h1" || !page.Completed {
		t.Fatalf("history page = %+v", page)
	}
}

func TestFirstSyncRouteChecksAuthScopePermissionAndEntitlement(t *testing.T) {
	store := testStore()
	validPath := "/v1/desktop-workspace/first-sync?branchId=" + testBranch

	rec := get(handlerFor(t, store, nil), validPath)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous status %d: %s", rec.Code, rec.Body.String())
	}

	platform := &httpx.Principal{Subject: "op", Platform: true, Permissions: []string{"*"}}
	rec = get(handlerFor(t, store, platform), validPath)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "tenant_scope") {
		t.Fatalf("platform status %d: %s", rec.Code, rec.Body.String())
	}

	noPermission := reader()
	noPermission.Permissions = nil
	rec = get(handlerFor(t, store, noPermission), validPath)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "permission_missing") {
		t.Fatalf("permission status %d: %s", rec.Code, rec.Body.String())
	}

	wrongBranch := reader()
	wrongBranch.Branches = []string{testOther}
	rec = get(handlerFor(t, store, wrongBranch), validPath)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "branch_scope") {
		t.Fatalf("branch status %d: %s", rec.Code, rec.Body.String())
	}

	noBranches := reader()
	noBranches.Branches = nil
	rec = get(handlerFor(t, store, noBranches), validPath)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "branch_scope") {
		t.Fatalf("empty branch list status %d: %s", rec.Code, rec.Body.String())
	}

	rec = get(handlerFor(t, store, reader()), "/v1/desktop-workspace/first-sync?branchId=not-a-uuid")
	if rec.Code != http.StatusBadRequest || !strings.Contains(rec.Body.String(), "invalid_branch") {
		t.Fatalf("invalid branch status %d: %s", rec.Code, rec.Body.String())
	}

	missing := testStore()
	missing.Entitlements = nil
	rec = get(handlerFor(t, missing, reader()), validPath)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "entitlement_missing") {
		t.Fatalf("missing entitlement status %d: %s", rec.Code, rec.Body.String())
	}

	disabled := testStore()
	ent := disabled.Entitlements[testTenant]
	ent.Features = map[string]bool{FeatureDesktopWorkspace: false}
	disabled.Entitlements[testTenant] = ent
	rec = get(handlerFor(t, disabled, reader()), validPath)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "feature_disabled") {
		t.Fatalf("feature status %d: %s", rec.Code, rec.Body.String())
	}

	capped := testStore()
	ent = capped.Entitlements[testTenant]
	ent.PlanPermissions = []string{"settings.read"}
	capped.Entitlements[testTenant] = ent
	rec = get(handlerFor(t, capped, reader()), validPath)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "plan_cap") {
		t.Fatalf("plan cap status %d: %s", rec.Code, rec.Body.String())
	}

	for name, path := range map[string]string{
		"priority": validPath + "&priority=unknown",
		"cursor":   validPath + "&cursor=-1",
		"limit":    validPath + "&limit=501",
	} {
		rec = get(handlerFor(t, store, reader()), path)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("%s status %d: %s", name, rec.Code, rec.Body.String())
		}
	}
}

func TestFirstSyncRouteDoesNotReturnOtherTenantOrBranchRows(t *testing.T) {
	handler := handlerFor(t, testStore(), reader())
	rec := get(handler, "/v1/desktop-workspace/first-sync?branchId="+testBranch+"&priority=today&limit=50")
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body.String())
	}
	var page Page
	if err := json.Unmarshal(rec.Body.Bytes(), &page); err != nil {
		t.Fatal(err)
	}
	if len(page.Changes) != 2 {
		t.Fatalf("changes = %+v", page.Changes)
	}
	for _, change := range page.Changes {
		if change.EntityID == "x" || change.EntityID == "y" || change.BranchID != testBranch {
			t.Fatalf("leaked change: %+v", change)
		}
	}
}
