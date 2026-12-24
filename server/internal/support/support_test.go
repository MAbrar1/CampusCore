package support

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"campuscore/server/internal/audit"
	"campuscore/server/internal/httpx"
)

const (
	tenantA = "11111111-1111-4111-8111-111111111111"
	tenantB = "22222222-2222-4222-8222-222222222222"
	admin   = "admin-subject"
	agent   = "support-subject"
)

var testNow = time.Date(2026, 12, 11, 10, 0, 0, 0, time.UTC)

type memoryAudit struct {
	events []audit.Event
	fail   bool
}

func (m *memoryAudit) Append(_ context.Context, e audit.Event) (audit.Event, error) {
	if m.fail {
		return audit.Event{}, errors.New("audit down")
	}
	e.Seq = uint64(len(m.events) + 1)
	e.Hash = "hash"
	m.events = append(m.events, e)
	return e, nil
}

func (m *memoryAudit) List(context.Context, string) ([]audit.Event, error) {
	return append([]audit.Event(nil), m.events...), nil
}

type harness struct {
	svc   *Service
	store *MemoryStore
	audit *memoryAudit
	clock time.Time
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	store := NewMemoryStore()
	store.AddAdmin(tenantA, admin)
	store.AddOperator(agent)
	h := &harness{store: store, audit: &memoryAudit{}, clock: testNow}
	h.svc = &Service{
		Store: store, Audit: h.audit,
		Log: slog.New(slog.NewTextHandler(io.Discard, nil)),
		Now: func() time.Time { return h.clock },
	}
	return h
}

func (h *harness) admin() Principal {
	return Principal{Subject: admin, TenantID: tenantA, Permissions: []string{"*"}}
}

func (h *harness) grant(t *testing.T) Session {
	t.Helper()
	session, err := h.svc.Grant(context.Background(), h.admin(), GrantInput{
		TenantID: tenantA, OperatorSubject: agent,
		Scope: []string{"students.read", "tenant.read"}, Minutes: 60,
		Reason: "vendor fixing the report export",
	})
	if err != nil {
		t.Fatalf("grant: %v", err)
	}
	return session
}

func TestGrantRules(t *testing.T) {
	h := newHarness(t)
	base := GrantInput{TenantID: tenantA, OperatorSubject: agent,
		Scope: []string{"tenant.read"}, Minutes: 60, Reason: "legitimate vendor visit"}

	// A tenant principal with a wildcard that is not the tenant's Admin cannot grant.
	notAdmin := Principal{Subject: "someone-else", TenantID: tenantA, Permissions: []string{"*"}}
	if _, err := h.svc.Grant(context.Background(), notAdmin, base); !errors.Is(err, ErrNotTenantAdmin) {
		t.Fatalf("non-admin: %v", err)
	}

	// A platform operator cannot grant on the tenant's behalf.
	platform := Principal{Subject: agent, Permissions: []string{"*"}, Platform: true}
	if _, err := h.svc.Grant(context.Background(), platform, base); !errors.Is(err, ErrForbidden) {
		t.Fatalf("platform caller: %v", err)
	}

	for name, mutate := range map[string]func(*GrantInput){
		"unknown scope": func(in *GrantInput) { in.Scope = []string{"*"} },
		"no scope":      func(in *GrantInput) { in.Scope = nil },
		"too short":     func(in *GrantInput) { in.Minutes = 5 },
		"too long":      func(in *GrantInput) { in.Minutes = 9 * 60 },
		"short reason":  func(in *GrantInput) { in.Reason = "fix" },
	} {
		in := base
		mutate(&in)
		if _, err := h.svc.Grant(context.Background(), h.admin(), in); !errors.Is(err, ErrInvalid) {
			t.Fatalf("%s: %v", name, err)
		}
	}

	// A subject that is not an active support operator is refused by the store.
	unknown := base
	unknown.OperatorSubject = "ghost"
	if _, err := h.svc.Grant(context.Background(), h.admin(), unknown); !errors.Is(err, ErrUnknownOperator) {
		t.Fatalf("unknown operator: %v", err)
	}

	session := h.grant(t)
	if session.OperatorSubject != agent || session.GrantedBySubject != admin {
		t.Fatalf("session: %+v", session)
	}
	if !session.ExpiresAt.Equal(testNow.Add(60*time.Minute)) || !session.Active(testNow) {
		t.Fatalf("expiry: %+v", session)
	}
	if len(session.Scope) != 2 || session.Scope[0] != "students.read" || session.Scope[1] != "tenant.read" {
		t.Fatalf("scope: %v", session.Scope)
	}
	if len(h.audit.events) != 1 || h.audit.events[0].Action != auditGrant {
		t.Fatalf("audit: %+v", h.audit.events)
	}
}

func TestCheckRequiresAnActiveGrantAndLogsEveryAccess(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()

	if _, err := h.svc.Check(ctx, agent, tenantA, "tenant.read"); !errors.Is(err, ErrNoGrant) {
		t.Fatalf("no grant: %v", err)
	}
	// The denial itself is visible to the tenant.
	if got := h.audit.events[len(h.audit.events)-1].Action; got != auditDenied {
		t.Fatalf("denial not logged: %s", got)
	}

	h.grant(t)
	before := len(h.audit.events)
	if _, err := h.svc.Check(ctx, agent, tenantA, "students.read"); err != nil {
		t.Fatalf("allowed: %v", err)
	}
	if len(h.audit.events) != before+1 || h.audit.events[before].Action != auditAccess {
		t.Fatalf("access not logged: %+v", h.audit.events[before:])
	}

	if _, err := h.svc.Check(ctx, agent, tenantA, "finance.read"); !errors.Is(err, ErrOutOfScope) {
		t.Fatalf("out of scope: %v", err)
	}

	// A grant in another tenant is not a grant here.
	if _, err := h.svc.Check(ctx, agent, tenantB, "tenant.read"); !errors.Is(err, ErrNoGrant) {
		t.Fatalf("other tenant: %v", err)
	}

	// Expiry is enforced to the second, with no grace.
	h.clock = testNow.Add(60 * time.Minute)
	if _, err := h.svc.Check(ctx, agent, tenantA, "tenant.read"); !errors.Is(err, ErrNoGrant) {
		t.Fatalf("expired: %v", err)
	}

	// Revocation is immediate even inside the window.
	h.clock = testNow.Add(61 * time.Minute)
	session := h.grant(t)
	if _, err := h.svc.Revoke(ctx, h.admin(), tenantA, session.ID); err != nil {
		t.Fatalf("revoke: %v", err)
	}
	if _, err := h.svc.Check(ctx, agent, tenantA, "tenant.read"); !errors.Is(err, ErrNoGrant) {
		t.Fatalf("after revoke: %v", err)
	}
	// Revoking twice keeps the first timestamp.
	revoked, err := h.svc.Revoke(ctx, h.admin(), tenantA, session.ID)
	if err != nil || !revoked.RevokedAt.Equal(testNow.Add(61*time.Minute)) {
		t.Fatalf("second revoke: %+v %v", revoked, err)
	}
}

func TestAccessIsDeniedWhenItCannotBeLogged(t *testing.T) {
	h := newHarness(t)
	h.grant(t)
	h.audit.fail = true
	if _, err := h.svc.Check(context.Background(), agent, tenantA, "tenant.read"); !errors.Is(err, ErrAuditUnavailable) {
		t.Fatalf("audit down: %v", err)
	}
}

func TestTransparencyShowsOnlyThisTenant(t *testing.T) {
	h := newHarness(t)
	session := h.grant(t)
	if _, err := h.svc.Check(context.Background(), agent, tenantA, "tenant.read"); err != nil {
		t.Fatalf("check: %v", err)
	}
	if _, err := h.svc.Revoke(context.Background(), h.admin(), tenantA, session.ID); err != nil {
		t.Fatalf("revoke: %v", err)
	}

	reader := Principal{Subject: admin, TenantID: tenantA, Permissions: []string{"support.read"}}
	events, err := h.svc.Transparency(context.Background(), reader, tenantA)
	if err != nil {
		t.Fatalf("transparency: %v", err)
	}
	actions := map[string]bool{}
	for _, e := range events {
		actions[e.Action] = true
		if e.Tenant != tenantA {
			t.Fatalf("foreign event: %+v", e)
		}
	}
	if !actions[auditGrant] || !actions[auditAccess] || !actions[auditRevoke] {
		t.Fatalf("missing actions: %v", actions)
	}
	if _, err := h.svc.Transparency(context.Background(), reader, tenantB); !errors.Is(err, ErrForbidden) {
		t.Fatalf("other tenant read: %v", err)
	}

	sessions, err := h.svc.List(context.Background(), reader, tenantA)
	if err != nil || len(sessions) != 1 {
		t.Fatalf("list: %+v %v", sessions, err)
	}
}

// ------------------------------ HTTP ------------------------------

type headerAuth struct{}

func (headerAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "admin":
		return &httpx.Principal{Subject: admin, TenantID: tenantA, Permissions: []string{"*"}}, nil
	case "reader":
		return &httpx.Principal{Subject: "auditor", TenantID: tenantA, Permissions: []string{"support.read"}}, nil
	case "agent":
		return &httpx.Principal{Subject: agent, Platform: true, Roles: []string{"platform_support"},
			Permissions: []string{ActionAccess}}, nil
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

func post(t *testing.T, ts *httptest.Server, role, path string, body any) *http.Response {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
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

func get(t *testing.T, ts *httptest.Server, role, path string) *http.Response {
	t.Helper()
	req, _ := http.NewRequest(http.MethodGet, ts.URL+path, nil)
	req.Header.Set("X-Test-Role", role)
	resp, err := ts.Client().Do(req)
	if err != nil {
		t.Fatalf("request: %v", err)
	}
	return resp
}

func TestSupportRoutes(t *testing.T) {
	ts := newHTTP(t)

	if resp := post(t, ts, "", "/v1/support/sessions", map[string]any{}); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("anonymous: %d", resp.StatusCode)
	}
	grantBody := map[string]any{
		"tenantId": tenantA, "operatorSubject": agent,
		"scope": []string{"tenant.read"}, "minutes": 30, "reason": "vendor fixing the export",
	}
	if resp := post(t, ts, "reader", "/v1/support/sessions", grantBody); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("reader grant: %d", resp.StatusCode)
	}
	resp := post(t, ts, "admin", "/v1/support/sessions", grantBody)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("grant: %d", resp.StatusCode)
	}
	var grant struct {
		ID          string `json:"id"`
		ExpiresAt   string `json:"expiresAt"`
		Active      bool   `json:"active"`
		MinutesLeft int    `json:"minutesLeft"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&grant)
	if grant.ID == "" || !grant.Active || grant.MinutesLeft <= 0 {
		t.Fatalf("grant body: %+v", grant)
	}

	// No grant yet for this tenant in the access route's clock: create the check.
	resp = post(t, ts, "agent", "/v1/platform/support/access", map[string]any{
		"tenantId": tenantA, "action": "tenant.read",
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("access: %d", resp.StatusCode)
	}
	resp = post(t, ts, "agent", "/v1/platform/support/access", map[string]any{
		"tenantId": tenantA, "action": "finance.read",
	})
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("out of scope: %d", resp.StatusCode)
	}
	// A platform operator without a grant is denied even for a read scope.
	resp = post(t, ts, "agent", "/v1/platform/support/access", map[string]any{
		"tenantId": tenantB, "action": "tenant.read",
	})
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("no grant: %d", resp.StatusCode)
	}

	// The transparency log and the session list are readable by the Admin only.
	if resp := post(t, ts, "reader", "/v1/support/sessions", grantBody); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("reader must not grant")
	}
	// support.read is enough to see the log; granting and revoking are Admin-only.
	if resp := get(t, ts, "reader", "/v1/support/transparency?tenantId="+tenantA); resp.StatusCode != http.StatusOK {
		t.Fatalf("reader transparency: %d", resp.StatusCode)
	}
	resp = get(t, ts, "admin", "/v1/support/transparency?tenantId="+tenantA)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("transparency: %d", resp.StatusCode)
	}
	var log struct {
		Events    []map[string]any `json:"events"`
		Immutable bool             `json:"immutable"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&log)
	if !log.Immutable || len(log.Events) < 2 {
		t.Fatalf("transparency body: %+v", log)
	}
	resp = get(t, ts, "admin", "/v1/support/sessions")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("list sessions: %d", resp.StatusCode)
	}

	if resp := post(t, ts, "admin", "/v1/support/sessions/"+grant.ID+"/revoke", nil); resp.StatusCode != http.StatusOK {
		t.Fatalf("revoke: %d", resp.StatusCode)
	}
	resp = post(t, ts, "agent", "/v1/platform/support/access", map[string]any{
		"tenantId": tenantA, "action": "tenant.read",
	})
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("after revoke: %d", resp.StatusCode)
	}
}
