// Package support implements just-in-time vendor access: a tenant Admin grants a named
// support operator a scoped, time-boxed session; every access is written to the audit
// chain, which the Admin can read back as a transparency log. No grant, no access.
package support

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"sort"
	"strings"
	"time"

	"campuscore/server/internal/audit"
	"campuscore/server/internal/policy"
)

// Permission and action codes. The tenant-side codes are held by tenant_admin ("*"), the
// platform code is carried by a platform_support token.
const (
	ActionGrant  = "support.grant"
	ActionRead   = "support.read"
	ActionRevoke = "support.revoke"
	ActionAccess = "support.access"

	auditGrant  = "support.grant"
	auditRevoke = "support.revoke"
	auditAccess = "support.access"
	auditDenied = "support.denied"
	targetType  = "support_session"
)

const (
	MinMinutes = 15
	MaxMinutes = 8 * 60
)

// AllowedScope is the closed set of actions a support session may carry. A typo cannot
// become a wildcard, so "act" access is always an explicit choice by the Admin.
var AllowedScope = map[string]string{
	"tenant.read":     "Read tenant settings and directory",
	"branch.read":     "Read branches",
	"people.read":     "Read staff and guardian accounts",
	"students.read":   "Read student records",
	"finance.read":    "Read fee and ledger summaries",
	"marks.read":      "Read marks and results",
	"attendance.read": "Read attendance",
	"data.act":        "Make a scoped support action on the tenant's behalf",
}

var (
	ErrForbidden        = errors.New("support: not permitted")
	ErrNoGrant          = errors.New("support: no active grant")
	ErrOutOfScope       = errors.New("support: action outside the granted scope")
	ErrNotFound         = errors.New("support: session not found")
	ErrUnknownOperator  = errors.New("support: no active support operator with that subject")
	ErrInvalid          = errors.New("support: invalid request")
	ErrNotTenantAdmin   = errors.New("support: only the tenant admin can grant or revoke access")
	ErrAuditUnavailable = errors.New("support: access could not be logged")
)

// Session is one grant of vendor access.
type Session struct {
	ID               string     `json:"id"`
	TenantID         string     `json:"tenantId"`
	OperatorSubject  string     `json:"operatorSubject"`
	GrantedBySubject string     `json:"grantedBy"`
	Scope            []string   `json:"scope"`
	Reason           string     `json:"reason"`
	GrantedAt        time.Time  `json:"grantedAt"`
	ExpiresAt        time.Time  `json:"expiresAt"`
	RevokedAt        *time.Time `json:"revokedAt,omitempty"`
}

// Active reports whether the grant still allows access at instant now.
func (s Session) Active(now time.Time) bool {
	return s.RevokedAt == nil && now.Before(s.ExpiresAt)
}

// Allows reports whether action is inside the granted scope.
func (s Session) Allows(action string) bool {
	action = strings.TrimSpace(action)
	for _, grant := range s.Scope {
		if grant == action {
			return true
		}
	}
	return false
}

// Principal is the verified caller, matching httpx.
type Principal struct {
	Subject     string
	TenantID    string
	Permissions []string
	Platform    bool
}

// Store persists grants and answers the membership and operator questions access needs.
type Store interface {
	// IsTenantAdmin reports whether subject is the tenant's current, active Admin.
	IsTenantAdmin(ctx context.Context, tenantID, subject string) (bool, error)
	// Create resolves the operator subject to an active platform support operator and
	// stores the grant. It refuses an operator that does not exist.
	Create(ctx context.Context, s Session) (Session, error)
	Get(ctx context.Context, tenantID, id string) (Session, error)
	List(ctx context.Context, tenantID string) ([]Session, error)
	Revoke(ctx context.Context, tenantID, id string, now time.Time) (Session, error)
	// Active returns the newest unrevoked, unexpired grant for the operator in the tenant.
	Active(ctx context.Context, operatorSubject, tenantID string, now time.Time) (Session, error)
}

// Auditor is the append-only audit chain. Access fails closed when it cannot be written.
type Auditor interface {
	Append(ctx context.Context, e audit.Event) (audit.Event, error)
	List(ctx context.Context, chainID string) ([]audit.Event, error)
}

// Service enforces the grant rules.
type Service struct {
	Store Store
	Audit Auditor
	Log   *slog.Logger
	Now   func() time.Time
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) logger() *slog.Logger {
	if s.Log != nil {
		return s.Log
	}
	return slog.Default()
}

func (s *Service) allowed(p Principal, action, tenantID string) bool {
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions, Platform: p.Platform},
		action, policy.Resource{TenantID: tenantID}, policy.Entitlements{}, "",
	)
	return decision.Allow
}

// GrantInput is the Admin's decision: who, what, how long and why.
type GrantInput struct {
	TenantID        string
	OperatorSubject string
	Scope           []string
	Minutes         int
	Reason          string
}

// Grant creates a session for a named support operator. Only the tenant's current Admin
// may grant, the duration is clamped to [15, 480] minutes, and the scope must be from the
// closed set.
func (s *Service) Grant(ctx context.Context, p Principal, in GrantInput) (Session, error) {
	tenantID := strings.TrimSpace(in.TenantID)
	if tenantID == "" || strings.TrimSpace(p.Subject) == "" {
		return Session{}, fmt.Errorf("%w: tenant and caller are required", ErrInvalid)
	}
	if p.Platform || p.TenantID != tenantID {
		return Session{}, ErrForbidden
	}
	if !s.allowed(p, ActionGrant, tenantID) {
		return Session{}, ErrForbidden
	}
	admin, err := s.Store.IsTenantAdmin(ctx, tenantID, p.Subject)
	if err != nil {
		return Session{}, err
	}
	if !admin {
		return Session{}, ErrNotTenantAdmin
	}

	operator := strings.TrimSpace(in.OperatorSubject)
	if operator == "" {
		return Session{}, fmt.Errorf("%w: operator subject is required", ErrInvalid)
	}
	scope, err := normalizeScope(in.Scope)
	if err != nil {
		return Session{}, err
	}
	minutes := in.Minutes
	if minutes == 0 {
		minutes = 60
	}
	if minutes < MinMinutes || minutes > MaxMinutes {
		return Session{}, fmt.Errorf("%w: duration must be %d..%d minutes", ErrInvalid, MinMinutes, MaxMinutes)
	}
	reason := strings.TrimSpace(in.Reason)
	if len(reason) < 8 || len(reason) > 500 {
		return Session{}, fmt.Errorf("%w: a reason of 8..500 characters is required", ErrInvalid)
	}

	now := s.now()
	created, err := s.Store.Create(ctx, Session{
		TenantID: tenantID, OperatorSubject: operator, GrantedBySubject: strings.TrimSpace(p.Subject),
		Scope: scope, Reason: reason, GrantedAt: now, ExpiresAt: now.Add(time.Duration(minutes) * time.Minute),
	})
	if err != nil {
		return Session{}, err
	}

	if err := s.log(ctx, audit.Event{
		Actor: strings.TrimSpace(p.Subject), Tenant: tenantID, Action: auditGrant,
		TargetType: targetType, TargetID: created.ID, Reason: reason,
		RequestID: "support-grant-" + created.ID, At: now,
	}); err != nil {
		return Session{}, err
	}
	return created, nil
}

// List returns the tenant's grants, newest first, for the Admin's view.
func (s *Service) List(ctx context.Context, p Principal, tenantID string) ([]Session, error) {
	tenantID = strings.TrimSpace(tenantID)
	if p.Platform || p.TenantID != tenantID || !s.allowed(p, ActionRead, tenantID) {
		return nil, ErrForbidden
	}
	return s.Store.List(ctx, tenantID)
}

// Revoke ends a grant immediately. Revoking twice is harmless and keeps the first time.
func (s *Service) Revoke(ctx context.Context, p Principal, tenantID, sessionID string) (Session, error) {
	tenantID = strings.TrimSpace(tenantID)
	if p.Platform || p.TenantID != tenantID || !s.allowed(p, ActionRevoke, tenantID) {
		return Session{}, ErrForbidden
	}
	admin, err := s.Store.IsTenantAdmin(ctx, tenantID, p.Subject)
	if err != nil {
		return Session{}, err
	}
	if !admin {
		return Session{}, ErrNotTenantAdmin
	}
	now := s.now()
	revoked, err := s.Store.Revoke(ctx, tenantID, strings.TrimSpace(sessionID), now)
	if err != nil {
		return Session{}, err
	}
	if err := s.log(ctx, audit.Event{
		Actor: strings.TrimSpace(p.Subject), Tenant: tenantID, Action: auditRevoke,
		TargetType: targetType, TargetID: revoked.ID, Reason: "revoked by tenant admin",
		RequestID: "support-revoke-" + revoked.ID, At: now,
	}); err != nil {
		return Session{}, err
	}
	return revoked, nil
}

// Check decides whether the support operator may perform action for the tenant and, when
// it may, writes the access to the transparency log. It fails closed: an expired or
// revoked grant denies at once, and an audit that cannot be written denies too.
func (s *Service) Check(ctx context.Context, subject, tenantID, action string) (Session, error) {
	tenantID = strings.TrimSpace(tenantID)
	action = strings.TrimSpace(action)
	now := s.now()
	session, err := s.Store.Active(ctx, strings.TrimSpace(subject), tenantID, now)
	if err != nil {
		if errors.Is(err, ErrNoGrant) {
			s.deny(ctx, subject, tenantID, action, "no active grant", now)
		}
		return Session{}, err
	}
	if !session.Allows(action) {
		s.deny(ctx, subject, tenantID, action, "out of scope", now)
		return Session{}, ErrOutOfScope
	}
	if err := s.log(ctx, audit.Event{
		Actor: strings.TrimSpace(subject), Tenant: tenantID, Action: auditAccess,
		TargetType: targetType, TargetID: session.ID, Reason: action,
		RequestID: "support-access-" + session.ID, At: now,
	}); err != nil {
		return Session{}, err
	}
	return session, nil
}

// Transparency returns every support event for the tenant from the audit chain: grants,
// revocations, accesses and denials. It cannot be disabled and is the Admin's proof of
// what support did.
func (s *Service) Transparency(ctx context.Context, p Principal, tenantID string) ([]audit.Event, error) {
	tenantID = strings.TrimSpace(tenantID)
	if p.Platform || p.TenantID != tenantID || !s.allowed(p, ActionRead, tenantID) {
		return nil, ErrForbidden
	}
	events, err := s.Audit.List(ctx, "")
	if err != nil {
		return nil, err
	}
	out := make([]audit.Event, 0, 8)
	for _, e := range events {
		if e.Tenant != tenantID {
			continue
		}
		switch e.Action {
		case auditGrant, auditRevoke, auditAccess, auditDenied:
			out = append(out, e)
		}
	}
	return out, nil
}

func (s *Service) deny(ctx context.Context, subject, tenantID, action, reason string, now time.Time) {
	if err := s.log(ctx, audit.Event{
		Actor: strings.TrimSpace(subject), Tenant: tenantID, Action: auditDenied,
		TargetType: "support_action", TargetID: action, Reason: reason,
		RequestID: "support-denied-" + tenantID, At: now,
	}); err != nil {
		s.logger().Warn("support denial not logged", "tenant_id", tenantID, "error", err)
	}
}

func (s *Service) log(ctx context.Context, e audit.Event) error {
	if s.Audit == nil {
		return ErrAuditUnavailable
	}
	if _, err := s.Audit.Append(ctx, e); err != nil {
		return fmt.Errorf("%w: %v", ErrAuditUnavailable, err)
	}
	return nil
}

func normalizeScope(raw []string) ([]string, error) {
	if len(raw) == 0 {
		return nil, fmt.Errorf("%w: at least one scope is required", ErrInvalid)
	}
	seen := map[string]struct{}{}
	out := make([]string, 0, len(raw))
	for _, value := range raw {
		scope := strings.ToLower(strings.TrimSpace(value))
		if _, ok := AllowedScope[scope]; !ok {
			return nil, fmt.Errorf("%w: unknown scope %q", ErrInvalid, value)
		}
		if _, dup := seen[scope]; dup {
			continue
		}
		seen[scope] = struct{}{}
		out = append(out, scope)
	}
	sort.Strings(out)
	return out, nil
}
