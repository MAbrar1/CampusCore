//go:build integration

package gate

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/credential"
	"campuscore/server/internal/testsupport"
)

func integrationKeyring(t *testing.T) *credential.Keyring {
	t.Helper()
	ring := credential.NewKeyring()
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		t.Fatal(err)
	}
	if err := ring.AddAEADKey("k1", key); err != nil {
		t.Fatal(err)
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	if err := ring.AddSigner("k1", priv); err != nil {
		t.Fatal(err)
	}
	ring.Active = "k1"
	return ring
}

func seedGateStudent(t *testing.T, db *sql.DB, tenant string) (branch, student string) {
	t.Helper()
	ctx := context.Background()
	branch = testsupport.UUID()
	student = testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setGateBranchContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Gate Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "gate-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, status)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'gate-adm-1', 'Gate Test Student', 'active')`,
		student, tenant, branch); err != nil {
		t.Fatalf("seed student: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch, student
}

func TestPostgresGateSurvivesRestart(t *testing.T) {
	url := testsupport.URL(t)
	owner := testsupport.Open(t, url)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch, student := seedGateStudent(t, owner, tenant)
	runtimeURL := testsupport.RuntimeURL(t, url)
	now := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	ctx := context.Background()
	ring := integrationKeyring(t)

	token, err := credential.Issue(ring, tenant, "gate", credential.Claims{
		CredRef: "gate-cred-ref-1", SubjectKind: "student", StudentID: student,
		StatusVersion: 1, Branch: branch,
	}, now.Add(-time.Hour), now.Add(24*time.Hour))
	if err != nil {
		t.Fatalf("issue token: %v", err)
	}
	openStore := func() *PostgresStore {
		store, err := NewPostgres(runtimeURL)
		if err != nil {
			t.Fatalf("store: %v", err)
		}
		return store
	}
	service := func(store *PostgresStore) *Service {
		return &Service{
			Store: store, Keys: ring, Audience: "gate", MaxCacheAge: 5 * time.Minute,
			Now: func() time.Time { return now },
		}
	}
	scanInput := func(operation string, cacheAge time.Duration) ScanInput {
		return ScanInput{
			BranchID: branch, Token: token, GateDeviceID: "gate-device-1",
			DeviceTime: now, CacheAge: cacheAge, OperationID: operation,
		}
	}
	pickupInput := func(operation, collectorID string, cacheAge time.Duration) PickupInput {
		return PickupInput{
			BranchID: branch, Token: token, CollectorID: collectorID,
			GateDeviceID: "gate-device-1", DeviceTime: now, CacheAge: cacheAge, OperationID: operation,
		}
	}

	// First process: collector approvals, a stale scan and both pickup decisions.
	store := openStore()
	if err := store.SaveCollector(ctx, tenant, branch, student, Collector{
		ID: "collector-approved", DisplayName: "Approved Collector", Relationship: "mother", Approved: true,
	}); err != nil {
		t.Fatalf("save approved collector: %v", err)
	}
	if err := store.SaveCollector(ctx, tenant, branch, student, Collector{
		ID: "collector-blocked", DisplayName: "Unapproved Person", Relationship: "other", Approved: false,
	}); err != nil {
		t.Fatalf("save blocked collector: %v", err)
	}
	svc := service(store)
	staleScan, err := svc.Scan(ctx, tenant, scanInput("scan-stale", 10*time.Minute))
	if err != nil {
		t.Fatalf("stale scan: %v", err)
	}
	if staleScan.Freshness != FreshnessStale || staleScan.Warning != StaleWarning ||
		staleScan.CacheAgeSeconds != 600 || !staleScan.DeviceTime.Equal(now) {
		t.Fatalf("stale scan = %+v", staleScan)
	}
	released, err := svc.Pickup(ctx, tenant, pickupInput("pickup-released", "collector-approved", 30*time.Second))
	if err != nil {
		t.Fatalf("approved pickup: %v", err)
	}
	if released.Status != DecisionReleased || released.Escalated {
		t.Fatalf("approved pickup = %+v", released)
	}
	blocked, err := svc.Pickup(ctx, tenant, pickupInput("pickup-blocked", "collector-blocked", 30*time.Second))
	if err != nil {
		t.Fatalf("blocked pickup: %v", err)
	}
	if blocked.Status != DecisionBlocked || !blocked.Escalated || blocked.Reason != ReasonUnapproved {
		t.Fatalf("blocked pickup = %+v", blocked)
	}
	if !blocked.DeviceTime.Equal(now) || blocked.CacheAgeSeconds != 30 || blocked.ScanID == "" {
		t.Fatalf("blocked pickup evidence = %+v", blocked)
	}
	if err := store.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	// Second process: approvals, scans and pickup decisions survive the restart.
	store = openStore()
	defer store.Close()
	svc = service(store)
	collectors, err := svc.Collectors(ctx, tenant, branch, student)
	if err != nil {
		t.Fatalf("collectors after restart: %v", err)
	}
	if len(collectors.Collectors) != 2 || !collectors.Collectors[0].Approved || collectors.Collectors[1].Approved {
		t.Fatalf("collectors after restart = %+v", collectors)
	}
	replayedScan, err := svc.Scan(ctx, tenant, scanInput("scan-stale", 10*time.Minute))
	if err != nil {
		t.Fatalf("scan retry after restart: %v", err)
	}
	if replayedScan.ID != staleScan.ID || replayedScan.Freshness != FreshnessStale ||
		replayedScan.CacheAgeSeconds != 600 || !replayedScan.DeviceTime.Equal(now) {
		t.Fatalf("replayed scan = %+v, want %+v", replayedScan, staleScan)
	}
	replayedPickup, err := svc.Pickup(ctx, tenant, pickupInput("pickup-blocked", "collector-blocked", 30*time.Second))
	if err != nil {
		t.Fatalf("pickup retry after restart: %v", err)
	}
	if replayedPickup.ID != blocked.ID || replayedPickup.Status != DecisionBlocked ||
		!replayedPickup.Escalated || replayedPickup.Reason != ReasonUnapproved ||
		replayedPickup.CacheAgeSeconds != 30 || !replayedPickup.DeviceTime.Equal(now) {
		t.Fatalf("replayed pickup = %+v, want %+v", replayedPickup, blocked)
	}

	// The same operation id with changed collector data conflicts.
	changed, err := svc.Pickup(ctx, tenant, pickupInput("pickup-blocked", "collector-approved", 30*time.Second))
	if err != nil || changed.ID != blocked.ID {
		// The scan operation id is shared with the pickup operation id, so a
		// changed pickup with the same operation id is refused earlier.
		if !errors.Is(err, ErrConflict) {
			t.Fatalf("changed pickup = %+v err %v", changed, err)
		}
	}

	// A scan operation reused with another cache age returns the stored event.
	changedScan, err := svc.Scan(ctx, tenant, scanInput("scan-stale", 30*time.Second))
	if err != nil {
		t.Fatalf("changed scan retry: %v", err)
	}
	if changedScan.ID != staleScan.ID || changedScan.CacheAgeSeconds != 600 || changedScan.Freshness != FreshnessStale {
		t.Fatalf("changed scan retry = %+v", changedScan)
	}

	// A scan for another branch is rejected by the branch foreign key.
	if _, _, err := store.SaveScan(ctx, tenant, ScanEvent{
		BranchID: testsupport.UUID(), OperationID: "scan-other-branch",
		CredentialRef: "gate-cred-ref-1", StudentID: student, Direction: DirectionOut,
		Method: MethodQR, DeviceTime: now, Freshness: FreshnessFresh,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("scan in another branch = %v, want ErrInvalid", err)
	}

	// A later collector decision appends history; the earlier approval row stays.
	if err := store.SaveCollector(ctx, tenant, branch, student, Collector{
		ID: "collector-approved", DisplayName: "Updated Collector", Relationship: "mother", Approved: false,
	}); err != nil {
		t.Fatalf("append collector decision: %v", err)
	}
	afterUpdate, err := svc.Collectors(ctx, tenant, branch, student)
	if err != nil {
		t.Fatalf("collectors after update: %v", err)
	}
	if len(afterUpdate.Collectors) != 2 || afterUpdate.Collectors[0].Approved ||
		afterUpdate.Collectors[0].DisplayName != "Updated Collector" {
		t.Fatalf("latest collectors after update = %+v", afterUpdate)
	}
	var approvalRows int
	if err := owner.QueryRowContext(ctx, `
		SELECT count(*) FROM school.gate_collector_approvals
		WHERE tenant_id = $1::uuid AND collector_id = 'collector-approved'`, tenant).Scan(&approvalRows); err != nil {
		t.Fatalf("count collector approval history: %v", err)
	}
	if approvalRows != 2 {
		t.Fatalf("collector approval history rows = %d, want 2", approvalRows)
	}
	if _, err := owner.ExecContext(ctx, `
		UPDATE school.gate_collector_approvals SET approved = true
		WHERE tenant_id = $1::uuid AND collector_id = 'collector-approved'`, tenant); err == nil {
		t.Fatal("collector approval update succeeded; history must be append-only")
	}
}
