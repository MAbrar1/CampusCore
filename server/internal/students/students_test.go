package students

import (
	"context"
	"errors"
	"testing"
	"time"
)

const (
	testTenant = "tenant-1"
	testBranch = "branch-1"
	testActor  = "registrar-1"
	testOther  = "principal-1"
)

func testService() (*Service, *MemoryStore) {
	store := NewMemoryStore()
	now := time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)
	return &Service{Store: store, Now: func() time.Time { return now }}, store
}

func ptr(value string) *string { return &value }

func seedLearner(t *testing.T, svc *Service) Student {
	t.Helper()
	student, err := svc.CreateStudent(context.Background(), testTenant, testBranch, testActor, StudentInput{
		AdmissionNumber: "adm-1",
		LegalName:       "Legal Learner",
		CallName:        "Call Learner",
		UrduName:        "اردو نام",
		AcademicYear:    "2026-2027",
		ClassLabel:      "Grade 5",
		SectionLabel:    "A",
		RollNumber:      "12",
		Guardians: []GuardianInput{{
			DisplayName: "Guardian One", PhoneE164: "+923001234567",
			Relationship: "mother", IsPrimary: true,
			Rights: GuardianRights{
				Fees: true, Results: true, Pickup: true, EmergencyCall: true,
				Custody: true, Medical: true, Consent: true,
			},
		}},
	})
	if err != nil {
		t.Fatalf("create student: %v", err)
	}
	return student
}

func TestIdentityConflictFromTwoDevices(t *testing.T) {
	svc, _ := testService()
	ctx := context.Background()
	student := seedLearner(t, svc)
	if student.LegalName != "Legal Learner" || student.ProfileRevision != 1 {
		t.Fatalf("seeded student = %+v", student)
	}

	// Device A requests a call-name change from revision 1.
	first, err := svc.RequestIdentityChange(ctx, testTenant, testBranch, "device-a-user", student.ID, IdentityChangeInput{
		BaseRevision: 1,
		CallName:     ptr("Ayesha"),
		Reason:       "preferred name on the register",
	})
	if err != nil {
		t.Fatalf("first request: %v", err)
	}
	if first.State != StatePending {
		t.Fatalf("first review state = %q", first.State)
	}
	// A request never silently changes the stored record.
	afterRequest, err := svc.GetStudent(ctx, testTenant, testBranch, student.ID)
	if err != nil {
		t.Fatalf("get after request: %v", err)
	}
	if afterRequest.LegalName != "Legal Learner" || afterRequest.CallName != "Call Learner" {
		t.Fatalf("request changed the student: %+v", afterRequest)
	}

	// Device B edits the same base revision while the first review waits: conflict.
	_, err = svc.RequestIdentityChange(ctx, testTenant, testBranch, "device-b-user", student.ID, IdentityChangeInput{
		BaseRevision: 1,
		LegalName:    ptr("Other Legal"),
		Reason:       "legal name correction",
	})
	var conflict *ConflictError
	if !errors.Is(err, ErrConflict) || !errors.As(err, &conflict) {
		t.Fatalf("second device error = %v, want ConflictError", err)
	}
	if conflict.StudentID != student.ID || conflict.CurrentRevision != 1 || conflict.PendingRequest == "" {
		t.Fatalf("conflict = %+v", conflict)
	}

	// The requester cannot approve their own change; the legal name is still untouched.
	if _, err := svc.DecideIdentityChange(ctx, testTenant, testBranch, "device-a-user", student.ID, first.ID, true, ""); !errors.Is(err, ErrSelfReview) {
		t.Fatalf("self review error = %v, want ErrSelfReview", err)
	}
	approved, err := svc.DecideIdentityChange(ctx, testTenant, testBranch, testOther, student.ID, first.ID, true, "")
	if err != nil {
		t.Fatalf("approve first: %v", err)
	}
	if approved.State != StateApproved {
		t.Fatalf("approved state = %q", approved.State)
	}
	updated, err := svc.GetStudent(ctx, testTenant, testBranch, student.ID)
	if err != nil {
		t.Fatalf("get after approval: %v", err)
	}
	if updated.LegalName != "Legal Learner" {
		t.Fatalf("call name change overwrote the legal name: %q", updated.LegalName)
	}
	if updated.CallName != "Ayesha" || updated.ProfileRevision != 2 {
		t.Fatalf("updated = %+v", updated)
	}

	// A stale edit based on revision 1 is refused once the record moved to 2.
	_, err = svc.RequestIdentityChange(ctx, testTenant, testBranch, "device-b-user", student.ID, IdentityChangeInput{
		BaseRevision: 1,
		UrduName:     ptr("نام"),
		Reason:       "stale edit",
	})
	if !errors.Is(err, ErrConflict) {
		t.Fatalf("stale edit error = %v, want ErrConflict", err)
	}

	// A reviewed legal-name change is applied only after approval.
	legalChange, err := svc.RequestIdentityChange(ctx, testTenant, testBranch, "device-a-user", student.ID, IdentityChangeInput{
		BaseRevision: 2,
		LegalName:    ptr("Corrected Legal Learner"),
		Reason:       "court order",
	})
	if err != nil {
		t.Fatalf("legal request: %v", err)
	}
	beforeApproval, err := svc.GetStudent(ctx, testTenant, testBranch, student.ID)
	if err != nil {
		t.Fatalf("get before legal approval: %v", err)
	}
	if beforeApproval.LegalName != "Legal Learner" {
		t.Fatalf("legal name changed before review: %q", beforeApproval.LegalName)
	}
	if _, err := svc.DecideIdentityChange(ctx, testTenant, testBranch, testOther, student.ID, legalChange.ID, true, ""); err != nil {
		t.Fatalf("approve legal change: %v", err)
	}
	final, err := svc.GetStudent(ctx, testTenant, testBranch, student.ID)
	if err != nil {
		t.Fatalf("get final: %v", err)
	}
	if final.LegalName != "Corrected Legal Learner" || final.ProfileRevision != 3 {
		t.Fatalf("final = %+v", final)
	}

	reviews, err := svc.ListIdentityReviews(ctx, testTenant, testBranch, student.ID)
	if err != nil || len(reviews) != 2 {
		t.Fatalf("reviews = %+v, %v", reviews, err)
	}
}

func TestDisplayRuleNeverChangesStoredLegalName(t *testing.T) {
	svc, _ := testService()
	ctx := context.Background()
	student := seedLearner(t, svc)

	if got := student.DisplayName(DisplayLegal); got != "Legal Learner" {
		t.Fatalf("legal display = %q", got)
	}
	if got := student.DisplayName(DisplayCall); got != "Call Learner" {
		t.Fatalf("call display = %q", got)
	}
	if got := student.DisplayName(DisplayUrdu); got != "اردو نام" {
		t.Fatalf("urdu display = %q", got)
	}

	reloaded, err := svc.GetStudent(ctx, testTenant, testBranch, student.ID)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if reloaded.LegalName != "Legal Learner" {
		t.Fatalf("display rule changed the legal name: %q", reloaded.LegalName)
	}
	if reloaded.RightsForTest() != 7 {
		t.Fatalf("guardian rights were not stored: %+v", reloaded.Guardians)
	}
}

// RightsForTest counts the true rights flags on the first guardian.
func (s Student) RightsForTest() int {
	if len(s.Guardians) == 0 {
		return 0
	}
	r := s.Guardians[0].Rights
	count := 0
	for _, flag := range []bool{r.Fees, r.Results, r.Pickup, r.EmergencyCall, r.Custody, r.Medical, r.Consent} {
		if flag {
			count++
		}
	}
	return count
}

func TestPlacementAndRollNumberRules(t *testing.T) {
	svc, _ := testService()
	ctx := context.Background()

	// A bad roll number is refused before any write.
	if _, err := svc.CreateStudent(ctx, testTenant, testBranch, testActor, StudentInput{
		AdmissionNumber: "adm-bad",
		LegalName:       "Bad Roll", ClassLabel: "Grade 5", SectionLabel: "A", RollNumber: "A-12",
	}); !errors.Is(err, ErrPlacement) {
		t.Fatalf("bad roll error = %v, want ErrPlacement", err)
	}
	// Class and section are required when a roll number is set.
	if _, err := svc.CreateStudent(ctx, testTenant, testBranch, testActor, StudentInput{
		AdmissionNumber: "adm-bad2",
		LegalName:       "Bad Placement", RollNumber: "3",
	}); !errors.Is(err, ErrPlacement) {
		t.Fatalf("missing class error = %v, want ErrPlacement", err)
	}
	seedLearner(t, svc)
	// The same admission number in the branch is refused, even in another section.
	if _, err := svc.CreateStudent(ctx, testTenant, testBranch, testActor, StudentInput{
		AdmissionNumber: "adm-1",
		LegalName:       "Duplicate Admission", AcademicYear: "2026-2027",
		ClassLabel: "Grade 5", SectionLabel: "B", RollNumber: "12",
	}); !errors.Is(err, ErrStudent) {
		t.Fatalf("duplicate admission error = %v, want ErrStudent", err)
	}
	// The same roll number in the same class, section and year is refused.
	if _, err := svc.CreateStudent(ctx, testTenant, testBranch, testActor, StudentInput{
		AdmissionNumber: "adm-dup",
		LegalName:       "Duplicate Roll", AcademicYear: "2026-2027",
		ClassLabel: "Grade 5", SectionLabel: "A", RollNumber: "12",
	}); !errors.Is(err, ErrPlacement) {
		t.Fatalf("duplicate roll error = %v, want ErrPlacement", err)
	}
	// The same roll number in another section is allowed.
	if _, err := svc.CreateStudent(ctx, testTenant, testBranch, testActor, StudentInput{
		AdmissionNumber: "adm-other",
		LegalName:       "Other Section", AcademicYear: "2026-2027",
		ClassLabel: "Grade 5", SectionLabel: "B", RollNumber: "12",
	}); err != nil {
		t.Fatalf("other section: %v", err)
	}
}

func TestGuardianRightsAndReviewRules(t *testing.T) {
	svc, _ := testService()
	ctx := context.Background()
	student := seedLearner(t, svc)

	rights := GuardianRights{Pickup: true, Custody: true, Fees: true, Results: true}
	if !rights.CanApproveChange(ChangePickup) || !rights.CanApproveChange(ChangeFees) {
		t.Fatal("a guardian with pickup, custody, fees and results rights could not approve a matching change")
	}
	if rights.CanApproveChange(ChangeContact) {
		t.Fatal("a guardian without emergency-call and consent rights could approve a contact change")
	}
	if !rights.CanApproveChange(ChangeMedical) {
		t.Fatal("a guardian with custody rights could not approve a medical change")
	}
	if (GuardianRights{Pickup: true}).CanApproveChange(ChangePickup) {
		t.Fatal("pickup without custody must not approve a pickup change")
	}
	if (GuardianRights{Medical: true}).CanApproveChange(ChangeMedical) {
		// Medical rights without custody still approve a medical change.
	} else {
		t.Fatal("a guardian with medical rights could not approve a medical change")
	}

	added, err := svc.AddGuardian(ctx, testTenant, testBranch, testActor, student.ID, GuardianInput{
		DisplayName: "Guardian Two", PhoneE164: "+923009876543",
		Relationship: "father", Rights: GuardianRights{Results: true, EmergencyCall: true},
	})
	if err != nil || added.ID == "" {
		t.Fatalf("add guardian = %+v, %v", added, err)
	}
	if _, err := svc.AddGuardian(ctx, testTenant, testBranch, testActor, student.ID, GuardianInput{
		DisplayName: "Guardian Two", Relationship: "father",
		PhoneE164: "+923009876543", Rights: GuardianRights{},
	}); !errors.Is(err, ErrGuardian) {
		t.Fatalf("duplicate guardian error = %v, want ErrGuardian", err)
	}

	// A pending review cannot be decided twice.
	change, err := svc.RequestIdentityChange(ctx, testTenant, testBranch, testActor, student.ID, IdentityChangeInput{
		BaseRevision: student.ProfileRevision,
		CallName:     ptr("New Call"),
		Reason:       "preferred name",
	})
	if err != nil {
		t.Fatalf("request change: %v", err)
	}
	if _, err := svc.DecideIdentityChange(ctx, testTenant, testBranch, testOther, student.ID, change.ID, false, ""); !errors.Is(err, ErrIdentity) {
		t.Fatalf("reject without reason = %v, want ErrIdentity", err)
	}
	rejected, err := svc.DecideIdentityChange(ctx, testTenant, testBranch, testOther, student.ID, change.ID, false, "not this one")
	if err != nil || rejected.State != StateRejected {
		t.Fatalf("reject = %+v, %v", rejected, err)
	}
	if _, err := svc.DecideIdentityChange(ctx, testTenant, testBranch, testOther, student.ID, change.ID, false, "again"); !errors.Is(err, ErrAlreadyDecided) {
		t.Fatalf("second decision = %v, want ErrAlreadyDecided", err)
	}
	after, err := svc.GetStudent(ctx, testTenant, testBranch, student.ID)
	if err != nil {
		t.Fatalf("get after reject: %v", err)
	}
	if after.CallName != "Call Learner" || after.ProfileRevision != student.ProfileRevision {
		t.Fatalf("a rejected change modified the student: %+v", after)
	}
}

type fakeAdmissionNumbers struct {
	next  string
	kind  string
	calls int
}

func (f *fakeAdmissionNumbers) NextDocumentNumber(_ context.Context, _, _, _, kind string) (string, error) {
	f.calls++
	f.kind = kind
	return f.next, nil
}

func TestCreateStudentUsesSavedAdmissionNumberWhenBlank(t *testing.T) {
	svc, _ := testService()
	issuer := &fakeAdmissionNumbers{next: "ADM-2026-0042"}
	svc.AdmissionNumbers = issuer
	created, err := svc.CreateStudent(context.Background(), testTenant, testBranch, testActor, StudentInput{
		LegalName: "Learner Without Number",
	})
	if err != nil {
		t.Fatalf("create with generated admission number: %v", err)
	}
	if created.AdmissionNumber != "ADM-2026-0042" || issuer.calls != 1 || issuer.kind != "admission" {
		t.Fatalf("student = %+v issuer = %+v", created, issuer)
	}
	supplied, err := svc.CreateStudent(context.Background(), testTenant, testBranch, testActor, StudentInput{
		AdmissionNumber: "MANUAL-7", LegalName: "Learner With Number",
	})
	if err != nil || supplied.AdmissionNumber != "MANUAL-7" || issuer.calls != 1 {
		t.Fatalf("supplied number = %+v calls=%d err=%v", supplied, issuer.calls, err)
	}
}
