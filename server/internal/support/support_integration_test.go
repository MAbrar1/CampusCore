//go:build integration

package support

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"testing"
	"time"

	"campuscore/server/internal/audit"
	"campuscore/server/internal/testsupport"
)

func TestPostgresSupportGrantExpiryRevocationAndTransparency(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)

	// The tenant's current Admin and a second platform operator acting as support.
	adminSubject := testsupport.UUID()
	supportSubject := testsupport.UUID()
	var operatorID string
	if err := db.QueryRow(`SELECT id::text FROM platform.platform_users WHERE subject_id = $1`, operator).Scan(&operatorID); err != nil {
		t.Fatalf("operator id: %v", err)
	}
	for _, subject := range []string{adminSubject, supportSubject} {
		if _, err := db.Exec(`
			INSERT INTO platform.platform_users (id, subject_id, email_normalized, display_name, status, mfa_level)
			VALUES ($1::uuid, $2, $3, 'Support Test', 'active', 'mfa')`,
			testsupport.UUID(), subject, "support-"+subject[:8]+"@example.invalid"); err != nil {
			t.Fatalf("platform user: %v", err)
		}
	}
	if _, err := db.Exec(`
		INSERT INTO platform.tenant_admins (tenant_id, principal_subject_id, status, created_by_platform_user_id)
		VALUES ($1::uuid, $2, 'active', $3::uuid)`, tenantID, adminSubject, operatorID); err != nil {
		t.Fatalf("tenant admin: %v", err)
	}

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	auditStore, err := audit.NewPostgres(url, "platform")
	if err != nil {
		t.Fatalf("audit: %v", err)
	}
	defer auditStore.Close()

	clock := time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)
	svc := &Service{
		Store: store, Audit: auditStore,
		Log: slog.New(slog.NewTextHandler(io.Discard, nil)),
		Now: func() time.Time { return clock },
	}
	ctx := context.Background()
	adminPrincipal := Principal{Subject: adminSubject, TenantID: tenantID, Permissions: []string{"*"}}

	if ok, err := store.IsTenantAdmin(ctx, tenantID, adminSubject); err != nil || !ok {
		t.Fatalf("admin membership: %v %v", ok, err)
	}

	// A platform user who is not the tenant's Admin cannot grant.
	other := Principal{Subject: operator, TenantID: tenantID, Permissions: []string{"*"}}
	if _, err := svc.Grant(ctx, other, GrantInput{
		TenantID: tenantID, OperatorSubject: supportSubject,
		Scope: []string{"tenant.read"}, Minutes: 30, Reason: "should be refused",
	}); !errors.Is(err, ErrNotTenantAdmin) {
		t.Fatalf("non-admin grant: %v", err)
	}

	session, err := svc.Grant(ctx, adminPrincipal, GrantInput{
		TenantID: tenantID, OperatorSubject: supportSubject,
		Scope: []string{"tenant.read", "students.read"}, Minutes: 60,
		Reason: "vendor fixing the report export",
	})
	if err != nil {
		t.Fatalf("grant: %v", err)
	}
	if session.OperatorSubject != supportSubject || !session.ExpiresAt.Equal(clock.Add(time.Hour)) {
		t.Fatalf("session: %+v", session)
	}

	// The operator can read what was granted and nothing else.
	if _, err := svc.Check(ctx, supportSubject, tenantID, "students.read"); err != nil {
		t.Fatalf("allowed: %v", err)
	}
	if _, err := svc.Check(ctx, supportSubject, tenantID, "finance.read"); !errors.Is(err, ErrOutOfScope) {
		t.Fatalf("out of scope: %v", err)
	}

	// Expiry denies at once, without touching the row.
	clock = clock.Add(time.Hour)
	if _, err := svc.Check(ctx, supportSubject, tenantID, "students.read"); !errors.Is(err, ErrNoGrant) {
		t.Fatalf("expired: %v", err)
	}

	// A fresh grant, then an immediate revocation.
	clock = clock.Add(time.Minute)
	second, err := svc.Grant(ctx, adminPrincipal, GrantInput{
		TenantID: tenantID, OperatorSubject: supportSubject,
		Scope: []string{"tenant.read"}, Minutes: 30, Reason: "follow-up on the export",
	})
	if err != nil {
		t.Fatalf("second grant: %v", err)
	}
	revoked, err := svc.Revoke(ctx, adminPrincipal, tenantID, second.ID)
	if err != nil || revoked.RevokedAt == nil {
		t.Fatalf("revoke: %+v %v", revoked, err)
	}
	if _, err := svc.Check(ctx, supportSubject, tenantID, "tenant.read"); !errors.Is(err, ErrNoGrant) {
		t.Fatalf("after revoke: %v", err)
	}

	// The tenant reads back every event from the real audit chain.
	logPrincipal := Principal{Subject: adminSubject, TenantID: tenantID, Permissions: []string{"support.read"}}
	events, err := svc.Transparency(ctx, logPrincipal, tenantID)
	if err != nil {
		t.Fatalf("transparency: %v", err)
	}
	seen := map[string]int{}
	for _, e := range events {
		seen[e.Action]++
	}
	if seen[auditGrant] != 2 || seen[auditAccess] < 1 || seen[auditRevoke] != 1 {
		t.Fatalf("transparency events: %v", seen)
	}
}
