//go:build integration

package desktopworkspace

import (
	"context"
	"database/sql"
	"testing"

	"campuscore/server/internal/testsupport"
)

func seedDesktopWorkspaceBranch(t *testing.T, db *sql.DB, tenant, branch string) {
	t.Helper()
	if _, err := db.Exec(`
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Desktop Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "d"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
}

func TestPostgresFirstSyncEntitlementRLSAndPriorityOrder(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	operator := testsupport.SeedOperator(t, owner)
	tenant := testsupport.SeedTenant(t, owner, operator)
	branch := testsupport.UUID()
	otherBranch := testsupport.UUID()
	device := testsupport.UUID()
	seedDesktopWorkspaceBranch(t, owner, tenant, branch)
	seedDesktopWorkspaceBranch(t, owner, tenant, otherBranch)
	t.Cleanup(func() {
		_, _ = owner.Exec(`DELETE FROM school.sync_inbox WHERE tenant_id = $1::uuid`, tenant)
		_, _ = owner.Exec(`DELETE FROM platform.entitlement_snapshots WHERE tenant_id = $1::uuid`, tenant)
		_, _ = owner.Exec(`DELETE FROM school.branches WHERE tenant_id = $1::uuid`, tenant)
	})
	testsupport.Cleanup(t, owner, tenant)

	// Publish one entitlement snapshot with the desktop workspace feature.
	if _, err := owner.Exec(`
		INSERT INTO platform.entitlement_snapshots
		  (tenant_id, version, policy_hash, payload_json, key_id, signature)
		VALUES ($1::uuid, 1, $2, $3::jsonb, 'test-key', $4)`,
		tenant, []byte{1, 2, 3},
		`{"planCode":"standard","limits":{"students":300,"branches":2,"desktops":3,"mobiles":2,"storage_gb":10},"features":{"desktop_workspace":true},"permissions":["sync.read"]}`,
		[]byte{4, 5, 6}); err != nil {
		t.Fatalf("seed entitlement: %v", err)
	}

	insert := func(operationID, targetBranch, entityType, entityID string, commit int64, payload string) {
		t.Helper()
		if _, err := owner.Exec(`
			INSERT INTO school.sync_inbox
			  (tenant_id, operation_id, branch_id, device_id, device_sequence, actor_id,
			   entity_type, entity_id, operation_type, payload_json, payload_sha256,
			   disposition, revision, commit_index)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, 'actor-1',
			        $6, $7, 'create', $8::jsonb, $9, 'ACCEPTED', 1, $5)`,
			tenant, operationID, targetBranch, device, commit, entityType, entityID,
			payload, []byte("0123456789abcdef0123456789abcdef")); err != nil {
			t.Fatalf("seed change %s: %v", entityType, err)
		}
	}
	insert(testsupport.UUID(), branch, "audit_log", "h1", 1, `{"n":1}`)
	insert(testsupport.UUID(), branch, "student", "s1", 2, `{"n":2}`)
	insert(testsupport.UUID(), branch, "fee_voucher", "f1", 3, `{"n":3}`)
	insert(testsupport.UUID(), branch, "timetable", "c1", 4, `{"n":4}`)
	insert(testsupport.UUID(), otherBranch, "timetable", "x1", 5, `{"n":5}`)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	ctx := context.Background()

	ent, err := store.Entitlement(ctx, tenant, branch)
	if err != nil || !ent.Present || !ent.Features[FeatureDesktopWorkspace] {
		t.Fatalf("entitlement = %+v err=%v", ent, err)
	}

	svc := &Service{Store: store}
	page, err := svc.FirstSyncPage(ctx, tenant, branch, PriorityToday, 0, 10)
	if err != nil {
		t.Fatalf("today page: %v", err)
	}
	if len(page.Changes) != 1 || page.Changes[0].EntityID != "c1" ||
		page.NextPriority != PriorityFees || page.Completed || page.EstimatedBytes <= 0 {
		t.Fatalf("today page = %+v", page)
	}

	plan, err := store.FirstSyncPlan(ctx, tenant, branch)
	if err != nil || plan[PriorityToday].Count != 1 || plan[PriorityFees].Count != 1 ||
		plan[PriorityPeople].Count != 1 || plan[PriorityHistory].Count != 1 {
		t.Fatalf("plan = %+v err=%v", plan, err)
	}

	// Another branch of the same tenant and another tenant context return no rows.
	otherPage, err := svc.FirstSyncPage(ctx, tenant, otherBranch, PriorityToday, 0, 10)
	if err != nil || len(otherPage.Changes) != 1 || otherPage.Changes[0].EntityID != "x1" {
		t.Fatalf("other branch page = %+v err=%v", otherPage, err)
	}
	otherTenant := testsupport.UUID()
	empty, err := svc.FirstSyncPage(ctx, otherTenant, branch, PriorityToday, 0, 10)
	if err != nil || len(empty.Changes) != 0 {
		t.Fatalf("other tenant rows leaked or failed: %+v err=%v", empty, err)
	}
}
