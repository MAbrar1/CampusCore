package admissions

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	testTenant = "tenant-admissions"
	testBranch = "branch-admissions"
)

func testClock(step time.Duration) func() time.Time {
	now := time.Date(2026, 4, 10, 9, 0, 0, 0, time.UTC)
	return func() time.Time {
		now = now.Add(step)
		return now
	}
}

func newService() (*Service, *MemoryStore) {
	store := NewMemoryStore()
	return &Service{Store: store, Now: testClock(time.Second)}, store
}

func enquiryInput(child, phone, source string) EnquiryInput {
	return EnquiryInput{
		ChildName: child, GuardianName: "Guardian One", GuardianPhone: phone,
		Source: source, ClassLabel: "Grade 7", AcademicYear: "2026-2027",
	}
}

func TestEnquiryCaptureDuplicatePhoneAndFamilyLink(t *testing.T) {
	svc, _ := newService()
	ctx := context.Background()

	refs := map[string]bool{}
	for i, source := range []string{SourceWalkIn, SourcePhone, SourceWeb} {
		// Distinct guardians for the three channels; the duplicate-phone check
		// below uses the first phone.
		channelPhone := "+92300123" + string(rune('4'+i)) + "567"
		in := enquiryInput("Child "+string(rune('A'+i)), channelPhone, source)
		e, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", in)
		if err != nil {
			t.Fatalf("%s create: %v", source, err)
		}
		if refs[e.Reference] {
			t.Fatalf("duplicate reference %s", e.Reference)
		}
		refs[e.Reference] = true
		if e.Stage != StageEnquiry || e.Source != source || e.OwnerUserID != "desk-1" {
			t.Fatalf("create fields: %+v", e)
		}
		if i == 0 {
			if e.FamilyID == "" {
				t.Fatal("first enquiry must create or link a family")
			}
			// A second record with the same phone is refused before it is written.
			_, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1",
				enquiryInput("Child Second", channelPhone, SourceWalkIn))
			var dup *DuplicatePhoneError
			if !errors.As(err, &dup) {
				t.Fatalf("duplicate phone error = %v", err)
			}
			if len(dup.Existing) != 1 || dup.Existing[0].Reference != e.Reference {
				t.Fatalf("existing refs = %+v", dup.Existing)
			}
			// Linking the existing family allows the sibling and shares guardians.
			linked, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", EnquiryInput{
				ChildName: "Child Second", GuardianName: "Other Name", GuardianPhone: channelPhone,
				GuardianCnic: "3520212345671", Source: SourceWhatsApp,
				ClassLabel: "Grade 7", FamilyID: e.FamilyID,
			})
			if err != nil {
				t.Fatalf("linked sibling: %v", err)
			}
			if linked.FamilyID != e.FamilyID || linked.GuardianPhone != channelPhone {
				t.Fatalf("sibling did not share family guardian: %+v", linked)
			}
			family, err := svc.GetFamily(ctx, testTenant, testBranch, e.FamilyID)
			if err != nil || len(family.Guardians) == 0 || family.PhoneE164 != channelPhone {
				t.Fatalf("family = %+v err=%v", family, err)
			}
		}
	}

	// Offline replay with the same operation id returns the same enquiry.
	op := EnquiryInput{
		ChildName: "Offline Child", GuardianName: "Guardian Two", GuardianPhone: "+923007654321",
		Source: SourceQRPoster, ClassLabel: "Grade 4", OperationID: "op-enquiry-1",
	}
	first, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", op)
	if err != nil {
		t.Fatal(err)
	}
	second, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", op)
	if err != nil {
		t.Fatal(err)
	}
	if first.ID != second.ID {
		t.Fatalf("replay created a second enquiry: %s vs %s", first.ID, second.ID)
	}
	changed := op
	changed.ChildName = "Changed Child"
	if _, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", changed); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("changed replay error = %v", err)
	}
}

func TestFamilyMatchesByPhoneCNICAndAddress(t *testing.T) {
	svc, _ := newService()
	ctx := context.Background()
	family, err := svc.CreateFamily(ctx, testTenant, testBranch, "desk-1", FamilyInput{
		BranchID: testBranch, Name: "Family One", PhoneE164: "+923001112223",
		GuardianCnic: "35202-1234567-1", Address: "12 Main Street Model Town Lahore",
	})
	if err != nil {
		t.Fatal(err)
	}
	if family.CNICHash == "" || strings.Contains(family.Guardians[0].CNICHash, "1234567") {
		t.Fatalf("CNIC plaintext leaked: %+v", family)
	}
	matches, err := svc.FamilyMatches(ctx, testTenant, testBranch, "+923001112223", "3520212345671", "")
	if err != nil || len(matches) != 1 || len(matches[0].Reasons) != 2 {
		t.Fatalf("phone+cnic matches = %+v err=%v", matches, err)
	}
	if matches[0].Reasons[0] != "phone" || matches[0].Reasons[1] != "cnic" {
		t.Fatalf("reasons = %+v", matches[0].Reasons)
	}
	// Address similarity with two of four shared tokens is not a match; three
	// shared tokens is.
	weak, err := svc.FamilyMatches(ctx, testTenant, testBranch, "", "", "99 Other Road")
	if err != nil || len(weak) != 0 {
		t.Fatalf("unrelated address matched: %+v err=%v", weak, err)
	}
	strong, err := svc.FamilyMatches(ctx, testTenant, testBranch, "", "", "12 Main Street Lahore")
	if err != nil || len(strong) != 1 || strong[0].Reasons[0] != "address" {
		t.Fatalf("address match = %+v err=%v", strong, err)
	}
}

func TestStageHistoryMandatoryOrderAndReason(t *testing.T) {
	svc, _ := newService()
	ctx := context.Background()
	e, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1",
		enquiryInput("Stage Child", "+923001234999", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.ChangeStage(ctx, testTenant, testBranch, "officer-1", e.ID,
		StageInput{ToStage: StageTest, Reason: " "}); !errors.Is(err, ErrReason) {
		t.Fatalf("missing reason = %v", err)
	}
	if _, err := svc.ChangeStage(ctx, testTenant, testBranch, "officer-1", e.ID,
		StageInput{ToStage: StageResult, Reason: "skipping test"}); !errors.Is(err, ErrStageSkip) {
		t.Fatalf("skip = %v", err)
	}
	moved, err := svc.ChangeStage(ctx, testTenant, testBranch, "officer-1", e.ID,
		StageInput{ToStage: StageTest, Reason: "test booked"})
	if err != nil {
		t.Fatal(err)
	}
	if moved.Stage != StageTest || moved.Revision != 2 {
		t.Fatalf("moved = %+v", moved)
	}
	moved, err = svc.ChangeStage(ctx, testTenant, testBranch, "officer-2", e.ID,
		StageInput{ToStage: StageResult, Reason: "test result recorded"})
	if err != nil {
		t.Fatal(err)
	}
	history, err := svc.StageHistory(ctx, testTenant, testBranch, e.ID)
	if err != nil || len(history) != 2 {
		t.Fatalf("history = %+v err=%v", history, err)
	}
	// Newest first: result event records actor and reason.
	if history[0].ToStage != StageResult || history[0].ActorUserID != "officer-2" ||
		history[0].Reason != "test result recorded" || history[0].OccurredAt.IsZero() {
		t.Fatalf("history[0] = %+v", history[0])
	}
	// Win/loss: lost needs a reason; a lost lead cannot jump to a forward stage.
	if _, err := svc.ChangeStage(ctx, testTenant, testBranch, "officer-1", e.ID,
		StageInput{ToStage: StageLost, Reason: ""}); !errors.Is(err, ErrReason) {
		t.Fatalf("lost without reason = %v", err)
	}
	lost, err := svc.ChangeStage(ctx, testTenant, testBranch, "officer-1", e.ID,
		StageInput{ToStage: StageLost, Reason: "family chose another school"})
	if err != nil || lost.LostReason != "family chose another school" {
		t.Fatalf("lost = %+v err=%v", lost, err)
	}
	if _, err := svc.ChangeStage(ctx, testTenant, testBranch, "officer-1", e.ID,
		StageInput{ToStage: StageAdmission, Reason: "wrong"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("lost forward = %v", err)
	}
	reopened, err := svc.ChangeStage(ctx, testTenant, testBranch, "officer-1", e.ID,
		StageInput{ToStage: StageEnquiry, Reason: "family returned"})
	if err != nil || reopened.Stage != StageEnquiry || reopened.LostReason != "" {
		t.Fatalf("reopen = %+v err=%v", reopened, err)
	}
}

func TestScoreEntriesTwoDevicesAndDeterministicMerit(t *testing.T) {
	ctx := context.Background()
	run := func(reverse bool) []MeritRow {
		svc, _ := newService()
		a, _ := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1",
			enquiryInput("Applicant A", "+923001110001", SourceWalkIn))
		b, _ := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1",
			enquiryInput("Applicant B", "+923001110002", SourceWeb))
		type entry struct {
			id, kind string
			score    int
			device   string
			op       string
		}
		entries := []entry{
			{a.ID, "test", 8000, "pc-1", "op-a-1"},
			{a.ID, "test", 9000, "pc-2", "op-a-2"},
			{b.ID, "test", 8500, "pc-1", "op-b-1"},
		}
		if reverse {
			entries[0], entries[2] = entries[2], entries[0]
		}
		for _, x := range entries {
			if _, err := svc.AddScore(ctx, testTenant, testBranch, "tester-1", x.id, ScoreInput{
				Kind: x.kind, ScoreX100: x.score, DeviceID: x.device, OperationID: x.op,
			}); err != nil {
				t.Fatal(err)
			}
		}
		rows, err := svc.Merit(ctx, testTenant, testBranch)
		if err != nil {
			t.Fatal(err)
		}
		// Both entries of applicant A are kept separately.
		scores, err := svc.Scores(ctx, testTenant, testBranch, a.ID)
		if err != nil || len(scores) != 2 {
			t.Fatalf("scores = %+v err=%v", scores, err)
		}
		// Replay with the same operation id is idempotent; changed data conflicts.
		replay, err := svc.AddScore(ctx, testTenant, testBranch, "tester-1", a.ID, ScoreInput{
			Kind: "test", ScoreX100: 9000, DeviceID: "pc-2", OperationID: "op-a-2",
		})
		if err != nil || replay.ID == "" {
			t.Fatalf("score replay = %+v err=%v", replay, err)
		}
		if _, err := svc.AddScore(ctx, testTenant, testBranch, "tester-1", a.ID, ScoreInput{
			Kind: "test", ScoreX100: 100, DeviceID: "pc-2", OperationID: "op-a-2",
		}); !errors.Is(err, ErrOperationConflict) {
			t.Fatalf("changed score replay = %v", err)
		}
		return rows
	}
	first := run(false)
	second := run(true)
	if len(first) != 2 || first[0].ChildName != "Applicant A" || first[0].TotalX100 != 8500 ||
		first[0].Entries != 2 || first[1].TotalX100 != 8500 {
		t.Fatalf("merit with tie = %+v", first)
	}
	for i := range first {
		if first[i].ChildName != second[i].ChildName || first[i].TotalX100 != second[i].TotalX100 {
			t.Fatalf("merit order changed with insertion order: %+v vs %+v", first, second)
		}
	}
}

func TestQuoteSiblingScholarshipAndPack(t *testing.T) {
	svc, store := newService()
	ctx := context.Background()
	store.AddFeePlan(testTenant, testBranch, FeePlan{Name: "Tuition", ClassLabel: "Grade 7", AmountMinor: 500000, Frequency: "monthly"})
	store.AddFeePlan(testTenant, testBranch, FeePlan{Name: "Admission", ClassLabel: "Grade 7", AmountMinor: 100000, Frequency: "one_time"})
	store.AddFeePlan(testTenant, testBranch, FeePlan{Name: "Term charge", ClassLabel: "Grade 7", AmountMinor: 100000, Frequency: "term"})

	q, err := svc.Quote(ctx, testTenant, testBranch, QuoteInput{
		ClassLabel: "Grade 7", Sibling: true, ScholarshipPercent: 25,
	})
	if err != nil {
		t.Fatal(err)
	}
	// Monthly = 500000 + round(100000/3) = 533333. 35% discount = 186667 (half up).
	if q.MonthlyMinor != 533333 || q.DiscountPercent != 35 || q.DiscountMinor != 186667 ||
		q.PayableMonthlyMinor != 346666 || q.OneTimeMinor != 100000 {
		t.Fatalf("quote numbers = %+v", q)
	}
	if !strings.Contains(q.WhatsAppText, "Grade 7") || !strings.Contains(q.WhatsAppText, "35%") {
		t.Fatalf("whatsapp text = %q", q.WhatsAppText)
	}
	// Discount percentage is capped at 100.
	capped, err := svc.Quote(ctx, testTenant, testBranch, QuoteInput{
		ClassLabel: "Grade 7", Sibling: true, ScholarshipPercent: 100,
	})
	if err != nil || capped.DiscountPercent != 100 || capped.PayableMonthlyMinor != 0 {
		t.Fatalf("capped quote = %+v err=%v", capped, err)
	}
	if _, err := svc.Quote(ctx, testTenant, testBranch, QuoteInput{ClassLabel: "Grade 9"}); !errors.Is(err, ErrNoFeePlan) {
		t.Fatalf("missing plan = %v", err)
	}
	if _, err := svc.Quote(ctx, testTenant, testBranch, QuoteInput{ClassLabel: "Grade 7", ScholarshipPercent: 101}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad percent = %v", err)
	}

	// Admission pack: configurable form price per class and item lists.
	cfg, err := svc.SavePackConfig(ctx, testTenant, testBranch, "officer-1", PackConfig{
		ClassLabel: "Grade 7", FormPriceMinor: 50000,
		Books:    []PackItem{{Name: "Maths book", Quantity: 1}, {Name: "Copy set", Quantity: 4}},
		Uniforms: []PackItem{{Name: "Uniform set", Quantity: 2}},
	})
	if err != nil || cfg.FormPriceMinor != 50000 || len(cfg.Books) != 2 {
		t.Fatalf("pack config = %+v err=%v", cfg, err)
	}
	if _, err := svc.SavePackConfig(ctx, testTenant, testBranch, "officer-1", PackConfig{
		ClassLabel: "Grade 7", FormPriceMinor: -1,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("negative form price = %v", err)
	}
	if _, err := svc.SavePackConfig(ctx, testTenant, testBranch, "officer-1", PackConfig{
		ClassLabel: "Grade 7", Books: []PackItem{{Name: "Bad", Quantity: 0}},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("zero quantity = %v", err)
	}
	e, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1",
		enquiryInput("Pack Child", "+923001119999", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	pack, err := svc.AdmissionPack(ctx, testTenant, testBranch, "", e.ID)
	if err != nil {
		t.Fatal(err)
	}
	if pack.FormPriceMinor != 50000 || pack.ChildName != "Pack Child" ||
		pack.Reference != e.Reference || len(pack.Books) != 2 || len(pack.Uniforms) != 1 ||
		len(pack.DocumentsChecklist) == 0 || pack.Declaration == "" ||
		!strings.Contains(pack.OrderText, e.Reference) {
		t.Fatalf("pack = %+v", pack)
	}
}

func TestCaptureEnquiryIsAtomic(t *testing.T) {
	store := NewMemoryStore()
	ctx := context.Background()
	now := time.Date(2026, 4, 10, 9, 0, 0, 0, time.UTC)
	const phone = "+923001238881"

	root := func(i int) (Enquiry, *Family) {
		family := &Family{
			ID: fmt.Sprintf("fam-%d", i), TenantID: testTenant, BranchID: testBranch,
			Name: fmt.Sprintf("Guardian %d", i), PhoneE164: phone,
			Guardians: []FamilyGuardian{{DisplayName: fmt.Sprintf("Guardian %d", i), PhoneE164: phone, Relationship: "guardian"}},
			CreatedBy: "desk-1", CreatedAt: now,
		}
		return Enquiry{
			ID: fmt.Sprintf("enq-%d", i), Reference: fmt.Sprintf("ADM-ATOM-%d", i),
			TenantID: testTenant, BranchID: testBranch, ChildName: "Root Child",
			GuardianName: family.Name, GuardianPhone: phone, Source: SourceWalkIn,
			OwnerUserID: "desk-1", ClassLabel: "Grade 1", Stage: StageEnquiry,
			FamilyID: family.ID, StageEnteredAt: now, Revision: 1, CreatedBy: "desk-1",
			CreatedAt: now, UpdatedAt: now,
		}, family
	}

	const workers = 8
	start := make(chan struct{})
	errs := make(chan error, workers)
	var wg sync.WaitGroup
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			e, family := root(i)
			<-start
			_, _, err := store.CaptureEnquiry(ctx, testTenant, testBranch, e, family)
			errs <- err
		}(i)
	}
	close(start)
	wg.Wait()
	close(errs)
	succeeded, duplicates := 0, 0
	for err := range errs {
		if err == nil {
			succeeded++
			continue
		}
		var duplicate *DuplicatePhoneError
		if errors.As(err, &duplicate) {
			duplicates++
			continue
		}
		t.Fatalf("concurrent capture error = %v", err)
	}
	if succeeded != 1 || duplicates != workers-1 {
		t.Fatalf("concurrent captures: success=%d duplicates=%d", succeeded, duplicates)
	}
	families, err := store.ListFamilies(ctx, testTenant, testBranch)
	if err != nil || len(families) != 1 {
		t.Fatalf("families after concurrent capture = %+v err=%v", families, err)
	}
	enquiries, err := store.ListEnquiries(ctx, testTenant, testBranch, "")
	if err != nil || len(enquiries) != 1 {
		t.Fatalf("enquiries after concurrent capture = %+v err=%v", enquiries, err)
	}

	// A failed enquiry insert must not leave its new family behind.
	orphan := &Family{
		ID: "fam-orphan", TenantID: testTenant, BranchID: testBranch,
		Name: "Orphan Family", PhoneE164: "+923001238882",
		Guardians: []FamilyGuardian{{DisplayName: "Orphan Family", PhoneE164: "+923001238882", Relationship: "guardian"}},
		CreatedBy: "desk-1", CreatedAt: now,
	}
	bad := Enquiry{
		ID: "enq-orphan", Reference: enquiries[0].Reference,
		TenantID: testTenant, BranchID: testBranch, ChildName: "Orphan Child",
		GuardianName: orphan.Name, GuardianPhone: orphan.PhoneE164, Source: SourceWalkIn,
		OwnerUserID: "desk-1", ClassLabel: "Grade 1", Stage: StageEnquiry,
		FamilyID: orphan.ID, StageEnteredAt: now, Revision: 1, CreatedBy: "desk-1",
		CreatedAt: now, UpdatedAt: now,
	}
	if _, _, err := store.CaptureEnquiry(ctx, testTenant, testBranch, bad, orphan); !errors.Is(err, ErrConflict) {
		t.Fatalf("failed enquiry insert error = %v", err)
	}
	if _, err := store.GetFamily(ctx, testTenant, testBranch, orphan.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("orphan family was stored: %v", err)
	}
	if families, _ = store.ListFamilies(ctx, testTenant, testBranch); len(families) != 1 {
		t.Fatalf("families after failed insert = %+v", families)
	}
	if enquiries, _ = store.ListEnquiries(ctx, testTenant, testBranch, ""); len(enquiries) != 1 {
		t.Fatalf("enquiries after failed insert = %+v", enquiries)
	}
}

func TestCNICHashIsTenantSalted(t *testing.T) {
	a, err := hashCNIC(testTenant, "35202-1234567-1")
	if err != nil {
		t.Fatal(err)
	}
	b, err := hashCNIC("another-tenant", "35202-1234567-1")
	if err != nil {
		t.Fatal(err)
	}
	if a == "" || a == b || strings.Contains(a, "1234567") {
		t.Fatalf("hashes a=%q b=%q", a, b)
	}
	if same, _ := hashCNIC(testTenant, "3520212345671"); same != a {
		t.Fatalf("normalisation changed hash: %q vs %q", same, a)
	}
}

func TestFollowUpRemindersConvertAndReturnTracking(t *testing.T) {
	svc, _ := newService()
	ctx := context.Background()
	lead, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1",
		enquiryInput("Nudge Child", "+923001237777", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	if len(lead.ReturnToken) != 32 || strings.Contains(lead.ReturnToken, "Nudge") {
		t.Fatalf("return token = %q", lead.ReturnToken)
	}

	// New leads carry an SLA reminder, not yet overdue.
	reminders, err := svc.Reminders(ctx, testTenant, testBranch)
	if err != nil || len(reminders) != 1 || reminders[0].Reason != "sla_due" || reminders[0].Overdue {
		t.Fatalf("initial reminders = %+v err=%v", reminders, err)
	}

	// Follow-up in the past becomes an overdue follow_up_due reminder and bumps
	// the revision so a stale write cannot overwrite it.
	past := time.Date(2026, 4, 10, 8, 0, 0, 0, time.UTC)
	followed, err := svc.SetFollowUp(ctx, testTenant, testBranch, "desk-1", lead.ID,
		FollowUpInput{FollowUpAt: &past, Note: "call parent"})
	if err != nil || followed.FollowUpAt == nil || followed.FollowUpNote != "call parent" || followed.Revision != lead.Revision+1 {
		t.Fatalf("follow-up = %+v err=%v", followed, err)
	}
	if _, err := svc.SetFollowUp(ctx, testTenant, testBranch, "desk-1", lead.ID,
		FollowUpInput{Note: strings.Repeat("x", 501)}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("long note = %v", err)
	}
	reminders, err = svc.Reminders(ctx, testTenant, testBranch)
	if err != nil || len(reminders) != 1 || reminders[0].Reason != "follow_up_due" || !reminders[0].Overdue {
		t.Fatalf("follow-up reminders = %+v err=%v", reminders, err)
	}

	// Pack carries the opaque tracking payload and never the phone.
	pack, err := svc.AdmissionPack(ctx, testTenant, testBranch, "", lead.ID)
	if err != nil || pack.ReturnToken != lead.ReturnToken ||
		pack.TrackingPayload != "campuscore://admissions/return/"+lead.ReturnToken ||
		strings.Contains(pack.TrackingPayload, "923001237777") {
		t.Fatalf("pack tracking = %+v err=%v", pack, err)
	}
	found, err := svc.ReturnLookup(ctx, testTenant, testBranch, lead.ReturnToken)
	if err != nil || found.ID != lead.ID {
		t.Fatalf("return lookup = %+v err=%v", found, err)
	}
	if _, err := svc.ReturnLookup(ctx, testTenant, "other-branch", lead.ReturnToken); !errors.Is(err, ErrNotFound) {
		t.Fatalf("cross-branch lookup = %v", err)
	}
	if _, err := svc.ReturnLookup(ctx, testTenant, testBranch, "short"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("short token = %v", err)
	}

	// Convert only from result; it still records stage history and a reason.
	if _, err := svc.ConvertToAdmission(ctx, testTenant, testBranch, "desk-1", lead.ID, ""); !errors.Is(err, ErrStageSkip) {
		t.Fatalf("convert from enquiry = %v", err)
	}
	for _, next := range []StageInput{
		{ToStage: StageTest, Reason: "test booked"},
		{ToStage: StageResult, Reason: "test passed"},
	} {
		if _, err := svc.ChangeStage(ctx, testTenant, testBranch, "desk-1", lead.ID, next); err != nil {
			t.Fatalf("stage %s: %v", next.ToStage, err)
		}
	}
	converted, err := svc.ConvertToAdmission(ctx, testTenant, testBranch, "desk-1", lead.ID, "")
	if err != nil || converted.Stage != StageAdmission {
		t.Fatalf("convert = %+v err=%v", converted, err)
	}
	history, err := svc.StageHistory(ctx, testTenant, testBranch, lead.ID)
	if err != nil || len(history) != 3 || history[0].Reason != "Converted to admission" {
		t.Fatalf("convert history = %+v err=%v", history, err)
	}
}
