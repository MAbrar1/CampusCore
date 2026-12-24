//go:build integration

package brand

import (
	"context"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func TestPostgresBrandSurvivesRestartAndRollback(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	runtimeURL := testsupport.RuntimeURL(t, url)
	ctx := context.Background()
	now := time.Date(2026, 12, 16, 10, 0, 0, 0, time.UTC)

	openStore := func() *PostgresStore {
		store, err := NewPostgres(runtimeURL)
		if err != nil {
			t.Fatalf("store: %v", err)
		}
		return store
	}
	newService := func(store *PostgresStore) *Service {
		return &Service{Store: store, Now: func() time.Time { return now }}
	}
	input := func(name, color string) PublishInput {
		return PublishInput{
			TenantID: tenant, NameLatin: name, NameUrdu: "النور پبلک سکول",
			LogoURL: "tenant/logo.png", PrimaryColor: color,
			ReceiptFooter: "Fee receipt footer", IDFooter: "ID card footer", Actor: "admin-1",
		}
	}

	// First process: one publish; a low-contrast publish is refused and not stored.
	store := openStore()
	svc := newService(store)
	bad := input("Bad Colour", "#F0CF7A")
	if _, err := svc.Publish(ctx, bad); !errors.Is(err, ErrContrast) {
		t.Fatalf("low contrast publish = %v, want ErrContrast", err)
	}
	first, err := svc.Publish(ctx, input("First School", "#0B6B58"))
	if err != nil {
		t.Fatalf("first publish: %v", err)
	}
	if first.Version != 1 || !first.Active {
		t.Fatalf("first = %+v", first)
	}
	now = now.Add(time.Hour)
	second, err := svc.Publish(ctx, input("Second School", "#064E3B"))
	if err != nil {
		t.Fatalf("second publish: %v", err)
	}
	if second.Version != 2 || !second.Active {
		t.Fatalf("second = %+v", second)
	}
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	// Second process: both versions and the active pointer survive the restart.
	store = openStore()
	defer store.Close()
	svc = newService(store)
	versions, err := svc.List(ctx, tenant)
	if err != nil {
		t.Fatalf("list after restart: %v", err)
	}
	if len(versions) != 2 || versions[0].Version != 1 || versions[0].Active ||
		versions[1].Version != 2 || !versions[1].Active {
		t.Fatalf("versions after restart = %+v", versions)
	}
	active, err := svc.Active(ctx, tenant)
	if err != nil || active.Version != 2 || active.NameLatin != "Second School" {
		t.Fatalf("active after restart = %+v, %v", active, err)
	}

	// Rollback appends an activation, restores version 1, and survives another restart.
	rolled, err := svc.Rollback(ctx, tenant, 1, "admin-2")
	if err != nil {
		t.Fatalf("rollback: %v", err)
	}
	if rolled.Version != 1 || !rolled.Active || rolled.NameLatin != "First School" {
		t.Fatalf("rolled = %+v", rolled)
	}
	if err := store.Close(); err != nil {
		t.Fatalf("second close: %v", err)
	}
	store = openStore()
	svc = newService(store)
	active, err = svc.Active(ctx, tenant)
	if err != nil || active.Version != 1 || active.NameLatin != "First School" {
		t.Fatalf("active after rollback restart = %+v, %v", active, err)
	}
	if _, err := svc.Rollback(ctx, tenant, 99, "admin-2"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown rollback = %v, want ErrNotFound", err)
	}

	// Another tenant has no versions and cannot read this tenant's brand.
	other := testsupport.UUID()
	if _, err := svc.Active(ctx, other); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other tenant active = %v, want ErrNotFound", err)
	}

	var versionRows, activationRows, rollbackActorRows int
	if err := owner.QueryRowContext(ctx, `
		SELECT count(*) FROM school.brand_versions WHERE tenant_id = $1::uuid`, tenant).Scan(&versionRows); err != nil {
		t.Fatalf("count versions: %v", err)
	}
	if err := owner.QueryRowContext(ctx, `
		SELECT count(*) FROM school.brand_activations WHERE tenant_id = $1::uuid`, tenant).Scan(&activationRows); err != nil {
		t.Fatalf("count activations: %v", err)
	}
	if err := owner.QueryRowContext(ctx, `
		SELECT count(*) FROM school.brand_activations
		WHERE tenant_id = $1::uuid AND action = 'rollback' AND activated_by = 'admin-2'`, tenant).Scan(&rollbackActorRows); err != nil {
		t.Fatalf("count rollback actor: %v", err)
	}
	if versionRows != 2 || activationRows != 3 || rollbackActorRows != 1 {
		t.Fatalf("rows versions=%d activations=%d rollbackActors=%d, want 2/3/1",
			versionRows, activationRows, rollbackActorRows)
	}
	if _, err := owner.ExecContext(ctx, `
		UPDATE school.brand_versions SET name_latin = 'Tampered' WHERE tenant_id = $1::uuid`, tenant); err == nil {
		t.Fatal("brand version update succeeded; versions must be immutable")
	}
	if _, err := owner.ExecContext(ctx, `
		UPDATE school.brand_activations SET activated_by = 'Tampered' WHERE tenant_id = $1::uuid`, tenant); err == nil {
		t.Fatal("brand activation update succeeded; history must be append-only")
	}
}
