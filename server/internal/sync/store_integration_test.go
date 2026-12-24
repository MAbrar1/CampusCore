//go:build integration

package syncapi

import (
	"context"
	"crypto/sha256"
	"testing"

	"campuscore/server/internal/syncproc"
	"campuscore/server/internal/testsupport"
)

// TestPostgresInboxReplayAndResume proves the durable half of SYN-02 against the real
// schema: one row per operation, replay answered from it, and the sequence, revision and
// commit index rebuilt from accepted rows after a restart.
func TestPostgresInboxReplayAndResume(t *testing.T) {
	url := testsupport.URL(t)
	db := testsupport.Open(t, url)
	defer db.Close()

	operator := testsupport.SeedOperator(t, db)
	tenantID := testsupport.SeedTenant(t, db, operator)
	var branchID string
	if err := db.QueryRow(`
		INSERT INTO platform.tenant_branches
			(tenant_id, branch_code, branch_name, timezone_id, status, assigned_by)
		SELECT $1::uuid, 'main', 'Main Campus', 'Asia/Karachi', 'active', u.id
		FROM platform.platform_users u WHERE u.subject_id = $2
		RETURNING id::text`, tenantID, operator).Scan(&branchID); err != nil {
		t.Fatalf("branch: %v", err)
	}
	deviceID := testsupport.UUID()

	if _, err := db.Exec(`
		INSERT INTO platform.devices
			(id, tenant_id, branch_id, device_kind, public_key, public_key_sha256, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'windows_desktop', $4, $5, 'active')`,
		deviceID, tenantID, branchID, []byte{1, 2, 3}, sumOf(deviceID)); err != nil {
		t.Fatalf("seed device: %v", err)
	}
	t.Cleanup(func() {
		_, _ = db.Exec(`DELETE FROM school.sync_inbox WHERE tenant_id = $1::uuid`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.devices WHERE tenant_id = $1::uuid`, tenantID)
	})
	testsupport.Cleanup(t, db, tenantID)

	store, err := NewPostgresStore(url)
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	ctx := context.Background()

	active, err := store.DeviceActive(ctx, tenantID, deviceID)
	if err != nil || !active {
		t.Fatalf("device active: %v %v", active, err)
	}

	record := Record{
		OperationID:    testsupport.UUID(),
		BranchID:       branchID,
		DeviceID:       deviceID,
		DeviceSequence: 1,
		ActorID:        "subject-1",
		EntityType:     "finance_ledger",
		EntityID:       "entry-1",
		OperationType:  "append",
		PayloadJSON:    []byte(`{"amount_minor":125000}`),
		PayloadSHA256:  sha256.Sum256([]byte("{\"amount_minor\":125000}")),
		Disposition:    DispositionAccepted,
		Revision:       1,
		CommitIndex:    1,
	}
	if err := store.Commit(ctx, tenantID, []Record{record}); err != nil {
		t.Fatalf("commit: %v", err)
	}

	recalled, err := store.Recall(ctx, tenantID, []string{record.OperationID})
	if err != nil {
		t.Fatalf("recall: %v", err)
	}
	row, ok := recalled[record.OperationID]
	if !ok {
		t.Fatalf("operation was not stored")
	}
	if row.PayloadHex() != record.PayloadHex() || row.Disposition != DispositionAccepted || row.Revision != 1 {
		t.Fatalf("recalled row: %+v", row)
	}

	// A second commit of the same operation is a no-op, not a second effect.
	if err := store.Commit(ctx, tenantID, []Record{record}); err != nil {
		t.Fatalf("replay commit: %v", err)
	}

	state, err := store.State(ctx, tenantID)
	if err != nil {
		t.Fatalf("state: %v", err)
	}
	if state.CommitIndex != 1 {
		t.Fatalf("commit index = %d, want 1", state.CommitIndex)
	}
	if got := state.LastSequence[syncproc.Key(tenantID, deviceID)]; got != 1 {
		t.Fatalf("last sequence = %d, want 1", got)
	}
	if got := state.Versions[syncproc.Key(tenantID, "finance_ledger", "entry-1")]; got != 1 {
		t.Fatalf("entity revision = %d, want 1", got)
	}

	// Pull returns the accepted operation, its payload, and respects branch scope.
	changes, err := store.PullChanges(ctx, tenantID, nil, 0, 10)
	if err != nil {
		t.Fatalf("pull: %v", err)
	}
	if len(changes) != 1 || changes[0].OperationID != record.OperationID {
		t.Fatalf("pull changes: %+v", changes)
	}
	if got := changes[0].Payload["amount_minor"]; got != float64(125000) {
		t.Fatalf("payload: %+v", changes[0].Payload)
	}
	otherBranch, err := store.PullChanges(ctx, tenantID, []string{testsupport.UUID()}, 0, 10)
	if err != nil {
		t.Fatalf("scoped pull: %v", err)
	}
	if len(otherBranch) != 0 {
		t.Fatalf("out-of-scope branch returned rows: %+v", otherBranch)
	}
	if max, err := store.MaxCommit(ctx, tenantID); err != nil || max != 1 {
		t.Fatalf("max commit = %d, err %v", max, err)
	}
}

func sumOf(value string) []byte {
	sum := sha256.Sum256([]byte(value))
	return sum[:]
}
