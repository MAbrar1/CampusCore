package fees_accounts_and_cash

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

const (
	testTenant = "tenant-1"
	testBranch = "branch-1"
)

func fixtureNow() time.Time {
	return time.Date(2027, 5, 12, 10, 0, 0, 0, time.UTC)
}

func fixtureDues() []StudentDue {
	return []StudentDue{
		{
			StudentID: "student-1", StudentName: "Alice Example", ClassLabel: "Grade 5 A",
			FamilyID: "guardian-1", GuardianName: "Guardian One", AmountMinor: 120000,
			Currency: "PKR", OldestDueOn: time.Date(2027, 5, 4, 9, 0, 0, 0, time.UTC),
		},
		{
			StudentID: "student-2", StudentName: "Bob Example", ClassLabel: "Grade 7 B",
			FamilyID: "guardian-1", GuardianName: "Guardian One", AmountMinor: 50000,
			Currency: "PKR", OldestDueOn: time.Date(2027, 4, 1, 9, 0, 0, 0, time.UTC),
		},
		{
			StudentID: "student-3", StudentName: "Cara Example", ClassLabel: "Grade 3 A",
			FamilyID: "guardian-2", GuardianName: "Guardian Two", AmountMinor: 10000,
			Currency: "PKR", OldestDueOn: fixtureNow(),
		},
	}
}

func newTestService(t *testing.T) (*Service, *MemoryStore) {
	t.Helper()
	store := NewMemoryStore()
	store.SetDues(testTenant, testBranch, fixtureDues())
	svc := &Service{Store: store, Now: fixtureNow}
	return svc, store
}

func TestAgeingBuckets(t *testing.T) {
	cases := []struct {
		days int
		want string
	}{
		{0, BucketCurrent}, {1, Bucket1to7}, {7, Bucket1to7},
		{8, Bucket8to30}, {30, Bucket8to30}, {31, Bucket31to60},
		{60, Bucket31to60}, {61, Bucket61plus},
	}
	for _, tc := range cases {
		if got := AgeingBucket(tc.days); got != tc.want {
			t.Fatalf("AgeingBucket(%d) = %q, want %q", tc.days, got, tc.want)
		}
	}
}

func TestNextStageIsSequentialAndNeverShames(t *testing.T) {
	cases := []struct {
		current string
		days    int
		want    string
	}{
		{"", 0, ""}, {"", 1, StageReminder}, {"", 40, StageReminder},
		{StageReminder, 7, ""}, {StageReminder, 8, StageCall},
		{StageCall, 30, ""}, {StageCall, 31, StageMeeting},
		{StageMeeting, 99, ""},
	}
	for _, tc := range cases {
		if got := NextStage(tc.current, tc.days); got != tc.want {
			t.Fatalf("NextStage(%q, %d) = %q, want %q", tc.current, tc.days, got, tc.want)
		}
	}
	for _, stage := range []string{StageReminder, StageCall, StageMeeting} {
		message, err := DefaultMessage(stage)
		if err != nil {
			t.Fatalf("default message %s: %v", stage, err)
		}
		if err := ValidateTone(message); err != nil {
			t.Fatalf("default message %s failed tone: %v", stage, err)
		}
	}
}

func TestValidateToneRefusesShamingAndThreats(t *testing.T) {
	for _, bad := range []string{
		"Pay today or we will shame your family.",
		"This is a warning: legal action follows.",
		"You are a chor and a badnam.",
		"آپ کو شرم آنا چاہیے",
	} {
		if err := ValidateTone(bad); !errors.Is(err, ErrUnsafeTone) {
			t.Fatalf("tone %q = %v, want ErrUnsafeTone", bad, err)
		}
	}
	if err := ValidateTone("Assalam-o-Alaikum, please pay the outstanding balance when you can."); err != nil {
		t.Fatalf("polite message refused: %v", err)
	}
	if err := ValidateTone(strings.Repeat("a", 501)); !errors.Is(err, ErrInvalid) {
		t.Fatalf("long message = %v, want ErrInvalid", err)
	}
}

func TestOverviewBuildsFamilyAgeingView(t *testing.T) {
	svc, _ := newTestService(t)
	view, err := svc.Overview(context.Background(), testTenant, testBranch, fixtureNow())
	if err != nil {
		t.Fatal(err)
	}
	if view.AsOf != "2027-05-12" || len(view.Families) != 2 {
		t.Fatalf("overview = %+v", view)
	}
	first := view.Families[0]
	if first.GuardianName != "Guardian One" || first.TotalOutstandingMinor != 170000 {
		t.Fatalf("family one = %+v", first)
	}
	if first.MaxDaysOverdue != 41 || first.AgeingBucket != Bucket31to60 {
		t.Fatalf("family ageing = %+v", first)
	}
	if len(first.Students) != 2 {
		t.Fatalf("students = %+v", first.Students)
	}
	alice := first.Students[0]
	if alice.StudentID != "student-1" || alice.DaysOverdue != 8 || alice.AgeingBucket != Bucket8to30 {
		t.Fatalf("alice = %+v", alice)
	}
	if alice.NextStage != StageReminder || alice.CurrentStage != "" {
		t.Fatalf("alice ladder = %+v", alice)
	}
	second := view.Families[1]
	if second.GuardianName != "Guardian Two" || second.Students[0].OpenPromise != nil {
		t.Fatalf("family two = %+v", second)
	}
	if second.Students[0].NextStage != "" || second.AgeingBucket != BucketCurrent {
		t.Fatalf("current student = %+v", second.Students[0])
	}
}

func TestMembershipIsTenantAndBranchScoped(t *testing.T) {
	svc, _ := newTestService(t)
	other, err := svc.Overview(context.Background(), "tenant-2", testBranch, fixtureNow())
	if err != nil || len(other.Families) != 0 {
		t.Fatalf("other tenant = %+v err=%v", other, err)
	}
	if _, _, err := svc.RecordStage(context.Background(), "", testBranch, "actor", StageInput{
		OperationID: "op", StudentID: "student-1", Stage: StageReminder,
	}); !errors.Is(err, ErrScope) {
		t.Fatalf("missing tenant error = %v", err)
	}
}

func TestReminderLadderReplayAndConflict(t *testing.T) {
	svc, store := newTestService(t)
	ctx := context.Background()
	if _, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-call-first", StudentID: "student-1", Stage: StageCall,
	}); !errors.Is(err, ErrStageSkipped) {
		t.Fatalf("skip error = %v", err)
	}
	ev, replayed, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-reminder-1", StudentID: "student-1", Stage: StageReminder,
	})
	if err != nil || replayed || ev.Stage != StageReminder {
		t.Fatalf("reminder = %+v replayed=%v err=%v", ev, replayed, err)
	}
	if err := ValidateTone(ev.Message); err != nil {
		t.Fatalf("saved default message tone: %v", err)
	}
	again, replayed, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-reminder-1", StudentID: "student-1", Stage: StageReminder,
	})
	if err != nil || !replayed || again.ID != ev.ID {
		t.Fatalf("replay = %+v replayed=%v err=%v", again, replayed, err)
	}
	events, _ := store.ListStageEvents(ctx, testTenant, testBranch)
	if len(events) != 1 {
		t.Fatalf("stored events = %d, want 1", len(events))
	}
	// At 8 days overdue the call stage follows the reminder, but a second
	// reminder with another operation id is refused.
	if _, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-reminder-2", StudentID: "student-1", Stage: StageReminder,
	}); !errors.Is(err, ErrStageAlready) {
		t.Fatalf("duplicate stage error = %v", err)
	}
	if _, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-meeting-early", StudentID: "student-1", Stage: StageMeeting,
	}); !errors.Is(err, ErrStageSkipped) {
		t.Fatalf("early meeting error = %v", err)
	}
	if _, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-reminder-1", StudentID: "student-1", Stage: StageCall,
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("operation conflict error = %v", err)
	}
}

func TestReminderLadderEscalatesToCallTask(t *testing.T) {
	svc, _ := newTestService(t)
	ctx := context.Background()
	// student-2 is 41 days overdue, so the ladder allows reminder, call, meeting
	// one at a time.
	for i, stage := range []string{StageReminder, StageCall, StageMeeting} {
		if _, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
			OperationID: "op-ladder-" + stage, StudentID: "student-2", Stage: stage,
		}); err != nil {
			t.Fatalf("stage %d %s: %v", i, stage, err)
		}
	}
	view, err := svc.Overview(ctx, testTenant, testBranch, fixtureNow())
	if err != nil {
		t.Fatal(err)
	}
	family := view.Families[0]
	if len(family.CallTasks) != 2 {
		t.Fatalf("call tasks = %+v", family.CallTasks)
	}
	for _, task := range family.CallTasks {
		if task.Status != "open" || task.StudentID != "student-2" {
			t.Fatalf("task = %+v", task)
		}
	}
	for _, student := range family.Students {
		if student.StudentID == "student-2" {
			if student.CurrentStage != StageMeeting || student.NextStage != "" {
				t.Fatalf("student-2 ladder = %+v", student)
			}
		}
	}
}

func TestUnsafeMessageIsRefusedBeforeStorage(t *testing.T) {
	svc, store := newTestService(t)
	ctx := context.Background()
	_, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-bad-tone", StudentID: "student-1", Stage: StageReminder,
		Message: "Pay now or we will shame you.",
	})
	if !errors.Is(err, ErrUnsafeTone) {
		t.Fatalf("unsafe tone error = %v", err)
	}
	events, _ := store.ListStageEvents(ctx, testTenant, testBranch)
	if len(events) != 0 {
		t.Fatalf("unsafe message was stored: %+v", events)
	}
}

func TestNoDuesAndNotDueAreRefused(t *testing.T) {
	svc, store := newTestService(t)
	ctx := context.Background()
	if _, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-none", StudentID: "student-unknown", Stage: StageReminder,
	}); !errors.Is(err, ErrNoDues) {
		t.Fatalf("unknown student error = %v", err)
	}
	if _, _, err := svc.RecordStage(ctx, testTenant, testBranch, "cashier-1", StageInput{
		OperationID: "op-current", StudentID: "student-3", Stage: StageReminder,
	}); !errors.Is(err, ErrNoDues) {
		t.Fatalf("not overdue error = %v", err)
	}
	store.SetDues(testTenant, testBranch, nil)
	view, err := svc.Overview(ctx, testTenant, testBranch, fixtureNow())
	if err != nil || len(view.Families) != 0 {
		t.Fatalf("empty overview = %+v err=%v", view, err)
	}
}

func TestPromiseLifecycleAndReplay(t *testing.T) {
	svc, store := newTestService(t)
	ctx := context.Background()
	created, replayed, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-promise-1", StudentID: "student-1", AmountMinor: 60000,
		Currency: "pkr", PromisedOn: "2027-05-20", Note: "Two easy instalments",
	})
	if err != nil || replayed || created.State != PromiseOpen || created.PromiseID == "" {
		t.Fatalf("create promise = %+v replayed=%v err=%v", created, replayed, err)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch, fixtureNow())
	if view.Families[0].Students[0].OpenPromise == nil {
		t.Fatalf("open promise missing from overview: %+v", view.Families[0].Students[0])
	}
	if _, replayed, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-promise-1", StudentID: "student-1", AmountMinor: 60000,
		Currency: "PKR", PromisedOn: "2027-05-20", Note: "Two easy instalments",
	}); err != nil || !replayed {
		t.Fatalf("promise replay replayed=%v err=%v", replayed, err)
	}
	if _, _, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-promise-1", StudentID: "student-1", AmountMinor: 60000,
		Currency: "PKR", PromisedOn: "2027-05-21", Note: "Two easy instalments",
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("changed promised date error = %v", err)
	}
	if _, _, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-promise-1", StudentID: "student-1", AmountMinor: 60000,
		Currency: "PKR", PromisedOn: "2027-05-20", Note: "Different note",
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("changed promise note error = %v", err)
	}
	if _, _, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-promise-2", StudentID: "student-1", AmountMinor: 10000,
		Currency: "PKR", PromisedOn: "2027-05-20",
	}); !errors.Is(err, ErrPromiseOpen) {
		t.Fatalf("second open promise error = %v", err)
	}
	if _, _, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-too-much", StudentID: "student-2", AmountMinor: 999999,
		Currency: "PKR", PromisedOn: "2027-05-20",
	}); !errors.Is(err, ErrPromiseAmount) {
		t.Fatalf("over-balance promise error = %v", err)
	}
	if _, _, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-past", StudentID: "student-2", AmountMinor: 1000,
		Currency: "PKR", PromisedOn: "2027-05-01",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("past date error = %v", err)
	}
	if _, _, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-usd", StudentID: "student-2", AmountMinor: 1000,
		Currency: "USD", PromisedOn: "2027-05-20",
	}); !errors.Is(err, ErrNoDues) {
		t.Fatalf("wrong currency error = %v", err)
	}
	if _, _, err := svc.DecidePromise(ctx, testTenant, testBranch, "cashier-1", created.PromiseID, PromiseDecision{
		OperationID: "op-broken-note", Decision: PromiseBroken,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("broken without note error = %v", err)
	}

	kept, replayed, err := svc.DecidePromise(ctx, testTenant, testBranch, "cashier-2", created.PromiseID, PromiseDecision{
		OperationID: "op-kept", Decision: PromiseKept, Note: "Paid on time",
	})
	if err != nil || replayed || kept.State != PromiseKept {
		t.Fatalf("kept = %+v replayed=%v err=%v", kept, replayed, err)
	}
	if again, replayed, err := svc.DecidePromise(ctx, testTenant, testBranch, "cashier-2", created.PromiseID, PromiseDecision{
		OperationID: "op-kept", Decision: PromiseKept, Note: "Paid on time",
	}); err != nil || !replayed || again.State != PromiseKept {
		t.Fatalf("decision replay = %+v replayed=%v err=%v", again, replayed, err)
	}
	if _, _, err := svc.DecidePromise(ctx, testTenant, testBranch, "cashier-2", created.PromiseID, PromiseDecision{
		OperationID: "op-kept", Decision: PromiseKept, Note: "Different note",
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("changed decision note error = %v", err)
	}
	if _, _, err := svc.DecidePromise(ctx, testTenant, testBranch, "cashier-2", created.PromiseID, PromiseDecision{
		OperationID: "op-broken", Decision: PromiseBroken, Note: "Missed date",
	}); !errors.Is(err, ErrPromiseDecided) {
		t.Fatalf("second decision error = %v", err)
	}
	if _, _, err := svc.DecidePromise(ctx, testTenant, testBranch, "cashier-2", "missing-promise", PromiseDecision{
		OperationID: "op-missing", Decision: PromiseCancelled,
	}); !errors.Is(err, ErrPromiseNotFound) {
		t.Fatalf("missing promise error = %v", err)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch, fixtureNow())
	if view.Families[0].Students[0].OpenPromise != nil {
		t.Fatalf("kept promise still open: %+v", view.Families[0].Students[0].OpenPromise)
	}
	promises, _ := store.ListPromiseEvents(ctx, testTenant, testBranch)
	if len(promises) != 2 {
		t.Fatalf("promise events = %d, want 2", len(promises))
	}
}

func TestPromiseViewIsOrderIndependent(t *testing.T) {
	created := PromiseEvent{
		ID: "00000000-0000-0000-0000-0000000000b1", PromiseID: "promise-1", StudentID: "student-1",
		FamilyID: "guardian-1", Kind: PromiseKindCreated, AmountMinor: 60000, Currency: "PKR",
		PromisedOn: time.Date(2027, 5, 20, 0, 0, 0, 0, time.UTC), CreatedAt: fixtureNow(),
	}
	kept := PromiseEvent{
		ID: "00000000-0000-0000-0000-0000000000a1", PromiseID: "promise-1", StudentID: "student-1",
		FamilyID: "guardian-1", Kind: PromiseKept, AmountMinor: 60000, Currency: "PKR",
		PromisedOn: time.Date(2027, 5, 20, 0, 0, 0, 0, time.UTC), Note: "Paid", CreatedAt: fixtureNow(),
	}
	// Equal timestamps and an earlier decision id still show the closed state.
	view := promiseViewFor([]PromiseEvent{kept, created}, "promise-1")
	if view.State != PromiseKept || view.Note != "Paid" || view.DecidedAt == "" || view.CreatedAt == "" {
		t.Fatalf("out-of-order promise view = %+v", view)
	}
	if view := promiseViewFor([]PromiseEvent{created, kept}, "missing"); view.PromiseID != "" {
		t.Fatalf("unknown promise view = %+v", view)
	}
}

func TestStoreRejectsSecondOpenPromiseEvent(t *testing.T) {
	_, store := newTestService(t)
	ctx := context.Background()
	first := PromiseEvent{
		PromiseID: "promise-a", StudentID: "student-2", FamilyID: "guardian-2",
		Kind: PromiseKindCreated, AmountMinor: 1000, Currency: "PKR",
		PromisedOn: time.Date(2027, 5, 20, 0, 0, 0, 0, time.UTC), OperationID: "op-a",
	}
	if _, _, err := store.AppendPromiseEvent(ctx, testTenant, testBranch, first); err != nil {
		t.Fatalf("first promise event error = %v", err)
	}
	second := first
	second.PromiseID = "promise-b"
	second.OperationID = "op-b"
	if _, _, err := store.AppendPromiseEvent(ctx, testTenant, testBranch, second); !errors.Is(err, ErrPromiseOpen) {
		t.Fatalf("second open promise store error = %v", err)
	}
}

func TestConcurrentPromiseCreationLeavesOneOpenPromise(t *testing.T) {
	svc, store := newTestService(t)
	ctx := context.Background()
	start := make(chan struct{})
	errs := make(chan error, 2)
	for _, opID := range []string{"op-race-a", "op-race-b"} {
		go func(opID string) {
			<-start
			_, _, err := svc.CreatePromise(ctx, testTenant, testBranch, "cashier-1", PromiseInput{
				OperationID: opID, StudentID: "student-2", AmountMinor: 1000,
				Currency: "PKR", PromisedOn: "2027-05-20",
			})
			errs <- err
		}(opID)
	}
	close(start)
	var succeeded, openErrors int
	for i := 0; i < 2; i++ {
		err := <-errs
		switch {
		case err == nil:
			succeeded++
		case errors.Is(err, ErrPromiseOpen):
			openErrors++
		default:
			t.Fatalf("unexpected race error: %v", err)
		}
	}
	if succeeded != 1 || openErrors != 1 {
		t.Fatalf("race results succeeded=%d openErrors=%d", succeeded, openErrors)
	}
	events, err := store.ListPromiseEvents(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	open := promiseStateByStudent(events)
	if len(open) != 1 || open["student-2"] == nil {
		t.Fatalf("open promises after race = %+v", open)
	}
}

func TestPromiseNotAllowedForCurrentBalance(t *testing.T) {
	svc, _ := newTestService(t)
	_, _, err := svc.CreatePromise(context.Background(), testTenant, testBranch, "cashier-1", PromiseInput{
		OperationID: "op-current-promise", StudentID: "student-3", AmountMinor: 1000,
		Currency: "PKR", PromisedOn: "2027-05-20",
	})
	if !errors.Is(err, ErrNoDues) {
		t.Fatalf("current balance promise error = %v", err)
	}
}
