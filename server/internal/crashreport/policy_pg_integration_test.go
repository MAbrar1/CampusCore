//go:build integration

package crashreport

import (
	"context"
	"testing"

	"campuscore/server/internal/testsupport"
)

func TestPostgresPolicyStorePerTenant(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantA := testsupport.SeedTenant(t, db, operator)
	tenantB := testsupport.SeedTenant(t, db, operator)
	testsupport.Cleanup(t, db, tenantA)
	testsupport.Cleanup(t, db, tenantB)

	store, err := NewPostgresPolicyStore(url)
	if err != nil {
		t.Fatalf("policy store: %v", err)
	}
	defer store.Close()
	ctx := context.Background()

	if allowed, err := store.Allowed(ctx, tenantA); err != nil || !allowed {
		t.Fatalf("default policy = %v %v, want true", allowed, err)
	}
	if err := store.SetAllowed(ctx, tenantA, false); err != nil {
		t.Fatalf("set false: %v", err)
	}
	if allowed, err := store.Allowed(ctx, tenantA); err != nil || allowed {
		t.Fatalf("tenant A policy = %v %v, want false", allowed, err)
	}
	if allowed, err := store.Allowed(ctx, tenantB); err != nil || !allowed {
		t.Fatalf("tenant B policy = %v %v, want true", allowed, err)
	}
	if err := store.SetAllowed(ctx, tenantA, true); err != nil {
		t.Fatalf("set true: %v", err)
	}
	if allowed, err := store.Allowed(ctx, tenantA); err != nil || !allowed {
		t.Fatalf("tenant A policy after allow = %v %v, want true", allowed, err)
	}
}
