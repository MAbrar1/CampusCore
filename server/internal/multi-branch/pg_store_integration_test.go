//go:build integration

package multibranch

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedGroupTenant(t *testing.T, db *sql.DB, tenant string) {
	t.Helper()
	if _, err := db.Exec(`INSERT INTO platform.platform_users (id, subject_id, email_normalized, display_name, status, mfa_level)
		VALUES ($1::uuid, $2, $3, 'Group Owner', 'active', 'mfa')
		ON CONFLICT DO NOTHING`, testsupport.UUID(), "owner-"+tenant[:8], "owner-"+tenant[:8]+"@example.invalid"); err != nil {
		t.Fatalf("seed operator: %v", err)
	}
	var owner string
	if err := db.QueryRow(`SELECT id::text FROM platform.platform_users WHERE subject_id = $1`, "owner-"+tenant[:8]).Scan(&owner); err != nil {
		t.Fatalf("operator id: %v", err)
	}
	if _, err := db.Exec(`INSERT INTO platform.tenants (id, tenant_code, status, created_by_platform_user_id)
		VALUES ($1::uuid, $2, 'active', $3::uuid)`, tenant, "mb-"+tenant[:8], owner); err != nil {
		t.Fatalf("seed tenant: %v", err)
	}
}

func seedGroupBranch(t *testing.T, db *sql.DB, tenant, branch string) {
	t.Helper()
	if _, err := db.Exec(`INSERT INTO school.branches
		(id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Group Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "mb-"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
}

func TestPostgresMultiBranchPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	seedGroupTenant(t, owner, tenant)
	seedGroupTenant(t, owner, otherTenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	clock := &testClock{t: time.Date(2027, 4, 10, 8, 0, 0, 0, time.UTC)}
	svc := &Service{Store: store, Directory: store, Now: clock.now}
	ctx := context.Background()
	branchA, branchB, branchC := testsupport.UUID(), testsupport.UUID(), testsupport.UUID()
	for _, branch := range []string{branchA, branchB, branchC} {
		seedGroupBranch(t, owner, tenant, branch)
	}
	otherBranch := testsupport.UUID()
	seedGroupBranch(t, owner, otherTenant, otherBranch)
	testsupport.SeedEntitlement(t, owner, tenant, "branches", `{"limit": 2}`)

	// Unknown or another tenant's branch is refused.
	if _, err := svc.RecordBranch(ctx, tenant, "owner-1", BranchSnapshotInput{
		OperationID: "pg-snap-outside", BranchID: otherBranch, BranchName: "Outside",
		AsOfDate: "2027-04-10", SyncedAt: stamp(clock.t), ActiveStudents: 1,
	}); err == nil || asRule(t, err).Code != "unknown_branch" {
		t.Fatalf("branch outside tenant: %v", err)
	}

	// Branch A is fresh; branch B has not synced for four days.
	if _, err := svc.RecordBranch(ctx, tenant, "owner-1", BranchSnapshotInput{
		OperationID: "pg-snap-a", BranchID: branchA, BranchName: "Group Campus A",
		AsOfDate: "2027-04-10", SyncedAt: stamp(clock.t), ActiveStudents: 400,
		FeeCollectedMinor: 3_600_000, FeeExpectedMinor: 4_000_000,
		AttendancePresent: 380, AttendanceTotal: 400,
	}); err != nil {
		t.Fatalf("snapshot a: %v", err)
	}
	if _, err := svc.RecordBranch(ctx, tenant, "owner-1", BranchSnapshotInput{
		OperationID: "pg-snap-b", BranchID: branchB, BranchName: "Group Campus B",
		AsOfDate: "2027-04-06", SyncedAt: stamp(clock.t.Add(-96 * time.Hour)), ActiveStudents: 100,
		FeeCollectedMinor: 900_000, FeeExpectedMinor: 1_000_000,
		AttendancePresent: 90, AttendanceTotal: 100,
	}); err != nil {
		t.Fatalf("snapshot b: %v", err)
	}
	if _, err := svc.RecordBranch(ctx, tenant, "owner-1", BranchSnapshotInput{
		OperationID: "pg-snap-a", BranchID: branchA, BranchName: "Group Campus A",
		AsOfDate: "2027-04-10", SyncedAt: stamp(clock.t), ActiveStudents: 400,
		FeeCollectedMinor: 3_600_000, FeeExpectedMinor: 4_000_000,
		AttendancePresent: 380, AttendanceTotal: 400,
	}); err != nil {
		t.Fatalf("snapshot replay: %v", err)
	}
	if _, err := svc.RecordBranch(ctx, tenant, "principal-2", BranchSnapshotInput{
		OperationID: "pg-snap-a", BranchID: branchA, BranchName: "Group Campus A",
		AsOfDate: "2027-04-10", SyncedAt: stamp(clock.t), ActiveStudents: 400,
		FeeCollectedMinor: 3_600_000, FeeExpectedMinor: 4_000_000,
		AttendancePresent: 380, AttendanceTotal: 400,
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("actor replay: %v", err)
	}
	if _, err := svc.RecordBranch(ctx, tenant, "owner-1", BranchSnapshotInput{
		OperationID: "pg-snap-c", BranchID: branchC, BranchName: "Group Campus C",
		AsOfDate: "2027-04-10", SyncedAt: stamp(clock.t), ActiveStudents: 1,
	}); err == nil || asRule(t, err).Code != "branch_limit" {
		t.Fatalf("branch limit: %v", err)
	}
	overview, err := svc.Overview(ctx, tenant)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(overview.Branches) != 2 {
		t.Fatalf("replay must not duplicate branches: %+v", overview.Branches)
	}
	if overview.LiveTotals.FreshBranches != 1 || overview.LiveTotals.StaleBranches != 1 ||
		overview.LiveTotals.FeeCollectedMinor != 3_600_000 {
		t.Fatalf("stale branch must be excluded from live totals: %+v", overview.LiveTotals)
	}

	student := testsupport.UUID()
	transfer, err := svc.RequestTransfer(ctx, tenant, "owner-1", TransferInput{
		OperationID: "pg-tr-1", StudentID: student, StudentReference: "STU-PG-7",
		FromBranchID: branchA, ToBranchID: branchB, BalanceMinor: 45_000, Reason: "Family moved",
	})
	if err != nil {
		t.Fatalf("request transfer: %v", err)
	}
	constrained := transfer
	if _, err := svc.RequestTransfer(ctx, tenant, "owner-1", TransferInput{
		OperationID: "pg-tr-1", StudentID: student, StudentReference: "STU-PG-7",
		FromBranchID: branchA, ToBranchID: branchB, BalanceMinor: 45_000, Reason: "Family moved",
	}); err != nil || constrained.ID != transfer.ID {
		t.Fatalf("transfer replay: %+v %v", constrained, err)
	}
	if _, err := svc.ApproveTransfer(ctx, tenant, "owner-1", transfer.ID, TransferApproveInput{OperationID: "pg-approve-self"}); err == nil {
		t.Fatal("self approval must be refused")
	}
	approved, err := svc.ApproveTransfer(ctx, tenant, "principal-2", transfer.ID, TransferApproveInput{OperationID: "pg-approve-1"})
	if err != nil {
		t.Fatalf("approve transfer: %v", err)
	}
	if approved.Status != TransferApproved || len(approved.PairedEntries) != 4 {
		t.Fatalf("approved transfer: %+v", approved)
	}

	entry, err := svc.RequestInterBranch(ctx, tenant, "owner-1", InterBranchInput{
		OperationID: "pg-ib-1", FromBranchID: branchA, ToBranchID: branchB,
		AmountMinor: 500_000, Description: "Shared exam printing",
	})
	if err != nil {
		t.Fatalf("inter-branch request: %v", err)
	}
	if _, err := svc.ApproveInterBranch(ctx, tenant, "principal-2", entry.ID, InterBranchApproveInput{OperationID: "pg-ib-approve"}); err != nil {
		t.Fatalf("inter-branch approve: %v", err)
	}
	structure, err := svc.CreateFeeStructure(ctx, tenant, "owner-1", FeeStructureInput{
		OperationID: "pg-fee-1", Name: "Group 2027", EffectiveFrom: "2027-04-01", Publish: true,
		Heads: []FeeHeadInput{
			{Code: "tuition", Label: "Tuition", AmountMinor: 120_000, Locked: true},
			{Code: "transport", Label: "Transport", AmountMinor: 20_000},
		},
	})
	if err != nil {
		t.Fatalf("fee structure: %v", err)
	}
	if _, err := svc.SetFeeOverride(ctx, tenant, "owner-1", structure.ID, FeeOverrideInput{
		OperationID: "pg-fee-locked", BranchID: branchB, EffectiveFrom: "2027-04-01", Reason: "r",
		Heads: []OverrideHeadInput{{Code: "TUITION", AmountMinor: 90_000}},
	}); err == nil || asRule(t, err).Code != "head_locked" {
		t.Fatalf("locked head override: %v", err)
	}
	if _, err := svc.SetFeeOverride(ctx, tenant, "owner-1", structure.ID, FeeOverrideInput{
		OperationID: "pg-fee-override", BranchID: branchB, EffectiveFrom: "2027-05-01", Reason: "Local transport cost",
		Heads: []OverrideHeadInput{{Code: "TRANSPORT", AmountMinor: 25_000}},
	}); err != nil {
		t.Fatalf("override: %v", err)
	}
	effective, err := svc.ResolveFee(ctx, tenant, structure.ID, branchB, "2027-05-10")
	if err != nil {
		t.Fatalf("resolve fee: %v", err)
	}
	if effective.Heads[0].AmountMinor != 120_000 || effective.Heads[1].AmountMinor != 25_000 {
		t.Fatalf("effective fee: %+v", effective.Heads)
	}

	// MB-08 delegation matrix round-trip, Super Admin lock and tenant isolation.
	delegation, err := svc.SetDelegation(ctx, tenant, "owner-1", DelegationInput{
		OperationID: "pg-del-1", Area: "admissions", Mode: DelegationDelegable,
	})
	if err != nil || delegation.Mode != DelegationDelegable {
		t.Fatalf("delegation update: %+v %v", delegation, err)
	}
	if _, err := svc.SetDelegation(ctx, tenant, "owner-1", DelegationInput{
		OperationID: "pg-del-1", Area: "admissions", Mode: DelegationDelegable,
	}); err != nil {
		t.Fatalf("delegation replay: %v", err)
	}
	if _, err := svc.SetDelegationLock(ctx, tenant, "super-1", "admissions", true, "Group policy"); err != nil {
		t.Fatalf("delegation lock: %v", err)
	}
	if _, err := svc.SetDelegation(ctx, tenant, "owner-1", DelegationInput{
		OperationID: "pg-del-locked", Area: "admissions", Mode: DelegationAdminOnly,
	}); err == nil || asRule(t, err).Code != "delegation_locked" {
		t.Fatalf("delegation locked update: %v", err)
	}

	// RLS: another tenant cannot read this tenant's group document.
	other, err := svc.Overview(ctx, otherTenant)
	if err != nil {
		t.Fatalf("other overview: %v", err)
	}
	if !other.Empty || len(other.Transfers) != 0 || len(other.Branches) != 0 {
		t.Fatalf("other tenant saw rows: %+v", other)
	}
	for _, row := range other.DelegationMatrix {
		if row.Area == "admissions" && (row.Locked || row.Mode != DelegationAdminOnly) {
			t.Fatalf("other tenant saw this tenant's delegation row: %+v", row)
		}
	}
	// Optimistic version conflict is reported, not overwritten.
	stale := State{Version: 1}
	if _, err := store.Save(ctx, tenant, "owner-1", stale.Version, stale); !errors.Is(err, ErrConflict) {
		t.Fatalf("expected conflict, got %v", err)
	}
}
