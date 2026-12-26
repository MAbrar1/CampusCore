package lifecycle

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
	testTenant  = "11111111-1111-4111-8111-111111111111"
	testBranch  = "22222222-2222-4222-8222-222222222222"
	otherBranch = "33333333-3333-4333-8333-333333333333"
	testActor   = "registrar-1"
)

type testClock struct{ t time.Time }

func (c *testClock) now() time.Time { return c.t }

func newService() (*MemoryStore, *Service, *testClock) {
	store := NewMemoryStore()
	clock := &testClock{t: time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)}
	return store, &Service{Store: store, Ledger: store, Now: clock.now}, clock
}

func register(t *testing.T, svc *Service, op, reference, cohort string, dues int64, hold bool) Person {
	t.Helper()
	p, err := svc.RegisterPerson(context.Background(), testTenant, testBranch, testActor, RegisterPersonInput{
		OperationID: op, Kind: KindStudent, Reference: reference, Cohort: cohort,
		DuesOutstandingMinor: dues, ClearanceHold: hold,
	})
	if err != nil {
		t.Fatalf("register %s: %v", reference, err)
	}
	return p
}

func asRule(t *testing.T, err error) *RuleError {
	t.Helper()
	var ruleErr *RuleError
	if !errors.As(err, &ruleErr) {
		t.Fatalf("want RuleError, got %v", err)
	}
	return ruleErr
}

func TestLifecycleStatesTransitionsGraceAndUndo(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()
	if _, err := svc.ConfigureSettings(ctx, testTenant, testBranch, testActor, SettingsInput{
		OperationID: "set-1", GraceDays: 10, UndoDays: 3,
	}); err != nil {
		t.Fatalf("settings: %v", err)
	}
	p := register(t, svc, "reg-1", "STU-001", "Class 10", 0, false)
	if p.State != StateActive || p.History[0].To != StateActive {
		t.Fatalf("new person state: %+v", p)
	}
	// Duplicate reference is refused.
	if _, err := svc.RegisterPerson(ctx, testTenant, testBranch, testActor, RegisterPersonInput{
		OperationID: "reg-dup", Kind: KindStudent, Reference: "stu-001", Cohort: "Class 10",
	}); err == nil || asRule(t, err).Code != "duplicate_reference" {
		t.Fatalf("duplicate reference: %v", err)
	}
	// Active cannot jump straight to archived.
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-bad", ToState: StateArchived, Reason: "skip",
	}); err == nil || asRule(t, err).Code != "invalid_transition" {
		t.Fatalf("invalid transition: %v", err)
	}
	grace, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-grace", ToState: StateGrace, Reason: "payment plan", EffectiveDate: "2027-03-10",
	})
	if err != nil {
		t.Fatalf("to grace: %v", err)
	}
	if grace.GraceUntil != "2027-03-20" || len(grace.History) != 2 {
		t.Fatalf("grace window: %+v", grace)
	}
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-grace", ToState: StateGrace, Reason: "payment plan", EffectiveDate: "2027-03-10",
	}); err != nil {
		t.Fatalf("transition replay: %v", err)
	}
	last := grace.History[len(grace.History)-1]
	// Undo inside the 3-day window returns to active and appends history.
	clock.t = clock.t.Add(48 * time.Hour)
	undone, err := svc.UndoTransition(ctx, testTenant, testBranch, testActor, p.ID, UndoTransitionInput{
		OperationID: "undo-1", TransitionID: last.ID, Reason: "cashier entry error",
	})
	if err != nil {
		t.Fatalf("undo: %v", err)
	}
	if undone.State != StateActive || len(undone.History) != 3 || undone.History[2].To != StateActive {
		t.Fatalf("undo result: %+v", undone)
	}
	// A fresh transition whose undo window has passed cannot be undone.
	again, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-deactivate", ToState: StateDeactivated, Reason: "left",
	})
	if err != nil {
		t.Fatalf("deactivate: %v", err)
	}
	clock.t = clock.t.Add(4 * 24 * time.Hour)
	late := again.History[len(again.History)-1]
	if _, err := svc.UndoTransition(ctx, testTenant, testBranch, testActor, p.ID, UndoTransitionInput{
		OperationID: "undo-late", TransitionID: late.ID, Reason: "too late",
	}); err == nil || asRule(t, err).Code != "undo_window_expired" {
		t.Fatalf("late undo: %v", err)
	}
}

func TestPreviewGraduationReplayReusesDryRun(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	register(t, svc, "reg-1", "STU-010", "Class 12", 0, false)
	in := GraduationPreviewInput{OperationID: "preview-1", Cohort: "Class 12", EffectiveDate: "2027-03-31"}
	first, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, in)
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	replay, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, in)
	if err != nil || replay.ID != first.ID {
		t.Fatalf("preview replay: %+v %v", replay, err)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	if len(state.DryRuns) != 1 {
		t.Fatalf("preview replay created another dry run: %d", len(state.DryRuns))
	}
	if _, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, GraduationPreviewInput{
		OperationID: "preview-1", Cohort: "Class 11", EffectiveDate: "2027-03-31",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("preview op conflict: %v", err)
	}
}

func TestGraduationDryRunClearanceAndSevenDayUndo(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()
	a := register(t, svc, "reg-a", "STU-A", "Class 12", 0, false)
	b := register(t, svc, "reg-b", "STU-B", "Class 12", 0, false)
	c := register(t, svc, "reg-c", "STU-C", "Class 12", 50000, false)
	register(t, svc, "reg-d", "STU-D", "Class 11", 0, false)

	preview, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, GraduationPreviewInput{
		Cohort: "Class 12", EffectiveDate: "2027-03-31",
	})
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	if preview.Ready != 2 || preview.Blocked != 1 || len(preview.People) != 3 {
		t.Fatalf("preview counts: %+v", preview)
	}
	// The dry run does not transition anyone.
	overview, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	for _, person := range overview.People {
		if person.State != StateActive {
			t.Fatalf("dry run changed %s to %s", person.Reference, person.State)
		}
	}
	// Uncleared dues block the commit.
	if _, err := svc.CommitGraduation(ctx, testTenant, testBranch, testActor, GraduationCommitInput{
		OperationID: "grad-blocked", DryRunID: preview.ID, Reason: "session end",
	}); err == nil || asRule(t, err).Code != "clearance_required" {
		t.Fatalf("blocked commit: %v", err)
	}
	// An override needs a second person.
	if _, err := svc.CommitGraduation(ctx, testTenant, testBranch, testActor, GraduationCommitInput{
		OperationID: "grad-self-override", DryRunID: preview.ID, Reason: "session end",
		OverrideReason: "approved by principal", OverrideApprovedBy: testActor,
	}); err == nil || asRule(t, err).Code != "clearance_required" {
		t.Fatalf("self override: %v", err)
	}
	// A clearance change after the preview makes it stale.
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, a.ID, TransitionInput{
		OperationID: "a-hold", ToState: StateDeactivated, Reason: "hold",
	}); err != nil {
		t.Fatalf("hold: %v", err)
	}
	if _, err := svc.CommitGraduation(ctx, testTenant, testBranch, testActor, GraduationCommitInput{
		OperationID: "grad-stale", DryRunID: preview.ID, Reason: "session end",
	}); err == nil || asRule(t, err).Code != "dry_run_stale" {
		t.Fatalf("stale dry run: %v", err)
	}
	// Undo the hold correction and take a fresh preview.
	a = restoreActive(t, svc, a.ID)
	_ = a
	preview2, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, GraduationPreviewInput{
		Cohort: "Class 12", EffectiveDate: "2027-03-31",
	})
	if err != nil {
		t.Fatalf("preview2: %v", err)
	}
	run, err := svc.CommitGraduation(ctx, testTenant, testBranch, testActor, GraduationCommitInput{
		OperationID: "grad-1", DryRunID: preview2.ID, Reason: "session end",
		OverrideReason: "dues waived", OverrideApprovedBy: "principal-1",
	})
	if err != nil {
		t.Fatalf("commit: %v", err)
	}
	if run.Status != "committed" || len(run.PersonIDs) != 3 || !run.ClearanceOverride {
		t.Fatalf("run: %+v", run)
	}
	overview, _ = svc.Overview(ctx, testTenant, testBranch)
	alumni := 0
	for _, person := range overview.People {
		if person.Reference == "STU-A" || person.Reference == "STU-B" || person.Reference == "STU-C" {
			if person.State != StatePassedOut || !person.AccessBanned || !person.IdentifierRetired || !person.ParentAccessEnded {
				t.Fatalf("graduated person not retired: %+v", person)
			}
			if person.Cohort == "Class 12" && person.Reference != "STU-D" {
				alumni++
			}
		}
	}
	if alumni != 3 || len(overview.Alumni) != 3 {
		t.Fatalf("alumni invites: %d records %+v", len(overview.Alumni), overview.Alumni)
	}
	// Undo after 8 days is refused; the default window is 7 days.
	clock.t = clock.t.Add(8 * 24 * time.Hour)
	if _, err := svc.UndoGraduation(ctx, testTenant, testBranch, testActor, run.ID, GraduationUndoInput{
		OperationID: "grad-undo-late", Reason: "too late",
	}); err == nil || asRule(t, err).Code != "undo_window_expired" {
		t.Fatalf("late graduation undo: %v", err)
	}
	// A new run can be undone inside the window.
	clock.t = time.Date(2027, 4, 1, 8, 0, 0, 0, time.UTC)
	preview3, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, GraduationPreviewInput{
		Cohort: "Class 12", EffectiveDate: "2027-04-01",
	})
	if err != nil {
		t.Fatalf("preview3: %v", err)
	}
	_ = preview3
	// With no active students left there is nothing to graduate.
	if preview3.Ready != 0 {
		t.Fatalf("expected no ready students, got %d", preview3.Ready)
	}
	// Person B stays in passed_out after an earlier undo window test; use a new cohort to test undo.
	e := register(t, svc, "reg-e", "STU-E", "Class 12-A", 0, false)
	_ = e
	preview4, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, GraduationPreviewInput{
		Cohort: "Class 12-A", EffectiveDate: "2027-04-01",
	})
	if err != nil || preview4.Ready != 1 {
		t.Fatalf("preview4: %v %+v", err, preview4)
	}
	run2, err := svc.CommitGraduation(ctx, testTenant, testBranch, testActor, GraduationCommitInput{
		OperationID: "grad-2", DryRunID: preview4.ID, Reason: "session end",
	})
	if err != nil {
		t.Fatalf("commit2: %v", err)
	}
	if _, err := svc.UndoGraduation(ctx, testTenant, testBranch, testActor, run2.ID, GraduationUndoInput{
		OperationID: "grad-undo-2", Reason: "result correction",
	}); err != nil {
		t.Fatalf("undo graduation: %v", err)
	}
	overview, _ = svc.Overview(ctx, testTenant, testBranch)
	for _, person := range overview.People {
		if person.ID == e.ID {
			if person.State != StateActive || person.AccessBanned || person.IdentifierRetired || person.ParentAccessEnded {
				t.Fatalf("undone graduation left flags: %+v", person)
			}
		}
	}
	for _, record := range overview.Alumni {
		if record.PersonID == e.ID && record.Status != "revoked" {
			t.Fatalf("alumni invite not revoked: %+v", record)
		}
	}
	_ = b
	_ = c
}

func restoreActive(t *testing.T, svc *Service, personID string) Person {
	t.Helper()
	ctx := context.Background()
	// The deactivation happened at the same clock instant; undo its latest transition.
	state, err := svc.Store.Load(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	idx := findPerson(&state, personID)
	if idx < 0 {
		t.Fatalf("person missing")
	}
	last := state.People[idx].History[len(state.People[idx].History)-1]
	return mustUndo(t, svc, personID, last.ID)
}

func mustUndo(t *testing.T, svc *Service, personID, transitionID string) Person {
	t.Helper()
	p, err := svc.UndoTransition(context.Background(), testTenant, testBranch, testActor, personID, UndoTransitionInput{
		OperationID: "undo-" + transitionID, TransitionID: transitionID, Reason: "correction",
	})
	if err != nil {
		t.Fatalf("undo transition: %v", err)
	}
	return p
}

func TestCertificateSerialVerificationDuplicateAndAudit(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()
	p := register(t, svc, "reg-1", "STU-100", "Class 10", 0, false)
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-1", ToState: StateWithdrawn, Reason: "leaving",
	}); err != nil {
		t.Fatalf("withdraw: %v", err)
	}
	first, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-1", PersonID: p.ID, Type: "leaving", Reason: "school leaving",
	})
	if err != nil {
		t.Fatalf("certificate: %v", err)
	}
	if first.Serial != "CERT-000001" || first.VerifyToken == "" || first.Watermark != "" {
		t.Fatalf("first certificate: %+v", first)
	}
	if !strings.Contains(first.QrPayload, first.Serial) || !strings.Contains(first.QrPayload, first.VerifyToken) {
		t.Fatalf("qr payload: %s", first.QrPayload)
	}
	valid, err := svc.VerifyCertificate(ctx, testTenant, testBranch, first.Serial, first.VerifyToken)
	if err != nil || !valid.Valid || valid.Serial != first.Serial || valid.IssuedAt == "" {
		t.Fatalf("verify: %v %+v", err, valid)
	}
	if bad, err := svc.VerifyCertificate(ctx, testTenant, testBranch, first.Serial, "wrong-token"); err != nil || bad.Valid {
		t.Fatalf("wrong token verify: %v %+v", err, bad)
	}
	if bad, err := svc.VerifyCertificate(ctx, testTenant, testBranch, "CERT-999999", first.VerifyToken); err != nil || bad.Valid {
		t.Fatalf("unknown serial verify: %v %+v", err, bad)
	}
	// A duplicate needs a second person's approval.
	if _, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-2", PersonID: p.ID, Type: "leaving", Reason: "again",
	}); err == nil || asRule(t, err).Code != "duplicate_approval_required" {
		t.Fatalf("duplicate without approval: %v", err)
	}
	if _, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-3", PersonID: p.ID, Type: "leaving", Reason: "again",
		DuplicateApprovedBy: testActor, DuplicateReason: "self",
	}); err == nil || asRule(t, err).Code != "duplicate_approval_required" {
		t.Fatalf("self-approved duplicate: %v", err)
	}
	dup, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-4", PersonID: p.ID, Type: "leaving", Reason: "lost original",
		DuplicateApprovedBy: "principal-1", DuplicateReason: "verified loss",
	})
	if err != nil {
		t.Fatalf("duplicate: %v", err)
	}
	if !dup.Duplicate || dup.Watermark != "DUPLICATE" || dup.Serial != "CERT-000002" {
		t.Fatalf("duplicate certificate: %+v", dup)
	}
	// Replay returns the same serial and never shows the token twice.
	replay, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-1", PersonID: p.ID, Type: "leaving", Reason: "school leaving",
	})
	if err != nil || !replay.Replayed || replay.Serial != first.Serial || replay.VerifyToken != "" {
		t.Fatalf("replay: %v %+v", err, replay)
	}
	if _, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-1", PersonID: p.ID, Type: "leaving", Reason: "changed payload",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("op conflict: %v", err)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	foundIssue, foundDup := false, false
	for _, event := range state.Audit {
		if event.Action == "lifecycle.certificate.issue" {
			foundIssue = true
		}
		if event.Action == "lifecycle.certificate.duplicate" {
			foundDup = true
		}
	}
	if !foundIssue || !foundDup {
		t.Fatalf("certificate audit events missing")
	}
	_ = clock
}

func TestAlumniDonationPostsLedgerAndStaysOutOfFeeTotals(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	p := register(t, svc, "reg-1", "STU-200", "Class 12", 0, false)
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-1", ToState: StateGraduating, Reason: "graduated",
	}); err != nil {
		t.Fatalf("graduating: %v", err)
	}
	preview, err := svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, GraduationPreviewInput{Cohort: "Class 12"})
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	// Graduation commit requires active students; restore active for the graduation path.
	_ = preview
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-back", ToState: StateActive, Reason: "restore",
	}); err != nil {
		t.Fatalf("restore: %v", err)
	}
	preview, err = svc.PreviewGraduation(ctx, testTenant, testBranch, testActor, GraduationPreviewInput{Cohort: "Class 12"})
	if err != nil {
		t.Fatalf("preview2: %v", err)
	}
	if _, err := svc.CommitGraduation(ctx, testTenant, testBranch, testActor, GraduationCommitInput{
		OperationID: "grad-1", DryRunID: preview.ID, Reason: "graduation",
	}); err != nil {
		t.Fatalf("commit: %v", err)
	}
	overview, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil || len(overview.Alumni) != 1 {
		t.Fatalf("alumni: %v %+v", err, overview.Alumni)
	}
	alumniID := overview.Alumni[0].ID
	if _, err := svc.RecordDonation(ctx, testTenant, testBranch, testActor, DonationInput{
		OperationID: "don-1", AlumniID: alumniID, AmountMinor: 250000, Currency: "pkr", Reason: "library fund",
	}); err != nil {
		t.Fatalf("donation: %v", err)
	}
	donation, err := svc.RecordDonation(ctx, testTenant, testBranch, testActor, DonationInput{
		OperationID: "don-1", AlumniID: alumniID, AmountMinor: 250000, Currency: "pkr", Reason: "library fund",
	})
	if err != nil {
		t.Fatalf("donation replay: %v", err)
	}
	if donation.ReceiptNo != "DON-000001" || donation.AmountMinor != 250000 || donation.Currency != "PKR" ||
		donation.JournalID == "" || !donation.FeeTotalsExcluded {
		t.Fatalf("donation: %+v", donation)
	}
	overview, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(overview.Donations) != 1 {
		t.Fatalf("replay stored a second donation: %d", len(overview.Donations))
	}
	store.ledgerMu.Lock()
	book := store.books[branchKey(testTenant, testBranch)]
	store.ledgerMu.Unlock()
	if book == nil || book.Len() != 1 {
		t.Fatalf("ledger journal count wrong: %+v", book)
	}
	if _, err := svc.RecordDonation(ctx, testTenant, testBranch, testActor, DonationInput{
		OperationID: "don-bad", AlumniID: "44444444-4444-4444-8444-444444444444", AmountMinor: 100, Currency: "PKR", Reason: "x",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown alumni: %v", err)
	}
	if _, err := svc.RecordDonation(ctx, testTenant, testBranch, testActor, DonationInput{
		OperationID: "don-bad2", AlumniID: alumniID, AmountMinor: 0, Currency: "PKR", Reason: "x",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("zero donation: %v", err)
	}
	// Fee ledger stays untouched: the lifecycle document has no fee entries and
	// the donation receipt is marked excluded from fee totals.
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	if len(state.Donations) != 1 || !state.Donations[0].FeeTotalsExcluded {
		t.Fatalf("stored donation: %+v", state.Donations)
	}
}

func TestRetentionPurgeScheduleApprovalExportAndProof(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()
	if _, err := svc.ConfigureRetention(ctx, testTenant, testBranch, testActor, RetentionInput{
		OperationID: "ret-1", DataClass: ClassCertificates, RetentionDays: 30,
	}); err != nil {
		t.Fatalf("retention: %v", err)
	}
	if _, err := svc.ConfigureRetention(ctx, testTenant, testBranch, testActor, RetentionInput{
		OperationID: "ret-bad", DataClass: "unknown", RetentionDays: 30,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad class: %v", err)
	}
	p := register(t, svc, "reg-1", "STU-300", "Class 10", 0, false)
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-1", ToState: StateWithdrawn, Reason: "leaving",
	}); err != nil {
		t.Fatalf("withdraw: %v", err)
	}
	cert, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-1", PersonID: p.ID, Type: "leaving", Reason: "leaving",
	})
	if err != nil {
		t.Fatalf("cert: %v", err)
	}
	// A purge for an unconfigured class is refused.
	if _, err := svc.SchedulePurge(ctx, testTenant, testBranch, testActor, PurgeScheduleInput{
		OperationID: "purge-norule", DataClass: ClassAlumniRecords, Reason: "cleanup", ExportOffered: true,
	}); err == nil || asRule(t, err).Code != "retention_rule_missing" {
		t.Fatalf("missing retention rule: %v", err)
	}
	// An export offer is mandatory.
	if _, err := svc.SchedulePurge(ctx, testTenant, testBranch, testActor, PurgeScheduleInput{
		OperationID: "purge-noexport", DataClass: ClassCertificates, Reason: "cleanup", ExportOffered: false,
	}); err == nil || asRule(t, err).Code != "export_offer_required" {
		t.Fatalf("missing export offer: %v", err)
	}
	scheduled, err := svc.SchedulePurge(ctx, testTenant, testBranch, testActor, PurgeScheduleInput{
		OperationID: "purge-1", DataClass: ClassCertificates, Reason: "annual retention", ExportOffered: true,
	})
	if err != nil {
		t.Fatalf("schedule purge: %v", err)
	}
	if scheduled.Status != PurgeScheduled || scheduled.ScheduledFor != "2027-04-09T08:00:00Z" || scheduled.ExportRef == "" {
		t.Fatalf("scheduled purge: %+v", scheduled)
	}
	// Approval by the requester is refused.
	if _, err := svc.ApprovePurge(ctx, testTenant, testBranch, testActor, scheduled.ID, PurgeApproveInput{
		OperationID: "approve-self",
	}); err == nil || asRule(t, err).Code != "self_approval" {
		t.Fatalf("self approval: %v", err)
	}
	approved, err := svc.ApprovePurge(ctx, testTenant, testBranch, "principal-1", scheduled.ID, PurgeApproveInput{
		OperationID: "approve-1", Reason: "owner approved",
	})
	if err != nil || approved.Status != PurgeApproved || approved.ApprovedBy != "principal-1" {
		t.Fatalf("approve purge: %v %+v", err, approved)
	}
	// Executing before the scheduled date is refused.
	if _, err := svc.ExecutePurge(ctx, testTenant, testBranch, testActor, scheduled.ID, PurgeExecuteInput{
		OperationID: "exec-early",
	}); err == nil || asRule(t, err).Code != "purge_not_due" {
		t.Fatalf("early execute: %v", err)
	}
	clock.t = clock.t.Add(30*24*time.Hour + time.Hour)
	executed, err := svc.ExecutePurge(ctx, testTenant, testBranch, testActor, scheduled.ID, PurgeExecuteInput{
		OperationID: "exec-1",
	})
	if err != nil {
		t.Fatalf("execute purge: %v", err)
	}
	if executed.Status != PurgeExecuted || executed.PurgedCount != 1 || executed.ProofHash == "" || executed.ExecutedAt == "" {
		t.Fatalf("executed purge: %+v", executed)
	}
	if valid, err := svc.VerifyCertificate(ctx, testTenant, testBranch, cert.Serial, cert.VerifyToken); err != nil || valid.Valid {
		t.Fatalf("purged certificate still verifies: %v %+v", err, valid)
	}
	overview, _ := svc.Overview(ctx, testTenant, testBranch)
	if len(overview.Certificates) != 0 || len(overview.Purges) != 1 || overview.AuditCount == 0 {
		t.Fatalf("post-purge overview: %+v", overview)
	}
	if len(overview.CertificateSerialGaps) != 1 || overview.CertificateSerialGaps[0] != "CERT-000001" {
		t.Fatalf("purged certificate gap not reported: %+v", overview.CertificateSerialGaps)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	actions := map[string]bool{}
	for _, event := range state.Audit {
		actions[event.Action] = true
	}
	for _, want := range []string{
		"lifecycle.retention.configure", "lifecycle.purge.schedule",
		"lifecycle.purge.approve", "lifecycle.purge.executed",
	} {
		if !actions[want] {
			t.Fatalf("missing audit event %s", want)
		}
	}
}

func TestCertificateTypesClearanceRevocationAndRegisterReport(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	p := register(t, svc, "reg-cert", "STU-400", "Class 10", 0, false)
	bonafide, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-bonafide", PersonID: p.ID, Type: "bonafide", Reason: "bank account",
	})
	if err != nil || bonafide.Serial != "CERT-000001" || bonafide.VerifyToken == "" {
		t.Fatalf("bonafide: %v %+v", err, bonafide)
	}
	character, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-character", PersonID: p.ID, Type: "character", Reason: "hostel application",
	})
	if err != nil || character.Serial != "CERT-000002" {
		t.Fatalf("character: %v %+v", err, character)
	}
	fees, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-fees", PersonID: p.ID, Type: "fee_clearance", Reason: "dues cleared",
	})
	if err != nil || fees.Serial != "CERT-000003" {
		t.Fatalf("fee clearance: %v %+v", err, fees)
	}
	blocked := register(t, svc, "reg-blocked", "STU-401", "Class 10", 50000, false)
	if _, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-blocked-fees", PersonID: blocked.ID, Type: "fee_clearance", Reason: "dues cleared",
	}); err == nil || asRule(t, err).Code != "clearance_required" {
		t.Fatalf("fee clearance with dues: %v", err)
	}
	if _, err := svc.TransitionPerson(ctx, testTenant, testBranch, testActor, p.ID, TransitionInput{
		OperationID: "tr-transfer", ToState: StateTransferred, Reason: "moving city",
	}); err != nil {
		t.Fatalf("transfer person: %v", err)
	}
	transfer, err := svc.IssueCertificate(ctx, testTenant, testBranch, testActor, CertificateInput{
		OperationID: "cert-transfer", PersonID: p.ID, Type: "transfer", Reason: "moving city",
	})
	if err != nil || transfer.Serial != "CERT-000004" {
		t.Fatalf("transfer certificate: %v %+v", err, transfer)
	}
	revoked, err := svc.RevokeCertificate(ctx, testTenant, testBranch, testActor, bonafide.Serial, CertificateRevokeInput{
		OperationID: "revoke-bonafide", Reason: "issued in error",
	})
	if err != nil || revoked.Status != CertStatusRevoked || revoked.RevokedAt == "" || revoked.RevokedBy != testActor || revoked.RevokedReason != "issued in error" {
		t.Fatalf("revoke: %v %+v", err, revoked)
	}
	replay, err := svc.RevokeCertificate(ctx, testTenant, testBranch, testActor, bonafide.Serial, CertificateRevokeInput{
		OperationID: "revoke-bonafide", Reason: "issued in error",
	})
	if err != nil || replay.Status != CertStatusRevoked || replay.RevokedAt != revoked.RevokedAt {
		t.Fatalf("revoke replay: %v %+v", err, replay)
	}
	valid, err := svc.VerifyCertificate(ctx, testTenant, testBranch, bonafide.Serial, bonafide.VerifyToken)
	if err != nil || valid.Valid || valid.Status != CertStatusRevoked || valid.Serial != bonafide.Serial {
		t.Fatalf("revoked verify: %v %+v", err, valid)
	}
	if _, err := svc.RevokeCertificate(ctx, testTenant, testBranch, testActor, "CERT-999999", CertificateRevokeInput{
		OperationID: "revoke-missing", Reason: "not found",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("revoke missing: %v", err)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	foundRevoke := false
	for _, event := range state.Audit {
		if event.Action == "lifecycle.certificate.revoke" {
			foundRevoke = true
		}
	}
	if !foundRevoke {
		t.Fatal("revocation audit event missing")
	}
	gaps, duplicates := certificateRegisterReport(State{
		NextCertificateSerial: 6,
		Certificates: []Certificate{
			{Serial: "CERT-000001"}, {Serial: "CERT-000002"},
			{Serial: "CERT-000004"}, {Serial: "CERT-000004"},
		},
	})
	if strings.Join(gaps, ",") != "CERT-000003,CERT-000005" || strings.Join(duplicates, ",") != "CERT-000004" {
		t.Fatalf("register report gaps=%v duplicates=%v", gaps, duplicates)
	}
}

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, actor string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: actor, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func managementHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func verifyHandler(t *testing.T, store Store) http.Handler {
	t.Helper()
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.MountVerify(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, 1<<20)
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

func TestLifecycleRoutesPermissionsTenantBranchAndReplay(t *testing.T) {
	store := NewMemoryStore()
	writer := principal(testTenant, testActor, []string{testBranch}, ActionRead, ActionWrite)
	reader := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	approver := principal(testTenant, "principal-1", []string{testBranch}, ActionRead, ActionWrite, ActionPurgeApprove)
	other := principal(testTenant, "other-branch", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "super-1", Platform: true, Permissions: []string{"*"}}
	anonymous := managementHandler(t, nil, store)
	write := managementHandler(t, writer, store)
	read := managementHandler(t, reader, store)
	approve := managementHandler(t, approver, store)
	wrongBranch := managementHandler(t, other, store)
	platformH := managementHandler(t, platform, store)

	if code, _ := call(t, anonymous, http.MethodGet, "/v1/lifecycle?branchId="+testBranch, ""); code != http.StatusUnauthorized {
		t.Fatalf("anonymous status %d", code)
	}
	if code, _ := call(t, platformH, http.MethodGet, "/v1/lifecycle?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}
	if code, _ := call(t, read, http.MethodPost, "/v1/lifecycle/people",
		`{"branchId":"`+testBranch+`","operationId":"p-1","kind":"student","reference":"STU-1","cohort":"Class 9"}`); code != http.StatusForbidden {
		t.Fatalf("read-only write status %d", code)
	}
	if code, _ := call(t, wrongBranch, http.MethodPost, "/v1/lifecycle/people",
		`{"branchId":"`+testBranch+`","operationId":"p-1","kind":"student","reference":"STU-1","cohort":"Class 9"}`); code != http.StatusForbidden {
		t.Fatalf("wrong branch status %d", code)
	}
	registerBody := `{"branchId":"` + testBranch + `","operationId":"p-1","kind":"student","reference":"STU-1","cohort":"Class 9"}`
	code, person := call(t, write, http.MethodPost, "/v1/lifecycle/people", registerBody)
	if code != http.StatusCreated || person["state"] != StateActive {
		t.Fatalf("register route %d: %v", code, person)
	}
	personID := person["id"].(string)
	if code, _ := call(t, write, http.MethodPost, "/v1/lifecycle/people", registerBody); code != http.StatusCreated {
		t.Fatalf("register replay status %d", code)
	}
	if code, _ := call(t, write, http.MethodPost, "/v1/lifecycle/people",
		`{"branchId":"`+testBranch+`","operationId":"p-1","kind":"student","reference":"STU-2","cohort":"Class 9"}`); code != http.StatusConflict {
		t.Fatalf("reused op status %d", code)
	}
	code, _ = call(t, write, http.MethodPost, "/v1/lifecycle/people/"+personID+"/transitions",
		`{"branchId":"`+testBranch+`","operationId":"tr-1","toState":"archived","reason":"skip"}`)
	if code != http.StatusConflict {
		t.Fatalf("invalid transition status %d", code)
	}
	code, _ = call(t, write, http.MethodPost, "/v1/lifecycle/people/"+personID+"/transitions",
		`{"branchId":"`+testBranch+`","operationId":"tr-2","toState":"withdrawn","reason":"leaving"}`)
	if code != http.StatusOK {
		t.Fatalf("withdraw status %d", code)
	}
	code, cert := call(t, write, http.MethodPost, "/v1/lifecycle/certificates",
		`{"branchId":"`+testBranch+`","operationId":"c-1","personId":"`+personID+`","type":"leaving","reason":"leaving"}`)
	if code != http.StatusCreated || cert["serial"] != "CERT-000001" || cert["verifyToken"] == "" {
		t.Fatalf("certificate route %d: %v", code, cert)
	}
	token := cert["verifyToken"].(string)
	serial := cert["serial"].(string)
	anonymousVerify := verifyHandler(t, store)
	code, verified := call(t, anonymousVerify, http.MethodGet,
		"/v1/lifecycle/verify/"+testTenant+"/"+testBranch+"/"+serial+"?token="+token, "")
	if code != http.StatusOK || verified["valid"] != true || verified["issuedAt"] == "" {
		t.Fatalf("verify route %d: %v", code, verified)
	}
	if _, leaked := verified["personId"]; leaked {
		t.Fatalf("verify route leaked person id: %v", verified)
	}
	if code, bad := call(t, anonymousVerify, http.MethodGet,
		"/v1/lifecycle/verify/"+testTenant+"/"+testBranch+"/"+serial+"?token=nope", ""); code != http.StatusOK || bad["valid"] != false {
		t.Fatalf("bad verify route %d: %v", code, bad)
	}
	if code, _ := call(t, read, http.MethodPost, "/v1/lifecycle/certificates/"+serial+"/revoke",
		`{"branchId":"`+testBranch+`","operationId":"rev-read","reason":"wrong"}`); code != http.StatusForbidden {
		t.Fatalf("read-only revoke status %d", code)
	}
	code, revoked := call(t, write, http.MethodPost, "/v1/lifecycle/certificates/"+serial+"/revoke",
		`{"branchId":"`+testBranch+`","operationId":"rev-1","reason":"issued in error"}`)
	if code != http.StatusOK || revoked["status"] != CertStatusRevoked || revoked["revokedAt"] == "" {
		t.Fatalf("revoke route %d: %v", code, revoked)
	}
	code, afterRevoke := call(t, anonymousVerify, http.MethodGet,
		"/v1/lifecycle/verify/"+testTenant+"/"+testBranch+"/"+serial+"?token="+token, "")
	if code != http.StatusOK || afterRevoke["valid"] != false || afterRevoke["status"] != CertStatusRevoked {
		t.Fatalf("revoked verify route %d: %v", code, afterRevoke)
	}
	if _, leaked := afterRevoke["personId"]; leaked {
		t.Fatalf("revoked verify route leaked person id: %v", afterRevoke)
	}
	// Retention + purge permission: only purge.approve may approve.
	if code, _ := call(t, write, http.MethodPut, "/v1/lifecycle/retention/certificates",
		`{"branchId":"`+testBranch+`","operationId":"r-1","retentionDays":30}`); code != http.StatusOK {
		t.Fatalf("retention route status %d", code)
	}
	code, purge := call(t, write, http.MethodPost, "/v1/lifecycle/purges",
		`{"branchId":"`+testBranch+`","operationId":"purg-1","dataClass":"certificates","reason":"annual","exportOffered":true}`)
	if code != http.StatusCreated || purge["status"] != PurgeScheduled {
		t.Fatalf("schedule purge route %d: %v", code, purge)
	}
	purgeID := purge["id"].(string)
	if code, _ := call(t, write, http.MethodPost, "/v1/lifecycle/purges/"+purgeID+"/approve",
		`{"branchId":"`+testBranch+`","operationId":"app-1"}`); code != http.StatusForbidden {
		t.Fatalf("approve without permission status %d", code)
	}
	if code, _ := call(t, approve, http.MethodPost, "/v1/lifecycle/purges/"+purgeID+"/approve",
		`{"branchId":"`+testBranch+`","operationId":"app-2","reason":"ok"}`); code != http.StatusOK {
		t.Fatalf("approve route status %d", code)
	}
	code, overview := call(t, read, http.MethodGet, "/v1/lifecycle?branchId="+testBranch, "")
	if code != http.StatusOK || len(overview["people"].([]any)) != 1 {
		t.Fatalf("overview route %d: %v", code, overview)
	}
}

func TestCertificateTokenHashSurvivesJSON(t *testing.T) {
	in := State{Certificates: []Certificate{{
		ID: "cert-1", Serial: "CERT-000001", VerifyTokenHash: tokenHash("one-time-token"),
	}}}
	raw, err := json.Marshal(in)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	var out State
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if len(out.Certificates) != 1 || out.Certificates[0].VerifyTokenHash != tokenHash("one-time-token") {
		t.Fatalf("stored token hash lost in JSON: %+v", out.Certificates)
	}
}
