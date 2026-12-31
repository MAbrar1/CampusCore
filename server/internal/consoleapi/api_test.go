package consoleapi

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"campuscore/server/internal/audit"
	"campuscore/server/internal/branch"
	"campuscore/server/internal/crashreport"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/mail"
	"campuscore/server/internal/tenant"
)

const (
	testTenant   = "11111111-1111-1111-1111-111111111111"
	testPlatform = "22222222-2222-2222-2222-222222222222"
)

// roleAuth turns a test header into a verified principal, exercising the real chain.
type roleAuth struct{}

func (roleAuth) Authenticate(r *http.Request) (*httpx.Principal, error) {
	switch r.Header.Get("X-Test-Role") {
	case "platform":
		return &httpx.Principal{Subject: testPlatform, Platform: true, Roles: []string{"super_admin"}, Permissions: []string{"*"}}, nil
	case "platform-readonly":
		// A support operator can read the directory but not provision.
		return &httpx.Principal{
			Subject: "support-user", Platform: true, Roles: []string{"platform_support"},
			Permissions: []string{"platform.tenant.read", "platform.branch.read"},
		}, nil
	case "platform-crash-read":
		return &httpx.Principal{
			Subject: "crash-reader", Platform: true,
			Permissions: []string{"platform.crash_policy.read"},
		}, nil
	case "tenant":
		return &httpx.Principal{
			Subject: "tenant-admin-user", TenantID: testTenant, Admin: true,
			Roles: []string{"tenant_admin"}, Permissions: []string{"branch.request"},
		}, nil
	case "staff":
		return &httpx.Principal{Subject: "staff-user", TenantID: testTenant}, nil
	default:
		return nil, nil
	}
}

type memTenants struct {
	mu   sync.Mutex
	rows []tenant.Tenant
}

func (m *memTenants) List(_ context.Context) ([]tenant.Tenant, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]tenant.Tenant(nil), m.rows...), nil
}

func (m *memTenants) Get(_ context.Context, id string) (tenant.Tenant, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, t := range m.rows {
		if t.ID == id {
			return t, nil
		}
	}
	return tenant.Tenant{}, tenant.ErrNotFound
}

func (m *memTenants) Create(_ context.Context, t tenant.Tenant) (tenant.Tenant, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	t.ID = "44444444-4444-4444-4444-444444444444"
	t.Status = "provisioning"
	m.rows = append(m.rows, t)
	return t, nil
}

type captureMail struct {
	mu   sync.Mutex
	sent []mail.Message
	err  error
}

func (c *captureMail) Send(_ context.Context, m mail.Message) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.err != nil {
		return c.err
	}
	c.sent = append(c.sent, m)
	return nil
}

func (c *captureMail) messages() []mail.Message {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]mail.Message(nil), c.sent...)
}

type recordAuditor struct {
	mu     sync.Mutex
	events []audit.Event
}

func (a *recordAuditor) Append(_ context.Context, e audit.Event) (audit.Event, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.events = append(a.events, e)
	return e, nil
}

func (a *recordAuditor) actions() []string {
	a.mu.Lock()
	defer a.mu.Unlock()
	out := make([]string, 0, len(a.events))
	for _, e := range a.events {
		out = append(out, e.Action)
	}
	return out
}

type harness struct {
	handler http.Handler
	mail    *captureMail
	audit   *recordAuditor
	policy  *crashreport.MemoryPolicyStore
}

func newHarness(t *testing.T, branchLimit int) *harness {
	t.Helper()
	rec := &recordAuditor{}
	cm := &captureMail{}
	clock := time.Date(2026, 12, 11, 10, 0, 0, 0, time.UTC)

	tSvc := &tenant.Service{Store: &memTenants{}, Auditor: rec}
	iSvc := &tenant.InviteService{
		Invites: tenant.NewMemoryInviteStore(),
		Auditor: rec,
		Now:     func() time.Time { return clock },
	}
	bSvc := &branch.Service{
		Store:   branch.NewMemoryStore(),
		Quota:   branch.StaticQuota(branchLimit),
		Auditor: rec,
		Now:     func() time.Time { return clock },
	}

	policy := crashreport.NewMemoryPolicyStore()
	srv, err := New(Config{
		Tenants:       tSvc,
		Invites:       iSvc,
		Branches:      bSvc,
		CrashPolicies: policy,
		Auditor:       rec,
		Mail:          cm,
		AcceptURL:     "https://app.example.invalid/invites/accept",
		Now:           func() time.Time { return clock },
	})
	if err != nil {
		t.Fatalf("server: %v", err)
	}

	log := slog.New(slog.NewJSONHandler(io.Discard, nil))
	return &harness{
		handler: httpx.Chain(srv.Handler(), log, roleAuth{}, 1<<20),
		mail:    cm,
		audit:   rec,
		policy:  policy,
	}
}

func (h *harness) do(t *testing.T, role, method, path string, body any) *httptest.ResponseRecorder {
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
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	rr := httptest.NewRecorder()
	h.handler.ServeHTTP(rr, req)
	return rr
}

func decodeBody(t *testing.T, rr *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	out := map[string]any{}
	if err := json.Unmarshal(rr.Body.Bytes(), &out); err != nil {
		t.Fatalf("decode %q: %v", rr.Body.String(), err)
	}
	return out
}

func inviteTokenFromMail(t *testing.T, m mail.Message) string {
	t.Helper()
	const marker = "token="
	idx := strings.Index(m.Text, marker)
	if idx < 0 {
		t.Fatalf("invite mail has no token link: %s", m.Text)
	}
	rest := m.Text[idx+len(marker):]
	end := strings.IndexAny(rest, " \n\r\t<")
	if end >= 0 {
		rest = rest[:end]
	}
	if rest == "" {
		t.Fatal("empty invite token")
	}
	return rest
}

func TestAnonymousAndTenantAreRejectedOnPlatformRoutes(t *testing.T) {
	h := newHarness(t, 3)

	if rr := h.do(t, "", "GET", "/v1/platform/tenants", nil); rr.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous: got %d want 401", rr.Code)
	}
	if rr := h.do(t, "tenant", "GET", "/v1/platform/tenants", nil); rr.Code != http.StatusForbidden {
		t.Fatalf("tenant list: got %d want 403", rr.Code)
	}
	if rr := h.do(t, "tenant", "POST", "/v1/platform/tenants", map[string]any{"code": "tenant-made"}); rr.Code != http.StatusForbidden {
		t.Fatalf("tenant create: got %d want 403", rr.Code)
	}
	if rr := h.do(t, "tenant", "POST", "/v1/platform/tenants/"+testTenant+"/branches",
		map[string]any{"code": "main", "name": "Main Campus", "timezoneId": "Asia/Karachi"}); rr.Code != http.StatusForbidden {
		t.Fatalf("tenant provision: got %d want 403", rr.Code)
	}
	if got := h.audit.actions(); len(got) != 0 {
		t.Fatalf("denied calls must not be audited as changes: %v", got)
	}
}

// A verified platform role is not enough on its own: the permission for the route decides.
func TestPlatformRoleWithoutPermissionIsDenied(t *testing.T) {
	h := newHarness(t, 3)

	if rr := h.do(t, "platform-readonly", "GET", "/v1/platform/tenants", nil); rr.Code != http.StatusOK {
		t.Fatalf("read: got %d want 200 (%s)", rr.Code, rr.Body.String())
	}
	rr := h.do(t, "platform-readonly", "POST", "/v1/platform/tenants/"+testTenant+"/branches",
		map[string]any{"code": "main", "name": "Main Campus", "timezoneId": "Asia/Karachi"})
	if rr.Code != http.StatusForbidden {
		t.Fatalf("provision: got %d want 403 (%s)", rr.Code, rr.Body.String())
	}
	if code := decodeBody(t, rr)["code"]; code != "permission_missing" {
		t.Fatalf("code: %v", code)
	}
	if got := h.audit.actions(); len(got) != 0 {
		t.Fatalf("a denied call must not be audited as a change: %v", got)
	}
}

func TestCreateTenantAsPlatform(t *testing.T) {
	h := newHarness(t, 3)
	rr := h.do(t, "platform", "POST", "/v1/platform/tenants", map[string]any{"code": "campus-01"})
	if rr.Code != http.StatusCreated {
		t.Fatalf("got %d: %s", rr.Code, rr.Body.String())
	}
	body := decodeBody(t, rr)
	if body["code"] != "campus-01" || body["status"] != "provisioning" {
		t.Fatalf("body: %v", body)
	}
	if got := h.audit.actions(); len(got) != 1 || got[0] != "tenant.create" {
		t.Fatalf("audit: %v", got)
	}
}

func TestInviteTokenTravelsByMailOnly(t *testing.T) {
	h := newHarness(t, 3)

	rr := h.do(t, "platform", "POST", "/v1/platform/tenants/"+testTenant+"/invites",
		map[string]any{"email": "Admin@Example.Invalid"})
	if rr.Code != http.StatusCreated {
		t.Fatalf("got %d: %s", rr.Code, rr.Body.String())
	}

	msgs := h.mail.messages()
	if len(msgs) != 1 {
		t.Fatalf("mail: got %d messages", len(msgs))
	}
	if msgs[0].To != "admin@example.invalid" {
		t.Fatalf("recipient: %q", msgs[0].To)
	}
	token := inviteTokenFromMail(t, msgs[0])
	if strings.Contains(rr.Body.String(), token) {
		t.Fatal("the API response must not echo the invite token")
	}
	if strings.Contains(rr.Body.String(), "Admin@Example.Invalid") {
		t.Fatal("the API response must use the normalized address")
	}
}

func TestInviteAcceptIsSingleUse(t *testing.T) {
	h := newHarness(t, 3)
	if rr := h.do(t, "platform", "POST", "/v1/platform/tenants/"+testTenant+"/invites",
		map[string]any{"email": "admin@example.invalid"}); rr.Code != http.StatusCreated {
		t.Fatalf("invite: %d %s", rr.Code, rr.Body.String())
	}
	msgs := h.mail.messages()
	token := inviteTokenFromMail(t, msgs[0])

	if rr := h.do(t, "", "POST", "/v1/invites/accept", map[string]any{"token": token}); rr.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous accept: got %d want 401", rr.Code)
	}

	rr := h.do(t, "tenant", "POST", "/v1/invites/accept", map[string]any{"token": token})
	if rr.Code != http.StatusOK {
		t.Fatalf("accept: %d %s", rr.Code, rr.Body.String())
	}
	body := decodeBody(t, rr)
	if body["tenantId"] != testTenant || body["roleCode"] != "tenant_admin" {
		t.Fatalf("body: %v", body)
	}

	if rr := h.do(t, "staff", "POST", "/v1/invites/accept", map[string]any{"token": token}); rr.Code != http.StatusConflict {
		t.Fatalf("reuse: got %d want 409", rr.Code)
	}
}

func TestInviteDeliveryFailureIsReported(t *testing.T) {
	h := newHarness(t, 3)
	h.mail.err = fmt.Errorf("%w: provider down", mail.ErrDelivery)
	rr := h.do(t, "platform", "POST", "/v1/platform/tenants/"+testTenant+"/invites",
		map[string]any{"email": "admin@example.invalid"})
	if rr.Code != http.StatusBadGateway {
		t.Fatalf("got %d: %s", rr.Code, rr.Body.String())
	}
	if code, _ := decodeBody(t, rr)["code"].(string); code != "delivery_failed" {
		t.Fatalf("code: %q", code)
	}
}

func TestBranchLimitReturnsClearError(t *testing.T) {
	h := newHarness(t, 1)
	first := h.do(t, "platform", "POST", "/v1/platform/tenants/"+testTenant+"/branches",
		map[string]any{"code": "main", "name": "Main Campus", "timezoneId": "Asia/Karachi"})
	if first.Code != http.StatusCreated {
		t.Fatalf("first branch: %d %s", first.Code, first.Body.String())
	}
	rr := h.do(t, "platform", "POST", "/v1/platform/tenants/"+testTenant+"/branches",
		map[string]any{"code": "north", "name": "North Campus", "timezoneId": "Asia/Karachi"})
	if rr.Code != http.StatusConflict {
		t.Fatalf("over limit: got %d want 409", rr.Code)
	}
	body := decodeBody(t, rr)
	if body["code"] != "branch_limit" {
		t.Fatalf("code: %v", body["code"])
	}
	if !strings.Contains(body["detail"].(string), "1 active branch") {
		t.Fatalf("detail: %v", body["detail"])
	}
}

func TestBranchRequestApproveEndToEnd(t *testing.T) {
	h := newHarness(t, 2)

	// A staff member without the tenant permission cannot request.
	if rr := h.do(t, "staff", "POST", "/v1/branch-requests",
		map[string]any{"name": "North Campus", "timezoneId": "Asia/Karachi", "rationale": "Growth"}); rr.Code != http.StatusForbidden {
		t.Fatalf("staff request: got %d want 403", rr.Code)
	}

	rr := h.do(t, "tenant", "POST", "/v1/branch-requests",
		map[string]any{"name": "North Campus", "timezoneId": "Asia/Karachi", "rationale": "Enrolment growth"})
	if rr.Code != http.StatusCreated {
		t.Fatalf("request: %d %s", rr.Code, rr.Body.String())
	}
	requestID := decodeBody(t, rr)["id"].(string)

	list := h.do(t, "tenant", "GET", "/v1/branch-requests", nil)
	if list.Code != http.StatusOK || !strings.Contains(list.Body.String(), requestID) {
		t.Fatalf("tenant list: %d %s", list.Code, list.Body.String())
	}

	pending := h.do(t, "platform", "GET", "/v1/platform/branch-requests?state=pending", nil)
	if pending.Code != http.StatusOK {
		t.Fatalf("platform list: %d %s", pending.Code, pending.Body.String())
	}
	if !strings.Contains(pending.Body.String(), requestID) {
		t.Fatalf("pending list missing request: %s", pending.Body.String())
	}

	approved := h.do(t, "platform", "POST", "/v1/platform/branch-requests/"+requestID+"/approve",
		map[string]any{"reason": "approved by console"})
	if approved.Code != http.StatusOK {
		t.Fatalf("approve: %d %s", approved.Code, approved.Body.String())
	}
	if !strings.Contains(approved.Body.String(), "\"branch\"") {
		t.Fatalf("approval must return the created branch: %s", approved.Body.String())
	}

	branches := h.do(t, "platform", "GET", "/v1/platform/tenants/"+testTenant+"/branches", nil)
	if branches.Code != http.StatusOK || !strings.Contains(branches.Body.String(), "North Campus") {
		t.Fatalf("branches: %d %s", branches.Code, branches.Body.String())
	}

	// The same request cannot be decided twice.
	again := h.do(t, "platform", "POST", "/v1/platform/branch-requests/"+requestID+"/approve",
		map[string]any{"reason": "again"})
	if again.Code != http.StatusConflict {
		t.Fatalf("double approve: got %d want 409", again.Code)
	}
}

func TestCrashPolicyConsoleRoutes(t *testing.T) {
	h := newHarness(t, 3)
	created := h.do(t, "platform", "POST", "/v1/platform/tenants", map[string]any{"code": "policy-school"})
	if created.Code != http.StatusCreated {
		t.Fatalf("create tenant: %d %s", created.Code, created.Body.String())
	}
	tenantID, _ := decodeBody(t, created)["id"].(string)
	if tenantID == "" {
		t.Fatal("tenant id missing")
	}
	path := "/v1/platform/tenants/" + tenantID + "/crash-policy"

	get := h.do(t, "platform", "GET", path, nil)
	if get.Code != http.StatusOK || !strings.Contains(get.Body.String(), `"allowed":true`) ||
		!strings.Contains(get.Body.String(), `"tenantId":"`+tenantID+`"`) {
		t.Fatalf("default policy: %d %s", get.Code, get.Body.String())
	}

	put := h.do(t, "platform", "PUT", path, map[string]any{"allowed": false})
	if put.Code != http.StatusOK || !strings.Contains(put.Body.String(), `"allowed":false`) {
		t.Fatalf("disable policy: %d %s", put.Code, put.Body.String())
	}
	if allowed, err := h.policy.Allowed(context.Background(), tenantID); err != nil || allowed {
		t.Fatalf("stored policy = %v %v, want false", allowed, err)
	}
	get = h.do(t, "platform", "GET", path, nil)
	if get.Code != http.StatusOK || !strings.Contains(get.Body.String(), `"allowed":false`) {
		t.Fatalf("disabled policy read: %d %s", get.Code, get.Body.String())
	}
	put = h.do(t, "platform", "PUT", path, map[string]any{"allowed": true})
	if put.Code != http.StatusOK || !strings.Contains(put.Body.String(), `"allowed":true`) {
		t.Fatalf("allow policy: %d %s", put.Code, put.Body.String())
	}
	if !strings.Contains(strings.Join(h.audit.actions(), ","), "tenant.crash_policy.update") {
		t.Fatalf("audit actions = %v", h.audit.actions())
	}

	if rr := h.do(t, "tenant", "GET", path, nil); rr.Code != http.StatusForbidden {
		t.Fatalf("tenant read: %d", rr.Code)
	}
	if rr := h.do(t, "platform-readonly", "GET", path, nil); rr.Code != http.StatusForbidden {
		t.Fatalf("reader without permission: %d", rr.Code)
	}
	if rr := h.do(t, "platform-crash-read", "GET", path, nil); rr.Code != http.StatusOK {
		t.Fatalf("delegated reader: %d %s", rr.Code, rr.Body.String())
	}
	if rr := h.do(t, "platform-crash-read", "PUT", path, map[string]any{"allowed": false}); rr.Code != http.StatusForbidden {
		t.Fatalf("delegated reader write: %d", rr.Code)
	}
	if rr := h.do(t, "platform", "PUT", path, map[string]any{"allowed": "no"}); rr.Code != http.StatusBadRequest {
		t.Fatalf("bad allowed type: %d", rr.Code)
	}
	if rr := h.do(t, "platform", "PUT", path, map[string]any{}); rr.Code != http.StatusBadRequest {
		t.Fatalf("missing allowed: %d", rr.Code)
	}
	if rr := h.do(t, "platform", "PUT", path, map[string]any{"allowed": false, "extra": 1}); rr.Code != http.StatusBadRequest {
		t.Fatalf("unknown field: %d", rr.Code)
	}
	if rr := h.do(t, "platform", "GET", "/v1/platform/tenants/55555555-5555-4555-8555-555555555555/crash-policy", nil); rr.Code != http.StatusNotFound {
		t.Fatalf("unknown tenant: %d %s", rr.Code, rr.Body.String())
	}
}

func TestMalformedBodyAndUnknownFieldsRejected(t *testing.T) {
	h := newHarness(t, 3)

	req := httptest.NewRequest("POST", "/v1/platform/tenants/"+testTenant+"/invites",
		strings.NewReader("{not json"))
	req.Header.Set("X-Test-Role", "platform")
	rr := httptest.NewRecorder()
	h.handler.ServeHTTP(rr, req)
	if rr.Code != http.StatusBadRequest {
		t.Fatalf("malformed json: got %d want 400", rr.Code)
	}

	if rr := h.do(t, "platform", "POST", "/v1/platform/tenants/"+testTenant+"/invites",
		map[string]any{"email": "a@example.invalid", "role": "super_admin"}); rr.Code != http.StatusBadRequest {
		t.Fatalf("unknown field: got %d want 400", rr.Code)
	}
}
