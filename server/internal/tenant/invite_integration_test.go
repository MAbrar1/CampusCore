//go:build integration

package tenant

import (
	"context"
	"errors"
	"testing"

	"campuscore/server/internal/testsupport"
)

func TestPostgresInviteLifecycleIsSingleUse(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)

	store, err := NewPostgresInviteStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	svc := &InviteService{Invites: store}
	ctx := context.Background()
	platform := Principal{Subject: operator, Platform: true}

	inv, token, err := svc.Create(ctx, platform, tenantID, "Admin@Example.Invalid", RoleTenantAdmin)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if inv.Email != "admin@example.invalid" || token == "" {
		t.Fatalf("invite: %+v token len %d", inv, len(token))
	}
	if _, _, err := svc.Create(ctx, platform, tenantID, "admin@example.invalid", RoleTenantAdmin); !errors.Is(err, ErrInviteExists) {
		t.Fatalf("duplicate invite: %v", err)
	}

	// Only an authenticated subject can redeem, and only once.
	if _, err := svc.Accept(ctx, token, ""); !errors.Is(err, ErrInviteSubject) {
		t.Fatalf("accept without subject: %v", err)
	}
	invitee := testsupport.UUID()
	accepted, err := svc.Accept(ctx, token, invitee)
	if err != nil {
		t.Fatalf("accept: %v", err)
	}
	if accepted.AcceptedAt.IsZero() || accepted.Status(svc.now()) != InviteAccepted {
		t.Fatalf("accepted: %+v", accepted)
	}
	if _, err := svc.Accept(ctx, token, testsupport.UUID()); !errors.Is(err, ErrInviteUsed) {
		t.Fatalf("second accept: %v", err)
	}
	if _, err := svc.Revoke(ctx, platform, tenantID, inv.ID); !errors.Is(err, ErrInviteRevoked) && !errors.Is(err, ErrInviteUsed) {
		t.Fatalf("revoke accepted: %v", err)
	}

	// The history is durable and newest first.
	fresh, err := NewPostgresInviteStore(url)
	if err != nil {
		t.Fatalf("fresh store: %v", err)
	}
	defer fresh.Close()
	rows, err := (&InviteService{Invites: fresh}).List(ctx, platform, tenantID)
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(rows) != 1 || rows[0].AcceptedBy != invitee {
		t.Fatalf("history: %+v", rows)
	}
}

func TestPostgresInviteRevokeAndResend(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)

	store, err := NewPostgresInviteStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &InviteService{Invites: store}
	ctx := context.Background()
	platform := Principal{Subject: operator, Platform: true}

	inv, firstToken, err := svc.Create(ctx, platform, tenantID, "admin@example.invalid", RoleTenantAdmin)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	resent, secondToken, err := svc.Resend(ctx, platform, tenantID, inv.ID)
	if err != nil {
		t.Fatalf("resend: %v", err)
	}
	if firstToken == secondToken {
		t.Fatal("resend must issue a new token")
	}
	if _, err := svc.Accept(ctx, firstToken, testsupport.UUID()); !errors.Is(err, ErrInviteRevoked) {
		t.Fatalf("old token after resend: %v", err)
	}
	if _, err := svc.Revoke(ctx, platform, tenantID, resent.ID); err != nil {
		t.Fatalf("revoke: %v", err)
	}
	if _, err := svc.Accept(ctx, secondToken, testsupport.UUID()); !errors.Is(err, ErrInviteRevoked) {
		t.Fatalf("revoked token: %v", err)
	}
}
