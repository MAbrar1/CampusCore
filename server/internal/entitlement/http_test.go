package entitlement

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const httpTenant = "88888888-8888-4888-8888-888888888888"

type headerAuth struct{}

func (headerAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "platform":
		return &httpx.Principal{Subject: "operator", Platform: true,
			Roles: []string{"super_admin"}, Permissions: []string{"*"}}, nil
	case "billing":
		return &httpx.Principal{Subject: "billing", Platform: true,
			Roles:       []string{"platform_billing"},
			Permissions: []string{ActionRead, ActionSimulate, ActionPublish}}, nil
	case "viewer":
		return &httpx.Principal{Subject: "auditor", Platform: true,
			Roles: []string{"platform_auditor"}, Permissions: []string{ActionRead}}, nil
	case "tenant":
		return &httpx.Principal{Subject: "tenant-admin", TenantID: httpTenant,
			Permissions: []string{"branch.request"}}, nil
	default:
		return nil, nil
	}
}

func harness(t *testing.T, withSigner bool) (http.Handler, *MemoryStore) {
	t.Helper()
	store := NewMemoryStore()
	svc := &Service{Store: store, Now: func() time.Time {
		return time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)
	}}
	if withSigner {
		svc.Signer = &HMACSigner{Key: []byte(strings.Repeat("s", 32))}
	}
	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), headerAuth{}, 1<<20), store
}

func do(t *testing.T, h http.Handler, role, method, path string, body any) *httptest.ResponseRecorder {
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
	h.ServeHTTP(rr, req)
	return rr
}

func planJSON(students int) map[string]any {
	return map[string]any{
		"planCode": "trial",
		"limits": map[string]any{
			"students": students, "branches": 1, "desktops": 2, "mobiles": 3, "storage_gb": 2,
		},
		"features":    map[string]any{"watermark": true},
		"permissions": []string{"branch.request"},
	}
}

func TestEntitlementRoutesRequirePlatformPermission(t *testing.T) {
	h, _ := harness(t, true)
	path := "/v1/platform/tenants/" + httpTenant + "/entitlements"

	if rr := do(t, h, "", "GET", path, nil); rr.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous: %d", rr.Code)
	}
	if rr := do(t, h, "tenant", "GET", path, nil); rr.Code != http.StatusForbidden {
		t.Fatalf("tenant: %d %s", rr.Code, rr.Body.String())
	}
	if rr := do(t, h, "viewer", "PUT", path, planJSON(150)); rr.Code != http.StatusForbidden {
		t.Fatalf("viewer publish: %d %s", rr.Code, rr.Body.String())
	}
}

func TestPublishAndSimulateOverHTTP(t *testing.T) {
	h, store := harness(t, true)
	path := "/v1/platform/tenants/" + httpTenant + "/entitlements"

	if rr := do(t, h, "platform", "GET", path, nil); rr.Code != http.StatusNotFound {
		t.Fatalf("before publish: %d %s", rr.Code, rr.Body.String())
	}

	rr := do(t, h, "billing", "PUT", path, planJSON(150))
	if rr.Code != http.StatusCreated {
		t.Fatalf("publish: %d %s", rr.Code, rr.Body.String())
	}
	var snap Snapshot
	if err := json.Unmarshal(rr.Body.Bytes(), &snap); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if snap.Version != 1 || snap.Hash == "" || snap.KeyID == "" || snap.Limits.Students != 150 {
		t.Fatalf("snapshot: %+v", snap)
	}

	sim := do(t, h, "billing", "POST", path+"/simulate", planJSON(400))
	if sim.Code != http.StatusOK {
		t.Fatalf("simulate: %d %s", sim.Code, sim.Body.String())
	}
	var simulation Simulation
	_ = json.Unmarshal(sim.Body.Bytes(), &simulation)
	if simulation.Proposed.Limits.Students != 400 || simulation.HashFrom != snap.Hash {
		t.Fatalf("simulation: %+v", simulation)
	}
	if got := len(store.History(httpTenant)); got != 1 {
		t.Fatalf("simulation wrote a snapshot: %d", got)
	}

	get := do(t, h, "viewer", "GET", path, nil)
	if get.Code != http.StatusOK {
		t.Fatalf("get: %d %s", get.Code, get.Body.String())
	}
	var read Snapshot
	_ = json.Unmarshal(get.Body.Bytes(), &read)
	if read.Limits.Students != 150 || read.Version != 1 {
		t.Fatalf("simulation changed the live snapshot: %+v", read)
	}

	// Strict body: an unknown field is rejected rather than ignored.
	if rr := do(t, h, "billing", "PUT", path, map[string]any{
		"planCode": "trial", "limits": map[string]any{}, "unlimited": true,
	}); rr.Code != http.StatusBadRequest {
		t.Fatalf("unknown field: %d %s", rr.Code, rr.Body.String())
	}
	// Negative limits never become a plan.
	if rr := do(t, h, "billing", "PUT", path, planJSON(-5)); rr.Code != http.StatusBadRequest {
		t.Fatalf("negative: %d %s", rr.Code, rr.Body.String())
	}
}

func TestPublishWithoutSigningKeyIsUnavailable(t *testing.T) {
	h, _ := harness(t, false)
	path := "/v1/platform/tenants/" + httpTenant + "/entitlements"

	rr := do(t, h, "platform", "PUT", path, planJSON(150))
	if rr.Code != http.StatusServiceUnavailable {
		t.Fatalf("publish without signer: %d %s", rr.Code, rr.Body.String())
	}
	var problem map[string]any
	_ = json.Unmarshal(rr.Body.Bytes(), &problem)
	if problem["code"] != "signing_not_configured" {
		t.Fatalf("code: %v", problem["code"])
	}

	// Simulation still works: it saves nothing, so it needs no signature.
	if rr := do(t, h, "platform", "POST", path+"/simulate", planJSON(150)); rr.Code != http.StatusOK {
		t.Fatalf("simulate: %d %s", rr.Code, rr.Body.String())
	}
}
