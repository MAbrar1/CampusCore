package admissions

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

func TestDocumentsChecklistAndHumanOcrConfirmation(t *testing.T) {
	svc, _ := newService()
	ctx := context.Background()
	e, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Doc Child", "+923001230001", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	checklist, err := svc.Documents(ctx, testTenant, testBranch, e.ID)
	if err != nil {
		t.Fatal(err)
	}
	if checklist.Complete || len(checklist.Items) != len(requiredDocumentKinds) {
		t.Fatalf("checklist = %+v", checklist)
	}

	// An OCR proposal that no person confirmed is refused.
	_, err = svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", e.ID, DocumentInput{
		Kind: "b_form", FileName: "bform.jpg", FileHash: strings.Repeat("a", 32), Checked: true,
		OcrFields: []OcrField{{Field: "childName", Value: "Doc Child", Confidence: 64, Confirmed: false}},
	})
	if !errors.Is(err, ErrUnconfirmed) {
		t.Fatalf("unconfirmed OCR error = %v", err)
	}

	rec, err := svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", e.ID, DocumentInput{
		Kind: "b_form", FileName: "bform.jpg", FileHash: strings.Repeat("a", 32), Checked: true,
		OcrFields:   []OcrField{{Field: "childName", Value: "Doc Child", Confidence: 64, Confirmed: true}},
		OperationID: "doc-op-1",
	})
	if err != nil || rec.ConfirmedBy != "officer-1" || rec.OcrFields[0].Value != "Doc Child" {
		t.Fatalf("document = %+v err=%v", rec, err)
	}
	replay, err := svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", e.ID, DocumentInput{
		Kind: "b_form", FileName: "bform.jpg", FileHash: strings.Repeat("a", 32), Checked: true,
		OcrFields:   []OcrField{{Field: "childName", Value: "Doc Child", Confidence: 64, Confirmed: true}},
		OperationID: "doc-op-1",
	})
	if err != nil || replay.ID != rec.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
	// A different document data with the same operation id is a conflict.
	_, err = svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", e.ID, DocumentInput{
		Kind: "cnic_front", FileName: "cnic.jpg", FileHash: strings.Repeat("b", 32), Checked: true,
		OperationID: "doc-op-1",
	})
	if !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("changed replay = %v", err)
	}
	for i, kind := range []string{"cnic_front", "cnic_back", "birth_certificate", "photograph"} {
		if _, err := svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", e.ID, DocumentInput{
			Kind: kind, FileName: kind + ".jpg", FileHash: strings.Repeat(string(rune('c'+i)), 32), Checked: true,
		}); err != nil {
			t.Fatalf("confirm %s: %v", kind, err)
		}
	}
	checklist, err = svc.Documents(ctx, testTenant, testBranch, e.ID)
	if err != nil || !checklist.Complete {
		t.Fatalf("complete checklist = %+v err=%v", checklist, err)
	}
}

func TestMeritRuleEditableBlindPublishAndAudit(t *testing.T) {
	svc, store := newService()
	ctx := context.Background()
	a, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Ayesha Khan", "+923001230011", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	b, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Bilal Khan", "+923001230012", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	for _, sc := range []struct {
		id    string
		kind  string
		score int
	}{
		{a.ID, "test", 9000}, {a.ID, "interview", 6000},
		{b.ID, "test", 7000}, {b.ID, "interview", 10000},
	} {
		if _, err := svc.AddScore(ctx, testTenant, testBranch, "tester-1", sc.id, ScoreInput{Kind: sc.kind, ScoreX100: sc.score}); err != nil {
			t.Fatal(err)
		}
	}
	// Invalid weights are refused.
	if _, err := svc.SaveMeritRule(ctx, testTenant, testBranch, "officer-1", MeritRule{TestWeight: 70, InterviewWeight: 40, TieBreak: "name_reference"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid weights = %v", err)
	}
	rule, err := svc.SaveMeritRule(ctx, testTenant, testBranch, "officer-1", MeritRule{
		TestWeight: 70, InterviewWeight: 30, TieBreak: "test_score", BlindMarking: true,
	})
	if err != nil || rule.Revision != 2 || !rule.BlindMarking {
		t.Fatalf("rule = %+v err=%v", rule, err)
	}
	// Blind marking hides names before publication.
	rows, err := svc.Merit(ctx, testTenant, testBranch)
	if err != nil || len(rows) != 2 || !rows[0].Blind || !strings.HasPrefix(rows[0].ChildName, "Candidate ") {
		t.Fatalf("blind merit = %+v err=%v", rows, err)
	}
	// 70/30 weighted 200-point total: A = (9000*70 + 6000*30)*2/100 = 16200.
	if rows[0].TotalX100 != 16200 {
		t.Fatalf("weighted total = %d", rows[0].TotalX100)
	}
	snap, err := svc.PublishMerit(ctx, testTenant, testBranch, "officer-1")
	if err != nil || snap.Version != 1 || snap.Rows[0].Blind || snap.Rows[0].ChildName != "Ayesha Khan" {
		t.Fatalf("published = %+v err=%v", snap, err)
	}
	// Published snapshot is immutable when the rule changes later.
	if _, err := svc.SaveMeritRule(ctx, testTenant, testBranch, "officer-1", MeritRule{TestWeight: 50, InterviewWeight: 50, TieBreak: "interview_score"}); err != nil {
		t.Fatal(err)
	}
	latest, err := svc.PublishedMerit(ctx, testTenant, testBranch)
	if err != nil || latest == nil || latest.Rule.TestWeight != 70 || latest.Rows[0].TotalX100 != 16200 {
		t.Fatalf("latest published = %+v err=%v", latest, err)
	}
	snap2, err := svc.PublishMerit(ctx, testTenant, testBranch, "officer-1")
	if err != nil || snap2.Version != 2 {
		t.Fatalf("second publish = %+v err=%v", snap2, err)
	}
	// Tie-break switch changes the order deterministically: 50/50 gives A 15000, B 17000.
	if snap2.Rows[0].ChildName != "Bilal Khan" {
		t.Fatalf("second publish order = %+v", snap2.Rows)
	}
	state, err := store.LoadRules(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	if len(state.Audit) < 4 || state.Audit[0].Action != "merit_rule.saved" || len(state.PublishedMerit) != 2 {
		t.Fatalf("audit/publications = %+v", state.Audit)
	}
}

func TestSeatCapacityWaitlistTimedOfferExpiryAndPromotion(t *testing.T) {
	svc, _ := newService()
	now := time.Date(2026, 4, 10, 9, 0, 0, 0, time.UTC)
	svc.Now = func() time.Time { now = now.Add(time.Minute); return now }
	ctx := context.Background()
	create := func(name, phone string) Enquiry {
		e, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput(name, phone, SourceWalkIn))
		if err != nil {
			t.Fatal(err)
		}
		return e
	}
	a := create("Seat A", "+923001240001")
	b := create("Seat B", "+923001240002")
	_ = a
	if _, err := svc.SetSeatCapacity(ctx, testTenant, testBranch, "officer-1", SeatCapacityInput{ClassLabel: "Grade 7", Seats: 1}); err != nil {
		t.Fatal(err)
	}
	first, err := svc.AddToWaitlist(ctx, testTenant, testBranch, "officer-1", a.ID, "")
	if err != nil || first.Status != "offered" || first.ExpiresAt == nil || first.ExpiresAt.Sub(*first.OfferedAt) != 24*time.Hour {
		t.Fatalf("first waitlist = %+v err=%v", first, err)
	}
	second, err := svc.AddToWaitlist(ctx, testTenant, testBranch, "officer-1", b.ID, "")
	if err != nil || second.Status != "waiting" {
		t.Fatalf("second waitlist = %+v err=%v", second, err)
	}
	seats, err := svc.Seats(ctx, testTenant, testBranch, "officer-1")
	if err != nil || len(seats) != 1 || seats[0].Capacity != 1 || seats[0].Occupied != 1 || seats[0].Available != 0 {
		t.Fatalf("seats = %+v err=%v", seats, err)
	}
	// After 24 hours the offer expires, the seat is released and B is promoted.
	now = now.Add(24*time.Hour + time.Minute)
	seats, err = svc.Seats(ctx, testTenant, testBranch, "officer-1")
	if err != nil {
		t.Fatal(err)
	}
	if seats[0].Waitlist[0].Status != "expired" || seats[0].Waitlist[1].Status != "offered" || seats[0].Occupied != 1 {
		t.Fatalf("after expiry = %+v", seats[0].Waitlist)
	}
	// Accepting B keeps the seat reserved; declining is refused on a non-offer.
	if _, err := svc.AcceptOffer(ctx, testTenant, testBranch, "officer-1", seats[0].Waitlist[1].ID); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.DeclineOffer(ctx, testTenant, testBranch, "officer-1", seats[0].Waitlist[1].ID); !errors.Is(err, ErrInvalid) {
		t.Fatalf("decline accepted = %v", err)
	}
	// A second class with two seats auto-offers the next waiting applicant.
	c := create("Seat C", "+923001240003")
	if _, err := svc.SetSeatCapacity(ctx, testTenant, testBranch, "officer-1", SeatCapacityInput{ClassLabel: "Grade 8", Seats: 1}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AddToWaitlist(ctx, testTenant, testBranch, "officer-1", c.ID, ""); err != nil {
		// Grade 7 is still occupied by B's accepted offer, so c waits.
		t.Fatalf("add c = %v", err)
	}
	seats, err = svc.Seats(ctx, testTenant, testBranch, "officer-1")
	if err != nil || len(seats[0].Waitlist) != 3 || seats[0].Waitlist[2].Status != "waiting" {
		t.Fatalf("third waiter = %+v err=%v", seats[0].Waitlist, err)
	}
}

func TestScreeningDuplicateReusedDocumentFakeSiblingAndVerifiedNotes(t *testing.T) {
	svc, _ := newService()
	ctx := context.Background()
	a, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Ayesha Khan", "+923001250001", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	hash := strings.Repeat("d", 32)
	if _, err := svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", a.ID, DocumentInput{
		Kind: "b_form", FileName: "a.jpg", FileHash: hash, Checked: true,
	}); err != nil {
		t.Fatal(err)
	}
	first, err := svc.Screen(ctx, testTenant, testBranch, "officer-1", ScreeningInput{
		EnquiryID: a.ID, ChildName: "Ayesha Khan", ChildDob: "2016-05-04", GuardianPhone: "+923001250001",
		DocumentHashes: []string{hash},
	})
	if err != nil || len(first.Flags) != 0 {
		t.Fatalf("first screen = %+v err=%v", first, err)
	}
	b, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Ayesha Khann", "+923001250001", SourcePhone))
	if err != nil {
		// Same phone would be a duplicate at capture; create with another phone so
		// the screening fuzzy match is what finds the repeat applicant.
		b, err = svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", EnquiryInput{
			ChildName: "Ayesha Khann", GuardianName: "Other Guardian", GuardianPhone: "+923001250002",
			Source: SourcePhone, ClassLabel: "Grade 7",
		})
		if err != nil {
			t.Fatal(err)
		}
	}
	otherFamily, err := svc.CreateFamily(ctx, testTenant, testBranch, "desk-1", FamilyInput{
		BranchID: testBranch, Name: "Other Family", PhoneE164: "+923001259999",
		Guardians: []FamilyGuardian{{DisplayName: "Other", PhoneE164: "+923001259999", Relationship: "guardian"}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AddSchoolNote(ctx, testTenant, testBranch, "officer-1", SchoolNoteInput{
		ChildName: "Ayesha Khann", ChildDob: "2016-05-04", GuardianPhone: "+923001250002",
		Kind: "expulsion", Detail: "Left previous school after disciplinary review",
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AddSchoolNote(ctx, testTenant, testBranch, "officer-1", SchoolNoteInput{
		ChildName: "Ayesha Khann", Kind: "unknown", Detail: "x",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid note kind = %v", err)
	}
	res, err := svc.Screen(ctx, testTenant, testBranch, "officer-1", ScreeningInput{
		EnquiryID: b.ID, ChildName: "Ayesha Khann", ChildDob: "2016-05-04",
		GuardianPhone: "+923001250002", FamilyID: otherFamily.ID, DocumentHashes: []string{hash},
	})
	if err != nil {
		t.Fatal(err)
	}
	codes := map[string]bool{}
	for _, f := range res.Flags {
		codes[f.Code] = true
	}
	_ = codes
	// The fake sibling flag must be driven by a claimed family with a mismatched phone.
	if _, ok := codes["prior_expulsion"]; !ok {
		t.Fatalf("missing prior_expulsion: %+v", res.Flags)
	}
	if _, ok := codes["reused_document"]; !ok {
		t.Fatalf("missing reused_document: %+v", res.Flags)
	}
	// Fuzzy name + DOB repeat should match the earlier screening with the same DOB/name.
	if _, ok := codes["repeat_applicant"]; !ok {
		t.Fatalf("missing repeat_applicant: %+v", res.Flags)
	}
	// A claimed family with a phone that no guardian uses is a fake sibling.
	fam, err := svc.CreateFamily(ctx, testTenant, testBranch, "desk-1", FamilyInput{
		BranchID: testBranch, Name: "Claimed Family", PhoneE164: "+923001258888",
		Guardians: []FamilyGuardian{{DisplayName: "Claimed", PhoneE164: "+923001258888", Relationship: "guardian"}},
	})
	if err != nil {
		t.Fatal(err)
	}
	fake, err := svc.Screen(ctx, testTenant, testBranch, "officer-1", ScreeningInput{
		ChildName: "Sibling Claim", GuardianPhone: "+923001250003", FamilyID: fam.ID,
	})
	if err != nil {
		t.Fatal(err)
	}
	foundFake := false
	for _, f := range fake.Flags {
		if f.Code == "fake_sibling" {
			foundFake = true
		}
	}
	if !foundFake {
		t.Fatalf("missing fake_sibling: %+v", fake.Flags)
	}
	// Dues note also flags.
	if _, err := svc.AddSchoolNote(ctx, testTenant, testBranch, "officer-1", SchoolNoteInput{
		ChildName: "Dues Child", GuardianPhone: "+923001250004", Kind: "dues", Detail: "Outstanding balance of 2 months",
	}); err != nil {
		t.Fatal(err)
	}
	dues, err := svc.Screen(ctx, testTenant, testBranch, "officer-1", ScreeningInput{
		ChildName: "Dues Child", GuardianPhone: "+923001250004",
	})
	if err != nil {
		t.Fatal(err)
	}
	foundDues := false
	for _, f := range dues.Flags {
		if f.Code == "prior_dues" {
			foundDues = true
		}
	}
	if !foundDues {
		t.Fatalf("missing prior_dues: %+v", dues.Flags)
	}
	list, err := svc.ListScreenings(ctx, testTenant, testBranch)
	if err != nil || len(list) != 4 {
		t.Fatalf("screenings = %d err=%v", len(list), err)
	}
}

func TestFAM02RuleActionsReplayByIdempotentOperationID(t *testing.T) {
	svc, store := newService()
	ctx := context.Background()
	a, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Replay Child", "+923001260001", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	b, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Other Child", "+923001260002", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	hash := strings.Repeat("e", 32)

	// Document confirmation replay returns the same accepted document.
	docIn := DocumentInput{
		Kind: "b_form", FileName: "b.jpg", FileHash: hash, Checked: true,
		OcrFields:   []OcrField{{Field: "childName", Value: "Replay Child", Confidence: 70, Confirmed: true}},
		OperationID: "doc-replay-1",
	}
	doc1, err := svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", a.ID, docIn)
	if err != nil {
		t.Fatal(err)
	}
	doc2, err := svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", a.ID, docIn)
	if err != nil || doc2.ID != doc1.ID {
		t.Fatalf("document replay = %+v err=%v", doc2, err)
	}
	if _, err := svc.ConfirmDocument(ctx, testTenant, testBranch, "officer-1", b.ID, docIn); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("document op reused on another enquiry = %v", err)
	}

	// Waitlist add replay returns the same entry and keeps one queue row.
	if _, err := svc.SetSeatCapacity(ctx, testTenant, testBranch, "officer-1", SeatCapacityInput{ClassLabel: "Grade 7", Seats: 0}); err != nil {
		t.Fatal(err)
	}
	// Grade 7 has capacity 0, so the applicant waits and can be replayed.
	w1, err := svc.AddToWaitlist(ctx, testTenant, testBranch, "officer-1", a.ID, "wl-replay-1")
	if err != nil {
		t.Fatal(err)
	}
	w2, err := svc.AddToWaitlist(ctx, testTenant, testBranch, "officer-1", a.ID, "wl-replay-1")
	if err != nil || w2.ID != w1.ID {
		t.Fatalf("waitlist replay = %+v err=%v", w2, err)
	}
	if _, err := svc.AddToWaitlist(ctx, testTenant, testBranch, "officer-1", b.ID, "wl-replay-1"); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("waitlist op reused for another enquiry = %v", err)
	}
	// Give the class a seat so the waiting entry becomes a timed offer.
	if _, err := svc.SetSeatCapacity(ctx, testTenant, testBranch, "officer-1", SeatCapacityInput{ClassLabel: "Grade 7", Seats: 1}); err != nil {
		t.Fatal(err)
	}
	seats, err := svc.Seats(ctx, testTenant, testBranch, "officer-1")
	if err != nil || len(seats) != 1 || seats[0].Waitlist[0].Status != "offered" {
		t.Fatalf("offered seats = %+v err=%v", seats, err)
	}
	if _, err := svc.AcceptOffer(ctx, testTenant, testBranch, "officer-1", w1.ID); err != nil {
		t.Fatal(err)
	}
	acceptedAgain, err := svc.AcceptOffer(ctx, testTenant, testBranch, "officer-1", w1.ID)
	if err != nil || acceptedAgain.Status != "accepted" {
		t.Fatalf("accept replay = %+v err=%v", acceptedAgain, err)
	}

	// Screening replay returns the same result and does not add a second row.
	screenIn := ScreeningInput{
		EnquiryID: a.ID, ChildName: "Replay Child", ChildDob: "2016-05-04",
		GuardianPhone: "+923001260001", DocumentHashes: []string{hash}, OperationID: "screen-replay-1",
	}
	scr1, err := svc.Screen(ctx, testTenant, testBranch, "officer-1", screenIn)
	if err != nil {
		t.Fatal(err)
	}
	scr2, err := svc.Screen(ctx, testTenant, testBranch, "officer-1", screenIn)
	if err != nil || scr2.ID != scr1.ID {
		t.Fatalf("screening replay = %+v err=%v", scr2, err)
	}
	bad := screenIn
	bad.ChildDob = "2017-01-01"
	if _, err := svc.Screen(ctx, testTenant, testBranch, "officer-1", bad); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("screening op reused with different data = %v", err)
	}

	state, err := store.LoadRules(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	if len(state.Documents) != 1 || len(state.Waitlist) != 1 || len(state.Screenings) != 1 {
		t.Fatalf("duplicate records after replay: docs=%d waitlist=%d screenings=%d", len(state.Documents), len(state.Waitlist), len(state.Screenings))
	}
	// Each action added one audit event; replays added none.
	acceptedAudit, screenAudit, docAudit := 0, 0, 0
	for _, ev := range state.Audit {
		switch ev.Action {
		case "waitlist.accepted":
			acceptedAudit++
		case "screening.run":
			screenAudit++
		case "document.confirmed":
			docAudit++
		}
	}
	if docAudit != 1 || acceptedAudit != 1 || screenAudit != 1 {
		t.Fatalf("audit counts doc=%d accepted=%d screen=%d", docAudit, acceptedAudit, screenAudit)
	}
}

func TestFAM02WaitlistOfferRespectsReducedCapacity(t *testing.T) {
	svc, _ := newService()
	ctx := context.Background()
	a, err := svc.CreateEnquiry(ctx, testTenant, testBranch, "desk-1", enquiryInput("Seat Child", "+923001250001", SourceWalkIn))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.SetSeatCapacity(ctx, testTenant, testBranch, "officer-1", SeatCapacityInput{ClassLabel: a.ClassLabel, Seats: 1}); err != nil {
		t.Fatal(err)
	}
	entry, err := svc.AddToWaitlist(ctx, testTenant, testBranch, "officer-1", a.ID, "wl-cap-1")
	if err != nil || entry.Status != "offered" {
		t.Fatalf("entry = %+v err=%v", entry, err)
	}
	if _, err := svc.SetSeatCapacity(ctx, testTenant, testBranch, "officer-1", SeatCapacityInput{ClassLabel: a.ClassLabel, Seats: 0}); err != nil {
		t.Fatal(err)
	}
	seats, err := svc.Seats(ctx, testTenant, testBranch, "officer-1")
	if err != nil || seats[0].Waitlist[0].Status != "expired" || seats[0].Occupied != 0 {
		t.Fatalf("after capacity drop = %+v err=%v", seats, err)
	}
	if _, err := svc.AcceptOffer(ctx, testTenant, testBranch, "officer-1", entry.ID); !errors.Is(err, ErrInvalid) {
		t.Fatalf("accept withdrawn offer = %v", err)
	}
}
