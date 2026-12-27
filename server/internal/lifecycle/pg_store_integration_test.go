//go:build integration

package lifecycle

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedLifecycleBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Lifecycle Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "lc"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresLifecyclePersistenceRetentionDonationAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedLifecycleBranch(t, owner, tenant)
	otherBranch := seedLifecycleBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	clock := &testClock{t: now}
	svc := &Service{Store: store, Ledger: store, Now: clock.now}
	ctx := context.Background()

	if _, err := svc.ConfigureSettings(ctx, tenant, branch, "registrar-pg", SettingsInput{
		OperationID: "pg-settings", GraceDays: 14, UndoDays: 7,
	}); err != nil {
		t.Fatalf("settings: %v", err)
	}
	person, err := svc.RegisterPerson(ctx, tenant, branch, "registrar-pg", RegisterPersonInput{
		OperationID: "pg-reg-1", Kind: KindStudent, Reference: "STU-PG-1", Cohort: "Class 12",
	})
	if err != nil {
		t.Fatalf("register: %v", err)
	}
	if _, err := svc.RegisterPerson(ctx, tenant, branch, "registrar-pg", RegisterPersonInput{
		OperationID: "pg-reg-1", Kind: KindStudent, Reference: "STU-PG-1", Cohort: "Class 12",
	}); err != nil {
		t.Fatalf("register replay: %v", err)
	}
	if _, err := svc.TransitionPerson(ctx, tenant, branch, "registrar-pg", person.ID, TransitionInput{
		OperationID: "pg-tr-1", ToState: StateWithdrawn, Reason: "leaving",
	}); err != nil {
		t.Fatalf("withdraw: %v", err)
	}
	cert, err := svc.IssueCertificate(ctx, tenant, branch, "registrar-pg", CertificateInput{
		OperationID: "pg-cert-1", PersonID: person.ID, Type: "leaving", Reason: "leaving",
	})
	if err != nil {
		t.Fatalf("certificate: %v", err)
	}
	verify, err := svc.VerifyCertificate(ctx, tenant, branch, cert.Serial, cert.VerifyToken)
	if err != nil || !verify.Valid || verify.Serial != cert.Serial {
		t.Fatalf("verify: %+v %v", verify, err)
	}
	// Retention + purge after the scheduled date removes the certificate and
	// records a proof.
	if _, err := svc.ConfigureRetention(ctx, tenant, branch, "registrar-pg", RetentionInput{
		OperationID: "pg-ret", DataClass: ClassCertificates, RetentionDays: 30,
	}); err != nil {
		t.Fatalf("retention: %v", err)
	}
	purge, err := svc.SchedulePurge(ctx, tenant, branch, "registrar-pg", PurgeScheduleInput{
		OperationID: "pg-purge-1", DataClass: ClassCertificates, Reason: "annual retention", ExportOffered: true,
	})
	if err != nil {
		t.Fatalf("schedule purge: %v", err)
	}
	if _, err := svc.ApprovePurge(ctx, tenant, branch, "principal-pg", purge.ID, PurgeApproveInput{
		OperationID: "pg-purge-approve", Reason: "owner approved",
	}); err != nil {
		t.Fatalf("approve purge: %v", err)
	}
	clock.t = clock.t.Add(31 * 24 * time.Hour)
	executed, err := svc.ExecutePurge(ctx, tenant, branch, "registrar-pg", purge.ID, PurgeExecuteInput{
		OperationID: "pg-purge-exec",
	})
	if err != nil || executed.PurgedCount != 1 || executed.ProofHash == "" {
		t.Fatalf("execute purge: %+v %v", executed, err)
	}

	// Graduation creates an alumni invite; a donation posts one journal and no
	// fee ledger row.
	second, err := svc.RegisterPerson(ctx, tenant, branch, "registrar-pg", RegisterPersonInput{
		OperationID: "pg-reg-2", Kind: KindStudent, Reference: "STU-PG-2", Cohort: "Class 12",
	})
	if err != nil {
		t.Fatalf("register 2: %v", err)
	}
	preview, err := svc.PreviewGraduation(ctx, tenant, branch, "registrar-pg", GraduationPreviewInput{
		Cohort: "Class 12", EffectiveDate: "2027-04-01",
	})
	if err != nil || preview.Ready != 1 {
		t.Fatalf("preview: %+v %v", preview, err)
	}
	if _, err := svc.CommitGraduation(ctx, tenant, branch, "registrar-pg", GraduationCommitInput{
		OperationID: "pg-grad", DryRunID: preview.ID, Reason: "session end",
	}); err != nil {
		t.Fatalf("commit graduation: %v", err)
	}
	overview, err := svc.Overview(ctx, tenant, branch)
	if err != nil || len(overview.Alumni) != 1 {
		t.Fatalf("overview alumni: %+v %v", overview, err)
	}
	donation, err := svc.RecordDonation(ctx, tenant, branch, "registrar-pg", DonationInput{
		OperationID: "pg-don-1", AlumniID: overview.Alumni[0].ID, AmountMinor: 150000, Currency: "PKR", Reason: "library fund",
	})
	if err != nil {
		t.Fatalf("donation: %v", err)
	}
	if donation.ReceiptNo != "DON-000001" || donation.JournalID == "" || !donation.FeeTotalsExcluded {
		t.Fatalf("donation: %+v", donation)
	}
	replay, err := svc.RecordDonation(ctx, tenant, branch, "registrar-pg", DonationInput{
		OperationID: "pg-don-1", AlumniID: overview.Alumni[0].ID, AmountMinor: 150000, Currency: "PKR", Reason: "library fund",
	})
	if err != nil || replay.ID != donation.ID {
		t.Fatalf("donation replay: %+v %v", replay, err)
	}
	var journalCount, feeCount int
	if err := owner.QueryRowContext(ctx, `
		SELECT count(*) FROM school.journals
		WHERE tenant_id = $1::uuid AND idempotency_key = 'alumni-donation|pg-don-1'`, tenant).Scan(&journalCount); err != nil {
		t.Fatalf("journal count: %v", err)
	}
	if err := owner.QueryRowContext(ctx, `
		SELECT count(*) FROM school.fee_ledger_entries WHERE tenant_id = $1::uuid`, tenant).Scan(&feeCount); err != nil {
		t.Fatalf("fee count: %v", err)
	}
	if journalCount != 1 || feeCount != 0 {
		t.Fatalf("ledger separation: journals=%d fee_entries=%d", journalCount, feeCount)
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
	if _, err := store.Save(ctx, tenant, branch, "x", stale.Version, stale); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save: %v", err)
	}

	// Branch and tenant isolation: other branch sees nothing; cross-tenant write
	// fails RLS.
	empty, err := store.Load(ctx, tenant, otherBranch)
	if err != nil || empty.Version != 0 || len(empty.People) != 0 {
		t.Fatalf("other branch load: %+v %v", empty, err)
	}
	if _, err := svc.RegisterPerson(ctx, otherTenant, branch, "registrar-pg", RegisterPersonInput{
		OperationID: "pg-cross", Kind: KindStudent, Reference: "STU-X", Cohort: "Class 1",
	}); err == nil {
		t.Fatal("cross-tenant write must fail RLS")
	}
	_ = second
}
