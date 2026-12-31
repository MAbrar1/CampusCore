// Package consoleapi exposes the Super Admin console routes: tenant directory, Tenant
// Admin invitations and branch provisioning. Every handler re-derives the principal from
// the middleware context and checks platform scope before touching data; hiding a button
// is never authorization.
package consoleapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"time"

	"campuscore/server/internal/audit"
	"campuscore/server/internal/branch"
	"campuscore/server/internal/crashreport"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/mail"
	"campuscore/server/internal/policy"
	"campuscore/server/internal/tenant"
)

const (
	maxBodyBytes = 64 << 10
	defaultTTL   = 72 * time.Hour
)

// Auditor records console policy changes (optional).
type Auditor interface {
	Append(ctx context.Context, e audit.Event) (audit.Event, error)
}

// Config wires the services and delivery used by the routes.
type Config struct {
	Tenants       *tenant.Service
	Invites       *tenant.InviteService
	Branches      *branch.Service
	CrashPolicies crashreport.PolicyStore
	Auditor       Auditor
	Mail          mail.Sender
	AcceptURL     string
	InviteTTL     time.Duration
	Logger        *slog.Logger
	Now           func() time.Time
}

// Server holds the route table.
type Server struct {
	cfg Config
}

func New(cfg Config) (*Server, error) {
	if cfg.Tenants == nil || cfg.Invites == nil || cfg.Branches == nil || cfg.CrashPolicies == nil {
		return nil, fmt.Errorf("consoleapi: tenant, invite, branch and crash policy services are required")
	}
	if cfg.Mail == nil {
		return nil, fmt.Errorf("consoleapi: a mail sender is required")
	}
	if strings.TrimSpace(cfg.AcceptURL) == "" {
		return nil, fmt.Errorf("consoleapi: accept URL is required")
	}
	if cfg.Logger == nil {
		cfg.Logger = slog.Default()
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.InviteTTL <= 0 {
		cfg.InviteTTL = defaultTTL
	}
	return &Server{cfg: cfg}, nil
}

func (s *Server) now() time.Time { return s.cfg.Now().UTC() }

// Handler returns the route table. Mount it under /v1 on the API mux.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /v1/platform/tenants", s.listTenants)
	mux.HandleFunc("POST /v1/platform/tenants", s.createTenant)
	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}", s.getTenant)
	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}/crash-policy", s.getCrashPolicy)
	mux.HandleFunc("PUT /v1/platform/tenants/{tenantId}/crash-policy", s.setCrashPolicy)

	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}/invites", s.listInvites)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/invites", s.createInvite)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/invites/{inviteId}/resend", s.resendInvite)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/invites/{inviteId}/revoke", s.revokeInvite)
	mux.HandleFunc("POST /v1/invites/accept", s.acceptInvite)

	mux.HandleFunc("GET /v1/platform/tenants/{tenantId}/branches", s.listBranches)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/branches", s.createBranch)
	mux.HandleFunc("POST /v1/platform/tenants/{tenantId}/branches/{branchId}/retire", s.retireBranch)
	mux.HandleFunc("GET /v1/platform/branch-requests", s.listPlatformRequests)
	mux.HandleFunc("POST /v1/platform/branch-requests/{requestId}/approve", s.approveRequest)
	mux.HandleFunc("POST /v1/platform/branch-requests/{requestId}/reject", s.rejectRequest)
	mux.HandleFunc("GET /v1/branch-requests", s.listTenantRequests)
	mux.HandleFunc("POST /v1/branch-requests", s.createBranchRequest)

	return mux
}

// ---------------------------- request helpers ----------------------------

func (s *Server) principal(w http.ResponseWriter, r *http.Request) (*httpx.Principal, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return nil, false
	}
	return p, true
}

// actionFor maps each platform route to the permission the DAT-05 engine checks. A route
// with no entry is denied (action_missing) instead of being silently allowed, so a new
// handler cannot ship without a decision.
var actionFor = map[string]string{
	"GET /v1/platform/tenants":                                        "platform.tenant.read",
	"POST /v1/platform/tenants":                                       "platform.tenant.create",
	"GET /v1/platform/tenants/{tenantId}":                             "platform.tenant.read",
	"GET /v1/platform/tenants/{tenantId}/crash-policy":                "platform.crash_policy.read",
	"PUT /v1/platform/tenants/{tenantId}/crash-policy":                "platform.crash_policy.manage",
	"GET /v1/platform/tenants/{tenantId}/invites":                     "platform.invite.read",
	"POST /v1/platform/tenants/{tenantId}/invites":                    "platform.invite.create",
	"POST /v1/platform/tenants/{tenantId}/invites/{inviteId}/resend":  "platform.invite.resend",
	"POST /v1/platform/tenants/{tenantId}/invites/{inviteId}/revoke":  "platform.invite.revoke",
	"GET /v1/platform/tenants/{tenantId}/branches":                    "platform.branch.read",
	"POST /v1/platform/tenants/{tenantId}/branches":                   "platform.branch.provision",
	"POST /v1/platform/tenants/{tenantId}/branches/{branchId}/retire": "platform.branch.retire",
	"GET /v1/platform/branch-requests":                                "platform.branch_request.read",
	"POST /v1/platform/branch-requests/{requestId}/approve":           "platform.branch_request.decide",
	"POST /v1/platform/branch-requests/{requestId}/reject":            "platform.branch_request.decide",
}

// platformPrincipal checks platform scope and the permission for the matched route through
// the shared policy engine rather than by inspecting role names.
func (s *Server) platformPrincipal(w http.ResponseWriter, r *http.Request) (*httpx.Principal, bool) {
	p, ok := s.principal(w, r)
	if !ok {
		return nil, false
	}
	decision := policy.Decide(
		&policy.Principal{
			Subject:     p.Subject,
			TenantID:    p.TenantID,
			Permissions: p.Permissions,
			Platform:    p.Platform,
		},
		actionFor[r.Pattern],
		policy.Resource{TenantID: p.TenantID},
		policy.Entitlements{},
		"",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "A platform operator with this permission is required.")
		return nil, false
	}
	return p, true
}

// authorizeTenant applies the same engine to a tenant-scoped action (for example asking
// the platform for a new branch).
func (s *Server) authorizeTenant(w http.ResponseWriter, r *http.Request, action string) (*httpx.Principal, bool) {
	p, ok := s.principal(w, r)
	if !ok {
		return nil, false
	}
	decision := policy.Decide(
		&policy.Principal{
			Subject:     p.Subject,
			TenantID:    p.TenantID,
			Permissions: p.Permissions,
			Platform:    p.Platform,
		},
		action,
		policy.Resource{TenantID: p.TenantID},
		policy.Entitlements{},
		"",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return nil, false
	}
	return p, true
}

func decode(r *http.Request, dst any) error {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return fmt.Errorf("%w: body must be a JSON object with known fields", tenant.ErrInvalid)
	}
	return nil
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type":   "about:blank",
		"title":  http.StatusText(status),
		"status": status,
		"code":   code,
		"detail": detail,
	})
}

// fail maps domain errors to status codes. Internal errors are never echoed.
func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, tenant.ErrForbidden), errors.Is(err, branch.ErrForbidden):
		writeProblem(w, http.StatusForbidden, "forbidden", "You do not have permission for this action.")
	case errors.Is(err, tenant.ErrNotFound), errors.Is(err, branch.ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "The record does not exist for this tenant.")
	case errors.Is(err, branch.ErrBranchLimit):
		writeProblem(w, http.StatusConflict, "branch_limit", err.Error())
	case errors.Is(err, tenant.ErrInviteUsed), errors.Is(err, tenant.ErrInviteRevoked),
		errors.Is(err, tenant.ErrInviteExpired), errors.Is(err, branch.ErrNotPending),
		errors.Is(err, tenant.ErrInviteExists), errors.Is(err, branch.ErrExists),
		errors.Is(err, tenant.ErrAdminAlreadyExists):
		writeProblem(w, http.StatusConflict, "conflict", err.Error())
	case errors.Is(err, tenant.ErrInvalid), errors.Is(err, branch.ErrInvalid),
		errors.Is(err, tenant.ErrInviteRole), errors.Is(err, tenant.ErrInviteEmail),
		errors.Is(err, tenant.ErrInviteSubject), errors.Is(err, tenant.ErrInviteNotFound):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	case errors.Is(err, crashreport.ErrPolicyStore):
		writeProblem(w, http.StatusServiceUnavailable, "policy_unavailable", "The crash reporting policy store is not configured.")
	case errors.Is(err, crashreport.ErrInvalid), errors.Is(err, crashreport.ErrTenant):
		writeProblem(w, http.StatusBadRequest, "invalid_request", "The tenant or crash reporting policy is invalid.")
	case errors.Is(err, mail.ErrDelivery):
		// The invite exists; resend or re-invite after the provider recovers.
		writeProblem(w, http.StatusBadGateway, "delivery_failed", "The invitation could not be delivered. Resend it.")
	default:
		s.cfg.Logger.Error("console api failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}

// ---------------------------- tenant directory ----------------------------

type tenantView struct {
	ID        string    `json:"id"`
	Code      string    `json:"code"`
	Status    string    `json:"status"`
	CreatedAt time.Time `json:"createdAt"`
	CreatedBy string    `json:"createdBy,omitempty"`
}

func viewTenant(t tenant.Tenant) tenantView {
	return tenantView{ID: t.ID, Code: t.Code, Status: t.Status, CreatedAt: t.CreatedAt, CreatedBy: t.CreatedBy}
}

func (s *Server) listTenants(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	rows, err := s.cfg.Tenants.List(r.Context(), tenant.Principal{Subject: p.Subject, Platform: true})
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]tenantView, 0, len(rows))
	for _, t := range rows {
		out = append(out, viewTenant(t))
	}
	writeJSON(w, http.StatusOK, map[string]any{"tenants": out})
}

func (s *Server) createTenant(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	var body struct {
		Code string `json:"code"`
	}
	if err := decode(r, &body); err != nil {
		s.fail(w, err)
		return
	}
	created, err := s.cfg.Tenants.Create(r.Context(),
		tenant.Principal{Subject: p.Subject, Platform: true}, body.Code, "")
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, viewTenant(created))
}

func (s *Server) getTenant(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	found, err := s.cfg.Tenants.Get(r.Context(),
		tenant.Principal{Subject: p.Subject, Platform: true}, r.PathValue("tenantId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, viewTenant(found))
}

// ---------------------------- crash policy ----------------------------

type crashPolicyView struct {
	TenantID string `json:"tenantId"`
	Allowed  bool   `json:"allowed"`
}

func (s *Server) crashPolicyTenant(w http.ResponseWriter, r *http.Request) (string, *httpx.Principal, bool) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return "", nil, false
	}
	service := s.cfg.Tenants
	if service == nil || service.Store == nil {
		writeProblem(w, http.StatusServiceUnavailable, "unavailable", "Tenant lookup is not configured.")
		return "", nil, false
	}
	tenantID := strings.TrimSpace(r.PathValue("tenantId"))
	if _, err := s.cfg.Tenants.Get(r.Context(),
		tenant.Principal{Subject: p.Subject, Platform: true}, tenantID); err != nil {
		s.fail(w, err)
		return "", nil, false
	}
	return tenantID, p, true
}

func (s *Server) getCrashPolicy(w http.ResponseWriter, r *http.Request) {
	tenantID, _, ok := s.crashPolicyTenant(w, r)
	if !ok {
		return
	}
	allowed, err := s.cfg.CrashPolicies.Allowed(r.Context(), tenantID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, crashPolicyView{TenantID: tenantID, Allowed: allowed})
}

func (s *Server) setCrashPolicy(w http.ResponseWriter, r *http.Request) {
	tenantID, p, ok := s.crashPolicyTenant(w, r)
	if !ok {
		return
	}
	var body struct {
		Allowed *bool `json:"allowed"`
	}
	if err := decode(r, &body); err != nil {
		s.fail(w, err)
		return
	}
	if body.Allowed == nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "allowed must be true or false.")
		return
	}
	allowed := *body.Allowed
	if err := s.cfg.CrashPolicies.SetAllowed(r.Context(), tenantID, allowed); err != nil {
		s.fail(w, err)
		return
	}
	if s.cfg.Auditor != nil {
		if _, err := s.cfg.Auditor.Append(r.Context(), audit.Event{
			Actor:      strings.TrimSpace(p.Subject),
			Tenant:     tenantID,
			Action:     "tenant.crash_policy.update",
			TargetType: "crash_report_policy",
			TargetID:   tenantID,
			Reason:     fmt.Sprintf("allowed=%t", allowed),
			RequestID:  httpx.RequestID(r.Context()),
			At:         s.now(),
		}); err != nil {
			s.cfg.Logger.Warn("crash policy audit append failed", "tenant_id", tenantID, "error", err)
		}
	}
	writeJSON(w, http.StatusOK, crashPolicyView{TenantID: tenantID, Allowed: allowed})
}

// ---------------------------- invitations ----------------------------

type inviteView struct {
	ID         string     `json:"id"`
	TenantID   string     `json:"tenantId"`
	Email      string     `json:"email"`
	RoleCode   string     `json:"roleCode"`
	Status     string     `json:"status"`
	CreatedAt  time.Time  `json:"createdAt"`
	ExpiresAt  time.Time  `json:"expiresAt"`
	AcceptedAt *time.Time `json:"acceptedAt,omitempty"`
}

func (s *Server) viewInvite(inv tenant.Invite) inviteView {
	v := inviteView{
		ID:        inv.ID,
		TenantID:  inv.TenantID,
		Email:     inv.Email,
		RoleCode:  inv.RoleCode,
		Status:    string(inv.Status(s.now())),
		CreatedAt: inv.CreatedAt,
		ExpiresAt: inv.ExpiresAt,
	}
	if !inv.AcceptedAt.IsZero() {
		at := inv.AcceptedAt
		v.AcceptedAt = &at
	}
	return v
}

func (s *Server) listInvites(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	rows, err := s.cfg.Invites.List(r.Context(),
		tenant.Principal{Subject: p.Subject, Platform: true}, r.PathValue("tenantId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]inviteView, 0, len(rows))
	for _, inv := range rows {
		out = append(out, s.viewInvite(inv))
	}
	writeJSON(w, http.StatusOK, map[string]any{"invites": out})
}

func (s *Server) createInvite(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	var body struct {
		Email string `json:"email"`
	}
	if err := decode(r, &body); err != nil {
		s.fail(w, err)
		return
	}
	inv, token, err := s.cfg.Invites.Create(r.Context(),
		tenant.Principal{Subject: p.Subject, Platform: true},
		r.PathValue("tenantId"), body.Email, tenant.RoleTenantAdmin)
	if err != nil {
		s.fail(w, err)
		return
	}
	if err := s.deliver(r.Context(), inv, token); err != nil {
		s.fail(w, err)
		return
	}
	// The token is never returned: it travels only in the email.
	writeJSON(w, http.StatusCreated, s.viewInvite(inv))
}

func (s *Server) resendInvite(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	inv, token, err := s.cfg.Invites.Resend(r.Context(),
		tenant.Principal{Subject: p.Subject, Platform: true},
		r.PathValue("tenantId"), r.PathValue("inviteId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	if err := s.deliver(r.Context(), inv, token); err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, s.viewInvite(inv))
}

func (s *Server) revokeInvite(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	inv, err := s.cfg.Invites.Revoke(r.Context(),
		tenant.Principal{Subject: p.Subject, Platform: true},
		r.PathValue("tenantId"), r.PathValue("inviteId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, s.viewInvite(inv))
}

func (s *Server) acceptInvite(w http.ResponseWriter, r *http.Request) {
	// The invitee has no tenant yet, so only authentication is required here; the token
	// itself is the credential that binds them to the school.
	p, ok := s.principal(w, r)
	if !ok {
		return
	}
	var body struct {
		Token string `json:"token"`
	}
	if err := decode(r, &body); err != nil {
		s.fail(w, err)
		return
	}
	accepted, err := s.cfg.Invites.Accept(r.Context(), body.Token, p.Subject)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"tenantId":   accepted.TenantID,
		"roleCode":   accepted.RoleCode,
		"acceptedAt": accepted.AcceptedAt,
	})
}

func (s *Server) deliver(ctx context.Context, inv tenant.Invite, token string) error {
	link := strings.TrimRight(s.cfg.AcceptURL, "/") + "?token=" + url.QueryEscape(token)
	expires := inv.ExpiresAt.UTC().Format("2 Jan 2006 15:04 MST")
	msg := mail.Message{
		To:      inv.Email,
		Subject: "Your CampusCore Tenant Admin invitation",
		Text: "You have been invited to administer your school on CampusCore.\n\n" +
			"Open this single-use link to accept:\n" + link + "\n\n" +
			"The link expires on " + expires + ". If you did not expect this invitation, ignore it.",
		HTML: "<p>You have been invited to administer your school on CampusCore.</p>" +
			"<p><a href=\"" + link + "\">Accept the invitation</a></p>" +
			"<p>This single-use link expires on " + expires + ". " +
			"If you did not expect this invitation, ignore it.</p>",
	}
	return s.cfg.Mail.Send(ctx, msg)
}

// ---------------------------- branches ----------------------------

type branchView struct {
	ID        string    `json:"id"`
	TenantID  string    `json:"tenantId"`
	Code      string    `json:"code"`
	Name      string    `json:"name"`
	Timezone  string    `json:"timezoneId"`
	Status    string    `json:"status"`
	CreatedAt time.Time `json:"createdAt"`
}

func viewBranch(b branch.Branch) branchView {
	return branchView{
		ID: b.ID, TenantID: b.TenantID, Code: b.Code, Name: b.Name,
		Timezone: b.Timezone, Status: b.Status, CreatedAt: b.CreatedAt,
	}
}

type requestView struct {
	ID             string    `json:"id"`
	TenantID       string    `json:"tenantId"`
	RequestedBy    string    `json:"requestedBy"`
	Name           string    `json:"name"`
	Timezone       string    `json:"timezoneId"`
	Rationale      string    `json:"rationale"`
	State          string    `json:"state"`
	RequestedAt    time.Time `json:"requestedAt"`
	DecisionReason string    `json:"decisionReason,omitempty"`
}

func viewRequest(r branch.Request) requestView {
	return requestView{
		ID: r.ID, TenantID: r.TenantID, RequestedBy: r.RequestedBy, Name: r.Name,
		Timezone: r.Timezone, Rationale: r.Rationale, State: r.State,
		RequestedAt: r.RequestedAt, DecisionReason: r.DecisionReason,
	}
}

func platformBranchPrincipal(p *httpx.Principal) branch.Principal {
	return branch.Principal{Subject: p.Subject, TenantID: p.TenantID, Platform: true}
}

func (s *Server) listBranches(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	rows, err := s.cfg.Branches.List(r.Context(), platformBranchPrincipal(p), r.PathValue("tenantId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]branchView, 0, len(rows))
	for _, b := range rows {
		out = append(out, viewBranch(b))
	}
	writeJSON(w, http.StatusOK, map[string]any{"branches": out})
}

func (s *Server) createBranch(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	var body struct {
		Code     string `json:"code"`
		Name     string `json:"name"`
		Timezone string `json:"timezoneId"`
	}
	if err := decode(r, &body); err != nil {
		s.fail(w, err)
		return
	}
	created, err := s.cfg.Branches.Provision(r.Context(), platformBranchPrincipal(p),
		r.PathValue("tenantId"), body.Code, body.Name, body.Timezone)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, viewBranch(created))
}

func (s *Server) retireBranch(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	retired, err := s.cfg.Branches.Retire(r.Context(), platformBranchPrincipal(p),
		r.PathValue("tenantId"), r.PathValue("branchId"))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, viewBranch(retired))
}

func (s *Server) listPlatformRequests(w http.ResponseWriter, r *http.Request) {
	p, ok := s.platformPrincipal(w, r)
	if !ok {
		return
	}
	rows, err := s.cfg.Branches.ListRequests(r.Context(), platformBranchPrincipal(p), branch.RequestFilter{
		TenantID: r.URL.Query().Get("tenantId"),
		State:    r.URL.Query().Get("state"),
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]requestView, 0, len(rows))
	for _, req := range rows {
		out = append(out, viewRequest(req))
	}
	writeJSON(w, http.StatusOK, map[string]any{"requests": out})
}

func (s *Server) decide(approve bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		p, ok := s.platformPrincipal(w, r)
		if !ok {
			return
		}
		var body struct {
			Reason string `json:"reason"`
		}
		if r.ContentLength != 0 {
			if err := decode(r, &body); err != nil {
				s.fail(w, err)
				return
			}
		}
		decided, created, err := s.cfg.Branches.Decide(r.Context(), platformBranchPrincipal(p),
			r.PathValue("requestId"), approve, body.Reason)
		if err != nil {
			s.fail(w, err)
			return
		}
		resp := map[string]any{"request": viewRequest(decided)}
		if created.ID != "" {
			resp["branch"] = viewBranch(created)
		}
		writeJSON(w, http.StatusOK, resp)
	}
}

func (s *Server) approveRequest(w http.ResponseWriter, r *http.Request) { s.decide(true)(w, r) }
func (s *Server) rejectRequest(w http.ResponseWriter, r *http.Request)  { s.decide(false)(w, r) }

func (s *Server) listTenantRequests(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorizeTenant(w, r, branch.PermissionBranchRequest)
	if !ok {
		return
	}
	rows, err := s.cfg.Branches.ListRequests(r.Context(), tenantBranchPrincipal(p), branch.RequestFilter{
		State: r.URL.Query().Get("state"),
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]requestView, 0, len(rows))
	for _, req := range rows {
		out = append(out, viewRequest(req))
	}
	writeJSON(w, http.StatusOK, map[string]any{"requests": out})
}

func (s *Server) createBranchRequest(w http.ResponseWriter, r *http.Request) {
	p, ok := s.authorizeTenant(w, r, branch.PermissionBranchRequest)
	if !ok {
		return
	}
	var body struct {
		Name      string `json:"name"`
		Timezone  string `json:"timezoneId"`
		Rationale string `json:"rationale"`
	}
	if err := decode(r, &body); err != nil {
		s.fail(w, err)
		return
	}
	created, err := s.cfg.Branches.SubmitRequest(r.Context(), tenantBranchPrincipal(p),
		p.TenantID, body.Name, body.Timezone, body.Rationale)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, viewRequest(created))
}

// tenantBranchPrincipal carries the verified permission set into the branch domain, which
// re-checks it. The HTTP layer already decided; this keeps the domain honest on its own.
func tenantBranchPrincipal(p *httpx.Principal) branch.Principal {
	return branch.Principal{
		Subject:     p.Subject,
		TenantID:    p.TenantID,
		Permissions: append([]string(nil), p.Permissions...),
		Platform:    p.Platform,
	}
}
