package desktop_workspace

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

const (
	unitTenant = "11111111-1111-4111-8111-111111111111"
	unitBranch = "22222222-2222-4222-8222-222222222222"
	unitActor  = "33333333-3333-4333-8333-333333333333"
	unitDevice = "pc-frontdesk-01"
)

func testService() (*Service, *MemoryStore) {
	store := NewMemoryStore()
	store.Counts = Counts{Students: 10, Guardians: 8, LedgerEntries: 20, SyncOperations: 3}
	now := time.Date(2027, 1, 2, 9, 0, 0, 0, time.UTC)
	return &Service{Store: store, Now: func() time.Time { return now }}, store
}

func TestRolePlanOrderAndEstimates(t *testing.T) {
	if got := RoleKey([]string{"Teacher"}); got != "teacher" {
		t.Fatalf("teacher role key = %q", got)
	}
	if got := RoleKey([]string{"teacher", "Fee_Cashier"}); got != "finance" {
		t.Fatalf("finance precedence = %q", got)
	}
	if got := RoleKey([]string{"librarian"}); got != "general" {
		t.Fatalf("general role key = %q", got)
	}
	finance := BuildStages("finance", Counts{Students: 10, Guardians: 8, LedgerEntries: 20, SyncOperations: 3})
	if len(finance) != 4 || finance[0].Key != StageFees || finance[1].Key != StagePeople ||
		finance[2].Key != StageTodayClasses || finance[3].Key != StageHistory {
		t.Fatalf("finance stages = %+v", finance)
	}
	if finance[0].EstimatedByte != 20*420 || finance[1].EstimatedByte != 10*900+8*500 ||
		finance[2].EstimatedByte != 10*256 || finance[3].EstimatedByte != 3*180 {
		t.Fatalf("stage estimates = %+v", finance)
	}
	if len(finance[0].EntityTypes) == 0 || len(finance[3].EntityTypes) == 0 {
		t.Fatal("each stage must name its entity types")
	}
	teacher := BuildStages("teacher", Counts{})
	if teacher[0].Key != StageTodayClasses {
		t.Fatalf("teacher first stage = %q", teacher[0].Key)
	}
	for _, stage := range teacher {
		if stage.EstimatedByte < 0 {
			t.Fatalf("negative estimate: %+v", stage)
		}
	}
}

func TestStartSignInIsResumableAndProgressIsMonotonic(t *testing.T) {
	svc, _ := testService()
	ctx := context.Background()
	first, resumed, err := svc.StartSignIn(ctx, unitTenant, unitBranch, unitActor, []string{"accountant"}, unitDevice)
	if err != nil {
		t.Fatal(err)
	}
	if resumed {
		t.Fatal("first sign-in must not be marked resumed")
	}
	if first.RoleKey != "finance" || first.Stages[0].Key != StageFees || first.BytesTotal != 10*900+8*500+20*420+3*180+10*256 {
		t.Fatalf("session plan = %+v", first)
	}
	again, resumed, err := svc.StartSignIn(ctx, unitTenant, unitBranch, unitActor, []string{"teacher"}, unitDevice)
	if err != nil {
		t.Fatal(err)
	}
	if !resumed || again.ID != first.ID || again.RoleKey != "finance" {
		t.Fatalf("resume changed the plan: %+v resumed=%v", again, resumed)
	}
	got, err := svc.GetSignIn(ctx, unitTenant, unitBranch, unitDevice)
	if err != nil || got.ID != first.ID {
		t.Fatalf("get sign-in: %+v err=%v", got, err)
	}

	advanced, replayed, err := svc.AdvanceSignIn(ctx, unitTenant, unitBranch, unitActor, unitDevice, ProgressInput{
		StageIndex: 1, BytesDone: first.Stages[0].EstimatedByte, Cursor: 128, Status: SignInActive, Revision: 1,
	})
	if err != nil {
		t.Fatal(err)
	}
	if replayed || advanced.Revision != 2 || advanced.StageIndex != 1 || advanced.BytesDone != first.Stages[0].EstimatedByte {
		t.Fatalf("advanced = %+v replayed=%v", advanced, replayed)
	}
	// Repeating the current values is a replay, even with the stale revision.
	replay, replayed, err := svc.AdvanceSignIn(ctx, unitTenant, unitBranch, unitActor, unitDevice, ProgressInput{
		StageIndex: 1, BytesDone: first.Stages[0].EstimatedByte, Cursor: 128, Status: SignInActive, Revision: 1,
	})
	if err != nil || !replayed || replay.Revision != 2 {
		t.Fatalf("replay = %+v replayed=%v err=%v", replay, replayed, err)
	}
	if _, _, err := svc.AdvanceSignIn(ctx, unitTenant, unitBranch, unitActor, unitDevice, ProgressInput{
		StageIndex: 0, BytesDone: 0, Cursor: 0, Status: SignInActive, Revision: 2,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("backward progress error = %v", err)
	}
	if _, _, err := svc.AdvanceSignIn(ctx, unitTenant, unitBranch, unitActor, unitDevice, ProgressInput{
		StageIndex: 2, BytesDone: first.BytesTotal, Cursor: 256, Status: SignInActive, Revision: 1,
	}); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale revision error = %v", err)
	}
	// Completion needs every stage and byte accounted for.
	if _, _, err := svc.AdvanceSignIn(ctx, unitTenant, unitBranch, unitActor, unitDevice, ProgressInput{
		StageIndex: len(first.Stages), BytesDone: first.BytesTotal - 1, Cursor: 512, Status: SignInCompleted, Revision: 2,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("partial completion error = %v", err)
	}
	done, replayed, err := svc.AdvanceSignIn(ctx, unitTenant, unitBranch, unitActor, unitDevice, ProgressInput{
		StageIndex: len(first.Stages), BytesDone: first.BytesTotal, Cursor: 512, Status: SignInCompleted, Revision: 2,
	})
	if err != nil || replayed || done.Status != SignInCompleted || done.Revision != 3 {
		t.Fatalf("completion = %+v replayed=%v err=%v", done, replayed, err)
	}
	if _, _, err := svc.AdvanceSignIn(ctx, unitTenant, unitBranch, unitActor, unitDevice, ProgressInput{
		StageIndex: len(first.Stages), BytesDone: first.BytesTotal, Cursor: 1024, Status: SignInCompleted, Revision: 3,
	}); !errors.Is(err, ErrConflict) {
		t.Fatalf("completed session change error = %v", err)
	}
}

func TestSignInValidationAndNotFound(t *testing.T) {
	svc, _ := testService()
	ctx := context.Background()
	if _, _, err := svc.StartSignIn(ctx, unitTenant, unitBranch, unitActor, nil, "bad device"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad device error = %v", err)
	}
	if _, _, err := svc.StartSignIn(ctx, "", unitBranch, unitActor, nil, unitDevice); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing tenant error = %v", err)
	}
	if _, err := svc.GetSignIn(ctx, unitTenant, unitBranch, "missing-pc"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing session error = %v", err)
	}
}

func TestRelocationIsIdempotentAppendOnlyAndValidated(t *testing.T) {
	svc, _ := testService()
	ctx := context.Background()
	manifest := strings.Repeat("a", 64)
	in := RelocationInput{
		OperationID: "reloc-1", WorkspaceID: "ws-1", DeviceID: unitDevice,
		ManifestSHA256: manifest, State: LocationSwitched, Note: "disk upgraded",
	}
	first, replayed, err := svc.RecordRelocation(ctx, unitTenant, unitBranch, unitActor, in)
	if err != nil {
		t.Fatal(err)
	}
	if replayed || first.ID == "" || first.ManifestSHA256 != manifest {
		t.Fatalf("first = %+v replayed=%v", first, replayed)
	}
	again, replayed, err := svc.RecordRelocation(ctx, unitTenant, unitBranch, unitActor, in)
	if err != nil || !replayed || again.ID != first.ID {
		t.Fatalf("replay = %+v replayed=%v err=%v", again, replayed, err)
	}
	changed := in
	changed.State = LocationRolledBack
	if _, _, err := svc.RecordRelocation(ctx, unitTenant, unitBranch, unitActor, changed); !errors.Is(err, ErrConflict) {
		t.Fatalf("changed payload error = %v", err)
	}
	if _, _, err := svc.RecordRelocation(ctx, unitTenant, unitBranch, unitActor, RelocationInput{
		OperationID: "reloc-2", WorkspaceID: "../escape", DeviceID: unitDevice,
		ManifestSHA256: manifest, State: LocationSwitched,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("path separator error = %v", err)
	}
	if _, _, err := svc.RecordRelocation(ctx, unitTenant, unitBranch, unitActor, RelocationInput{
		OperationID: "reloc-3", WorkspaceID: "ws-1", DeviceID: unitDevice,
		ManifestSHA256: "ABC", State: LocationSwitched,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("short manifest error = %v", err)
	}
	if _, _, err := svc.RecordRelocation(ctx, unitTenant, unitBranch, unitActor, RelocationInput{
		OperationID: "reloc-4", WorkspaceID: "ws-1", DeviceID: unitDevice,
		ManifestSHA256: manifest, State: "copied",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad state error = %v", err)
	}
	list, err := svc.ListRelocations(ctx, unitTenant, unitBranch)
	if err != nil || len(list) != 1 {
		t.Fatalf("list = %+v err=%v", list, err)
	}
}
