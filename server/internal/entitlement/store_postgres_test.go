//go:build integration

package entitlement

import (
	"context"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

type pgClock struct{ at time.Time }

func (c *pgClock) Now() time.Time { return c.at }

func TestPostgresSnapshotPublishAndCaps(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantID)

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	clock := &pgClock{at: time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC)}
	svc := &Service{
		Store:  store,
		Signer: &HMACSigner{Key: []byte("integration-signing-key-32-bytes!!")},
		Now:    clock.Now,
	}
	ctx := context.Background()

	if _, err := svc.Get(ctx, tenantID); !errors.Is(err, ErrNoSnapshot) {
		t.Fatalf("before publish: %v", err)
	}

	plan := Plan{
		Code: "standard",
		Limits: Limits{
			Students: 400, Branches: 3, Desktops: 4, Mobiles: 6, StorageGB: 10,
		},
		Features:    map[string]bool{"live_payments": true},
		Permissions: []string{"branch.request", "cash.close"},
	}
	first, err := svc.Publish(ctx, tenantID, plan, "plan")
	if err != nil {
		t.Fatalf("publish: %v", err)
	}
	if first.Version != 1 || first.Hash != HashOf(plan) || first.KeyID == "" {
		t.Fatalf("first: %+v", first)
	}

	// A restart must read the same signed snapshot, hash included.
	fresh, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("fresh: %v", err)
	}
	defer fresh.Close()
	reloaded, err := (&Service{Store: fresh}).Get(ctx, tenantID)
	if err != nil {
		t.Fatalf("reload: %v", err)
	}
	if reloaded.Hash != first.Hash || reloaded.Limits.Branches != 3 || reloaded.KeyID != first.KeyID {
		t.Fatalf("reloaded: %+v want %+v", reloaded, first)
	}

	// The limit rows feed the branch quota: the same number appears there.
	var raw []byte
	if err := db.QueryRow(`
		SELECT value_json FROM platform.tenant_entitlements
		WHERE tenant_id = $1::uuid AND entitlement_key = 'branches'`, tenantID).Scan(&raw); err != nil {
		t.Fatalf("entitlement row: %v", err)
	}
	if string(raw) != `{"limit": 3}` {
		t.Fatalf("branches row: %s", raw)
	}

	// Cap boundaries: at the cap is allowed, over is refused with the cap named.
	if err := svc.EnsureCap(ctx, tenantID, CapBranches, 2, 1); err != nil {
		t.Fatalf("at cap: %v", err)
	}
	err = svc.EnsureCap(ctx, tenantID, CapBranches, 3, 1)
	var capErr *CapError
	if !errors.As(err, &capErr) || capErr.Limit != 3 || capErr.Cap != CapBranches {
		t.Fatalf("over cap: %#v", err)
	}

	// In-transaction check runs under the same lock as publishing.
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	if err := svc.EnsureCapTx(ctx, tx, tenantID, CapBranches, 3, 1); !errors.Is(err, ErrCap) {
		t.Fatalf("tx over cap: %v", err)
	}
	_ = tx.Rollback()

	// A successful in-transaction check lets the caller write its row before committing.
	tx, err = db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	if err := svc.EnsureCapTx(ctx, tx, tenantID, CapBranches, 2, 1); err != nil {
		t.Fatalf("tx at cap: %v", err)
	}
	var created int
	if err := tx.QueryRow(`SELECT count(*) FROM platform.tenant_branches WHERE tenant_id = $1::uuid`, tenantID).Scan(&created); err != nil {
		t.Fatalf("count: %v", err)
	}
	if created != 0 {
		t.Fatalf("unexpected branches: %d", created)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}

	// Publishing again without changing limits keeps the hash and bumps the version.
	second, err := svc.Publish(ctx, tenantID, plan, "plan")
	if err != nil {
		t.Fatalf("republish: %v", err)
	}
	if second.Version != 2 || second.Hash != first.Hash {
		t.Fatalf("second: %+v", second)
	}

	// Lowering a limit changes the hash and immediately constrains the cap.
	tight := plan
	tight.Limits.Students = 300
	third, err := svc.Publish(ctx, tenantID, tight, "super_admin_override")
	if err != nil {
		t.Fatalf("tighten: %v", err)
	}
	if third.Hash == first.Hash || third.Source != "super_admin_override" {
		t.Fatalf("third: %+v", third)
	}
	if err := svc.EnsureCap(ctx, tenantID, CapStudents, 300, 1); !errors.Is(err, ErrCap) {
		t.Fatalf("tightened cap: %v", err)
	}

	// A snapshot row cannot exist unsigned.
	if _, err := db.Exec(`
		INSERT INTO platform.entitlement_snapshots
			(tenant_id, version, policy_hash, payload_json, key_id, signature)
		VALUES ($1::uuid, 99, '\x00'::bytea, '{}'::jsonb, '', NULL)`, tenantID); err == nil {
		t.Fatal("an unsigned snapshot was accepted")
	}
}
