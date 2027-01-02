package multibranch

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	testTenant    = "11111111-1111-4111-8111-111111111111"
	testOther     = "99999999-9999-4999-8999-999999999999"
	testBranchA   = "11111111-1111-4111-8111-111111111111"
	testBranchB   = "22222222-2222-4222-8222-222222222222"
	testBranchC   = "33333333-3333-4333-8333-333333333333"
	testOwner     = "owner-1"
	testApprover  = "principal-2"
	testStudentID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
)

type testClock struct{ t time.Time }

func (c *testClock) now() time.Time { return c.t }

func newService() (*MemoryStore, *Service, *testClock) {
	store := NewMemoryStore()
	store.setBranchLimit(testTenant, 3)
	for _, branch := range []string{testBranchA, testBranchB, testBranchC} {
		store.seedBranch(testTenant, branch)
	}
	clock := &testClock{t: time.Date(2027, 4, 10, 8, 0, 0, 0, time.UTC)}
	return store, &Service{Store: store, Directory: store, Now: clock.now}, clock
}

func asRule(t *testing.T, err error) *RuleError {
	t.Helper()
	var ruleErr *RuleError
	if !errors.As(err, &ruleErr) {
		t.Fatalf("want RuleError, got %v", err)
	}
	return ruleErr
}

func isRule(t *testing.T, err error, code string) bool {
	t.Helper()
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func snapshot(branch, name, asOf string, synced time.Time, students int, collected, expected int64, present, total int) BranchSnapshotInput {
	return BranchSnapshotInput{
		BranchID: branch, BranchName: name, AsOfDate: asOf, SyncedAt: stamp(synced),
		ActiveStudents: students, FeeCollectedMinor: collected, FeeExpectedMinor: expected,
		AttendancePresent: present, AttendanceTotal: total,
	}
}

func TestBranchComparisonStaleExcludedFromLiveTotals(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()
	now := clock.t
	inputs := []BranchSnapshotInput{
		func() BranchSnapshotInput {
			in := snapshot(testBranchA, "Campus A", "2027-04-10", now, 400, 3_600_000, 4_000_000, 380, 400)
			in.OperationID = "snap-a"
			return in
		}(),
		func() BranchSnapshotInput {
			// Four days without sync: stale, so figures leave the live totals.
			in := snapshot(testBranchB, "Campus B", "2027-04-06", now.Add(-96*time.Hour), 100, 900_000, 1_000_000, 90, 100)
			in.OperationID = "snap-b"
			return in
		}(),
		func() BranchSnapshotInput {
			// Even a perfect stale branch never joins the live totals.
			in := snapshot(testBranchC, "Campus C", "2027-04-06", now.Add(-73*time.Hour), 300, 3_000_000, 3_000_000, 300, 300)
			in.OperationID = "snap-c"
			return in
		}(),
	}
	for _, in := range inputs {
		if _, err := svc.RecordBranch(ctx, testTenant, testOwner, in); err != nil {
			t.Fatalf("record %s: %v", in.BranchName, err)
		}
	}
	// Replay is a no-op; reusing the operation id with new data or another actor is refused.
	if _, err := svc.RecordBranch(ctx, testTenant, testOwner, inputs[0]); err != nil {
		t.Fatalf("replay: %v", err)
	}
	if _, err := svc.RecordBranch(ctx, testTenant, testApprover, inputs[0]); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("actor replay: %v", err)
	}
	changed := inputs[0]
	changed.FeeCollectedMinor = 1
	if _, err := svc.RecordBranch(ctx, testTenant, testOwner, changed); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict: %v", err)
	}
	// A branch from another tenant or a branch outside the plan is refused.
	otherBranch := snapshot("44444444-4444-4444-8444-444444444444", "Other", "2027-04-10", now, 1, 1, 1, 1, 1)
	otherBranch.OperationID = "snap-other"
	if _, err := svc.RecordBranch(ctx, testTenant, testOwner, otherBranch); !isRule(t, err, "unknown_branch") {
		t.Fatalf("branch outside tenant: %v", err)
	}
	limitedStore := NewMemoryStore()
	limitedStore.setBranchLimit(testTenant, 1)
	limitedStore.seedBranch(testTenant, testBranchA)
	limitedStore.seedBranch(testTenant, testBranchB)
	limited := &Service{Store: limitedStore, Directory: limitedStore, Now: clock.now}
	first := snapshot(testBranchA, "Campus A", "2027-04-10", now, 1, 1, 1, 1, 1)
	first.OperationID = "limit-a"
	if _, err := limited.RecordBranch(ctx, testTenant, testOwner, first); err != nil {
		t.Fatalf("first branch under limit: %v", err)
	}
	second := snapshot(testBranchB, "Campus B", "2027-04-10", now, 1, 1, 1, 1, 1)
	second.OperationID = "limit-b"
	if _, err := limited.RecordBranch(ctx, testTenant, testOwner, second); !isRule(t, err, "branch_limit") {
		t.Fatalf("second branch over limit: %v", err)
	}
	if _, err := limited.RequestTransfer(ctx, testTenant, testOwner, TransferInput{
		OperationID: "limit-tr", StudentID: testStudentID, StudentReference: "STU-1",
		FromBranchID: testBranchA, ToBranchID: testBranchB, BalanceMinor: 100, Reason: "x",
	}); !isRule(t, err, "branch_limit") {
		t.Fatalf("transfer over branch limit: %v", err)
	}

	overview, err := svc.Overview(ctx, testTenant)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(overview.Branches) != 3 {
		t.Fatalf("branches: %d", len(overview.Branches))
	}
	byID := map[string]BranchComparison{}
	for _, b := range overview.Branches {
		byID[b.BranchID] = b
	}
	a, b, c := byID[testBranchA], byID[testBranchB], byID[testBranchC]
	if a.Stale || a.HealthScore != 100 || a.Rank != 1 || a.CollectionRateBps != 9000 ||
		a.AttendanceRateBps != 9500 || a.CollectedPerStudentMinor != 9000 || len(a.Risks) != 0 {
		t.Fatalf("fresh branch: %+v", a)
	}
	if !b.Stale || b.Rank != 0 || b.HealthScore != 75 || strings.Join(b.Risks, ",") != RiskStale {
		t.Fatalf("stale branch: %+v", b)
	}
	if !c.Stale || c.Rank != 0 {
		t.Fatalf("73h branch must be stale: %+v", c)
	}
	if overview.LiveTotals.FreshBranches != 1 || overview.LiveTotals.StaleBranches != 2 {
		t.Fatalf("live counts: %+v", overview.LiveTotals)
	}
	if overview.LiveTotals.FeeCollectedMinor != 3_600_000 || overview.LiveTotals.FeeExpectedMinor != 4_000_000 ||
		overview.LiveTotals.ActiveStudents != 400 || overview.LiveTotals.AttendancePresent != 380 {
		t.Fatalf("stale figures leaked into live totals: %+v", overview.LiveTotals)
	}
	if len(overview.LiveTotals.ExcludedStale) != 2 {
		t.Fatalf("excluded stale: %+v", overview.LiveTotals.ExcludedStale)
	}
	if strings.Join(overview.League, ",") != testBranchA {
		t.Fatalf("league: %+v", overview.League)
	}

	// A fresh branch with low rates gets a lower score and risk flags. Exactly
	// 72 hours is still fresh; one second later is stale.
	low := snapshot(testBranchC, "Campus C", "2027-04-10", now.Add(-72*time.Hour+time.Second), 100, 500_000, 1_000_000, 80, 100)
	low.OperationID = "snap-low"
	if _, err := svc.RecordBranch(ctx, testTenant, testOwner, low); err != nil {
		t.Fatalf("record low: %v", err)
	}
	overview, err = svc.Overview(ctx, testTenant)
	if err != nil {
		t.Fatalf("overview 2: %v", err)
	}
	for _, branch := range overview.Branches {
		if branch.BranchID == testBranchC {
			if branch.Stale || branch.Rank != 2 || branch.HealthScore != 85 ||
				strings.Join(branch.Risks, ",") != RiskLowCollection+","+RiskLowAttendance {
				t.Fatalf("low branch: %+v", branch)
			}
		}
	}
	if strings.Join(overview.League, ",") != testBranchA+","+testBranchC {
		t.Fatalf("league order: %+v", overview.League)
	}
	foundLow := 0
	for _, item := range overview.Brief {
		if item.BranchID == testBranchC && item.Code == BriefLowCollection {
			foundLow++
		}
	}
	if foundLow != 1 {
		t.Fatalf("brief low collection missing: %+v", overview.Brief)
	}
	clock.t = now.Add(2 * time.Second)
	overview, _ = svc.Overview(ctx, testTenant)
	for _, branch := range overview.Branches {
		if branch.BranchID == testBranchC && !branch.Stale {
			t.Fatalf("72h+1s must be stale: %+v", branch)
		}
	}

	// Validation.
	bad := snapshot(testBranchA, "Campus A", "2027-04-10", now, 10, 1, 1, 11, 10)
	bad.OperationID = "snap-bad"
	if _, err := svc.RecordBranch(ctx, testTenant, testOwner, bad); !errors.Is(err, ErrInvalid) {
		t.Fatalf("present > total: %v", err)
	}
}

func approveTransfer(t *testing.T, svc *Service, op, id string) Transfer {
	t.Helper()
	tr, err := svc.ApproveTransfer(context.Background(), testTenant, testApprover, id, TransferApproveInput{OperationID: op})
	if err != nil {
		t.Fatalf("approve %s: %v", op, err)
	}
	return tr
}

func TestTransferTwoApprovalsPairedLedgerHistoryAndReversal(t *testing.T) {
	store, svc, clock := newService()
	ctx := context.Background()
	in := TransferInput{
		OperationID: "tr-1", StudentID: testStudentID, StudentReference: "STU-1001",
		FromBranchID: testBranchA, ToBranchID: testBranchB, BalanceMinor: 45_000, Reason: "Family moved",
	}
	requested, err := svc.RequestTransfer(ctx, testTenant, testOwner, in)
	if err != nil {
		t.Fatalf("request: %v", err)
	}
	if requested.Status != TransferPending || len(requested.Approvals) != 1 || len(requested.PairedEntries) != 0 {
		t.Fatalf("requested transfer: %+v", requested)
	}
	if len(requested.StudentHistory) != 1 || requested.StudentHistory[0].Action != "requested" ||
		requested.StudentHistory[0].BranchID != testBranchA {
		t.Fatalf("student history at request: %+v", requested.StudentHistory)
	}
	replay, err := svc.RequestTransfer(ctx, testTenant, testOwner, in)
	if err != nil || replay.ID != requested.ID {
		t.Fatalf("request replay: %v", err)
	}
	if _, err := svc.RequestTransfer(ctx, testTenant, testApprover, in); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("request replay by another actor: %v", err)
	}
	clash := in
	clash.BalanceMinor = 1
	if _, err := svc.RequestTransfer(ctx, testTenant, testOwner, clash); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict: %v", err)
	}

	// The requester cannot approve their own transfer.
	if _, err := svc.ApproveTransfer(ctx, testTenant, testOwner, requested.ID, TransferApproveInput{OperationID: "approve-self"}); err == nil || asRule(t, err).Code != "self_approval" {
		t.Fatalf("self approval: %v", err)
	}
	approved := approveTransfer(t, svc, "approve-1", requested.ID)
	if approved.Status != TransferApproved || len(approved.Approvals) != 2 || len(approved.PairedEntries) != 4 {
		t.Fatalf("approved transfer: %+v", approved)
	}
	if approved.ApprovedBy != testApprover || approved.ReversibleUntil != stamp(clock.t.Add(72*time.Hour)) {
		t.Fatalf("approval details: %+v", approved)
	}
	debit, credit := map[string]int64{}, map[string]int64{}
	for _, line := range approved.PairedEntries {
		debit[line.BranchID] += line.DebitMinor
		credit[line.BranchID] += line.CreditMinor
		if line.DebitMinor > 0 && line.CreditMinor > 0 {
			t.Fatalf("line has both sides: %+v", line)
		}
	}
	for _, branch := range []string{testBranchA, testBranchB} {
		if debit[branch] != credit[branch] || debit[branch] != 45_000 {
			t.Fatalf("branch %s entries are not balanced: debit %d credit %d", branch, debit[branch], credit[branch])
		}
	}
	actions := map[string]string{}
	for _, event := range approved.StudentHistory {
		actions[event.Action] = event.BranchID
	}
	if actions["requested"] != testBranchA || actions["approved"] != testBranchA || actions["received"] != testBranchB {
		t.Fatalf("moved student history: %+v", approved.StudentHistory)
	}
	// The sending branch keeps an audit record.
	sendingAudit, receivingAudit := false, false
	for _, event := range store.state[testTenant].Audit {
		if event.Action == "transfer_approved" && event.BranchID == testBranchA && event.TargetID == requested.ID {
			sendingAudit = true
		}
		if event.Action == "transfer_received" && event.BranchID == testBranchB && event.TargetID == requested.ID {
			receivingAudit = true
		}
	}
	if !sendingAudit || !receivingAudit {
		t.Fatal("sending or receiving branch audit record missing")
	}
	// Replay of the approval adds nothing.
	if again := approveTransfer(t, svc, "approve-1", requested.ID); len(again.PairedEntries) != 4 || len(again.Approvals) != 2 {
		t.Fatalf("approval replay: %+v", again)
	}

	// Reversal inside the window appends mirror entries; the original pair stays.
	clock.t = clock.t.Add(24 * time.Hour)
	reversed, err := svc.ReverseTransfer(ctx, testTenant, testApprover, requested.ID, TransferReverseInput{
		OperationID: "reverse-1", Reason: "Admission cancelled",
	})
	if err != nil {
		t.Fatalf("reverse: %v", err)
	}
	if reversed.Status != TransferReversed || len(reversed.ReversalEntries) != 4 || reversed.ReversalReason != "Admission cancelled" {
		t.Fatalf("reversed transfer: %+v", reversed)
	}
	for i, line := range reversed.ReversalEntries {
		original := reversed.PairedEntries[i]
		if line.BranchID != original.BranchID || line.DebitMinor != original.CreditMinor || line.CreditMinor != original.DebitMinor {
			t.Fatalf("reversal line %d is not a mirror: %+v vs %+v", i, line, original)
		}
	}
	if _, err := svc.ReverseTransfer(ctx, testTenant, testApprover, requested.ID, TransferReverseInput{
		OperationID: "reverse-2", Reason: "again",
	}); err == nil || asRule(t, err).Code != "invalid_status" {
		t.Fatalf("second reversal: %v", err)
	}

	// A second transfer for the same student carries the prior history.
	second, err := svc.RequestTransfer(ctx, testTenant, testOwner, TransferInput{
		OperationID: "tr-2", StudentID: testStudentID, StudentReference: "STU-1001",
		FromBranchID: testBranchB, ToBranchID: testBranchA, BalanceMinor: 0, Reason: "Returned home",
	})
	if err != nil {
		t.Fatalf("second transfer: %v", err)
	}
	if len(second.StudentHistory) != len(reversed.StudentHistory)+1 {
		t.Fatalf("history did not move with the student: %d vs %d", len(second.StudentHistory), len(reversed.StudentHistory))
	}
	approvedSecond := approveTransfer(t, svc, "approve-2", second.ID)
	if len(approvedSecond.PairedEntries) != 0 {
		t.Fatalf("zero balance must post no ledger lines: %+v", approvedSecond.PairedEntries)
	}
	clock.t = clock.t.Add(73 * time.Hour)
	if _, err := svc.ReverseTransfer(ctx, testTenant, testApprover, second.ID, TransferReverseInput{
		OperationID: "reverse-late", Reason: "too late",
	}); err == nil || asRule(t, err).Code != "undo_window_expired" {
		t.Fatalf("late reversal: %v", err)
	}

	// Validation.
	if _, err := svc.RequestTransfer(ctx, testTenant, testOwner, TransferInput{
		OperationID: "tr-same", StudentID: testStudentID, StudentReference: "STU-9",
		FromBranchID: testBranchA, ToBranchID: testBranchA, Reason: "x",
	}); err == nil || asRule(t, err).Code != "same_branch" {
		t.Fatalf("same branch: %v", err)
	}
	if _, err := svc.ApproveTransfer(ctx, testTenant, testApprover, "44444444-4444-4444-8444-444444444444", TransferApproveInput{OperationID: "approve-missing"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("approve missing: %v", err)
	}
}

func TestInterBranchEntriesNettedAndConsolidatedEliminations(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	post := func(op string, from, to string, amount int64) InterBranchEntry {
		t.Helper()
		entry, err := svc.RequestInterBranch(ctx, testTenant, testOwner, InterBranchInput{
			OperationID: op, FromBranchID: from, ToBranchID: to, AmountMinor: amount, Description: "Shared service",
		})
		if err != nil {
			t.Fatalf("request %s: %v", op, err)
		}
		return entry
	}
	first := post("ib-1", testBranchA, testBranchB, 50_000)
	if first.Status != InterBranchPending || len(first.PairedEntries) != 0 {
		t.Fatalf("first entry: %+v", first)
	}
	if _, err := svc.ApproveInterBranch(ctx, testTenant, testOwner, first.ID, InterBranchApproveInput{OperationID: "ib-self"}); err == nil || asRule(t, err).Code != "self_approval" {
		t.Fatalf("self approval: %v", err)
	}
	posted, err := svc.ApproveInterBranch(ctx, testTenant, testApprover, first.ID, InterBranchApproveInput{OperationID: "ib-approve-1"})
	if err != nil {
		t.Fatalf("approve: %v", err)
	}
	if posted.Status != InterBranchPosted || len(posted.PairedEntries) != 4 {
		t.Fatalf("posted entry: %+v", posted)
	}
	if _, err := svc.ApproveInterBranch(ctx, testTenant, testApprover, first.ID, InterBranchApproveInput{OperationID: "ib-approve-again"}); err == nil || asRule(t, err).Code != "invalid_status" {
		t.Fatalf("double approval: %v", err)
	}
	// B pays A back a part; the pair nets to one balance.
	back := post("ib-2", testBranchB, testBranchA, 20_000)
	if _, err := svc.ApproveInterBranch(ctx, testTenant, testApprover, back.ID, InterBranchApproveInput{OperationID: "ib-approve-2"}); err != nil {
		t.Fatalf("approve back: %v", err)
	}
	toC := post("ib-3", testBranchA, testBranchC, 10_000)
	if _, err := svc.ApproveInterBranch(ctx, testTenant, testApprover, toC.ID, InterBranchApproveInput{OperationID: "ib-approve-3"}); err != nil {
		t.Fatalf("approve to C: %v", err)
	}
	// One pending entry stays out of the consolidated books.
	post("ib-4", testBranchC, testBranchB, 5_000)

	overview, err := svc.Overview(ctx, testTenant)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	books := overview.Consolidated
	if books.EliminationsMinor != 80_000 {
		t.Fatalf("eliminations: %+v", books)
	}
	if len(books.Netted) != 2 {
		t.Fatalf("netted pairs: %+v", books.Netted)
	}
	if books.Netted[0].FromBranchID != testBranchA || books.Netted[0].ToBranchID != testBranchB || books.Netted[0].NetMinor != 30_000 {
		t.Fatalf("netted A-B: %+v", books.Netted[0])
	}
	if books.Netted[1].FromBranchID != testBranchA || books.Netted[1].ToBranchID != testBranchC || books.Netted[1].NetMinor != 10_000 {
		t.Fatalf("netted A-C: %+v", books.Netted[1])
	}
	positions := map[string]BranchPosition{}
	for _, p := range books.Positions {
		positions[p.BranchID] = p
	}
	if positions[testBranchA].NetMinor != -40_000 || positions[testBranchB].NetMinor != 30_000 || positions[testBranchC].NetMinor != 10_000 {
		t.Fatalf("positions: %+v", books.Positions)
	}
	if books.NetGroupMinor != 0 {
		t.Fatalf("group net must be zero: %+v", books)
	}
	if len(overview.Brief) == 0 {
		t.Fatal("brief should mention the pending inter-branch entry")
	}
	foundPending := false
	for _, item := range overview.Brief {
		if item.Code == BriefPendingInterBranch && item.Ref == overview.InterBranch[3].ID {
			foundPending = true
		}
	}
	if !foundPending {
		t.Fatalf("pending inter-branch brief missing: %+v", overview.Brief)
	}
	if len(store.state[testTenant].InterBranch) != 4 {
		t.Fatalf("entries: %d", len(store.state[testTenant].InterBranch))
	}

	// Validation.
	if _, err := svc.RequestInterBranch(ctx, testTenant, testOwner, InterBranchInput{
		OperationID: "ib-same", FromBranchID: testBranchA, ToBranchID: testBranchA, AmountMinor: 100, Description: "x",
	}); err == nil || asRule(t, err).Code != "same_branch" {
		t.Fatalf("same branch: %v", err)
	}
	if _, err := svc.RequestInterBranch(ctx, testTenant, testOwner, InterBranchInput{
		OperationID: "ib-zero", FromBranchID: testBranchA, ToBranchID: testBranchB, AmountMinor: 0, Description: "x",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("zero amount: %v", err)
	}
}

func feeStructureInput(op string, publish bool) FeeStructureInput {
	return FeeStructureInput{
		OperationID: op, Name: "Group 2027", EffectiveFrom: "2027-04-01", Publish: publish,
		Heads: []FeeHeadInput{
			{Code: "tuition", Label: "Tuition", AmountMinor: 120_000, Locked: true},
			{Code: "transport", Label: "Transport", AmountMinor: 20_000},
			{Code: "misc", Label: "Misc", AmountMinor: 5_000},
		},
	}
}

func TestGroupFeeStructureOverridesLockedHeadsAndEffectiveDates(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	draft, err := svc.CreateFeeStructure(ctx, testTenant, testOwner, feeStructureInput("fee-1", false))
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if draft.Status != FeeDraft || draft.Version != 1 {
		t.Fatalf("draft: %+v", draft)
	}
	if _, err := svc.SetFeeOverride(ctx, testTenant, testOwner, draft.ID, FeeOverrideInput{
		OperationID: "ov-draft", BranchID: testBranchA, EffectiveFrom: "2027-05-01", Reason: "local",
		Heads: []OverrideHeadInput{{Code: "transport", AmountMinor: 25_000}},
	}); err == nil || asRule(t, err).Code != "structure_not_published" {
		t.Fatalf("override on draft: %v", err)
	}
	published, err := svc.PublishFeeStructure(ctx, testTenant, testOwner, draft.ID, PublishFeeInput{OperationID: "pub-1"})
	if err != nil || published.Status != FeePublished {
		t.Fatalf("publish: %+v %v", published, err)
	}
	if _, err := svc.PublishFeeStructure(ctx, testTenant, testOwner, draft.ID, PublishFeeInput{OperationID: "pub-2"}); err == nil || asRule(t, err).Code != "already_published" {
		t.Fatalf("second publish: %v", err)
	}
	bad := []struct {
		name string
		in   FeeOverrideInput
		code string
	}{
		{"before structure", FeeOverrideInput{OperationID: "ov-early", BranchID: testBranchA, EffectiveFrom: "2027-03-31", Reason: "x", Heads: []OverrideHeadInput{{Code: "transport", AmountMinor: 1}}}, "override_before_structure"},
		{"locked head", FeeOverrideInput{OperationID: "ov-locked", BranchID: testBranchA, EffectiveFrom: "2027-05-01", Reason: "x", Heads: []OverrideHeadInput{{Code: "TUITION", AmountMinor: 90_000}}}, "head_locked"},
		{"unknown head", FeeOverrideInput{OperationID: "ov-unknown", BranchID: testBranchA, EffectiveFrom: "2027-05-01", Reason: "x", Heads: []OverrideHeadInput{{Code: "hostel", AmountMinor: 10_000}}}, "unknown_fee_head"},
	}
	for _, tc := range bad {
		if _, err := svc.SetFeeOverride(ctx, testTenant, testOwner, draft.ID, tc.in); err == nil || asRule(t, err).Code != tc.code {
			t.Fatalf("%s: %v", tc.name, err)
		}
	}
	override := FeeOverrideInput{
		OperationID: "ov-1", BranchID: testBranchA, EffectiveFrom: "2027-05-01", Reason: "Local transport cost",
		Heads: []OverrideHeadInput{{Code: "transport", AmountMinor: 25_000}},
	}
	saved, err := svc.SetFeeOverride(ctx, testTenant, testOwner, draft.ID, override)
	if err != nil {
		t.Fatalf("override: %v", err)
	}
	if len(saved.Overrides) != 1 {
		t.Fatalf("overrides: %d", len(saved.Overrides))
	}
	if _, err := svc.SetFeeOverride(ctx, testTenant, testOwner, draft.ID, override); err != nil {
		t.Fatalf("override replay: %v", err)
	}
	stored, _ := svc.Overview(ctx, testTenant)
	if len(stored.FeeStructures[0].Overrides) != 1 {
		t.Fatalf("override replay duplicated rows: %d", len(stored.FeeStructures[0].Overrides))
	}

	amounts := func(fee EffectiveFee) map[string]int64 {
		out := map[string]int64{}
		for _, h := range fee.Heads {
			out[strings.ToLower(h.Code)] = h.AmountMinor
		}
		return out
	}
	before, err := svc.ResolveFee(ctx, testTenant, draft.ID, testBranchA, "2027-04-15")
	if err != nil {
		t.Fatalf("resolve before: %v", err)
	}
	if got := amounts(before); got["tuition"] != 120_000 || got["transport"] != 20_000 || got["misc"] != 5_000 {
		t.Fatalf("before effective date: %+v", got)
	}
	during, err := svc.ResolveFee(ctx, testTenant, draft.ID, testBranchA, "2027-05-10")
	if err != nil {
		t.Fatalf("resolve during: %v", err)
	}
	if got := amounts(during); got["tuition"] != 120_000 || got["transport"] != 25_000 || got["misc"] != 5_000 {
		t.Fatalf("after override: %+v", got)
	}
	// Another branch keeps the group amounts.
	other, _ := svc.ResolveFee(ctx, testTenant, draft.ID, testBranchB, "2027-05-10")
	if got := amounts(other); got["transport"] != 20_000 {
		t.Fatalf("other branch: %+v", got)
	}
	// A duplicate override on the same branch and date is refused; a later
	// date appends a new override and wins from that date.
	if _, err := svc.SetFeeOverride(ctx, testTenant, testOwner, draft.ID, FeeOverrideInput{
		OperationID: "ov-dup", BranchID: testBranchA, EffectiveFrom: "2027-05-01", Reason: "x",
		Heads: []OverrideHeadInput{{Code: "TRANSPORT", AmountMinor: 26_000}},
	}); err == nil || asRule(t, err).Code != "duplicate_override" {
		t.Fatalf("duplicate override: %v", err)
	}
	if _, err := svc.SetFeeOverride(ctx, testTenant, testOwner, draft.ID, FeeOverrideInput{
		OperationID: "ov-2", BranchID: testBranchA, EffectiveFrom: "2027-06-01", Reason: "Fuel rise",
		Heads: []OverrideHeadInput{{Code: "transport", AmountMinor: 30_000}},
	}); err != nil {
		t.Fatalf("second override: %v", err)
	}
	later, _ := svc.ResolveFee(ctx, testTenant, draft.ID, testBranchA, "2027-06-05")
	if got := amounts(later); got["transport"] != 30_000 || got["tuition"] != 120_000 {
		t.Fatalf("later override: %+v", got)
	}

	// A new version for a later date; the same name and date is refused.
	next := feeStructureInput("fee-2", true)
	next.EffectiveFrom = "2028-04-01"
	versioned, err := svc.CreateFeeStructure(ctx, testTenant, testOwner, next)
	if err != nil {
		t.Fatalf("version 2: %v", err)
	}
	if versioned.Version != 2 {
		t.Fatalf("version: %+v", versioned)
	}
	if _, err := svc.CreateFeeStructure(ctx, testTenant, testOwner, feeStructureInput("fee-dup", true)); err == nil || asRule(t, err).Code != "duplicate_effective_date" {
		t.Fatalf("duplicate effective date: %v", err)
	}
	dupeHeads := feeStructureInput("fee-heads", true)
	dupeHeads.Heads = []FeeHeadInput{{Code: "tuition", Label: "A", AmountMinor: 1}, {Code: "TUITION", Label: "B", AmountMinor: 2}}
	if _, err := svc.CreateFeeStructure(ctx, testTenant, testOwner, dupeHeads); !errors.Is(err, ErrInvalid) {
		t.Fatalf("duplicate heads: %v", err)
	}
}

func TestDelegationMatrixDefaultsUpdateReplayLockAndAudit(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	overview, err := svc.Overview(ctx, testTenant)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(overview.DelegationMatrix) != len(DelegationAreas) {
		t.Fatalf("matrix rows: %d", len(overview.DelegationMatrix))
	}
	for _, row := range overview.DelegationMatrix {
		if row.Mode != DelegationAdminOnly || row.Locked {
			t.Fatalf("default row must be admin_only and unlocked: %+v", row)
		}
	}
	row, err := svc.SetDelegation(ctx, testTenant, testOwner, DelegationInput{
		OperationID: "del-1", Area: "branding", Mode: DelegationDelegable,
	})
	if err != nil {
		t.Fatalf("set delegation: %v", err)
	}
	if row.Mode != DelegationDelegable || row.UpdatedBy != testOwner || row.UpdatedAt == "" {
		t.Fatalf("updated row: %+v", row)
	}
	if replay, err := svc.SetDelegation(ctx, testTenant, testOwner, DelegationInput{
		OperationID: "del-1", Area: "branding", Mode: DelegationDelegable,
	}); err != nil || replay.Mode != DelegationDelegable {
		t.Fatalf("replay: %+v %v", replay, err)
	}
	if _, err := svc.SetDelegation(ctx, testTenant, testOwner, DelegationInput{
		OperationID: "del-1", Area: "branding", Mode: DelegationAdminOnly,
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict: %v", err)
	}
	if _, err := svc.SetDelegation(ctx, testTenant, testApprover, DelegationInput{
		OperationID: "del-1", Area: "branding", Mode: DelegationDelegable,
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("actor conflict: %v", err)
	}
	if _, err := svc.SetDelegation(ctx, testTenant, testOwner, DelegationInput{
		OperationID: "del-bad-area", Area: "unknown", Mode: DelegationDelegable,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown area: %v", err)
	}
	if _, err := svc.SetDelegation(ctx, testTenant, testOwner, DelegationInput{
		OperationID: "del-bad-mode", Area: "branding", Mode: "everyone",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad mode: %v", err)
	}

	locked, err := svc.SetDelegationLock(ctx, testTenant, "super-1", "branding", true, "Group policy")
	if err != nil {
		t.Fatalf("lock row: %v", err)
	}
	if !locked.Locked || locked.LockedBy != "super-1" || locked.LockedAt == "" || locked.Mode != DelegationDelegable {
		t.Fatalf("locked row: %+v", locked)
	}
	if _, err := svc.SetDelegation(ctx, testTenant, testOwner, DelegationInput{
		OperationID: "del-locked", Area: "branding", Mode: DelegationAdminOnly,
	}); err == nil || asRule(t, err).Code != "delegation_locked" {
		t.Fatalf("locked row update: %v", err)
	}
	if _, err := svc.SetDelegationLock(ctx, testTenant, "super-1", "branding", false, ""); !errors.Is(err, ErrInvalid) {
		t.Fatalf("lock without reason: %v", err)
	}
	// Repeating the same lock state is a no-op and writes no extra audit row.
	stateBefore, _ := svc.Store.Load(ctx, testTenant)
	auditBefore := len(stateBefore.Audit)
	if _, err := svc.SetDelegationLock(ctx, testTenant, "super-1", "branding", true, "Repeated"); err != nil {
		t.Fatalf("repeat lock: %v", err)
	}
	stateAfter, _ := svc.Store.Load(ctx, testTenant)
	if len(stateAfter.Audit) != auditBefore {
		t.Fatalf("repeat lock wrote audit rows: %d -> %d", auditBefore, len(stateAfter.Audit))
	}
	overview, err = svc.Overview(ctx, testTenant)
	if err != nil {
		t.Fatalf("overview 2: %v", err)
	}
	found := false
	for _, row := range overview.DelegationMatrix {
		if row.Area == "branding" {
			found = true
			if !row.Locked || row.LockedBy != "super-1" || row.Mode != DelegationDelegable {
				t.Fatalf("overview locked row: %+v", row)
			}
		}
	}
	if !found {
		t.Fatal("branding row missing from overview")
	}
	unlocked, err := svc.SetDelegationLock(ctx, testTenant, "super-1", "branding", false, "Policy changed")
	if err != nil {
		t.Fatalf("unlock row: %v", err)
	}
	if unlocked.Locked || unlocked.LockedBy != "" || unlocked.LockedAt != "" {
		t.Fatalf("unlocked row: %+v", unlocked)
	}
	if row, err := svc.SetDelegation(ctx, testTenant, testOwner, DelegationInput{
		OperationID: "del-unlocked", Area: "branding", Mode: DelegationAdminOnly,
	}); err != nil || row.Mode != DelegationAdminOnly {
		t.Fatalf("update after unlock: %+v %v", row, err)
	}

	// Audit rows capture actor, area and reason and never carry message text.
	state, _ := svc.Store.Load(ctx, testTenant)
	var updated, lockedAudit, unlockedAudit bool
	for _, event := range state.Audit {
		switch event.Action {
		case "delegation_updated":
			if event.TargetID == "branding" && event.Actor == testOwner {
				updated = true
			}
		case "delegation_locked":
			if event.TargetID == "branding" && event.Reason == "Group policy" && event.Actor == "super-1" {
				lockedAudit = true
			}
		case "delegation_unlocked":
			if event.TargetID == "branding" && event.Reason == "Policy changed" && event.Actor == "super-1" {
				unlockedAudit = true
			}
		}
	}
	if !updated || !lockedAudit || !unlockedAudit {
		t.Fatalf("audit records: updated=%t locked=%t unlocked=%t", updated, lockedAudit, unlockedAudit)
	}
}

func TestDelegationRoutesPermissionsAndPlatformLock(t *testing.T) {
	store := NewMemoryStore()
	store.setBranchLimit(testTenant, 2)
	writer := groupHandler(t, groupPrincipal(testTenant, testOwner, true, []string{"*"}, ActionRead, ActionWrite), store)
	branchManager := groupHandler(t, groupPrincipal(testTenant, "branch-manager-1", false, []string{"*"}, ActionRead), store)
	platform := groupHandler(t, &httpx.Principal{Subject: "super-1", Platform: true, Permissions: []string{"*"}}, store)
	platformReadOnly := groupHandler(t, &httpx.Principal{Subject: "platform-auditor-1", Platform: true, Permissions: []string{ActionPlatformDelegationRead}}, store)
	anonymous := groupHandler(t, nil, store)

	if code, _ := call(t, writer, http.MethodPost, "/v1/multi-branch/delegation-matrix",
		`{"operationId":"http-del-1","area":"fees","mode":"delegable"}`); code != http.StatusOK {
		t.Fatalf("tenant set delegation status %d", code)
	}
	if code, _ := call(t, branchManager, http.MethodPost, "/v1/multi-branch/delegation-matrix",
		`{"operationId":"http-del-denied","area":"fees","mode":"admin_only"}`); code != http.StatusForbidden {
		t.Fatalf("branch manager write status %d", code)
	}
	if code, body := call(t, branchManager, http.MethodGet, "/v1/multi-branch", ""); code != http.StatusOK {
		t.Fatalf("branch manager read %d %+v", code, body)
	} else if rows, _ := body["delegationMatrix"].([]any); len(rows) != len(DelegationAreas) {
		t.Fatalf("branch manager matrix rows: %+v", body["delegationMatrix"])
	}
	if code, _ := call(t, anonymous, http.MethodPost, "/v1/multi-branch/delegation-matrix",
		`{"operationId":"http-del-anon","area":"fees","mode":"admin_only"}`); code != http.StatusUnauthorized {
		t.Fatalf("anonymous status %d", code)
	}

	platformPath := "/v1/platform/tenants/" + testTenant + "/delegation-matrix"
	if code, _ := call(t, writer, http.MethodGet, platformPath, ""); code != http.StatusForbidden {
		t.Fatalf("tenant on platform route status %d", code)
	}
	if code, body := call(t, platform, http.MethodGet, platformPath, ""); code != http.StatusOK {
		t.Fatalf("platform list status %d %+v", code, body)
	} else if rows, _ := body["rows"].([]any); len(rows) != len(DelegationAreas) {
		t.Fatalf("platform rows: %+v", body["rows"])
	}
	lockPath := platformPath + "/fees/lock"
	if code, _ := call(t, platformReadOnly, http.MethodPut, lockPath,
		`{"locked":true,"reason":"Central policy"}`); code != http.StatusForbidden {
		t.Fatalf("read-only platform lock status %d", code)
	}
	if code, _ := call(t, platform, http.MethodPut, lockPath, `{"locked":true}`); code != http.StatusBadRequest {
		t.Fatalf("lock without reason status %d", code)
	}
	if code, body := call(t, platform, http.MethodPut, lockPath,
		`{"locked":true,"reason":"Central policy"}`); code != http.StatusOK || body["locked"] != true {
		t.Fatalf("platform lock %d %+v", code, body)
	}
	if code, body := call(t, writer, http.MethodPost, "/v1/multi-branch/delegation-matrix",
		`{"operationId":"http-del-locked","area":"fees","mode":"admin_only"}`); code != http.StatusConflict {
		t.Fatalf("tenant update on locked row status %d %+v", code, body)
	} else if body["code"] != "delegation_locked" {
		t.Fatalf("locked code: %+v", body["code"])
	}
	// Another tenant's matrix is separate and cannot lock this tenant's row.
	otherPath := "/v1/platform/tenants/" + testOther + "/delegation-matrix"
	if code, body := call(t, platform, http.MethodGet, otherPath, ""); code != http.StatusOK {
		t.Fatalf("other tenant platform list %d %+v", code, body)
	}
	if code, _ := call(t, platform, http.MethodPut, platformPath+"/unknown/lock",
		`{"locked":true,"reason":"x"}`); code != http.StatusBadRequest {
		t.Fatalf("unknown area status %d", code)
	}
}

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func groupPrincipal(tenant, actor string, admin bool, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: actor, TenantID: tenant, Admin: admin, Branches: branches, Permissions: permissions}
}

func groupHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func call(t *testing.T, h http.Handler, method, path, body string) (int, map[string]any) {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = bytes.NewBufferString(body)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v body=%s", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func TestApprovalsRefuseBranchesOutsideTenant(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	transfer, err := svc.RequestTransfer(ctx, testTenant, testOwner, TransferInput{
		OperationID: "branch-check-transfer", StudentID: testStudentID, StudentReference: "STU-1",
		FromBranchID: testBranchA, ToBranchID: testBranchB, BalanceMinor: 100, Reason: "Family moved",
	})
	if err != nil {
		t.Fatalf("request transfer: %v", err)
	}
	store.mu.Lock()
	delete(store.branches[testTenant], testBranchB)
	store.mu.Unlock()
	if _, err := svc.ApproveTransfer(ctx, testTenant, testApprover, transfer.ID, TransferApproveInput{OperationID: "branch-check-approve"}); !isRule(t, err, "unknown_branch") {
		t.Fatalf("transfer approval with removed branch: %v", err)
	}
	store.seedBranch(testTenant, testBranchB)
	entry, err := svc.RequestInterBranch(ctx, testTenant, testOwner, InterBranchInput{
		OperationID: "branch-check-inter", FromBranchID: testBranchA, ToBranchID: testBranchB,
		AmountMinor: 500, Description: "Shared library cost",
	})
	if err != nil {
		t.Fatalf("request inter-branch: %v", err)
	}
	store.mu.Lock()
	delete(store.branches[testTenant], testBranchB)
	store.mu.Unlock()
	if _, err := svc.ApproveInterBranch(ctx, testTenant, testApprover, entry.ID, InterBranchApproveInput{OperationID: "branch-check-inter-approve"}); !isRule(t, err, "unknown_branch") {
		t.Fatalf("inter-branch approval with removed branch: %v", err)
	}
}

func TestMultiBranchRoutesPermissionsTenantScopeAndReplay(t *testing.T) {
	store := NewMemoryStore()
	store.setBranchLimit(testTenant, 2)
	for _, branch := range []string{testBranchA, testBranchB, testBranchC} {
		store.seedBranch(testTenant, branch)
	}
	anonymous := groupHandler(t, nil, store)
	platform := groupHandler(t, &httpx.Principal{Subject: "super-1", Platform: true, Permissions: []string{"*"}}, store)
	reader := groupHandler(t, groupPrincipal(testTenant, "auditor-1", false, []string{"*"}, ActionRead), store)
	noBranches := groupHandler(t, groupPrincipal(testTenant, "no-branches", false, nil, ActionRead, ActionWrite), store)
	writer := groupHandler(t, groupPrincipal(testTenant, testOwner, true, []string{testBranchA}, ActionRead, ActionWrite), store)
	writer2 := groupHandler(t, groupPrincipal(testTenant, "owner-2", true, []string{"*"}, ActionRead, ActionWrite), store)
	approver := groupHandler(t, groupPrincipal(testTenant, testApprover, true, nil, ActionRead, ActionApprove), store)
	branchOnly := groupHandler(t, groupPrincipal(testTenant, "branch-user", false, []string{testBranchA}, ActionRead, ActionWrite), store)
	otherBranch := "44444444-4444-4444-8444-444444444444"

	if code, _ := call(t, anonymous, http.MethodGet, "/v1/multi-branch", ""); code != http.StatusUnauthorized {
		t.Fatalf("anonymous status %d", code)
	}
	if code, _ := call(t, platform, http.MethodGet, "/v1/multi-branch", ""); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}
	if code, _ := call(t, noBranches, http.MethodGet, "/v1/multi-branch", ""); code != http.StatusForbidden {
		t.Fatalf("missing branch list group status %d", code)
	}
	if code, _ := call(t, branchOnly, http.MethodGet, "/v1/multi-branch", ""); code != http.StatusForbidden {
		t.Fatalf("branch-limited group status %d", code)
	}
	code, overview := call(t, reader, http.MethodGet, "/v1/multi-branch", "")
	if code != http.StatusOK || overview["empty"] != true {
		t.Fatalf("reader overview %d %+v", code, overview)
	}
	snapshotBody := `{"operationId":"http-snap-1","branchId":"` + testBranchA +
		`","branchName":"Campus A","asOfDate":"2027-04-10","syncedAt":"2027-04-10T08:00:00Z","activeStudents":100,"feeCollectedMinor":900000,"feeExpectedMinor":1000000,"attendancePresent":90,"attendanceTotal":100}`
	if code, _ := call(t, reader, http.MethodPost, "/v1/multi-branch/branches", snapshotBody); code != http.StatusForbidden {
		t.Fatalf("reader write status %d", code)
	}
	if code, body := call(t, writer, http.MethodPost, "/v1/multi-branch/branches", snapshotBody); code != http.StatusOK || body["branchId"] != testBranchA {
		t.Fatalf("record branch %d %+v", code, body)
	}
	if code, body := call(t, writer, http.MethodPost, "/v1/multi-branch/branches", snapshotBody); code != http.StatusOK || body["branchId"] != testBranchA {
		t.Fatalf("record branch replay %d %+v", code, body)
	}
	if code, _ := call(t, writer2, http.MethodPost, "/v1/multi-branch/branches", snapshotBody); code != http.StatusConflict {
		t.Fatalf("actor operation conflict status %d", code)
	}
	if code, _ := call(t, writer, http.MethodPost, "/v1/multi-branch/branches",
		strings.Replace(snapshotBody, `"activeStudents":100`, `"activeStudents":101`, 1)); code != http.StatusConflict {
		t.Fatalf("operation conflict status %d", code)
	}
	if code, _ := call(t, writer, http.MethodPost, "/v1/multi-branch/branches", `{"operationId":"bad","branchId":"nope"}`); code != http.StatusBadRequest {
		t.Fatalf("invalid branch status %d", code)
	}
	unknown := strings.Replace(snapshotBody, `"operationId":"http-snap-1"`, `"operationId":"http-snap-unknown"`, 1)
	unknown = strings.Replace(unknown, testBranchA, otherBranch, 1)
	if code, body := call(t, writer, http.MethodPost, "/v1/multi-branch/branches", unknown); code != http.StatusConflict || body["code"] != "unknown_branch" {
		t.Fatalf("unknown branch body %d %+v", code, body)
	}
	limitedStore := NewMemoryStore()
	limitedStore.setBranchLimit(testTenant, 1)
	limitedStore.seedBranch(testTenant, testBranchA)
	limitedStore.seedBranch(testTenant, testBranchB)
	limitedWriter := groupHandler(t, groupPrincipal(testTenant, testOwner, true, []string{"*"}, ActionRead, ActionWrite), limitedStore)
	if code, body := call(t, limitedWriter, http.MethodPost, "/v1/multi-branch/branches", snapshotBody); code != http.StatusOK {
		t.Fatalf("limited first branch %d %+v", code, body)
	}
	secondBranch := strings.Replace(snapshotBody, `"operationId":"http-snap-1"`, `"operationId":"http-snap-2"`, 1)
	secondBranch = strings.Replace(secondBranch, testBranchA, testBranchB, 1)
	if code, body := call(t, limitedWriter, http.MethodPost, "/v1/multi-branch/branches", secondBranch); code != http.StatusConflict || body["code"] != "branch_limit" {
		t.Fatalf("branch limit body %d %+v", code, body)
	}

	transferBody := `{"operationId":"http-tr-1","studentId":"` + testStudentID +
		`","studentReference":"STU-1","fromBranchId":"` + testBranchA + `","toBranchId":"` + testBranchB +
		`","balanceMinor":45000,"reason":"Family moved"}`
	code, transfer := call(t, writer, http.MethodPost, "/v1/multi-branch/transfers", transferBody)
	if code != http.StatusCreated || transfer["status"] != TransferPending {
		t.Fatalf("request transfer %d %+v", code, transfer)
	}
	transferID := transfer["id"].(string)
	if code, again := call(t, writer, http.MethodPost, "/v1/multi-branch/transfers", transferBody); code != http.StatusCreated || again["id"] != transferID {
		t.Fatalf("request replay %d %+v", code, again)
	}
	if code, _ := call(t, reader, http.MethodPost, "/v1/multi-branch/transfers/"+transferID+"/approve", `{"operationId":"http-ap-0"}`); code != http.StatusForbidden {
		t.Fatalf("reader approve status %d", code)
	}
	if code, body := call(t, approver, http.MethodPost, "/v1/multi-branch/transfers/"+transferID+"/approve", `{"operationId":"http-ap-1"}`); code != http.StatusOK || body["status"] != TransferApproved {
		t.Fatalf("approve transfer %d %+v", code, body)
	}
	if code, body := call(t, approver, http.MethodPost, "/v1/multi-branch/transfers/"+transferID+"/approve", `{"operationId":"http-ap-1"}`); code != http.StatusOK || body["status"] != TransferApproved {
		t.Fatalf("approve replay %d %+v", code, body)
	}
	if code, _ := call(t, approver, http.MethodPost, "/v1/multi-branch/transfers/"+transferID+"/approve", `{"operationId":"http-ap-2"}`); code != http.StatusConflict {
		t.Fatalf("second approval status %d", code)
	}
	if code, body := call(t, approver, http.MethodPost, "/v1/multi-branch/transfers/"+transferID+"/reverse",
		`{"operationId":"http-rev-1","reason":"Admission cancelled"}`); code != http.StatusOK || body["status"] != TransferReversed {
		t.Fatalf("reverse transfer %d %+v", code, body)
	}
	if code, _ := call(t, writer, http.MethodPost, "/v1/multi-branch/transfers",
		strings.Replace(transferBody, `"toBranchId":"`+testBranchB+`"`, `"toBranchId":"`+testBranchA+`"`, 1)); code != http.StatusConflict {
		t.Fatalf("same branch status %d", code)
	}

	structureBody := `{"operationId":"http-fee-1","name":"Group 2027","effectiveFrom":"2027-04-01","publish":true,"heads":[{"code":"tuition","label":"Tuition","amountMinor":120000,"locked":true},{"code":"transport","label":"Transport","amountMinor":20000}]}`
	code, structure := call(t, writer, http.MethodPost, "/v1/multi-branch/fee-structures", structureBody)
	if code != http.StatusCreated || structure["status"] != FeePublished {
		t.Fatalf("create structure %d %+v", code, structure)
	}
	structureID := structure["id"].(string)
	if code, _ := call(t, writer, http.MethodPost, "/v1/multi-branch/fee-structures/"+structureID+"/overrides",
		`{"operationId":"http-ov-locked","branchId":"`+testBranchA+`","effectiveFrom":"2027-05-01","reason":"x","heads":[{"code":"tuition","amountMinor":1}]}`); code != http.StatusConflict {
		t.Fatalf("locked head status %d", code)
	}
	if code, _ := call(t, writer, http.MethodPost, "/v1/multi-branch/fee-structures/"+structureID+"/overrides",
		`{"operationId":"http-ov-1","branchId":"`+testBranchA+`","effectiveFrom":"2027-05-01","reason":"Fuel","heads":[{"code":"transport","amountMinor":25000}]}`); code != http.StatusOK {
		t.Fatalf("override status %d", code)
	}
	code, effective := call(t, reader, http.MethodGet, "/v1/multi-branch/fee-structures/"+structureID+"/effective?branchId="+testBranchA+"&date=2027-05-10", "")
	if code != http.StatusOK {
		t.Fatalf("effective status %d %+v", code, effective)
	}
	heads, _ := effective["heads"].([]any)
	if len(heads) != 2 || heads[1].(map[string]any)["amountMinor"].(float64) != 25000 {
		t.Fatalf("effective heads: %+v", heads)
	}

	code, full := call(t, reader, http.MethodGet, "/v1/multi-branch", "")
	if code != http.StatusOK || full["empty"] != false || len(full["transfers"].([]any)) != 1 || len(full["branches"].([]any)) != 1 {
		t.Fatalf("full overview %d %+v", code, full)
	}

	// Tenant isolation: another tenant sees an empty document.
	other := groupHandler(t, groupPrincipal(testOther, "owner-other", true, nil, "*"), store)
	code, otherOverview := call(t, other, http.MethodGet, "/v1/multi-branch", "")
	if code != http.StatusOK || otherOverview["empty"] != true {
		t.Fatalf("other tenant overview %d %+v", code, otherOverview)
	}
}
