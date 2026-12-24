//go:build integration

package receiptblock

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"testing"

	"campuscore/server/internal/testsupport"
)

func seedBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func seedDevice(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	id := testsupport.UUID()
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		t.Fatalf("key: %v", err)
	}
	fingerprint := sha256.Sum256(key)
	if _, err := db.Exec(`
		INSERT INTO platform.devices
		  (id, tenant_id, device_kind, public_key, public_key_sha256, status)
		VALUES ($1::uuid, $2::uuid, 'windows_desktop', $3, $4, 'active')`,
		id, tenant, key, fingerprint[:]); err != nil {
		t.Fatalf("seed device: %v", err)
	}
	return id
}

func TestPostgresIssuesSignedBlocksThatContinue(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenant := testsupport.SeedTenant(t, db, operator)
	branch := seedBranch(t, db, tenant)
	device := seedDevice(t, db, tenant)

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	signer, err := NewHMACSigner("integration-key", []byte("integration-signing-key"))
	if err != nil {
		t.Fatal(err)
	}
	svc := &Service{Store: store, Signer: signer}
	ctx := context.Background()

	first, err := svc.Issue(ctx, IssueInput{
		TenantID: tenant, BranchID: branch, DeviceID: device, Size: 100,
	})
	if err != nil {
		t.Fatalf("first issue: %v", err)
	}
	if first.First != 1 || first.Last != 100 || first.ID == "" {
		t.Fatalf("first block = %+v", first)
	}
	if len(first.Signature) != 32 || first.KeyID != "integration-key" {
		t.Fatalf("signature = %d bytes, key %q", len(first.Signature), first.KeyID)
	}
	if !Verify(first, signer) {
		t.Fatal("the stored block does not verify")
	}

	second, err := svc.Issue(ctx, IssueInput{
		TenantID: tenant, BranchID: branch, DeviceID: device, Size: 100,
	})
	if err != nil {
		t.Fatalf("second issue: %v", err)
	}
	if second.First != 101 || second.Last != 200 {
		t.Fatalf("second block = %d..%d", second.First, second.Last)
	}

	// A restarted process reads the stored range and continues after it.
	restarted, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("restart store: %v", err)
	}
	defer restarted.Close()
	again := &Service{Store: restarted, Signer: signer}
	third, err := again.Issue(ctx, IssueInput{
		TenantID: tenant, BranchID: branch, DeviceID: device, Size: 10,
	})
	if err != nil {
		t.Fatalf("third issue: %v", err)
	}
	if third.First != 201 || third.Last != 210 {
		t.Fatalf("third block = %d..%d", third.First, third.Last)
	}

	// An unsigned or malformed row is refused by the database itself.
	if _, err := db.Exec(`
		INSERT INTO school.receipt_blocks
		  (tenant_id, branch_id, device_id, first_number, last_number,
		   signature_key_id, signature, issued_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 500, 510, 'k', $4, now())`,
		tenant, branch, device, []byte{1, 2, 3}); err == nil {
		t.Fatal("a 3-byte signature was accepted")
	}
}
