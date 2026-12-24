package tenant

// CON-02: a Tenant Admin is created by invitation only. The console issues a token,
// stores only its SHA-256 hash and the invitee redeems it exactly once before it expires.
// A token is never logged, never stored in clear text and never reusable.

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"sort"
	"strings"
	"sync"
	"time"

	"campuscore/server/internal/audit"
)

const (
	// RoleTenantAdmin is the only tenant role the platform console may invite.
	RoleTenantAdmin = "tenant_admin"

	inviteTokenBytes  = 32
	inviteHashBytes   = sha256.Size
	minInviteTTL      = 15 * time.Minute
	defaultInviteTTL  = 72 * time.Hour
	maxInviteTTL      = 14 * 24 * time.Hour
	maxInviteEmailLen = 254

	inviteTargetType = "tenant_admin_invite"
)

// InviteStatus is the derived state of an invitation. It is never stored as a column so
// expiry cannot be forgotten by a writer.
type InviteStatus string

const (
	InvitePending  InviteStatus = "pending"
	InviteAccepted InviteStatus = "accepted"
	InviteRevoked  InviteStatus = "revoked"
	InviteExpired  InviteStatus = "expired"
)

var (
	ErrInviteNotFound     = errors.New("tenant: invite not found")
	ErrInviteExpired      = errors.New("tenant: invite expired")
	ErrInviteUsed         = errors.New("tenant: invite already accepted")
	ErrInviteRevoked      = errors.New("tenant: invite revoked")
	ErrInviteExists       = errors.New("tenant: a live invite already exists for this address")
	ErrInviteRole         = errors.New("tenant: role cannot be invited from the platform console")
	ErrInviteEmail        = errors.New("tenant: invalid invite email")
	ErrInviteSubject      = errors.New("tenant: accepted subject is required")
	ErrAdminAlreadyExists = errors.New("tenant: tenant already has a current Tenant Admin")
)

// Invite is one row of platform.tenant_admin_invites. Email is personal data: it is kept
// for delivery and never written to logs, audit reasons or notifications metadata.
type Invite struct {
	ID         string
	TenantID   string
	Email      string
	RoleCode   string
	TokenHash  []byte
	CreatedBy  string
	CreatedAt  time.Time
	ExpiresAt  time.Time
	RevokedAt  time.Time
	AcceptedAt time.Time
	AcceptedBy string
}

// Status derives the state at a point in time.
func (i Invite) Status(now time.Time) InviteStatus {
	switch {
	case !i.AcceptedAt.IsZero():
		return InviteAccepted
	case !i.RevokedAt.IsZero():
		return InviteRevoked
	case !now.Before(i.ExpiresAt):
		return InviteExpired
	default:
		return InvitePending
	}
}

// Usable reports why the invite cannot be redeemed, or nil when it can.
func (i Invite) Usable(now time.Time) error {
	switch i.Status(now) {
	case InviteAccepted:
		return ErrInviteUsed
	case InviteRevoked:
		return ErrInviteRevoked
	case InviteExpired:
		return ErrInviteExpired
	}
	return nil
}

// InviteStore persists invitations. Accept must redeem atomically: two concurrent
// redemptions of the same token may not both succeed.
type InviteStore interface {
	Create(ctx context.Context, inv Invite) (Invite, error)
	ByTokenHash(ctx context.Context, hash []byte) (Invite, error)
	ListByTenant(ctx context.Context, tenantID string) ([]Invite, error)
	Revoke(ctx context.Context, tenantID, inviteID string, now time.Time) (Invite, error)
	Accept(ctx context.Context, tokenHash []byte, subject string, now time.Time) (Invite, error)
}

func newInviteToken() (token string, hash []byte, err error) {
	buf := make([]byte, inviteTokenBytes)
	if _, err := rand.Read(buf); err != nil {
		return "", nil, fmt.Errorf("tenant: invite token: %w", err)
	}
	token = base64.RawURLEncoding.EncodeToString(buf)
	return token, hashInviteToken(token), nil
}

func hashInviteToken(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

// normalizeEmail lower-cases and trims so one address cannot hold two live invites.
// The check is deliberately structural, not a full RFC parser.
func normalizeEmail(email string) (string, error) {
	e := strings.ToLower(strings.TrimSpace(email))
	if len(e) < 6 || len(e) > maxInviteEmailLen {
		return "", ErrInviteEmail
	}
	if strings.ContainsAny(e, " \t\r\n") {
		return "", ErrInviteEmail
	}
	at := strings.Index(e, "@")
	if at <= 0 || at != strings.LastIndex(e, "@") || at == len(e)-1 {
		return "", ErrInviteEmail
	}
	host := e[at+1:]
	if !strings.Contains(host, ".") || strings.HasPrefix(host, ".") || strings.HasSuffix(host, ".") {
		return "", ErrInviteEmail
	}
	return e, nil
}

// isPlatformRoleCode guards the rule that a tenant role can never carry platform powers.
func isPlatformRoleCode(role string) bool {
	r := strings.ToLower(strings.TrimSpace(role))
	return r == "super_admin" || strings.HasPrefix(r, "platform")
}

func invitableRole(role string) (string, error) {
	r := strings.ToLower(strings.TrimSpace(role))
	switch {
	case r == "":
		return "", fmt.Errorf("%w: role is required", ErrInviteRole)
	case isPlatformRoleCode(r):
		return "", fmt.Errorf("%w: platform roles cannot be granted inside a tenant", ErrInviteRole)
	case r != RoleTenantAdmin:
		return "", fmt.Errorf("%w: only %s may be invited from the platform console", ErrInviteRole, RoleTenantAdmin)
	}
	return r, nil
}

// InviteService issues, revokes and redeems invitations. It is separate from Service so
// the tenant directory and the invitation flow can be wired independently.
type InviteService struct {
	Invites InviteStore
	Auditor Auditor
	Logger  *slog.Logger
	Now     func() time.Time
	TTL     time.Duration
}

func (s *InviteService) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *InviteService) logger() *slog.Logger {
	if s.Logger != nil {
		return s.Logger
	}
	return slog.Default()
}

func (s *InviteService) ttl() time.Duration {
	ttl := s.TTL
	if ttl == 0 {
		ttl = defaultInviteTTL
	}
	if ttl < minInviteTTL {
		return minInviteTTL
	}
	if ttl > maxInviteTTL {
		return maxInviteTTL
	}
	return ttl
}

func (s *InviteService) requirePlatform(p Principal) error {
	if !p.Platform {
		return ErrForbidden
	}
	return nil
}

// Create issues an invite and returns the only copy of the token. The caller delivers it;
// the service and the database keep the hash alone.
func (s *InviteService) Create(ctx context.Context, p Principal, tenantID, email, roleCode string) (Invite, string, error) {
	if err := s.requirePlatform(p); err != nil {
		return Invite{}, "", err
	}
	if !isUUID(strings.TrimSpace(p.Subject)) {
		return Invite{}, "", fmt.Errorf("%w: inviting actor must be a platform user id", ErrInvalid)
	}
	if s.Invites == nil {
		return Invite{}, "", ErrNoStore
	}
	issued, token, err := s.issue(ctx, p, tenantID, email, roleCode, s.now())
	if err != nil {
		return Invite{}, "", err
	}
	s.record(ctx, p.Subject, issued.TenantID, "invite.create", issued.ID, "console")
	return issued, token, nil
}

// Resend revokes the previous invite and issues a fresh token with the same terms.
func (s *InviteService) Resend(ctx context.Context, p Principal, tenantID, inviteID string) (Invite, string, error) {
	if err := s.requirePlatform(p); err != nil {
		return Invite{}, "", err
	}
	if !isUUID(strings.TrimSpace(p.Subject)) {
		return Invite{}, "", fmt.Errorf("%w: inviting actor must be a platform user id", ErrInvalid)
	}
	if s.Invites == nil {
		return Invite{}, "", ErrNoStore
	}
	tid := strings.TrimSpace(tenantID)
	if !isUUID(tid) {
		return Invite{}, "", fmt.Errorf("%w: invalid tenant id", ErrInvalid)
	}

	now := s.now()
	previous, err := s.Invites.Revoke(ctx, tid, strings.TrimSpace(inviteID), now)
	if err != nil {
		return Invite{}, "", err
	}
	s.record(ctx, p.Subject, previous.TenantID, "invite.revoke", previous.ID, "resend")

	issued, token, err := s.issue(ctx, p, previous.TenantID, previous.Email, previous.RoleCode, now)
	if err != nil {
		return Invite{}, "", err
	}
	s.record(ctx, p.Subject, issued.TenantID, "invite.create", issued.ID, "resend")
	return issued, token, nil
}

// Revoke withdraws a pending invite. An accepted invite is history and cannot be revoked.
func (s *InviteService) Revoke(ctx context.Context, p Principal, tenantID, inviteID string) (Invite, error) {
	if err := s.requirePlatform(p); err != nil {
		return Invite{}, err
	}
	if s.Invites == nil {
		return Invite{}, ErrNoStore
	}
	tid := strings.TrimSpace(tenantID)
	if !isUUID(tid) {
		return Invite{}, fmt.Errorf("%w: invalid tenant id", ErrInvalid)
	}
	revoked, err := s.Invites.Revoke(ctx, tid, strings.TrimSpace(inviteID), s.now())
	if err != nil {
		return Invite{}, err
	}
	s.record(ctx, p.Subject, revoked.TenantID, "invite.revoke", revoked.ID, "console")
	return revoked, nil
}

// List returns the invite history of one tenant, newest first.
func (s *InviteService) List(ctx context.Context, p Principal, tenantID string) ([]Invite, error) {
	if err := s.requirePlatform(p); err != nil {
		return nil, err
	}
	if s.Invites == nil {
		return nil, ErrNoStore
	}
	tid := strings.TrimSpace(tenantID)
	if !isUUID(tid) {
		return nil, fmt.Errorf("%w: invalid tenant id", ErrInvalid)
	}
	return s.Invites.ListByTenant(ctx, tid)
}

// Accept redeems a token. It is not platform-gated: the invitee presents the token, which
// is the credential. A tampered or unknown token is indistinguishable from a missing one.
func (s *InviteService) Accept(ctx context.Context, token, subject string) (Invite, error) {
	if s.Invites == nil {
		return Invite{}, ErrNoStore
	}
	token = strings.TrimSpace(token)
	if token == "" {
		return Invite{}, fmt.Errorf("%w: token is required", ErrInvalid)
	}
	subject = strings.TrimSpace(subject)
	if subject == "" {
		return Invite{}, ErrInviteSubject
	}

	accepted, err := s.Invites.Accept(ctx, hashInviteToken(token), subject, s.now())
	if err != nil {
		return Invite{}, err
	}
	s.record(ctx, subject, accepted.TenantID, "invite.accept", accepted.ID, "invite accepted")
	return accepted, nil
}

func (s *InviteService) issue(ctx context.Context, p Principal, tenantID, email, roleCode string, now time.Time) (Invite, string, error) {
	tid := strings.TrimSpace(tenantID)
	if !isUUID(tid) {
		return Invite{}, "", fmt.Errorf("%w: invalid tenant id", ErrInvalid)
	}
	normalized, err := normalizeEmail(email)
	if err != nil {
		return Invite{}, "", err
	}
	role, err := invitableRole(roleCode)
	if err != nil {
		return Invite{}, "", err
	}
	token, hash, err := newInviteToken()
	if err != nil {
		return Invite{}, "", err
	}

	created, err := s.Invites.Create(ctx, Invite{
		TenantID:  tid,
		Email:     normalized,
		RoleCode:  role,
		TokenHash: hash,
		CreatedBy: strings.TrimSpace(p.Subject),
		CreatedAt: now,
		ExpiresAt: now.Add(s.ttl()),
	})
	if err != nil {
		return Invite{}, "", err
	}
	return created, token, nil
}

// record writes an audit event. Only identifiers go in: the token and the invitee address
// are never copied into the audit chain or the log.
func (s *InviteService) record(ctx context.Context, actor, tenantID, action, inviteID, reason string) {
	if s.Auditor == nil {
		return
	}
	if _, err := s.Auditor.Append(ctx, audit.Event{
		Actor:      strings.TrimSpace(actor),
		Tenant:     tenantID,
		Action:     action,
		TargetType: inviteTargetType,
		TargetID:   inviteID,
		Reason:     reason,
		RequestID:  fmt.Sprintf("%s-%s", action, inviteID),
		At:         s.now(),
	}); err != nil {
		s.logger().Warn("invite audit append failed",
			"invite_id", inviteID,
			"tenant_id", tenantID,
			"error", err,
		)
	}
}

// MemoryInviteStore is an in-memory InviteStore for tests and local wiring. It enforces
// the same rules as the Postgres store: one live invite per address, one redemption, one
// current Tenant Admin.
type MemoryInviteStore struct {
	mu      sync.Mutex
	byID    map[string]Invite
	byHash  map[string]string
	members map[string]map[string]string
	seq     int
}

func NewMemoryInviteStore() *MemoryInviteStore {
	return &MemoryInviteStore{
		byID:    make(map[string]Invite),
		byHash:  make(map[string]string),
		members: make(map[string]map[string]string),
	}
}

func (m *MemoryInviteStore) Create(_ context.Context, inv Invite) (Invite, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.byID == nil {
		m.byID = make(map[string]Invite)
	}
	if m.byHash == nil {
		m.byHash = make(map[string]string)
	}
	if len(inv.TokenHash) != inviteHashBytes {
		return Invite{}, fmt.Errorf("%w: token hash must be %d bytes", ErrInvalid, inviteHashBytes)
	}
	if _, taken := m.byHash[hex.EncodeToString(inv.TokenHash)]; taken {
		return Invite{}, ErrInviteExists
	}
	for _, existing := range m.byID {
		if existing.TenantID == inv.TenantID && existing.Email == inv.Email &&
			existing.Status(inv.CreatedAt) == InvitePending {
			return Invite{}, ErrInviteExists
		}
	}
	m.seq++
	inv.ID = fmt.Sprintf("00000000-0000-0000-0000-%012d", m.seq)
	m.byID[inv.ID] = inv
	m.byHash[hex.EncodeToString(inv.TokenHash)] = inv.ID
	return inv, nil
}

func (m *MemoryInviteStore) ByTokenHash(_ context.Context, hash []byte) (Invite, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	id, ok := m.byHash[hex.EncodeToString(hash)]
	if !ok {
		return Invite{}, ErrInviteNotFound
	}
	return m.byID[id], nil
}

func (m *MemoryInviteStore) ListByTenant(_ context.Context, tenantID string) ([]Invite, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	var out []Invite
	for _, inv := range m.byID {
		if inv.TenantID == tenantID {
			out = append(out, inv)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].ID > out[j].ID
		}
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out, nil
}

func (m *MemoryInviteStore) Revoke(_ context.Context, tenantID, inviteID string, now time.Time) (Invite, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	inv, ok := m.byID[inviteID]
	if !ok || inv.TenantID != tenantID {
		return Invite{}, ErrInviteNotFound
	}
	switch inv.Status(now) {
	case InviteAccepted:
		return Invite{}, ErrInviteUsed
	case InviteRevoked:
		return Invite{}, ErrInviteRevoked
	}
	inv.RevokedAt = now
	m.byID[inviteID] = inv
	return inv, nil
}

func (m *MemoryInviteStore) Accept(_ context.Context, hash []byte, subject string, now time.Time) (Invite, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	id, ok := m.byHash[hex.EncodeToString(hash)]
	if !ok {
		return Invite{}, ErrInviteNotFound
	}
	inv := m.byID[id]
	if err := inv.Usable(now); err != nil {
		return Invite{}, err
	}
	if members, ok := m.members[inv.TenantID]; ok && len(members) > 0 {
		return Invite{}, ErrAdminAlreadyExists
	}
	if m.members == nil {
		m.members = make(map[string]map[string]string)
	}
	if m.members[inv.TenantID] == nil {
		m.members[inv.TenantID] = make(map[string]string)
	}
	m.members[inv.TenantID][subject] = inv.RoleCode
	inv.AcceptedAt = now
	inv.AcceptedBy = subject
	m.byID[inv.ID] = inv
	return inv, nil
}

// Membership reports the role bound to a subject in a tenant (test support).
func (m *MemoryInviteStore) Membership(tenantID, subject string) (string, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	role, ok := m.members[tenantID][subject]
	return role, ok
}

// HasLiveInvite reports whether an unexpired pending invite exists (test support).
func (m *MemoryInviteStore) HasLiveInvite(tenantID, email string, now time.Time) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, inv := range m.byID {
		if inv.TenantID == tenantID && inv.Email == email && inv.Status(now) == InvitePending {
			return true
		}
	}
	return false
}
