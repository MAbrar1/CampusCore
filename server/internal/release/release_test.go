package release

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	relTenant = "11111111-1111-4111-8111-111111111111"
)

var relNow = time.Date(2026, 12, 11, 10, 0, 0, 0, time.UTC)

type harness struct {
	svc   *Service
	store *MemoryStore
	key   ed25519.PrivateKey
	pub   ed25519.PublicKey
	clock time.Time
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("key: %v", err)
	}
	h := &harness{store: NewMemoryStore(), key: priv, pub: pub, clock: relNow}
	h.svc = &Service{Store: h.store, SigningPublicKey: pub, Now: func() time.Time { return h.clock }}
	return h
}

func (h *harness) sign(r Release) []byte {
	return ed25519.Sign(h.key, canonical(r))
}

func (h *harness) publish(t *testing.T, version string) Release {
	t.Helper()
	sha := make([]byte, 32)
	for i := range sha {
		sha[i] = byte(i + 1)
	}
	r := Release{
		Component: ComponentDesktop, Version: version, Channel: ChannelStable,
		ArtifactSHA256: sha, MinSupportedVersion: "8.0.0",
	}
	sig := h.sign(r)
	created, err := h.svc.Publish(context.Background(), Principal{Platform: true, Permissions: []string{ActionPublish}}, PublishInput{
		Component: r.Component, Version: r.Version, Channel: r.Channel,
		ArtifactSHA256: r.ArtifactSHA256, Signature: sig,
		MinSupportedVersion: r.MinSupportedVersion,
	})
	if err != nil {
		t.Fatalf("publish %s: %v", version, err)
	}
	return created
}

func TestPublishRequiresSignatureAndVerifiesIt(t *testing.T) {
	h := newHarness(t)
	sha := make([]byte, 32)
	// Unsigned is refused.
	_, err := h.svc.Publish(context.Background(), Principal{Platform: true, Permissions: []string{ActionPublish}}, PublishInput{
		Component: ComponentDesktop, Version: "1.0.0", Channel: ChannelStable, ArtifactSHA256: sha,
	})
	if !errors.Is(err, ErrUnsigned) {
		t.Fatalf("unsigned: %v", err)
	}
	// A signature that does not verify is refused.
	bad := make([]byte, ed25519.SignatureSize)
	_, err = h.svc.Publish(context.Background(), Principal{Platform: true, Permissions: []string{ActionPublish}}, PublishInput{
		Component: ComponentDesktop, Version: "1.0.0", Channel: ChannelStable, ArtifactSHA256: sha, Signature: bad,
	})
	if !errors.Is(err, ErrBadSignature) {
		t.Fatalf("bad sig: %v", err)
	}
	// A valid release is published and served.
	created := h.publish(t, "1.0.0")
	if created.ID == "" {
		t.Fatalf("no id")
	}
	manifest, err := h.svc.Manifest(context.Background(), ComponentDesktop, ChannelStable, relTenant)
	if err != nil || manifest.Version != "1.0.0" {
		t.Fatalf("manifest: %+v %v", manifest, err)
	}
}

func TestKillStopsNewInstalls(t *testing.T) {
	h := newHarness(t)
	h.publish(t, "1.0.0")
	h.publish(t, "1.1.0")
	// Kill the newer release; manifest falls back to 1.0.0.
	releases, _ := h.store.List(context.Background(), ComponentDesktop, ChannelStable)
	var newer string
	for _, r := range releases {
		if r.Version == "1.1.0" {
			newer = r.ID
		}
	}
	if _, err := h.svc.Kill(context.Background(), Principal{Platform: true, Permissions: []string{ActionKill}}, newer); err != nil {
		t.Fatalf("kill: %v", err)
	}
	manifest, err := h.svc.Manifest(context.Background(), ComponentDesktop, ChannelStable, relTenant)
	if err != nil || manifest.Version != "1.0.0" {
		t.Fatalf("fallback: %+v %v", manifest, err)
	}
	// Kill the remaining release; no manifest is available.
	for _, r := range releases {
		if r.Version == "1.0.0" {
			_, _ = h.svc.Kill(context.Background(), Principal{Platform: true, Permissions: []string{ActionKill}}, r.ID)
		}
	}
	if _, err := h.svc.Manifest(context.Background(), ComponentDesktop, ChannelStable, relTenant); !errors.Is(err, ErrNoManifest) {
		t.Fatalf("after kill all: %v", err)
	}
}

func TestRolloutPercentHaltsTenant(t *testing.T) {
	h := newHarness(t)
	created := h.publish(t, "2.0.0")
	if err := h.svc.SetRollout(context.Background(), Principal{Platform: true, Permissions: []string{ActionRollout}}, created.ID, relTenant, 0); err != nil {
		t.Fatalf("rollout: %v", err)
	}
	if _, err := h.svc.Manifest(context.Background(), ComponentDesktop, ChannelStable, relTenant); !errors.Is(err, ErrNoManifest) {
		t.Fatalf("halted tenant still gets manifest: %v", err)
	}
	// A different tenant with no assignment still receives it.
	other := "22222222-2222-4222-8222-222222222222"
	manifest, err := h.svc.Manifest(context.Background(), ComponentDesktop, ChannelStable, other)
	if err != nil || manifest.Version != "2.0.0" {
		t.Fatalf("other tenant: %+v %v", manifest, err)
	}
}

func TestManifestRejectsUnknownComponent(t *testing.T) {
	h := newHarness(t)
	if _, err := h.svc.Manifest(context.Background(), Component("nope"), ChannelStable, relTenant); err == nil {
		t.Fatalf("expected error")
	}
}

// ------------------------------- HTTP -------------------------------

type headerAuth struct{}

func (headerAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "platform":
		return &httpx.Principal{Subject: "op", Permissions: []string{ActionPublish, ActionRead, ActionKill, ActionRollout}, Platform: true}, nil
	default:
		return nil, nil
	}
}

func newHTTP(t *testing.T) *httptest.Server {
	t.Helper()
	h := newHarness(t)
	srv, err := NewServer(h.svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	ts := httptest.NewServer(httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), headerAuth{}, 1<<20))
	t.Cleanup(ts.Close)
	return ts
}

func postJSON(t *testing.T, ts *httptest.Server, role, path string, body any) *http.Response {
	t.Helper()
	raw, _ := json.Marshal(body)
	req, _ := http.NewRequest(http.MethodPost, ts.URL+path, bytes.NewReader(raw))
	if role != "" {
		req.Header.Set("X-Test-Role", role)
	}
	resp, err := ts.Client().Do(req)
	if err != nil {
		t.Fatalf("request: %v", err)
	}
	return resp
}

func TestReleaseRoutes(t *testing.T) {
	ts := newHTTP(t)
	sha := make([]byte, 32)
	for i := range sha {
		sha[i] = byte(i + 1)
	}
	// Need a signature; mint one with the harness key. Re-derive by publishing via service is
	// not available here, so use the unsigned path expectation first.
	resp := postJSON(t, ts, "platform", "/v1/platform/releases", map[string]any{
		"component": "desktop", "version": "3.0.0", "channel": "stable",
		"artifactSha256": hex.EncodeToString(sha),
	})
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("unsigned publish: %d", resp.StatusCode)
	}

	// Anonymous is rejected.
	req, _ := http.NewRequest(http.MethodGet, ts.URL+"/v1/platform/releases?component=desktop&channel=stable", nil)
	resp, _ = ts.Client().Do(req)
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("anonymous list: %d", resp.StatusCode)
	}

	// Manifest with no published release is 404.
	resp, _ = ts.Client().Get(ts.URL + "/v1/releases/manifest?component=desktop&channel=stable")
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("empty manifest: %d", resp.StatusCode)
	}
}
