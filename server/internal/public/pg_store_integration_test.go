//go:build integration

package public

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedPublicBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Public Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "pb"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresPublicPersistenceReplayTokensAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedPublicBranch(t, owner, tenant)
	otherBranch := seedPublicBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	if _, err := svc.PublishSite(ctx, tenant, branch, "principal-pg", SiteInput{
		OperationID: "pg-site-1", NameEn: "Sample Public School", NameUr: "نمونہ پبلک اسکول", TaglineEn: "Learn today",
	}); err != nil {
		t.Fatalf("publish site: %v", err)
	}
	page, err := svc.CreatePage(ctx, tenant, branch, "principal-pg", PageInput{
		OperationID: "pg-page-1", Slug: "admissions", TitleEn: "Admissions", TitleUr: "داخلے",
		BodyEn: "How to apply", BodyUr: "درخواست کا طریقہ",
	})
	if err != nil {
		t.Fatalf("create page: %v", err)
	}
	if _, err := svc.CreatePage(ctx, tenant, branch, "principal-pg", PageInput{
		OperationID: "pg-page-1", Slug: "admissions", TitleEn: "Admissions", TitleUr: "داخلے",
		BodyEn: "How to apply", BodyUr: "درخواست کا طریقہ",
	}); err != nil {
		t.Fatalf("page replay: %v", err)
	}
	if _, err := svc.PublishPage(ctx, tenant, branch, "principal-pg", page.ID, PageActionInput{OperationID: "pg-page-pub"}); err != nil {
		t.Fatalf("publish page: %v", err)
	}
	disclosure, err := svc.CreateFeeDisclosure(ctx, tenant, branch, "principal-pg", FeeDisclosureInput{
		OperationID: "pg-fee-1", EffectiveFrom: "2027-04-01", Currency: "PKR", ApprovalRef: "FEE-CHANGE-1",
		Rows: []FeeClassRow{{ClassName: "Grade 5", Items: []FeeLine{{Head: "Tuition", AmountMinor: 2500000}}}},
	})
	if err != nil {
		t.Fatalf("fee draft: %v", err)
	}
	if _, err := svc.PublishFeeDisclosure(ctx, tenant, branch, "principal-pg", disclosure.ID, PageActionInput{OperationID: "pg-fee-pub"}); err != nil {
		t.Fatalf("publish fee: %v", err)
	}
	draft, err := svc.SaveAdmissionDraft(ctx, tenant, branch, AdmissionDraftInput{
		StudentName: "Sample Student", GuardianName: "Sample Guardian", GuardianPhone: "0300-1234567", ClassApplied: "Grade 5",
	})
	if err != nil {
		t.Fatalf("draft: %v", err)
	}
	if _, err := svc.SubmitAdmission(ctx, tenant, branch, AdmissionInput{
		StudentName: "Sample Student", GuardianName: "Sample Guardian", GuardianPhone: "0300-1234567",
		ClassApplied: "Grade 5", ElapsedMs: 4000, DraftToken: draft.DraftToken,
		Documents: []LeadDocument{{Name: "birth.pdf", MimeType: "application/pdf", SizeBytes: 1200, Checksum: validChecksum}},
	}); err != nil {
		t.Fatalf("submit admission: %v", err)
	}
	if _, err := svc.PublishResult(ctx, tenant, branch, "principal-pg", ResultInput{
		OperationID: "pg-res-1", RollNumber: "R-2041", DateOfBirth: "2014-05-12", StudentName: "Sample Student",
		Term: "Term 1", ClassLabel: "Grade 5",
		Subjects: []ResultSubject{{Name: "Maths", MaxMarksX100: 10000, MarksX100: 8500}},
	}); err != nil {
		t.Fatalf("publish result: %v", err)
	}
	issued, err := svc.IssueCredential(ctx, tenant, branch, "principal-pg", CredentialInput{
		OperationID: "pg-cred-1", CredRef: "STUDENT-2041", Kind: "student_card", ExpiresInDays: 30,
	})
	if err != nil {
		t.Fatalf("issue credential: %v", err)
	}
	token, err := svc.RequestLookupToken(ctx, tenant, branch, "R-2041", "2014-05-12")
	if err != nil {
		t.Fatalf("lookup token: %v", err)
	}

	site, err := svc.PublicSite(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("public site: %v", err)
	}
	if !site.Published || len(site.Pages) != 1 || site.FeeDisclosure == nil || site.FeeDisclosure.Version != 1 {
		t.Fatalf("persisted public site: %+v", site)
	}
	result, err := svc.LookupResult(ctx, tenant, branch, token.Token)
	if err != nil || result.StudentName != "Sample Student" || result.PercentageX100 != 8500 {
		t.Fatalf("persisted lookup: %+v %v", result, err)
	}
	status, err := svc.VerifyCredentialToken(ctx, tenant, branch, issued.VerifyToken)
	if err != nil || !status.Valid || status.Kind != "student_card" {
		t.Fatalf("persisted verify: %+v %v", status, err)
	}
	if _, err := svc.RevokeCredential(ctx, tenant, branch, "principal-pg", issued.ID, UnpublishInput{
		OperationID: "pg-cred-rev", Reason: "Lost card",
	}); err != nil {
		t.Fatalf("revoke credential: %v", err)
	}
	status, err = svc.VerifyCredentialToken(ctx, tenant, branch, issued.VerifyToken)
	if err != nil || status.Valid || status.Status != "invalid" {
		t.Fatalf("revoked verify: %+v %v", status, err)
	}
	overview, err := svc.Overview(ctx, tenant, branch, "auditor-pg")
	if err != nil || len(overview.Leads) != 1 || len(overview.Disclosures) != 1 || len(overview.Results) != 1 || len(overview.Credentials) != 1 {
		t.Fatalf("persisted overview: %+v %v", overview, err)
	}
	// Unpublishing hides the whole site.
	if _, err := svc.UnpublishSite(ctx, tenant, branch, "principal-pg", UnpublishInput{
		OperationID: "pg-site-unpub", Reason: "Term break",
	}); err != nil {
		t.Fatalf("unpublish site: %v", err)
	}
	site, err = svc.PublicSite(ctx, tenant, branch)
	if err != nil || site.Published || len(site.Pages) != 0 || site.FeeDisclosure != nil {
		t.Fatalf("site after unpublish: %+v %v", site, err)
	}

	// Optimistic version conflict is reported, not overwritten.
	stale, err := store.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatal(err)
	}
	fresh, err := store.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatal(err)
	}
	fresh.Audit = append(fresh.Audit, AuditEvent{ID: "a-1", Actor: "x", Action: "test", Detail: "conflict", At: now})
	if _, err := store.Save(ctx, tenant, branch, "x", fresh.Version, fresh); err != nil {
		t.Fatalf("first save: %v", err)
	}
	stale.Audit = append(stale.Audit, AuditEvent{ID: "a-2", Actor: "x", Action: "test", Detail: "stale", At: now})
	if _, err := store.Save(ctx, tenant, branch, "x", stale.Version, stale); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save: %v", err)
	}

	// Branch and tenant isolation: other branch sees nothing; cross-tenant fails RLS.
	empty, err := store.Load(ctx, tenant, otherBranch)
	if err != nil || empty.Version != 0 || len(empty.Pages) != 0 {
		t.Fatalf("other branch load: %+v %v", empty, err)
	}
	if _, err := svc.PublishSite(ctx, otherTenant, branch, "principal-pg", SiteInput{
		OperationID: "pg-cross", NameEn: "Cross tenant",
	}); err == nil {
		t.Fatal("cross-tenant write must fail RLS")
	}
}
