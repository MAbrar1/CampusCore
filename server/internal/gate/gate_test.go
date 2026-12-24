package gate

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/credential"
	"campuscore/server/internal/httpx"
)

func testKeyring(t *testing.T) *credential.Keyring {
	t.Helper()
	ring := credential.NewKeyring()
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		t.Fatal(err)
	}
	if err := ring.AddAEADKey("k1", key); err != nil {
		t.Fatal(err)
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	if err := ring.AddSigner("k1", priv); err != nil {
		t.Fatal(err)
	}
	ring.Active = "k1"
	return ring
}

const testStudentID = "11111111-1111-4111-8111-111111111111"

func testToken(t *testing.T, ring *credential.Keyring, tenant, branch, credRef string, at time.Time) string {
	t.Helper()
	token, err := credential.Issue(ring, tenant, "gate", credential.Claims{
		CredRef: credRef, SubjectKind: "student", StudentID: testStudentID, StatusVersion: 1, Branch: branch,
	}, at.Add(-time.Hour), at.Add(24*time.Hour))
	if err != nil {
		t.Fatalf("issue: %v", err)
	}
	return token
}

func TestScanStoresDeviceTimeAndCacheAgeWithFreshness(t *testing.T) {
	ring := testKeyring(t)
	store := NewMemoryStore()
	now := time.Date(2026, 12, 16, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Keys: ring, Audience: "gate", MaxCacheAge: 5 * time.Minute, Now: func() time.Time { return now }}
	tenant, branch := "tenant-1", "branch-1"
	token := testToken(t, ring, tenant, branch, "cred-ref-1", now)

	fresh, err := svc.Scan(context.Background(), tenant, ScanInput{
		BranchID: branch, Token: token, GateDeviceID: "device-1",
		DeviceTime: now, CacheAge: 30 * time.Second, OperationID: "scan-1",
	})
	if err != nil {
		t.Fatalf("fresh scan: %v", err)
	}
	if !fresh.VerifiedFresh || fresh.Freshness != FreshnessFresh || fresh.Warning != "" {
		t.Fatalf("fresh scan = %+v", fresh)
	}
	if !fresh.DeviceTime.Equal(now) || fresh.CacheAgeSeconds != 30 ||
		fresh.CredentialRef != "cred-ref-1" || fresh.StudentID != testStudentID || fresh.StudentID == fresh.CredentialRef {
		t.Fatalf("stored event = %+v", fresh)
	}
	if store.ScanCount() != 1 {
		t.Fatalf("scan count = %d, want 1", store.ScanCount())
	}

	stale, err := svc.Scan(context.Background(), tenant, ScanInput{
		BranchID: branch, Token: token, GateDeviceID: "device-1",
		DeviceTime: now.Add(time.Minute), CacheAge: 10 * time.Minute, OperationID: "scan-2",
	})
	if err != nil {
		t.Fatalf("stale scan: %v", err)
	}
	if stale.VerifiedFresh || stale.Freshness != FreshnessStale || stale.Warning != StaleWarning {
		t.Fatalf("stale scan = %+v", stale)
	}
	if stale.CacheAgeSeconds != 600 {
		t.Fatalf("stale cache age = %d, want 600", stale.CacheAgeSeconds)
	}
	if store.ScanCount() != 2 {
		t.Fatalf("scan count = %d, want 2", store.ScanCount())
	}
}

func TestPickupReleasesApprovedCollectorAndBlocksUnapproved(t *testing.T) {
	ring := testKeyring(t)
	store := NewMemoryStore()
	now := time.Date(2026, 12, 16, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Keys: ring, Audience: "gate", MaxCacheAge: 5 * time.Minute, Now: func() time.Time { return now }}
	tenant, branch := "tenant-1", "branch-1"
	token := testToken(t, ring, tenant, branch, "cred-ref-1", now)
	store.SetCollectors(tenant, branch, testStudentID, []Collector{
		{ID: "collector-approved", DisplayName: "Approved Collector", Relationship: "mother", Approved: true},
		{ID: "collector-blocked", DisplayName: "Unapproved Person", Relationship: "other", Approved: false},
	})

	released, err := svc.Pickup(context.Background(), tenant, PickupInput{
		BranchID: branch, Token: token, CollectorID: "collector-approved",
		GateDeviceID: "device-1", DeviceTime: now, CacheAge: 30 * time.Second, OperationID: "pickup-1",
	})
	if err != nil {
		t.Fatalf("approved pickup: %v", err)
	}
	if released.Status != DecisionReleased || released.Escalated || released.CollectorName != "Approved Collector" {
		t.Fatalf("approved pickup = %+v", released)
	}

	blocked, err := svc.Pickup(context.Background(), tenant, PickupInput{
		BranchID: branch, Token: token, CollectorID: "collector-blocked",
		GateDeviceID: "device-1", DeviceTime: now, CacheAge: 30 * time.Second, OperationID: "pickup-2",
	})
	if err != nil {
		t.Fatalf("unapproved pickup: %v", err)
	}
	if blocked.Status != DecisionBlocked || !blocked.Escalated || blocked.Reason != ReasonUnapproved {
		t.Fatalf("unapproved pickup = %+v", blocked)
	}

	// A retry returns the same decision and does not record a second escalation.
	retry, err := svc.Pickup(context.Background(), tenant, PickupInput{
		BranchID: branch, Token: token, CollectorID: "collector-blocked",
		GateDeviceID: "device-1", DeviceTime: now, CacheAge: 30 * time.Second, OperationID: "pickup-2",
	})
	if err != nil {
		t.Fatalf("retry pickup: %v", err)
	}
	if retry.ID != blocked.ID || !retry.Escalated || store.PickupCount() != 2 {
		t.Fatalf("retry pickup = %+v count %d", retry, store.PickupCount())
	}

	// A stale cache keeps its warning on the release decision.
	stale, err := svc.Pickup(context.Background(), tenant, PickupInput{
		BranchID: branch, Token: token, CollectorID: "collector-approved",
		GateDeviceID: "device-1", DeviceTime: now, CacheAge: 10 * time.Minute, OperationID: "pickup-3",
	})
	if err != nil {
		t.Fatalf("stale pickup: %v", err)
	}
	if stale.Warning != StaleWarning || stale.Freshness != FreshnessStale || stale.Status != DecisionReleased {
		t.Fatalf("stale pickup = %+v", stale)
	}
}

func TestCollectorApprovalsAreAppendOnlyHistory(t *testing.T) {
	store := NewMemoryStore()
	tenant, branch := "tenant-1", "branch-1"
	ctx := context.Background()
	if err := store.SaveCollector(ctx, tenant, branch, testStudentID, Collector{
		ID: "collector-1", DisplayName: "Approved Collector", Relationship: "mother", Approved: true,
	}); err != nil {
		t.Fatalf("first approval: %v", err)
	}
	if err := store.SaveCollector(ctx, tenant, branch, testStudentID, Collector{
		ID: "collector-1", DisplayName: "Updated Collector", Relationship: "mother", Approved: false,
	}); err != nil {
		t.Fatalf("second decision: %v", err)
	}
	history := store.CollectorHistory(tenant, branch, testStudentID)
	if len(history) != 2 || !history[0].Approved || history[1].Approved || history[1].DisplayName != "Updated Collector" {
		t.Fatalf("collector history = %+v", history)
	}
	list, err := store.ListCollectors(ctx, tenant, branch, testStudentID)
	if err != nil {
		t.Fatalf("list collectors: %v", err)
	}
	if len(list) != 1 || list[0].Approved || list[0].DisplayName != "Updated Collector" {
		t.Fatalf("latest collectors = %+v", list)
	}
}

func TestScanRequiresStudentSubjectAndConfiguredKeys(t *testing.T) {
	ring := testKeyring(t)
	store := NewMemoryStore()
	now := time.Date(2026, 12, 16, 8, 0, 0, 0, time.UTC)
	tenant, branch := "tenant-1", "branch-1"
	token, err := credential.Issue(ring, tenant, "gate", credential.Claims{
		CredRef: "cred-ref-1", SubjectKind: "student", StatusVersion: 1, Branch: branch,
	}, now.Add(-time.Hour), now.Add(24*time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	svc := &Service{Store: store, Keys: ring, Audience: "gate", Now: func() time.Time { return now }}
	if _, err := svc.Scan(context.Background(), tenant, ScanInput{
		BranchID: branch, Token: token, DeviceTime: now, CacheAge: time.Second, OperationID: "scan-no-subject",
	}); !errors.Is(err, ErrCredential) {
		t.Fatalf("scan without student subject = %v, want ErrCredential", err)
	}
	withoutKeys := &Service{Store: store, Audience: "gate", Now: func() time.Time { return now }}
	if _, err := withoutKeys.Scan(context.Background(), tenant, ScanInput{
		BranchID: branch, Token: token, DeviceTime: now, CacheAge: time.Second, OperationID: "scan-no-keys",
	}); !errors.Is(err, ErrNotReady) {
		t.Fatalf("scan without keys = %v, want ErrNotReady", err)
	}
}

func TestScanBlocksRevokedAndWrongBranchCredential(t *testing.T) {
	ring := testKeyring(t)
	store := NewMemoryStore()
	now := time.Date(2026, 12, 16, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Keys: ring, Audience: "gate", MaxCacheAge: 5 * time.Minute, Now: func() time.Time { return now }}
	tenant, branch := "tenant-1", "branch-1"
	token := testToken(t, ring, tenant, branch, "cred-ref-1", now)

	_, err := svc.Scan(context.Background(), tenant, ScanInput{
		BranchID: branch, Token: token, DeviceTime: now, CacheAge: 10 * time.Second,
		CachedRevocations: map[string]bool{"cred-ref-1": true}, OperationID: "scan-revoked",
	})
	if !errors.Is(err, ErrRevoked) {
		t.Fatalf("revoked scan = %v, want ErrRevoked", err)
	}
	if store.ScanCount() != 1 {
		t.Fatalf("revoked scan was not recorded for audit")
	}

	_, err = svc.Scan(context.Background(), tenant, ScanInput{
		BranchID: "branch-2", Token: token, DeviceTime: now, CacheAge: 10 * time.Second, OperationID: "scan-wrong-branch",
	})
	if !errors.Is(err, ErrCredential) {
		t.Fatalf("wrong branch scan = %v, want ErrCredential", err)
	}
}

type fakeAuth struct{ principal *httpx.Principal }

func (f fakeAuth) Authenticate(*http.Request) (*httpx.Principal, error) {
	if f.principal == nil {
		return nil, nil
	}
	copy := *f.principal
	return &copy, nil
}

func withPrincipal(mux *http.ServeMux, tenant string, branches, permissions []string) http.Handler {
	logger := slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil))
	auth := fakeAuth{principal: &httpx.Principal{
		Subject: "gate-user", TenantID: tenant, Branches: branches, Permissions: permissions,
	}}
	return httpx.Chain(mux, logger, auth, 1<<20)
}

func TestHTTPRoutesRequirePermissionAndBranchScope(t *testing.T) {
	ring := testKeyring(t)
	store := NewMemoryStore()
	now := time.Date(2026, 12, 16, 8, 0, 0, 0, time.UTC)
	srv, err := NewServer(store, ring, "gate", slog.New(slog.NewJSONHandler(&bytes.Buffer{}, nil)))
	if err != nil {
		t.Fatal(err)
	}
	srv.Service.Now = func() time.Time { return now }
	tenant, branch := "tenant-1", "branch-1"
	token := testToken(t, ring, tenant, branch, "cred-ref-1", now)
	store.SetCollectors(tenant, branch, testStudentID, []Collector{{ID: "c1", DisplayName: "Collector One", Approved: true}})

	mux := http.NewServeMux()
	srv.Mount(mux)
	handler := withPrincipal(mux, tenant, []string{branch}, []string{ActionGate})
	body, _ := json.Marshal(map[string]any{
		"branchId": branch, "token": token, "deviceTime": now.Format(time.RFC3339),
		"cacheAgeSeconds": 1800, "operationId": "http-pickup-1", "collectorId": "c1",
	})
	req := httptest.NewRequest(http.MethodPost, "/v1/gate/pickups", bytes.NewReader(body))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("pickup status %d: %s", rec.Code, rec.Body.String())
	}
	var pickup Pickup
	if err := json.Unmarshal(rec.Body.Bytes(), &pickup); err != nil {
		t.Fatal(err)
	}
	if pickup.Status != DecisionReleased || pickup.Warning != StaleWarning {
		t.Fatalf("pickup = %+v", pickup)
	}

	// A token for another branch is refused.
	body, _ = json.Marshal(map[string]any{
		"branchId": "branch-2", "token": token, "deviceTime": now.Format(time.RFC3339),
		"cacheAgeSeconds": 10, "operationId": "http-pickup-2", "collectorId": "c1",
	})
	req = httptest.NewRequest(http.MethodPost, "/v1/gate/pickups", bytes.NewReader(body))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden || !strings.Contains(rec.Body.String(), "branch_scope") {
		t.Fatalf("wrong branch status %d: %s", rec.Code, rec.Body.String())
	}

	// A principal without the gate permission is refused.
	denied := withPrincipal(mux, tenant, []string{branch}, []string{"students.read"})
	req = httptest.NewRequest(http.MethodGet, "/v1/gate/collectors?branchId="+branch+"&studentId="+testStudentID, nil)
	rec = httptest.NewRecorder()
	denied.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("denied status %d: %s", rec.Code, rec.Body.String())
	}
}
