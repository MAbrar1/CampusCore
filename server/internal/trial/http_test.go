package trial

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	httpTenant = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
	httpAdmin  = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
)

type headerAuth struct{}

func (headerAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "platform":
		return &httpx.Principal{Subject: httpAdmin, Platform: true,
			Roles: []string{"super_admin"}, Permissions: []string{"*"}}, nil
	case "viewer":
		return &httpx.Principal{Subject: "support", Platform: true,
			Roles: []string{"platform_support"}, Permissions: []string{ActionRead}}, nil
	case "tenant":
		return &httpx.Principal{Subject: "tenant-admin", TenantID: httpTenant,
			Permissions: []string{"branch.request"}}, nil
	default:
		return nil, nil
	}
}

func httpHarness(t *testing.T) (http.Handler, *Service, *fixedClock) {
	t.Helper()
	store := NewMemoryStore()
	store.AllowActor(httpAdmin)
	clock := &fixedClock{at: time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)}
	svc, err := NewService(store, clock)
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	srv, err := NewServer(svc, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	chain := httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), headerAuth{}, 1<<20)
	return chain, svc, clock
}

func call(t *testing.T, h http.Handler, role, method, path string, body any) *httptest.ResponseRecorder {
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

func TestTrialRouteRequiresAuthenticationAndPermission(t *testing.T) {
	h, _, _ := httpHarness(t)
	path := "/v1/platform/tenants/" + httpTenant + "/trial"

	if rr := call(t, h, "", "GET", path, nil); rr.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous: %d", rr.Code)
	}
	rr := call(t, h, "tenant", "GET", path, nil)
	if rr.Code != http.StatusForbidden {
		t.Fatalf("tenant: %d %s", rr.Code, rr.Body.String())
	}
	var problem map[string]any
	_ = json.Unmarshal(rr.Body.Bytes(), &problem)
	if problem["code"] != "platform_permission_denied" {
		t.Fatalf("code: %v", problem["code"])
	}

	// A read-only platform operator may read but not change.
	if rr := call(t, h, "viewer", "GET", path, nil); rr.Code != http.StatusNotFound {
		t.Fatalf("viewer read: %d %s", rr.Code, rr.Body.String())
	}
	if rr := call(t, h, "viewer", "PATCH", path, map[string]any{
		"action": "start", "reason": "grant", "idempotencyKey": "viewer-key-0000000001", "days": 14,
	}); rr.Code != http.StatusForbidden {
		t.Fatalf("viewer write: %d %s", rr.Code, rr.Body.String())
	}
}

func TestTenantTrialStateRoute(t *testing.T) {
	h, _, _ := httpHarness(t)

	if rr := call(t, h, "", "GET", "/v1/trial/state", nil); rr.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous: %d", rr.Code)
	}
	if rr := call(t, h, "platform", "GET", "/v1/trial/state", nil); rr.Code != http.StatusForbidden {
		t.Fatalf("platform token on tenant route: %d %s", rr.Code, rr.Body.String())
	}
	if rr := call(t, h, "tenant", "GET", "/v1/trial/state", nil); rr.Code != http.StatusNotFound {
		t.Fatalf("no trial yet: %d %s", rr.Code, rr.Body.String())
	}

	start := call(t, h, "platform", "PATCH", "/v1/platform/tenants/"+httpTenant+"/trial", map[string]any{
		"action": "start", "reason": "tenant about test",
		"idempotencyKey": "tenant-state-start-key-01", "days": 14,
	})
	if start.Code != http.StatusOK {
		t.Fatalf("start: %d %s", start.Code, start.Body.String())
	}

	rr := call(t, h, "tenant", "GET", "/v1/trial/state", nil)
	if rr.Code != http.StatusOK {
		t.Fatalf("tenant state: %d %s", rr.Code, rr.Body.String())
	}
	var view map[string]any
	if err := json.Unmarshal(rr.Body.Bytes(), &view); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if view["state"] != "active" || view["mode"] != "read_write" {
		t.Fatalf("state view: %v", view)
	}
	for _, key := range []string{"state", "mode", "endsAt", "graceDays", "daysLeft", "version"} {
		if _, ok := view[key]; !ok {
			t.Fatalf("missing %q in %v", key, view)
		}
	}
	if _, leaked := view["events"]; leaked {
		t.Fatalf("tenant view must not carry the platform audit events: %v", view)
	}
}

func TestTrialRouteStartConflictAndReplay(t *testing.T) {
	h, _, _ := httpHarness(t)
	path := "/v1/platform/tenants/" + httpTenant + "/trial"
	body := map[string]any{
		"action": "start", "reason": "partner trial",
		"idempotencyKey": "route-start-key-00000001", "days": 14,
	}

	rr := call(t, h, "platform", "PATCH", path, body)
	if rr.Code != http.StatusOK {
		t.Fatalf("start: %d %s", rr.Code, rr.Body.String())
	}
	var sum Summary
	if err := json.Unmarshal(rr.Body.Bytes(), &sum); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if sum.State != Active || sum.Version != 1 || sum.TenantID != httpTenant {
		t.Fatalf("started: %+v", sum)
	}

	// The summary satisfies the OpenAPI required fields.
	var raw map[string]any
	_ = json.Unmarshal(rr.Body.Bytes(), &raw)
	for _, key := range []string{"state", "endsAt", "graceDays", "version"} {
		if _, ok := raw[key]; !ok {
			t.Fatalf("missing %q in %v", key, raw)
		}
	}

	// The same key returns the original outcome with the replay marker.
	again := call(t, h, "platform", "PATCH", path, body)
	if again.Code != http.StatusOK {
		t.Fatalf("replay: %d %s", again.Code, again.Body.String())
	}
	if again.Header().Get("Idempotent-Replayed") != "true" {
		t.Fatal("replay header missing")
	}
	var replayed Summary
	_ = json.Unmarshal(again.Body.Bytes(), &replayed)
	if replayed.Version != 1 || !replayed.EndsAt.Equal(sum.EndsAt) {
		t.Fatalf("replay changed the outcome: %+v", replayed)
	}

	// An invalid transition is 409, not a crash or a silent success.
	bad := call(t, h, "platform", "PATCH", path, map[string]any{
		"action": "resume", "reason": "nothing to resume",
		"idempotencyKey": "route-resume-key-0000002",
	})
	if bad.Code != http.StatusConflict {
		t.Fatalf("resume: %d %s", bad.Code, bad.Body.String())
	}
	var problem map[string]any
	_ = json.Unmarshal(bad.Body.Bytes(), &problem)
	if problem["code"] != "invalid_transition" {
		t.Fatalf("code: %v", problem["code"])
	}

	// The audit trail is visible to the reader and carries actor, reason and states.
	get := call(t, h, "platform", "GET", path, nil)
	if get.Code != http.StatusOK {
		t.Fatalf("get: %d %s", get.Code, get.Body.String())
	}
	var read Summary
	_ = json.Unmarshal(get.Body.Bytes(), &read)
	if len(read.Events) != 1 || read.Events[0].Actor != httpAdmin || read.Events[0].Reason != "partner trial" {
		t.Fatalf("events: %+v", read.Events)
	}
	if read.Events[0].From != Invited || read.Events[0].To != Active {
		t.Fatalf("event states: %+v", read.Events[0])
	}
}

func TestTrialRouteValidation(t *testing.T) {
	h, _, _ := httpHarness(t)
	path := "/v1/platform/tenants/" + httpTenant + "/trial"

	cases := []struct {
		name string
		body map[string]any
		want int
	}{
		{"short key", map[string]any{"action": "start", "reason": "grant", "idempotencyKey": "tiny", "days": 14}, http.StatusBadRequest},
		{"short reason", map[string]any{"action": "start", "reason": "x", "idempotencyKey": "validation-key-0000001", "days": 14}, http.StatusBadRequest},
		{"unknown action", map[string]any{"action": "explode", "reason": "nope", "idempotencyKey": "validation-key-0000002"}, http.StatusBadRequest},
		{"unknown field", map[string]any{"action": "start", "reason": "grant", "idempotencyKey": "validation-key-0000003", "days": 14, "force": true}, http.StatusBadRequest},
		{"days out of policy", map[string]any{"action": "start", "reason": "grant", "idempotencyKey": "validation-key-0000004", "days": 40}, http.StatusBadRequest},
		{"export missing", map[string]any{"action": "schedule_purge", "reason": "done", "idempotencyKey": "validation-key-0000005"}, http.StatusConflict},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if rr := call(t, h, "platform", "PATCH", path, tc.body); rr.Code != tc.want {
				t.Fatalf("got %d want %d: %s", rr.Code, tc.want, rr.Body.String())
			}
		})
	}
}
