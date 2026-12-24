//go:build integration

package device

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/entitlement"
	"campuscore/server/internal/lease"
	"campuscore/server/internal/testsupport"
)

func TestPostgresDeviceEnrolmentLeaseAndRevocation(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)

	// A branch for the device binding; the schema requires an operator who assigned it.
	var branchID string
	if err := db.QueryRow(`
		INSERT INTO platform.tenant_branches
			(tenant_id, branch_code, branch_name, timezone_id, status, assigned_by)
		SELECT $1::uuid, 'main', 'Main Campus', 'Asia/Karachi', 'active', u.id
		FROM platform.platform_users u WHERE u.subject_id = $2
		RETURNING id::text`, tenantID, operator).Scan(&branchID); err != nil {
		t.Fatalf("branch: %v", err)
	}

	entStore, err := entitlement.NewPostgresStore(url)
	if err != nil {
		t.Fatalf("entitlement store: %v", err)
	}
	defer entStore.Close()
	entSvc := &entitlement.Service{
		Store:  entStore,
		Signer: &entitlement.HMACSigner{Key: []byte("device-integration-signing-key-32b")},
	}
	plan := entitlement.Plan{
		Code:     "standard",
		Limits:   entitlement.Limits{Students: 300, Branches: 2, Desktops: 4, Mobiles: 6, StorageGB: 10},
		Features: map[string]bool{"messaging": false, "watermark": true},
	}
	if _, err := entSvc.Publish(context.Background(), tenantID, plan, "plan"); err != nil {
		t.Fatalf("publish: %v", err)
	}

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("device store: %v", err)
	}
	defer store.Close()

	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("key: %v", err)
	}
	now := time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)
	svc := &Service{
		Store: store, Entitlements: entSvc,
		SigningKey: priv, KeyID: "lease-it", MaxOfflineHours: 48,
		Now: func() time.Time { return now },
	}
	ctx := context.Background()
	platform := Principal{Subject: operator, Platform: true}

	dev, err := svc.Enrol(ctx, platform, EnrolInput{
		TenantID: tenantID, BranchID: branchID, Kind: KindWindowsDesktop, PublicKey: pub,
	})
	if err != nil {
		t.Fatalf("enrol: %v", err)
	}

	// Re-enrolling the same key is refused by the unique fingerprint.
	if _, err := svc.Enrol(ctx, platform, EnrolInput{
		TenantID: tenantID, BranchID: branchID, Kind: KindAndroid, PublicKey: pub,
	}); !errors.Is(err, ErrExists) {
		t.Fatalf("duplicate key: %v", err)
	}

	loaded, err := store.Get(ctx, tenantID, dev.ID)
	if err != nil || loaded.BranchID != branchID || loaded.Status != StatusActive {
		t.Fatalf("loaded: %+v %v", loaded, err)
	}

	token, claims, err := svc.IssueLease(ctx, platform, tenantID, dev.ID)
	if err != nil {
		t.Fatalf("lease: %v", err)
	}
	if claims.EntitlementVersion != 1 || claims.Kid != "lease-it" {
		t.Fatalf("claims: %+v", claims)
	}
	if len(claims.Branches) != 1 || claims.Branches[0] != branchID {
		t.Fatalf("branch scope: %v", claims.Branches)
	}

	// The lease record is durable and signed.
	var seq int64
	var hashLen int
	if err := db.QueryRow(`
		SELECT lease_seq, octet_length(claims_hash) FROM platform.offline_leases
		WHERE tenant_id = $1::uuid AND device_id = $2::uuid ORDER BY lease_seq DESC LIMIT 1`,
		tenantID, dev.ID).Scan(&seq, &hashLen); err != nil {
		t.Fatalf("lease row: %v", err)
	}
	if seq != 1 || hashLen != 32 {
		t.Fatalf("lease row: seq %d hash %d", seq, hashLen)
	}

	kr := lease.NewKeyring()
	if err := kr.Add("lease-it", pub, lease.KeyActive, time.Time{}); err != nil {
		t.Fatalf("keyring: %v", err)
	}
	if decision, err := lease.Check(token, kr, lease.Expect{Tenant: tenantID, Device: dev.ID}, now, now); err != nil || decision.Mode != lease.ReadWrite {
		t.Fatalf("fresh lease: %+v %v", decision, err)
	}
	if cloned, _ := lease.Check(token, kr, lease.Expect{Tenant: tenantID, Device: "another"}, now, now); cloned.Reason != lease.ReasonDevice {
		t.Fatalf("cloned lease: %+v", cloned)
	}

	// A heartbeat records last-seen and reports the same gates as the lease.
	beat, err := svc.Heartbeat(ctx, platform, tenantID, dev.ID)
	if err != nil || beat.EntitlementVersion != 1 || beat.RevocationEpoch != 0 {
		t.Fatalf("heartbeat: %+v %v", beat, err)
	}
	var lastSeen sql.NullTime
	if err := db.QueryRow(`SELECT last_seen_at FROM platform.devices WHERE id = $1::uuid`, dev.ID).Scan(&lastSeen); err != nil || !lastSeen.Valid {
		t.Fatalf("last_seen_at: %v %v", lastSeen, err)
	}

	revoked, epoch, err := svc.Revoke(ctx, platform, tenantID, dev.ID)
	if err != nil || revoked.Status != StatusRevoked || epoch != 1 {
		t.Fatalf("revoke: %+v epoch %d err %v", revoked, epoch, err)
	}
	var storedEpoch int64
	if err := db.QueryRow(`SELECT epoch FROM platform.revocation_epochs WHERE tenant_id = $1::uuid`, tenantID).Scan(&storedEpoch); err != nil || storedEpoch != 1 {
		t.Fatalf("stored epoch: %d %v", storedEpoch, err)
	}
	if decision, _ := lease.Check(token, kr,
		lease.Expect{Tenant: tenantID, Device: dev.ID, MinRevocationEpoch: epoch}, now, now); decision.Reason != lease.ReasonRevoked {
		t.Fatalf("revoked lease: %+v", decision)
	}
	if _, _, err := svc.IssueLease(ctx, platform, tenantID, dev.ID); !errors.Is(err, ErrRevoked) {
		t.Fatalf("issue after revoke: %v", err)
	}
}
