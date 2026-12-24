package tenant

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/audit"
)

const (
	inviteTestTenant  = "11111111-1111-1111-1111-111111111111"
	inviteTestOther   = "33333333-3333-3333-3333-333333333333"
	inviteTestActor   = "22222222-2222-2222-2222-222222222222"
	inviteTestEmail   = "admin@example.test"
	inviteTestSubject = "subject-1"
)

type inviteAuditor struct{ events []audit.Event }

func (a *inviteAuditor) Append(_ context.Context, e audit.Event) (audit.Event, error) {
	a.events = append(a.events, e)
	return e, nil
}

func (a *inviteAuditor) actions() []string {
	out := make([]string, 0, len(a.events))
	for _, e := range a.events {
		out = append(out, e.Action)
	}
	return out
}

func newInviteHarness(t *testing.T) (*InviteService, *MemoryInviteStore, *inviteAuditor, *time.Time) {
	t.Helper()
	store := NewMemoryInviteStore()
	rec := &inviteAuditor{}
	clock := time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)
	svc := &InviteService{
		Invites: store,
		Auditor: rec,
		Now:     func() time.Time { return clock },
		TTL:     24 * time.Hour,
	}
	return svc, store, rec, &clock
}

func inviteAdmin() Principal {
	return Principal{Subject: inviteTestActor, Platform: true}
}

func mustCreateInvite(t *testing.T, svc *InviteService) (Invite, string) {
	t.Helper()
	inv, token, err := svc.Create(context.Background(), inviteAdmin(), inviteTestTenant, inviteTestEmail, RoleTenantAdmin)
	if err != nil {
		t.Fatalf("create invite: %v", err)
	}
	return inv, token
}

func TestInviteCreateStoresHashOnly(t *testing.T) {
	svc, store, rec, clock := newInviteHarness(t)
	inv, token := mustCreateInvite(t, svc)

	if token == "" {
		t.Fatal("expected a one-time token for delivery")
	}
	if inv.Email != inviteTestEmail {
		t.Fatalf("email: got %q want %q", inv.Email, inviteTestEmail)
	}
	if inv.RoleCode != RoleTenantAdmin {
		t.Fatalf("role: got %q want %q", inv.RoleCode, RoleTenantAdmin)
	}
	if len(inv.TokenHash) != sha256.Size {
		t.Fatalf("hash length: got %d want %d", len(inv.TokenHash), sha256.Size)
	}
	if bytes.Contains(inv.TokenHash, []byte(token)) {
		t.Fatal("token hash must not contain the clear-text token")
	}
	if got, want := inv.ExpiresAt, clock.Add(24*time.Hour); !got.Equal(want) {
		t.Fatalf("expiry: got %s want %s", got, want)
	}
	if got := inv.Status(*clock); got != InvitePending {
		t.Fatalf("status: got %q want %q", got, InvitePending)
	}

	// The clear-text token is not retrievable: only its hash is stored.
	if _, err := store.ByTokenHash(context.Background(), []byte(token)); !errors.Is(err, ErrInviteNotFound) {
		t.Fatalf("clear-text token lookup: got %v want ErrInviteNotFound", err)
	}
	if got := rec.actions(); len(got) != 1 || got[0] != "invite.create" {
		t.Fatalf("audit actions: got %v want [invite.create]", got)
	}
}

func TestInviteAcceptBindsTenantAdminOnce(t *testing.T) {
	svc, store, _, _ := newInviteHarness(t)
	_, token := mustCreateInvite(t, svc)

	accepted, err := svc.Accept(context.Background(), token, inviteTestSubject)
	if err != nil {
		t.Fatalf("accept: %v", err)
	}
	if accepted.AcceptedBy != inviteTestSubject {
		t.Fatalf("accepted_by: got %q want %q", accepted.AcceptedBy, inviteTestSubject)
	}
	if role, ok := store.Membership(inviteTestTenant, inviteTestSubject); !ok || role != RoleTenantAdmin {
		t.Fatalf("membership: got (%q,%v) want (%q,true)", role, ok, RoleTenantAdmin)
	}

	// Reuse of the same token must fail, including from another subject.
	if _, err := svc.Accept(context.Background(), token, "subject-2"); !errors.Is(err, ErrInviteUsed) {
		t.Fatalf("reuse: got %v want ErrInviteUsed", err)
	}
}

func TestInviteExpires(t *testing.T) {
	svc, _, _, clock := newInviteHarness(t)
	_, token := mustCreateInvite(t, svc)

	*clock = clock.Add(24 * time.Hour)
	if _, err := svc.Accept(context.Background(), token, inviteTestSubject); !errors.Is(err, ErrInviteExpired) {
		t.Fatalf("expired accept: got %v want ErrInviteExpired", err)
	}
}

func TestInviteTamperedTokenRejected(t *testing.T) {
	svc, _, _, _ := newInviteHarness(t)
	_, token := mustCreateInvite(t, svc)

	tampered := token[:len(token)-1] + "A"
	if tampered == token {
		tampered = token[:len(token)-1] + "B"
	}

	for name, candidate := range map[string]string{
		"tampered": tampered,
		"unknown":  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
		"empty":    "",
	} {
		t.Run(name, func(t *testing.T) {
			_, err := svc.Accept(context.Background(), candidate, inviteTestSubject)
			if name == "empty" {
				if !errors.Is(err, ErrInvalid) {
					t.Fatalf("empty token: got %v want ErrInvalid", err)
				}
				return
			}
			if !errors.Is(err, ErrInviteNotFound) {
				t.Fatalf("tampered token: got %v want ErrInviteNotFound", err)
			}
		})
	}

	// A tampered attempt must not consume the genuine token.
	if _, err := svc.Accept(context.Background(), token, inviteTestSubject); err != nil {
		t.Fatalf("genuine token after tampering: %v", err)
	}
}

func TestInviteRevokeBlocksAccept(t *testing.T) {
	svc, _, rec, _ := newInviteHarness(t)
	inv, token := mustCreateInvite(t, svc)

	revoked, err := svc.Revoke(context.Background(), inviteAdmin(), inviteTestTenant, inv.ID)
	if err != nil {
		t.Fatalf("revoke: %v", err)
	}
	if revoked.RevokedAt.IsZero() {
		t.Fatal("expected revoked_at to be set")
	}
	if _, err := svc.Accept(context.Background(), token, inviteTestSubject); !errors.Is(err, ErrInviteRevoked) {
		t.Fatalf("accept after revoke: got %v want ErrInviteRevoked", err)
	}
	if got := rec.actions(); len(got) != 2 || got[1] != "invite.revoke" {
		t.Fatalf("audit actions: got %v want [invite.create invite.revoke]", got)
	}
}

func TestInviteResendRevokesPrevToken(t *testing.T) {
	svc, store, rec, clock := newInviteHarness(t)
	first, firstToken := mustCreateInvite(t, svc)

	second, secondToken, err := svc.Resend(context.Background(), inviteAdmin(), inviteTestTenant, first.ID)
	if err != nil {
		t.Fatalf("resend: %v", err)
	}
	if second.ID == first.ID {
		t.Fatal("resend must issue a new invite")
	}
	if secondToken == firstToken {
		t.Fatal("resend must issue a new token")
	}
	if second.Email != first.Email || second.RoleCode != first.RoleCode {
		t.Fatal("resend must keep the original terms")
	}
	if store.HasLiveInvite(inviteTestTenant, inviteTestEmail, *clock) != true {
		t.Fatal("expected exactly the reissued invite to be live")
	}

	if _, err := svc.Accept(context.Background(), firstToken, inviteTestSubject); !errors.Is(err, ErrInviteRevoked) {
		t.Fatalf("old token: got %v want ErrInviteRevoked", err)
	}
	if _, err := svc.Accept(context.Background(), secondToken, inviteTestSubject); err != nil {
		t.Fatalf("new token: %v", err)
	}

	want := []string{"invite.create", "invite.revoke", "invite.create", "invite.accept"}
	if got := rec.actions(); strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("audit actions: got %v want %v", got, want)
	}
}

func TestTenantPrincipalCannotManageInvites(t *testing.T) {
	svc, _, _, _ := newInviteHarness(t)
	tenantPrincipal := Principal{Subject: inviteTestActor, Platform: false}

	if _, _, err := svc.Create(context.Background(), tenantPrincipal, inviteTestTenant, inviteTestEmail, RoleTenantAdmin); !errors.Is(err, ErrForbidden) {
		t.Fatalf("create: got %v want ErrForbidden", err)
	}
	if _, err := svc.List(context.Background(), tenantPrincipal, inviteTestTenant); !errors.Is(err, ErrForbidden) {
		t.Fatalf("list: got %v want ErrForbidden", err)
	}
	if _, err := svc.Revoke(context.Background(), tenantPrincipal, inviteTestTenant, "00000000-0000-0000-0000-000000000001"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("revoke: got %v want ErrForbidden", err)
	}
	if _, _, err := svc.Resend(context.Background(), tenantPrincipal, inviteTestTenant, "00000000-0000-0000-0000-000000000001"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("resend: got %v want ErrForbidden", err)
	}
}

func TestPlatformRolesCannotBeInvited(t *testing.T) {
	svc, _, _, _ := newInviteHarness(t)

	for _, role := range []string{"super_admin", "platform_support", "platform_billing", "platform_security", "principal", ""} {
		if _, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestTenant, inviteTestEmail, role); !errors.Is(err, ErrInviteRole) {
			t.Fatalf("role %q: got %v want ErrInviteRole", role, err)
		}
	}

	// Case and spacing do not bypass the guard.
	if _, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestTenant, inviteTestEmail, "  Super_Admin "); !errors.Is(err, ErrInviteRole) {
		t.Fatal("mixed-case platform role must be rejected")
	}
}

func TestInviteAuditCarriesNoTokenOrEmail(t *testing.T) {
	svc, _, rec, _ := newInviteHarness(t)
	inv, token := mustCreateInvite(t, svc)
	if _, err := svc.Accept(context.Background(), token, inviteTestSubject); err != nil {
		t.Fatalf("accept: %v", err)
	}

	if len(rec.events) != 2 {
		t.Fatalf("events: got %d want 2", len(rec.events))
	}
	for _, e := range rec.events {
		for field, value := range map[string]string{
			"actor": e.Actor, "target_type": e.TargetType, "target_id": e.TargetID,
			"reason": e.Reason, "request_id": e.RequestID,
		} {
			if strings.Contains(value, "@") || strings.Contains(value, token) {
				t.Fatalf("%s leaks invitee data: %q", field, value)
			}
		}
		if e.TargetID != inv.ID {
			t.Fatalf("target id: got %q want %q", e.TargetID, inv.ID)
		}
		if e.Tenant != inviteTestTenant {
			t.Fatalf("tenant: got %q want %q", e.Tenant, inviteTestTenant)
		}
	}
}

func TestInviteTTLClamped(t *testing.T) {
	svc, _, _, clock := newInviteHarness(t)

	svc.TTL = time.Minute
	inv, _ := mustCreateInvite(t, svc)
	if got, want := inv.ExpiresAt, clock.Add(minInviteTTL); !got.Equal(want) {
		t.Fatalf("minimum ttl: got %s want %s", got, want)
	}

	svc.TTL = 0 // default
	if _, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestOther, "second@example.test", RoleTenantAdmin); err != nil {
		t.Fatalf("default ttl: %v", err)
	}
	defaults, err := svc.List(context.Background(), inviteAdmin(), inviteTestOther)
	if err != nil || len(defaults) != 1 {
		t.Fatalf("list: %v (%d rows)", err, len(defaults))
	}
	if got, want := defaults[0].ExpiresAt, clock.Add(defaultInviteTTL); !got.Equal(want) {
		t.Fatalf("default ttl: got %s want %s", got, want)
	}

	svc.TTL = 30 * 24 * time.Hour
	clamped, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestOther, "third@example.test", RoleTenantAdmin)
	if err != nil {
		t.Fatalf("maximum ttl: %v", err)
	}
	if got, want := clamped.ExpiresAt, clock.Add(maxInviteTTL); !got.Equal(want) {
		t.Fatalf("maximum ttl: got %s want %s", got, want)
	}
}

func TestInviteEmailNormalization(t *testing.T) {
	svc, _, _, _ := newInviteHarness(t)

	inv, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestTenant, "  Admin@Example.TEST ", RoleTenantAdmin)
	if err != nil {
		t.Fatalf("normalized create: %v", err)
	}
	if inv.Email != inviteTestEmail {
		t.Fatalf("email: got %q want %q", inv.Email, inviteTestEmail)
	}

	for _, bad := range []string{"", "no-at", "a@b", "@example.test", "two@@example.test", "a b@example.test", "a@example."} {
		if _, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestOther, bad, RoleTenantAdmin); !errors.Is(err, ErrInviteEmail) {
			t.Fatalf("email %q: got %v want ErrInviteEmail", bad, err)
		}
	}
}

func TestInviteOneLivePerAddress(t *testing.T) {
	svc, _, _, clock := newInviteHarness(t)
	first, _ := mustCreateInvite(t, svc)

	if _, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestTenant, "ADMIN@example.test", RoleTenantAdmin); !errors.Is(err, ErrInviteExists) {
		t.Fatalf("duplicate live invite: got %v want ErrInviteExists", err)
	}

	// After revocation the same address may be invited again.
	if _, err := svc.Revoke(context.Background(), inviteAdmin(), inviteTestTenant, first.ID); err != nil {
		t.Fatalf("revoke: %v", err)
	}
	if _, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestTenant, inviteTestEmail, RoleTenantAdmin); err != nil {
		t.Fatalf("invite after revoke: %v", err)
	}
	if storeLive := svc.Invites.(*MemoryInviteStore).HasLiveInvite(inviteTestTenant, inviteTestEmail, *clock); !storeLive {
		t.Fatal("expected one live invite after re-issue")
	}
}

func TestInviteAcceptRequiresSubjectAndStore(t *testing.T) {
	svc, _, _, _ := newInviteHarness(t)
	_, token := mustCreateInvite(t, svc)

	if _, err := svc.Accept(context.Background(), token, "   "); !errors.Is(err, ErrInviteSubject) {
		t.Fatalf("blank subject: got %v want ErrInviteSubject", err)
	}

	empty := &InviteService{}
	if _, err := empty.Accept(context.Background(), token, inviteTestSubject); !errors.Is(err, ErrNoStore) {
		t.Fatalf("no store: got %v want ErrNoStore", err)
	}
}

func TestInviteListScopedToTenant(t *testing.T) {
	svc, _, _, _ := newInviteHarness(t)
	_, _ = mustCreateInvite(t, svc)
	if _, _, err := svc.Create(context.Background(), inviteAdmin(), inviteTestOther, "other@example.test", RoleTenantAdmin); err != nil {
		t.Fatalf("second tenant invite: %v", err)
	}

	rows, err := svc.List(context.Background(), inviteAdmin(), inviteTestTenant)
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 1 || rows[0].TenantID != inviteTestTenant {
		t.Fatalf("tenant scope: got %d rows for %s", len(rows), inviteTestTenant)
	}
	if _, err := svc.List(context.Background(), inviteAdmin(), "not-a-uuid"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid tenant id: got %v want ErrInvalid", err)
	}
}
