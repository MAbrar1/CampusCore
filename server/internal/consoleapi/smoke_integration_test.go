//go:build integration

// The console smoke test drives the real handlers, real stores and the real database in
// the exact order the Super Admin app does, then asserts the JSON field names the Dart
// client parses. It is the contract check between console_api.dart and the server.
package consoleapi

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"campuscore/server/internal/audit"
	"campuscore/server/internal/branch"
	"campuscore/server/internal/crashreport"
	"campuscore/server/internal/entitlement"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/mail"
	"campuscore/server/internal/tenant"
	"campuscore/server/internal/testsupport"
	"campuscore/server/internal/trial"
)

type smokeMail struct {
	mu   sync.Mutex
	sent []mail.Message
}

func (c *smokeMail) Send(_ context.Context, m mail.Message) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.sent = append(c.sent, m)
	return nil
}

func (c *smokeMail) last(t *testing.T) mail.Message {
	t.Helper()
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.sent) == 0 {
		t.Fatal("no invitation mail was sent")
	}
	return c.sent[len(c.sent)-1]
}

type smokeAuth struct{ subject string }

func (a smokeAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "platform":
		return &httpx.Principal{Subject: a.subject, Platform: true,
			Roles: []string{"super_admin"}, Permissions: []string{"*"}}, nil
	case "tenant":
		return &httpx.Principal{
			Subject:     "88888888-8888-4888-8888-888888888888",
			TenantID:    r.Header.Get("X-Test-Tenant"),
			Permissions: []string{"branch.request"},
		}, nil
	default:
		return nil, nil
	}
}

type smoke struct {
	handler http.Handler
	mail    *smokeMail
	db      *sql.DB
}

func newSmoke(t *testing.T) *smoke {
	t.Helper()
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	t.Cleanup(func() { _ = db.Close() })

	operator := testsupport.SeedOperator(t, db)
	auditStore, err := audit.NewPostgres(url, "platform")
	if err != nil {
		t.Fatalf("audit: %v", err)
	}
	tenantStore, err := tenant.NewPostgres(url)
	if err != nil {
		t.Fatalf("tenant store: %v", err)
	}
	inviteStore, err := tenant.NewPostgresInviteStore(url)
	if err != nil {
		t.Fatalf("invite store: %v", err)
	}
	branchStore, err := branch.NewPostgresStore(url)
	if err != nil {
		t.Fatalf("branch store: %v", err)
	}
	trialStore, err := trial.NewPostgresStore(url)
	if err != nil {
		t.Fatalf("trial store: %v", err)
	}
	entStore, err := entitlement.NewPostgresStore(url)
	if err != nil {
		t.Fatalf("entitlement store: %v", err)
	}
	crashPolicyStore, err := crashreport.NewPostgresPolicyStore(url)
	if err != nil {
		t.Fatalf("crash policy store: %v", err)
	}
	t.Cleanup(func() {
		_ = crashPolicyStore.Close()
		_ = entStore.Close()
		_ = trialStore.Close()
		_ = branchStore.Close()
		_ = inviteStore.Close()
		_ = tenantStore.Close()
	})

	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	entSvc := &entitlement.Service{
		Store:  entStore,
		Signer: &entitlement.HMACSigner{Key: []byte("smoke-entitlement-signing-key-32")},
	}
	trialSvc, err := trial.NewService(trialStore, nil)
	if err != nil {
		t.Fatalf("trial: %v", err)
	}
	trialSvc.Entitlements = entSvc
	trialSvc.Logger = log

	mailer := &smokeMail{}
	api, err := New(Config{
		Tenants:       &tenant.Service{Store: tenantStore, Auditor: auditStore, Logger: log},
		Invites:       &tenant.InviteService{Invites: inviteStore, Auditor: auditStore, Logger: log},
		Branches:      &branch.Service{Store: branchStore, Quota: branchStore, Auditor: auditStore, Logger: log},
		CrashPolicies: crashPolicyStore,
		Auditor:       auditStore,
		Mail:          mailer,
		AcceptURL:     "https://console.example/accept",
		Logger:        log,
	})
	if err != nil {
		t.Fatalf("console api: %v", err)
	}
	trialSrv, err := trial.NewServer(trialSvc, log)
	if err != nil {
		t.Fatalf("trial server: %v", err)
	}
	entSrv, err := entitlement.NewServer(entSvc, log)
	if err != nil {
		t.Fatalf("entitlement server: %v", err)
	}

	mux := http.NewServeMux()
	mux.Handle("/v1/", api.Handler())
	trialSrv.Mount(mux)
	entSrv.Mount(mux)

	t.Cleanup(func() { _ = operator })
	return &smoke{
		handler: httpx.Chain(mux, log, smokeAuth{subject: operator}, 1<<20),
		mail:    mailer,
		db:      db,
	}
}

type request struct {
	role   string
	tenant string
	method string
	path   string
	body   any
}

func (s *smoke) do(t *testing.T, req request) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if req.body != nil {
		raw, err := json.Marshal(req.body)
		if err != nil {
			t.Fatalf("marshal: %v", err)
		}
		reader = bytes.NewReader(raw)
	}
	r := httptest.NewRequest(req.method, req.path, reader)
	if req.role != "" {
		r.Header.Set("X-Test-Role", req.role)
	}
	if req.tenant != "" {
		r.Header.Set("X-Test-Tenant", req.tenant)
	}
	rr := httptest.NewRecorder()
	s.handler.ServeHTTP(rr, r)
	return rr
}

func object(t *testing.T, rr *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var out map[string]any
	if err := json.Unmarshal(rr.Body.Bytes(), &out); err != nil {
		t.Fatalf("decode %q: %v", rr.Body.String(), err)
	}
	return out
}

func requireKeys(t *testing.T, label string, obj map[string]any, keys ...string) {
	t.Helper()
	for _, key := range keys {
		if _, ok := obj[key]; !ok {
			t.Fatalf("%s: missing %q in %v", label, key, obj)
		}
	}
}

func TestConsoleSmokeAgainstRealAPI(t *testing.T) {
	s := newSmoke(t)

	// 1. The directory is empty and the shape matches console_api.dart.
	rr := s.do(t, request{role: "platform", method: "GET", path: "/v1/platform/tenants"})
	if rr.Code != http.StatusOK {
		t.Fatalf("list tenants: %d %s", rr.Code, rr.Body.String())
	}
	requireKeys(t, "tenant list", object(t, rr), "tenants")

	// 2. Create the tenant.
	rr = s.do(t, request{role: "platform", method: "POST", path: "/v1/platform/tenants",
		body: map[string]any{"code": "smoke-" + testsupport.UUID()[:8]}})
	if rr.Code != http.StatusCreated {
		t.Fatalf("create tenant: %d %s", rr.Code, rr.Body.String())
	}
	created := object(t, rr)
	requireKeys(t, "tenant", created, "id", "code", "status", "createdAt")
	tenantID, _ := created["id"].(string)
	if tenantID == "" {
		t.Fatal("tenant id missing")
	}

	// 2b. Crash reporting policy is per tenant and changed by the console.
	rr = s.do(t, request{role: "platform", method: "GET",
		path: "/v1/platform/tenants/" + tenantID + "/crash-policy"})
	if rr.Code != http.StatusOK || !strings.Contains(rr.Body.String(), `"allowed":true`) {
		t.Fatalf("default crash policy: %d %s", rr.Code, rr.Body.String())
	}
	rr = s.do(t, request{role: "platform", method: "PUT",
		path: "/v1/platform/tenants/" + tenantID + "/crash-policy",
		body: map[string]any{"allowed": false}})
	if rr.Code != http.StatusOK || !strings.Contains(rr.Body.String(), `"allowed":false`) {
		t.Fatalf("disable crash policy: %d %s", rr.Code, rr.Body.String())
	}
	var storedAllowed bool
	if err := s.db.QueryRow(`SELECT allowed FROM platform.crash_report_policies WHERE tenant_id = $1::uuid`, tenantID).Scan(&storedAllowed); err != nil || storedAllowed {
		t.Fatalf("stored crash policy = %v %v, want false", storedAllowed, err)
	}
	rr = s.do(t, request{role: "platform", method: "PUT",
		path: "/v1/platform/tenants/" + tenantID + "/crash-policy",
		body: map[string]any{"allowed": true}})
	if rr.Code != http.StatusOK || !strings.Contains(rr.Body.String(), `"allowed":true`) {
		t.Fatalf("restore crash policy: %d %s", rr.Code, rr.Body.String())
	}
	rr = s.do(t, request{role: "tenant", tenant: tenantID, method: "GET",
		path: "/v1/platform/tenants/" + tenantID + "/crash-policy"})
	if rr.Code != http.StatusForbidden {
		t.Fatalf("tenant crash policy read: %d %s", rr.Code, rr.Body.String())
	}

	// 3. Invite the Tenant Admin; the token only travels in the mail.
	rr = s.do(t, request{role: "platform", method: "POST",
		path: "/v1/platform/tenants/" + tenantID + "/invites",
		body: map[string]any{"email": "Admin@Example.Invalid"}})
	if rr.Code != http.StatusCreated {
		t.Fatalf("invite: %d %s", rr.Code, rr.Body.String())
	}
	invite := object(t, rr)
	requireKeys(t, "invite", invite, "id", "tenantId", "email", "roleCode", "status", "createdAt", "expiresAt")
	if invite["email"] != "admin@example.invalid" {
		t.Fatalf("invite email not normalized: %v", invite["email"])
	}
	token := inviteToken(t, s.mail.last(t))
	if strings.Contains(rr.Body.String(), token) {
		t.Fatal("the invite token must not be in the API response")
	}

	// 4. Redeem it as the invited subject.
	rr = s.do(t, request{role: "tenant", method: "POST", path: "/v1/invites/accept",
		body: map[string]any{"token": token}})
	if rr.Code != http.StatusOK {
		t.Fatalf("accept: %d %s", rr.Code, rr.Body.String())
	}
	requireKeys(t, "accept", object(t, rr), "tenantId", "roleCode", "acceptedAt")

	// 5. List invites as the console does.
	rr = s.do(t, request{role: "platform", method: "GET",
		path: "/v1/platform/tenants/" + tenantID + "/invites"})
	if rr.Code != http.StatusOK || !strings.Contains(rr.Body.String(), `"accepted"`) {
		t.Fatalf("list invites: %d %s", rr.Code, rr.Body.String())
	}

	// 6. Provision a branch, then read the list shape.
	rr = s.do(t, request{role: "platform", method: "POST",
		path: "/v1/platform/tenants/" + tenantID + "/branches",
		body: map[string]any{"code": "main", "name": "Main Campus", "timezoneId": "Asia/Karachi"}})
	if rr.Code != http.StatusCreated {
		t.Fatalf("branch: %d %s", rr.Code, rr.Body.String())
	}
	requireKeys(t, "branch", object(t, rr), "id", "tenantId", "code", "name", "timezoneId", "status", "createdAt")

	// 7. Publish the plan before approving: the branch quota reads its limit rows, so a
	//    second branch is only allowed once the plan grants it.
	plan := map[string]any{
		"planCode": "standard",
		"limits":   map[string]any{"students": 300, "branches": 3, "desktops": 4, "mobiles": 6, "storage_gb": 10},
		"features": map[string]any{"watermark": true},
	}
	rr = s.do(t, request{role: "platform", method: "PUT",
		path: "/v1/platform/tenants/" + tenantID + "/entitlements", body: plan})
	if rr.Code != http.StatusCreated {
		t.Fatalf("publish plan: %d %s", rr.Code, rr.Body.String())
	}
	requireKeys(t, "snapshot", object(t, rr), "tenantId", "version", "planCode", "limits", "policyHash", "keyId")

	// 8. A tenant request still needs the permission, and the platform decides it.
	rr = s.do(t, request{role: "tenant", tenant: tenantID, method: "POST", path: "/v1/branch-requests",
		body: map[string]any{"name": "North Campus", "timezoneId": "Asia/Karachi", "rationale": "Growth"}})
	if rr.Code != http.StatusCreated {
		t.Fatalf("branch request: %d %s", rr.Code, rr.Body.String())
	}
	requestID, _ := object(t, rr)["id"].(string)

	rr = s.do(t, request{role: "platform", method: "GET", path: "/v1/platform/branch-requests?state=pending"})
	if rr.Code != http.StatusOK {
		t.Fatalf("list requests: %d %s", rr.Code, rr.Body.String())
	}
	var pending struct {
		Requests []map[string]any `json:"requests"`
	}
	_ = json.Unmarshal(rr.Body.Bytes(), &pending)
	if len(pending.Requests) != 1 {
		t.Fatalf("pending: %d", len(pending.Requests))
	}
	requireKeys(t, "request", pending.Requests[0], "id", "tenantId", "requestedBy", "name",
		"timezoneId", "rationale", "state", "requestedAt")

	rr = s.do(t, request{role: "platform", method: "POST",
		path: "/v1/platform/branch-requests/" + requestID + "/approve",
		body: map[string]any{"reason": "approved in smoke"}})
	if rr.Code != http.StatusOK || !strings.Contains(rr.Body.String(), `"branch"`) {
		t.Fatalf("approve: %d %s", rr.Code, rr.Body.String())
	}

	// 9. Start the trial; the trial start publishes its own snapshot, which is how the
	//    console sees a trial's limits.
	rr = s.do(t, request{role: "platform", method: "PATCH",
		path: "/v1/platform/tenants/" + tenantID + "/trial",
		body: map[string]any{
			"action": "start", "reason": "console smoke trial",
			"idempotencyKey": "smoke-start-key-0000001", "days": 14,
		}})
	if rr.Code != http.StatusOK {
		t.Fatalf("start trial: %d %s", rr.Code, rr.Body.String())
	}
	trialBody := object(t, rr)
	requireKeys(t, "trial", trialBody, "state", "endsAt", "graceDays", "version",
		"mode", "daysLeft", "actions")
	if trialBody["state"] != "active" || trialBody["version"].(float64) != 1 {
		t.Fatalf("trial: %v", trialBody)
	}
	events, _ := trialBody["events"].([]any)
	if len(events) != 1 {
		t.Fatalf("trial events: %v", events)
	}

	rr = s.do(t, request{role: "platform", method: "GET",
		path: "/v1/platform/tenants/" + tenantID + "/entitlements"})
	if rr.Code != http.StatusOK {
		t.Fatalf("read snapshot: %d %s", rr.Code, rr.Body.String())
	}
	snap := object(t, rr)
	if snap["version"].(float64) != 2 || snap["planCode"] != "trial" || snap["source"] != "trial_policy" {
		t.Fatalf("trial did not publish its snapshot: %v", snap)
	}
	limits, _ := snap["limits"].(map[string]any)
	if limits["branches"].(float64) != 1 {
		t.Fatalf("trial limits: %v", limits)
	}

	// 10. Replaying the same key returns the original result.
	rr = s.do(t, request{role: "platform", method: "PATCH",
		path: "/v1/platform/tenants/" + tenantID + "/trial",
		body: map[string]any{
			"action": "start", "reason": "console smoke trial",
			"idempotencyKey": "smoke-start-key-0000001", "days": 14,
		}})
	if rr.Code != http.StatusOK || rr.Header().Get("Idempotent-Replayed") != "true" {
		t.Fatalf("replay: %d %v %s", rr.Code, rr.Header(), rr.Body.String())
	}

	// 11. Every console write landed in the audit chain against the real operator row.
	var audited int
	if err := s.db.QueryRow(`SELECT count(*) FROM platform.audit_events
		WHERE action IN ('tenant.create', 'invite.create', 'branch.create')`).Scan(&audited); err != nil {
		t.Fatalf("audit query: %v", err)
	}
	if audited < 3 {
		t.Fatalf("audit events: %d", audited)
	}
	var unattributed int
	if err := s.db.QueryRow(`SELECT count(*) FROM platform.audit_events
		WHERE action = 'tenant.create' AND actor_platform_user_id IS NULL`).Scan(&unattributed); err != nil {
		t.Fatalf("audit actor query: %v", err)
	}
	if unattributed != 0 {
		t.Fatalf("tenant.create without an operator actor: %d", unattributed)
	}

	// 12. A permission-less caller is denied, and nothing is written.
	rr = s.do(t, request{role: "tenant", tenant: tenantID, method: "GET",
		path: "/v1/platform/tenants/" + tenantID + "/trial"})
	if rr.Code != http.StatusForbidden {
		t.Fatalf("tenant trial read: %d %s", rr.Code, rr.Body.String())
	}
}

func inviteToken(t *testing.T, m mail.Message) string {
	t.Helper()
	const marker = "token="
	idx := strings.Index(m.Text, marker)
	if idx < 0 {
		t.Fatalf("invite mail has no token: %s", m.Text)
	}
	rest := m.Text[idx+len(marker):]
	if end := strings.IndexAny(rest, " \n\r\t<"); end >= 0 {
		rest = rest[:end]
	}
	if rest == "" {
		t.Fatal("empty invite token")
	}
	return rest
}
