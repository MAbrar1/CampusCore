package device

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/entitlement"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/lease"
	"campuscore/server/internal/trial"
)

const (
	testTenant = "11111111-1111-4111-8111-111111111111"
	testBranch = "22222222-2222-4222-8222-222222222222"
)

var testNow = time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)

type fakeSnapshots struct {
	snap entitlement.Snapshot
	err  error
}

func (f fakeSnapshots) Get(context.Context, string) (entitlement.Snapshot, error) {
	return f.snap, f.err
}

type fakeTrials struct {
	sum trial.Summary
	err error
}

func (f fakeTrials) Get(context.Context, string) (trial.Summary, error) { return f.sum, f.err }

type harnessDeps struct {
	svc     *Service
	store   *MemoryStore
	keyring *lease.Keyring
}

func newHarness(t *testing.T, opts ...func(*Service)) harnessDeps {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("key: %v", err)
	}
	kr := lease.NewKeyring()
	if err := kr.Add("lease-1", pub, lease.KeyActive, time.Time{}); err != nil {
		t.Fatalf("keyring: %v", err)
	}
	store := NewMemoryStore()
	svc := &Service{
		Store: store,
		Entitlements: fakeSnapshots{snap: entitlement.Snapshot{
			TenantID: testTenant, Version: 7, Hash: "a1b2c3",
			Limits:   entitlement.Limits{Students: 300, Branches: 2, Desktops: 4, Mobiles: 6, StorageGB: 10},
			Features: map[string]bool{"watermark": true},
		}},
		Trials:          fakeTrials{sum: trial.Summary{EndsAt: testNow.Add(14 * 24 * time.Hour), GraceDays: 3}},
		SigningKey:      priv,
		KeyID:           "lease-1",
		Keyring:         kr,
		MaxOfflineHours: 48,
		Now:             func() time.Time { return testNow },
	}
	for _, opt := range opts {
		opt(svc)
	}
	return harnessDeps{svc: svc, store: store, keyring: kr}
}

func enrol(t *testing.T, h harnessDeps, kind Kind, publicKey []byte) Device {
	t.Helper()
	d, err := h.svc.Enrol(context.Background(), Principal{Platform: true, Subject: "operator"}, EnrolInput{
		TenantID: testTenant, BranchID: testBranch, Kind: kind, PublicKey: publicKey,
	})
	if err != nil {
		t.Fatalf("enrol: %v", err)
	}
	return d
}

func newKey(t *testing.T) (ed25519.PublicKey, ed25519.PrivateKey) {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("key: %v", err)
	}
	return pub, priv
}

func TestEnrolRequiresBranchKeyAndPlatform(t *testing.T) {
	h := newHarness(t)
	pub, _ := newKey(t)

	if _, err := h.svc.Enrol(context.Background(), Principal{}, EnrolInput{
		TenantID: testTenant, BranchID: testBranch, Kind: KindWindowsDesktop, PublicKey: pub,
	}); !errors.Is(err, ErrForbidden) {
		t.Fatalf("non-platform enrol: %v", err)
	}

	if _, err := h.svc.Enrol(context.Background(), Principal{Platform: true}, EnrolInput{
		TenantID: testTenant, Kind: KindWindowsDesktop, PublicKey: pub,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("branchless school device: %v", err)
	}

	if _, err := h.svc.Enrol(context.Background(), Principal{Platform: true}, EnrolInput{
		TenantID: testTenant, Kind: Kind("toaster"), PublicKey: pub,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad kind: %v", err)
	}

	if _, err := h.svc.Enrol(context.Background(), Principal{Platform: true}, EnrolInput{
		TenantID: testTenant, BranchID: testBranch, Kind: KindIOS, PublicKey: []byte("short"),
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad key: %v", err)
	}

	d := enrol(t, h, KindWindowsDesktop, pub)
	if d.BranchID != testBranch || d.Status != StatusActive || len(d.Fingerprint) != 64 {
		t.Fatalf("device: %+v", d)
	}

	// The same key cannot be enrolled twice, even under another tenant.
	if _, err := h.svc.Enrol(context.Background(), Principal{Platform: true}, EnrolInput{
		TenantID: testTenant, BranchID: testBranch, Kind: KindIOS, PublicKey: pub,
	}); !errors.Is(err, ErrExists) {
		t.Fatalf("duplicate key: %v", err)
	}

	// The console device needs no branch.
	other, _ := newKey(t)
	console, err := h.svc.Enrol(context.Background(), Principal{Platform: true}, EnrolInput{
		TenantID: testTenant, Kind: KindConsole, PublicKey: other,
	})
	if err != nil || console.BranchID != "" || console.Kind != KindConsole {
		t.Fatalf("console: %+v %v", console, err)
	}
}

func TestLeaseBindsDeviceTenantAndEntitlement(t *testing.T) {
	h := newHarness(t)
	pub, _ := newKey(t)
	dev := enrol(t, h, KindWindowsDesktop, pub)

	token, claims, err := h.svc.IssueLease(context.Background(), Principal{Platform: true}, testTenant, dev.ID)
	if err != nil {
		t.Fatalf("issue: %v", err)
	}
	if claims.Tenant != testTenant || claims.Device != dev.ID || claims.Kid != "lease-1" {
		t.Fatalf("claims: %+v", claims)
	}
	if claims.EntitlementVersion != 7 || claims.PolicyHash != "a1b2c3" || claims.MaxOfflineHours != 48 {
		t.Fatalf("claims: %+v", claims)
	}
	if len(claims.Branches) != 1 || claims.Branches[0] != testBranch {
		t.Fatalf("branch scope: %v", claims.Branches)
	}
	if claims.TrialEnd == nil || !claims.TrialEnd.Equal(testNow.Add(14*24*time.Hour)) {
		t.Fatalf("trial end: %v", claims.TrialEnd)
	}
	if got := len(h.store.Leases()); got != 1 {
		t.Fatalf("lease records: %d", got)
	}

	// The legitimate device works offline.
	decision, err := lease.Check(token, h.keyring, lease.Expect{Tenant: testTenant, Device: dev.ID}, testNow, testNow)
	if err != nil || decision.Mode != lease.ReadWrite {
		t.Fatalf("valid check: %+v %v", decision, err)
	}

	// A cloned lease presented by another device is rejected.
	cloned, _ := lease.Check(token, h.keyring, lease.Expect{Tenant: testTenant, Device: "another-device"}, testNow, testNow)
	if cloned.Mode != lease.Locked || cloned.Reason != lease.ReasonDevice {
		t.Fatalf("clone: %+v", cloned)
	}
	otherTenant, _ := lease.Check(token, h.keyring, lease.Expect{Tenant: "33333333-3333-4333-8333-333333333333", Device: dev.ID}, testNow, testNow)
	if otherTenant.Reason != lease.ReasonTenant {
		t.Fatalf("tenant: %+v", otherTenant)
	}

	// A device clock rolled back past what it has seen degrades to read-only.
	rollback, _ := lease.Check(token, h.keyring, lease.Expect{Tenant: testTenant, Device: dev.ID},
		testNow.Add(-2*time.Hour), testNow)
	if rollback.Mode != lease.ReadOnly || rollback.Reason != lease.ReasonClock {
		t.Fatalf("rollback: %+v", rollback)
	}
}

func TestRevokeRaisesEpochAndInvalidatesEarlierLeases(t *testing.T) {
	h := newHarness(t)
	pub, _ := newKey(t)
	dev := enrol(t, h, KindAndroid, pub)

	before, _, err := h.svc.IssueLease(context.Background(), Principal{Platform: true}, testTenant, dev.ID)
	if err != nil {
		t.Fatalf("issue: %v", err)
	}

	revoked, epoch, err := h.svc.Revoke(context.Background(), Principal{Platform: true}, testTenant, dev.ID)
	if err != nil {
		t.Fatalf("revoke: %v", err)
	}
	if revoked.Status != StatusRevoked || epoch != 1 {
		t.Fatalf("revoked: %+v epoch %d", revoked, epoch)
	}

	// The client compares the lease epoch with the highest one it has seen.
	if _, _, err := h.svc.IssueLease(context.Background(), Principal{Platform: true}, testTenant, dev.ID); !errors.Is(err, ErrRevoked) {
		t.Fatalf("issue after revoke: %v", err)
	}
	decision, _ := lease.Check(before, h.keyring,
		lease.Expect{Tenant: testTenant, Device: dev.ID, MinRevocationEpoch: epoch}, testNow, testNow)
	if decision.Mode != lease.Locked || decision.Reason != lease.ReasonRevoked {
		t.Fatalf("old lease after revoke: %+v", decision)
	}

	// Revoking twice does not raise the epoch again.
	_, epoch2, err := h.svc.Revoke(context.Background(), Principal{Platform: true}, testTenant, dev.ID)
	if err != nil || epoch2 != epoch {
		t.Fatalf("second revoke: %d %v", epoch2, err)
	}
}

func TestLeaseNeedsSnapshotAndKey(t *testing.T) {
	h := newHarness(t, func(s *Service) {
		s.Entitlements = fakeSnapshots{err: entitlement.ErrNoSnapshot}
	})
	pub, _ := newKey(t)
	dev := enrol(t, h, KindWindowsDesktop, pub)

	if _, _, err := h.svc.IssueLease(context.Background(), Principal{Platform: true}, testTenant, dev.ID); !errors.Is(err, ErrNoEntitlement) {
		t.Fatalf("no snapshot: %v", err)
	}

	h2 := newHarness(t, func(s *Service) { s.SigningKey = nil })
	dev2 := enrol(t, h2, KindWindowsDesktop, pub)
	if _, _, err := h2.svc.IssueLease(context.Background(), Principal{Platform: true}, testTenant, dev2.ID); !errors.Is(err, ErrNoSigningKey) {
		t.Fatalf("no key: %v", err)
	}
}

func TestHeartbeatRecordsLastSeenAndRefusesRevoked(t *testing.T) {
	h := newHarness(t)
	pub, _ := newKey(t)
	dev := enrol(t, h, KindWindowsDesktop, pub)
	ctx := context.Background()

	if _, err := h.svc.Heartbeat(ctx, Principal{}, testTenant, dev.ID); !errors.Is(err, ErrForbidden) {
		t.Fatalf("non-platform heartbeat: %v", err)
	}

	beat, err := h.svc.Heartbeat(ctx, Principal{Platform: true}, testTenant, dev.ID)
	if err != nil {
		t.Fatalf("heartbeat: %v", err)
	}
	if !beat.ServerTime.Equal(testNow) || beat.RevocationEpoch != 0 || beat.EntitlementVersion != 7 || beat.MaxOfflineHours != 48 {
		t.Fatalf("beat: %+v", beat)
	}
	stored, err := h.store.Get(ctx, testTenant, dev.ID)
	if err != nil || !stored.LastSeenAt.Equal(testNow) {
		t.Fatalf("last seen: %+v %v", stored.LastSeenAt, err)
	}

	if _, _, err := h.svc.Revoke(ctx, Principal{Platform: true}, testTenant, dev.ID); err != nil {
		t.Fatalf("revoke: %v", err)
	}
	if _, err := h.svc.Heartbeat(ctx, Principal{Platform: true}, testTenant, dev.ID); !errors.Is(err, ErrRevoked) {
		t.Fatalf("revoked heartbeat: %v", err)
	}
}

// ------------------------------- HTTP -------------------------------

type headerAuth struct{}

func (headerAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "platform":
		return &httpx.Principal{Subject: "operator", Platform: true, Permissions: []string{"*"}}, nil
	case "reader":
		return &httpx.Principal{Subject: "auditor", Platform: true, Permissions: []string{ActionRead}}, nil
	default:
		return nil, nil
	}
}

type httpHarness struct {
	handler http.Handler
	store   *MemoryStore
	keyring *lease.Keyring
}

func newHTTPHarness(t *testing.T) httpHarness {
	t.Helper()
	h := newHarness(t)
	srv, err := NewServer(h.svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	chain := httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), headerAuth{}, 1<<20)
	return httpHarness{handler: chain, store: h.store, keyring: h.keyring}
}

func do(t *testing.T, h httpHarness, role, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("marshal: %v", err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	if role != "" {
		req.Header.Set("X-Test-Role", role)
	}
	rr := httptest.NewRecorder()
	h.handler.ServeHTTP(rr, req)
	return rr
}

func TestDeviceRoutesEnrolLeaseRevoke(t *testing.T) {
	h := newHTTPHarness(t)
	pub, _ := newKey(t)
	base := "/v1/platform/tenants/" + testTenant + "/devices"

	if rr := do(t, h, "", "GET", base, nil); rr.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous: %d", rr.Code)
	}
	if rr := do(t, h, "reader", "POST", base, map[string]any{}); rr.Code != http.StatusForbidden {
		t.Fatalf("reader enrol: %d %s", rr.Code, rr.Body.String())
	}

	enrolBody := map[string]any{
		"kind": "windows_desktop", "branchId": testBranch,
		"publicKey": base64.StdEncoding.EncodeToString(pub),
	}
	rr := do(t, h, "platform", "POST", base, enrolBody)
	if rr.Code != http.StatusCreated {
		t.Fatalf("enrol: %d %s", rr.Code, rr.Body.String())
	}
	var created deviceView
	_ = json.Unmarshal(rr.Body.Bytes(), &created)
	if created.ID == "" || created.BranchID != testBranch || len(created.Fingerprint) != 64 {
		t.Fatalf("enrol body: %+v", created)
	}

	if rr := do(t, h, "platform", "POST", base, enrolBody); rr.Code != http.StatusConflict {
		t.Fatalf("duplicate enrol: %d %s", rr.Code, rr.Body.String())
	}

	heartbeat := do(t, h, "platform", "POST", base+"/"+created.ID+"/heartbeat", nil)
	if heartbeat.Code != http.StatusOK || !strings.Contains(heartbeat.Body.String(), `"revocationEpoch":0`) {
		t.Fatalf("heartbeat: %d %s", heartbeat.Code, heartbeat.Body.String())
	}
	if rr := do(t, h, "reader", "POST", base+"/"+created.ID+"/heartbeat", nil); rr.Code != http.StatusForbidden {
		t.Fatalf("reader heartbeat: %d", rr.Code)
	}

	leaseRR := do(t, h, "platform", "POST", base+"/"+created.ID+"/lease", nil)
	if leaseRR.Code != http.StatusOK {
		t.Fatalf("lease: %d %s", leaseRR.Code, leaseRR.Body.String())
	}
	var leaseBody map[string]any
	_ = json.Unmarshal(leaseRR.Body.Bytes(), &leaseBody)
	token, _ := leaseBody["lease"].(string)
	if !strings.HasPrefix(token, "CL2.") {
		t.Fatalf("token: %q", token)
	}
	if decision, err := lease.Check(token, h.keyring,
		lease.Expect{Tenant: testTenant, Device: created.ID}, testNow, testNow); err != nil || decision.Mode != lease.ReadWrite {
		t.Fatalf("lease check: %+v %v", decision, err)
	}

	revoke := do(t, h, "platform", "POST", base+"/"+created.ID+"/revoke", nil)
	if revoke.Code != http.StatusOK || !strings.Contains(revoke.Body.String(), `"revocationEpoch":1`) {
		t.Fatalf("revoke: %d %s", revoke.Code, revoke.Body.String())
	}

	list := do(t, h, "reader", "GET", base, nil)
	if list.Code != http.StatusOK || !strings.Contains(list.Body.String(), `"status":"revoked"`) {
		t.Fatalf("list: %d %s", list.Code, list.Body.String())
	}
	if rr := do(t, h, "platform", "POST", base+"/"+created.ID+"/lease", nil); rr.Code != http.StatusConflict {
		t.Fatalf("lease after revoke: %d %s", rr.Code, rr.Body.String())
	}
}
