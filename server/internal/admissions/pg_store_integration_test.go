//go:build integration

package admissions

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedAdmissionsBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Admissions Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func seedAdmissionsFeePlan(t *testing.T, db *sql.DB, tenant, branch, name, classLabel string, amount int64, frequency string) {
	t.Helper()
	ctx := context.Background()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.fee_plans
		  (tenant_id, branch_id, name, class_label, currency, amount_minor, frequency)
		VALUES ($1::uuid, $2::uuid, $3, $4, 'PKR', $5, $6)`,
		tenant, branch, name, classLabel, amount, frequency); err != nil {
		t.Fatalf("seed fee plan: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
}

func TestPostgresAdmissionsCaptureAtomicity(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := seedAdmissionsBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &Service{Store: store}
	ctx := context.Background()
	now := time.Now().UTC()

	first, err := svc.CreateEnquiry(ctx, tenant, branch, "desk-1", EnquiryInput{
		ChildName: "Existing Child", GuardianName: "Existing Guardian", GuardianPhone: "+923001238801",
		Source: SourceWalkIn, ClassLabel: "Grade 1",
	})
	if err != nil {
		t.Fatalf("seed capture: %v", err)
	}
	familiesBefore, err := store.ListFamilies(ctx, tenant, branch)
	if err != nil || len(familiesBefore) != 1 {
		t.Fatalf("seed families = %+v err=%v", familiesBefore, err)
	}
	enquiriesBefore, err := store.ListEnquiries(ctx, tenant, branch, "")
	if err != nil || len(enquiriesBefore) != 1 {
		t.Fatalf("seed enquiries = %+v err=%v", enquiriesBefore, err)
	}

	// A failed enquiry insert (duplicate reference) must roll back its new family.
	orphanID := testsupport.UUID()
	orphan := &Family{
		ID: orphanID, TenantID: tenant, BranchID: branch, Name: "Orphan Family",
		PhoneE164: "+923001238802",
		Guardians: []FamilyGuardian{{DisplayName: "Orphan Family", PhoneE164: "+923001238802", Relationship: "guardian"}},
		CreatedBy: "desk-1", CreatedAt: now,
	}
	bad := Enquiry{
		ID: testsupport.UUID(), Reference: first.Reference, TenantID: tenant, BranchID: branch,
		ChildName: "Orphan Child", GuardianName: orphan.Name, GuardianPhone: orphan.PhoneE164,
		Source: SourceWalkIn, OwnerUserID: "desk-1", ClassLabel: "Grade 1", Stage: StageEnquiry,
		FamilyID: orphanID, StageEnteredAt: now, Revision: 1, CreatedBy: "desk-1",
		CreatedAt: now, UpdatedAt: now,
	}
	if _, _, err := store.CaptureEnquiry(ctx, tenant, branch, bad, orphan); !errors.Is(err, ErrConflict) {
		t.Fatalf("failed enquiry insert error = %v", err)
	}
	if _, err := store.GetFamily(ctx, tenant, branch, orphanID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("orphan family was committed: %v", err)
	}
	if families, _ := store.ListFamilies(ctx, tenant, branch); len(families) != 1 {
		t.Fatalf("families after failed insert = %+v", families)
	}
	if enquiries, _ := store.ListEnquiries(ctx, tenant, branch, ""); len(enquiries) != 1 {
		t.Fatalf("enquiries after failed insert = %+v", enquiries)
	}

	// Concurrent root captures on one phone create one family and one enquiry.
	const workers = 6
	const phone = "+923001238803"
	enquiries := make([]Enquiry, workers)
	families := make([]*Family, workers)
	for i := 0; i < workers; i++ {
		family := &Family{
			ID: testsupport.UUID(), TenantID: tenant, BranchID: branch,
			Name: fmt.Sprintf("Guardian %d", i), PhoneE164: phone,
			Guardians: []FamilyGuardian{{DisplayName: fmt.Sprintf("Guardian %d", i), PhoneE164: phone, Relationship: "guardian"}},
			CreatedBy: "desk-1", CreatedAt: now,
		}
		families[i] = family
		enquiries[i] = Enquiry{
			ID: testsupport.UUID(), Reference: fmt.Sprintf("ADM-ATOM-%d", i),
			TenantID: tenant, BranchID: branch, ChildName: fmt.Sprintf("Child %d", i),
			GuardianName: family.Name, GuardianPhone: phone, Source: SourceWalkIn,
			OwnerUserID: "desk-1", ClassLabel: "Grade 1", Stage: StageEnquiry,
			FamilyID: family.ID, StageEnteredAt: now, Revision: 1, CreatedBy: "desk-1",
			CreatedAt: now, UpdatedAt: now,
		}
	}
	start := make(chan struct{})
	errs := make(chan error, workers)
	for i := 0; i < workers; i++ {
		go func(i int) {
			<-start
			_, _, err := store.CaptureEnquiry(ctx, tenant, branch, enquiries[i], families[i])
			errs <- err
		}(i)
	}
	close(start)
	succeeded, duplicates := 0, 0
	for i := 0; i < workers; i++ {
		err := <-errs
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
	allEnquiries, err := store.ListEnquiries(ctx, tenant, branch, "")
	if err != nil || len(allEnquiries) != 2 {
		t.Fatalf("enquiries after concurrent capture = %+v err=%v", allEnquiries, err)
	}
	allFamilies, err := store.ListFamilies(ctx, tenant, branch)
	if err != nil || len(allFamilies) != 2 {
		t.Fatalf("families after concurrent capture = %+v err=%v", allFamilies, err)
	}
}

func TestPostgresAdmissionsPipelineAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedAdmissionsBranch(t, owner, tenant)
	otherBranch := seedAdmissionsBranch(t, owner, tenant)
	seedAdmissionsFeePlan(t, owner, tenant, branch, "Tuition", "Grade 7", 500000, "monthly")
	seedAdmissionsFeePlan(t, owner, tenant, branch, "Admission", "Grade 7", 100000, "one_time")
	seedAdmissionsFeePlan(t, owner, tenant, branch, "Term charge", "Grade 7", 100000, "term")
	seedAdmissionsFeePlan(t, owner, tenant, otherBranch, "Other branch tuition", "Grade 7", 900000, "monthly")

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2026, 12, 17, 9, 0, 0, 0, time.UTC)
	clock := func() time.Time {
		now = now.Add(time.Second)
		return now
	}
	svc := &Service{Store: store, Now: clock}
	ctx := context.Background()

	first, err := svc.CreateEnquiry(ctx, tenant, branch, "desk-1", EnquiryInput{
		ChildName: "Ayesha Khan", ChildNameUrdu: "عائشہ خان", PreviousSchool: "City School",
		GuardianName: "Khan Sahib", GuardianPhone: "+92 300 1234567", GuardianCnic: "35202-1234567-1",
		Source: SourceWalkIn, ClassLabel: "Grade 7", AcademicYear: "2026-2027",
		Notes: "first enquiry", OperationID: "pg-op-1",
	})
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if first.ID == "" || first.Reference == "" || first.PreviousSchool != "City School" ||
		first.ChildNameUrdu != "عائشہ خان" || first.GuardianPhone != "+923001234567" ||
		first.GuardianCNICHash == "" || strings.Contains(first.GuardianCNICHash, "1234567") {
		t.Fatalf("created = %+v", first)
	}
	if first.FamilyID == "" {
		t.Fatal("first enquiry must create a family")
	}

	// Replaying the same operation id returns the stored row.
	replay, err := svc.CreateEnquiry(ctx, tenant, branch, "desk-1", EnquiryInput{
		ChildName: "Ayesha Khan", ChildNameUrdu: "عائشہ خان", PreviousSchool: "City School",
		GuardianName: "Khan Sahib", GuardianPhone: "+92 300 1234567", GuardianCnic: "35202-1234567-1",
		Source: SourceWalkIn, ClassLabel: "Grade 7", AcademicYear: "2026-2027",
		Notes: "first enquiry", OperationID: "pg-op-1",
	})
	if err != nil || replay.ID != first.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}

	// A second child with the same phone is refused until the family is linked.
	_, err = svc.CreateEnquiry(ctx, tenant, branch, "desk-1", EnquiryInput{
		ChildName: "Bilal Khan", GuardianName: "Khan Sahib", GuardianPhone: "+923001234567",
		Source: SourcePhone, ClassLabel: "Grade 4",
	})
	var dup *DuplicatePhoneError
	if !errors.As(err, &dup) || len(dup.Existing) != 1 || dup.Existing[0].ID != first.ID {
		t.Fatalf("duplicate phone = %v", err)
	}
	matches, err := svc.FamilyMatches(ctx, tenant, branch, "+923001234567", "3520212345671", "")
	if err != nil || len(matches) != 1 || len(matches[0].Reasons) != 2 {
		t.Fatalf("matches = %+v err=%v", matches, err)
	}
	sibling, err := svc.CreateEnquiry(ctx, tenant, branch, "desk-1", EnquiryInput{
		ChildName: "Bilal Khan", GuardianName: "Different Name", GuardianPhone: "+923001234567",
		Source: SourceWhatsApp, ClassLabel: "Grade 7", FamilyID: first.FamilyID,
	})
	if err != nil {
		t.Fatalf("linked sibling: %v", err)
	}
	if sibling.FamilyID != first.FamilyID || sibling.GuardianName != first.GuardianName {
		t.Fatalf("sibling did not share the family guardian: %+v", sibling)
	}
	family, err := svc.GetFamily(ctx, tenant, branch, first.FamilyID)
	if err != nil || len(family.Guardians) != 1 || family.CNICHash == "" {
		t.Fatalf("family = %+v err=%v", family, err)
	}

	// Another branch cannot read the enquiry or family.
	if _, err := svc.GetEnquiry(ctx, tenant, otherBranch, first.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other branch get = %v", err)
	}
	if _, err := svc.GetFamily(ctx, tenant, otherBranch, first.FamilyID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other branch family = %v", err)
	}
	list, err := svc.ListEnquiries(ctx, tenant, branch, "Ayesha")
	if err != nil || len(list) != 1 || list[0].ID != first.ID {
		t.Fatalf("list = %+v err=%v", list, err)
	}
	if _, err := svc.GetEnquiry(ctx, tenant, branch, "not-a-uuid"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("malformed uuid = %v", err)
	}

	// Stage changes enforce order and reason, and bookkeeping rows are append-only.
	if _, err := svc.ChangeStage(ctx, tenant, branch, "officer-1", first.ID, StageInput{ToStage: StageTest, Reason: " "}); !errors.Is(err, ErrReason) {
		t.Fatalf("missing reason = %v", err)
	}
	if _, err := svc.ChangeStage(ctx, tenant, branch, "officer-1", first.ID, StageInput{ToStage: StageResult, Reason: "skip"}); !errors.Is(err, ErrStageSkip) {
		t.Fatalf("stage skip = %v", err)
	}
	moved, err := svc.ChangeStage(ctx, tenant, branch, "officer-1", first.ID, StageInput{ToStage: StageTest, Reason: "test booked"})
	if err != nil || moved.Stage != StageTest || moved.Revision != 2 {
		t.Fatalf("stage move = %+v err=%v", moved, err)
	}
	lost, err := svc.ChangeStage(ctx, tenant, branch, "officer-1", first.ID, StageInput{ToStage: StageLost, Reason: "family moved"})
	if err != nil || lost.LostReason != "family moved" {
		t.Fatalf("lost = %+v err=%v", lost, err)
	}
	history, err := svc.StageHistory(ctx, tenant, branch, first.ID)
	if err != nil || len(history) != 2 || history[0].ToStage != StageLost || history[0].Reason != "family moved" {
		t.Fatalf("history = %+v err=%v", history, err)
	}

	// Append-only: runtime has no UPDATE grant and even the owner trigger refuses.
	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	if _, err := runtime.ExecContext(ctx, `UPDATE school.admission_stage_events SET reason = 'changed'`); err == nil {
		t.Fatal("runtime updated an append-only stage event")
	}
	if _, err := owner.ExecContext(ctx, `UPDATE school.admission_stage_events SET reason = 'changed'`); err == nil {
		t.Fatal("owner updated an append-only stage event")
	}

	// Two devices add separate score rows; replay is idempotent; merit is ordered.
	if _, err := svc.AddScore(ctx, tenant, branch, "tester-1", first.ID, ScoreInput{Kind: "test", ScoreX100: 8000, DeviceID: "pc-1", OperationID: "pg-score-1"}); err != nil {
		t.Fatalf("score 1: %v", err)
	}
	if _, err := svc.AddScore(ctx, tenant, branch, "tester-2", first.ID, ScoreInput{Kind: "test", ScoreX100: 9000, DeviceID: "pc-2", OperationID: "pg-score-2"}); err != nil {
		t.Fatalf("score 2: %v", err)
	}
	if _, err := svc.AddScore(ctx, tenant, branch, "tester-2", sibling.ID, ScoreInput{Kind: "interview", ScoreX100: 9500, DeviceID: "pc-2", OperationID: "pg-score-3"}); err != nil {
		t.Fatalf("score 3: %v", err)
	}
	scoreReplay, err := svc.AddScore(ctx, tenant, branch, "tester-2", first.ID, ScoreInput{Kind: "test", ScoreX100: 9000, DeviceID: "pc-2", OperationID: "pg-score-2"})
	if err != nil || scoreReplay.ID == "" {
		t.Fatalf("score replay = %+v err=%v", scoreReplay, err)
	}
	if _, err := svc.AddScore(ctx, tenant, branch, "tester-2", first.ID, ScoreInput{Kind: "test", ScoreX100: 100, DeviceID: "pc-2", OperationID: "pg-score-2"}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("changed score replay = %v", err)
	}
	scores, err := svc.Scores(ctx, tenant, branch, first.ID)
	if err != nil || len(scores) != 2 {
		t.Fatalf("scores = %+v err=%v", scores, err)
	}
	// Lost enquiries are left off the merit list.
	merit, err := svc.Merit(ctx, tenant, branch)
	if err != nil || len(merit) != 1 || merit[0].ChildName != "Bilal Khan" || merit[0].TotalX100 != 9500 {
		t.Fatalf("merit = %+v err=%v", merit, err)
	}

	// Quote uses only this branch's live fee plans.
	quote, err := svc.Quote(ctx, tenant, branch, QuoteInput{ClassLabel: "Grade 7", Sibling: true, ScholarshipPercent: 25})
	if err != nil || quote.MonthlyMinor != 533333 || quote.DiscountPercent != 35 ||
		quote.DiscountMinor != 186667 || quote.PayableMonthlyMinor != 346666 || quote.OneTimeMinor != 100000 {
		t.Fatalf("quote = %+v err=%v", quote, err)
	}

	// Pack config upsert, validation and pack assembly.
	cfg, err := svc.SavePackConfig(ctx, tenant, branch, "officer-1", PackConfig{
		ClassLabel: "Grade 7", FormPriceMinor: 50000,
		Books:    []PackItem{{Name: "Maths book", Quantity: 1}},
		Uniforms: []PackItem{{Name: "Uniform set", Quantity: 2}},
	})
	if err != nil || cfg.FormPriceMinor != 50000 {
		t.Fatalf("pack config = %+v err=%v", cfg, err)
	}
	if _, err := svc.SavePackConfig(ctx, tenant, branch, "officer-1", PackConfig{ClassLabel: "Grade 7", FormPriceMinor: 75000}); err != nil {
		t.Fatalf("pack config update: %v", err)
	}
	pack, err := svc.AdmissionPack(ctx, tenant, branch, "", sibling.ID)
	if err != nil || pack.FormPriceMinor != 75000 || pack.ChildName != "Bilal Khan" ||
		pack.PreviousSchool != "" || len(pack.Books) != 0 || pack.Reference != sibling.Reference {
		t.Fatalf("pack = %+v err=%v", pack, err)
	}
	packForFirst, err := svc.AdmissionPack(ctx, tenant, branch, "", first.ID)
	if err != nil || packForFirst.PreviousSchool != "City School" || packForFirst.Reference != first.Reference {
		t.Fatalf("pack first = %+v err=%v", packForFirst, err)
	}

	// Follow-up, reminders and return-token lookup persist through Postgres.
	past := time.Date(2026, 12, 17, 8, 0, 0, 0, time.UTC)
	followed, err := svc.SetFollowUp(ctx, tenant, branch, "desk-1", sibling.ID,
		FollowUpInput{FollowUpAt: &past, Note: "call parent"})
	if err != nil || followed.FollowUpAt == nil || followed.FollowUpNote != "call parent" || followed.Revision != sibling.Revision+1 {
		t.Fatalf("follow-up = %+v err=%v", followed, err)
	}
	reminders, err := svc.Reminders(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("reminders: %v", err)
	}
	foundReminder := false
	for _, r := range reminders {
		if r.EnquiryID == sibling.ID && r.Reason == "follow_up_due" && r.Overdue && r.FollowUpNote == "call parent" {
			foundReminder = true
		}
	}
	if !foundReminder {
		t.Fatalf("reminders = %+v", reminders)
	}
	if pack.TrackingPayload != "campuscore://admissions/return/"+sibling.ReturnToken ||
		sibling.ReturnToken == "" || strings.Contains(pack.TrackingPayload, "92300") {
		t.Fatalf("tracking payload = %q token=%q", pack.TrackingPayload, sibling.ReturnToken)
	}
	byToken, err := svc.ReturnLookup(ctx, tenant, branch, sibling.ReturnToken)
	if err != nil || byToken.ID != sibling.ID {
		t.Fatalf("return lookup = %+v err=%v", byToken, err)
	}
	if _, err := svc.ReturnLookup(ctx, tenant, otherBranch, sibling.ReturnToken); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other branch return lookup = %v", err)
	}

	// Convert sibling from result to admission and confirm the stage event.
	if _, err := svc.ChangeStage(ctx, tenant, branch, "officer-1", sibling.ID, StageInput{ToStage: StageTest, Reason: "test booked"}); err != nil {
		t.Fatalf("sibling test: %v", err)
	}
	if _, err := svc.ChangeStage(ctx, tenant, branch, "officer-1", sibling.ID, StageInput{ToStage: StageResult, Reason: "test passed"}); err != nil {
		t.Fatalf("sibling result: %v", err)
	}
	converted, err := svc.ConvertToAdmission(ctx, tenant, branch, "officer-1", sibling.ID, "")
	if err != nil || converted.Stage != StageAdmission {
		t.Fatalf("convert = %+v err=%v", converted, err)
	}

	// A reopened store sees the same data.
	reopened, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer reopened.Close()
	loaded, err := (&Service{Store: reopened}).GetEnquiry(ctx, tenant, branch, first.ID)
	if err != nil || loaded.Stage != StageLost || loaded.LostReason != "family moved" {
		t.Fatalf("reloaded = %+v err=%v", loaded, err)
	}
	reloadedSibling, err := (&Service{Store: reopened}).GetEnquiry(ctx, tenant, branch, sibling.ID)
	if err != nil || reloadedSibling.FollowUpAt == nil || reloadedSibling.FollowUpNote != "call parent" ||
		reloadedSibling.ReturnToken != sibling.ReturnToken {
		t.Fatalf("reloaded sibling = %+v err=%v", reloadedSibling, err)
	}

	// RLS: without tenant context no rows are visible; another tenant sees nothing.
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.admission_enquiries`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("set other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.admission_enquiries`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.admission_families`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant families visible = %d err=%v", visible, err)
	}
}

func TestPostgresAdmissionsRulesPersistenceReplayAndScope(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	branch := seedAdmissionsBranch(t, owner, tenant)
	otherBranch := seedAdmissionsBranch(t, owner, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2026, 12, 17, 11, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { now = now.Add(time.Second); return now }}
	ctx := context.Background()

	first, err := svc.CreateEnquiry(ctx, tenant, branch, "desk-1", EnquiryInput{
		ChildName: "Rule Child", GuardianName: "Rule Guardian", GuardianPhone: "+923001230001",
		Source: SourceWalkIn, ClassLabel: "Grade 1",
	})
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	other, err := svc.CreateEnquiry(ctx, tenant, otherBranch, "desk-1", EnquiryInput{
		ChildName: "Other Rule Child", GuardianName: "Other Guardian", GuardianPhone: "+923001230002",
		Source: SourceWalkIn, ClassLabel: "Grade 1",
	})
	if err != nil {
		t.Fatalf("other branch create: %v", err)
	}

	hash := strings.Repeat("f", 32)
	docIn := DocumentInput{
		Kind: "b_form", FileName: "b.jpg", FileHash: hash, Checked: true,
		OcrFields:   []OcrField{{Field: "childName", Value: "Rule Child", Confidence: 80, Confirmed: true}},
		OperationID: "pg-doc-op-1",
	}
	doc1, err := svc.ConfirmDocument(ctx, tenant, branch, "officer-1", first.ID, docIn)
	if err != nil {
		t.Fatalf("confirm document: %v", err)
	}
	doc2, err := svc.ConfirmDocument(ctx, tenant, branch, "officer-1", first.ID, docIn)
	if err != nil || doc2.ID != doc1.ID {
		t.Fatalf("document replay = %+v err=%v", doc2, err)
	}
	if _, err := svc.SetSeatCapacity(ctx, tenant, branch, "officer-1", SeatCapacityInput{ClassLabel: "Grade 1", Seats: 0}); err != nil {
		t.Fatalf("capacity: %v", err)
	}
	w1, err := svc.AddToWaitlist(ctx, tenant, branch, "officer-1", first.ID, "pg-wl-op-1")
	if err != nil {
		t.Fatalf("waitlist: %v", err)
	}
	w2, err := svc.AddToWaitlist(ctx, tenant, branch, "officer-1", first.ID, "pg-wl-op-1")
	if err != nil || w2.ID != w1.ID {
		t.Fatalf("waitlist replay = %+v err=%v", w2, err)
	}
	screenIn := ScreeningInput{
		EnquiryID: first.ID, ChildName: "Rule Child", ChildDob: "2016-05-04",
		GuardianPhone: "+923001230001", DocumentHashes: []string{hash}, OperationID: "pg-screen-op-1",
	}
	scr1, err := svc.Screen(ctx, tenant, branch, "officer-1", screenIn)
	if err != nil {
		t.Fatalf("screen: %v", err)
	}
	scr2, err := svc.Screen(ctx, tenant, branch, "officer-1", screenIn)
	if err != nil || scr2.ID != scr1.ID {
		t.Fatalf("screen replay = %+v err=%v", scr2, err)
	}
	// The same document hash on another branch's applicant is flagged only in
	// that branch when that branch owns the document; cross-branch rows stay out.
	if _, err := svc.ConfirmDocument(ctx, tenant, otherBranch, "officer-1", other.ID, DocumentInput{
		Kind: "b_form", FileName: "b.jpg", FileHash: strings.Repeat("1", 32), Checked: true, OperationID: "pg-other-doc-1",
	}); err != nil {
		t.Fatalf("other branch document: %v", err)
	}

	// A fresh connection reads the persisted JSONB rules document and audit.
	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart store: %v", err)
	}
	defer restarted.Close()
	state, err := restarted.LoadRules(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load rules: %v", err)
	}
	if len(state.Documents) != 1 || len(state.Waitlist) != 1 || len(state.Screenings) != 1 {
		t.Fatalf("persisted state docs=%d waitlist=%d screenings=%d", len(state.Documents), len(state.Waitlist), len(state.Screenings))
	}
	if len(state.Audit) == 0 || state.Audit[0].Action == "" {
		t.Fatalf("audit not persisted: %+v", state.Audit)
	}
	// Replay did not append duplicate audit rows.
	for _, action := range []string{"document.confirmed", "screening.run", "waitlist.added"} {
		count := 0
		for _, ev := range state.Audit {
			if ev.Action == action {
				count++
			}
		}
		if count != 1 {
			t.Fatalf("audit action %s count = %d", action, count)
		}
	}
	// Branch scope: another branch starts empty, and a stale version conflicts.
	otherState, err := restarted.LoadRules(ctx, tenant, otherBranch)
	if err != nil || len(otherState.Documents) != 1 || len(otherState.Waitlist) != 0 {
		t.Fatalf("other branch state = %+v err=%v", otherState, err)
	}
	if _, err := restarted.SaveRules(ctx, tenant, branch, "officer-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save error = %v", err)
	}
}
