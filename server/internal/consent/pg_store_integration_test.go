//go:build integration

package consent

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedConsentBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Consent Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "cs"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresConsentPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedConsentBranch(t, owner, tenant)
	otherBranch := seedConsentBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	consentInput := ConsentInput{
		OperationID: "pg-consent-1", SubjectType: "student", SubjectID: studentID, Purpose: "media_publication",
		Scope: "media", PolicyVersion: "v2", Decision: ConsentGranted, MediaIncluded: true,
	}
	granted, err := svc.RecordConsent(ctx, tenant, branch, "principal-pg", consentInput)
	if err != nil {
		t.Fatalf("consent: %v", err)
	}
	replay, err := svc.RecordConsent(ctx, tenant, branch, "principal-pg", consentInput)
	if err != nil || replay.ID != granted.ID {
		t.Fatalf("replay: %+v %v", replay, err)
	}
	withdrawn, err := svc.RecordConsent(ctx, tenant, branch, "principal-pg", ConsentInput{
		OperationID: "pg-consent-2", SubjectType: "student", SubjectID: studentID, Purpose: "media_publication",
		Scope: "media", PolicyVersion: "v2", Decision: ConsentWithdrawn, MediaIncluded: true,
	})
	if err != nil || withdrawn.ID == granted.ID {
		t.Fatalf("withdraw: %+v %v", withdrawn, err)
	}
	req, err := svc.CreateRequest(ctx, tenant, branch, "principal-pg", DSRInput{
		OperationID: "pg-dsr-1", Requester: "PG Guardian", SubjectType: "student", SubjectID: studentID,
		Kind: "access", Details: "Copy of records.",
	})
	if err != nil || req.DueAt != "2027-04-09" {
		t.Fatalf("dsr: %+v %v", req, err)
	}
	policy, err := svc.PublishPolicy(ctx, tenant, branch, "principal-pg", PolicyInput{
		OperationID: "pg-pol-1", PolicyKey: "acceptable-use", Title: "Acceptable use", Body: "Rules.", RequiresAck: true,
	})
	if err != nil {
		t.Fatalf("policy: %v", err)
	}
	ack, err := svc.AcknowledgePolicy(ctx, tenant, branch, "teacher-pg", policy.ID, AcknowledgeInput{OperationID: "pg-ack-1"})
	if err != nil || ack.Digest == "" {
		t.Fatalf("ack: %+v %v", ack, err)
	}
	template, err := svc.CreateLegalTemplate(ctx, tenant, branch, "principal-pg", LegalInput{
		OperationID: "pg-legal-1", Kind: "staff_consent", Title: "Staff consent", Body: "Draft.",
	})
	if err != nil {
		t.Fatalf("legal: %v", err)
	}

	// Reading the request desk persists the access log entry.
	view, err := svc.Overview(ctx, tenant, branch, "auditor-pg", fullRead())
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Consents) != 2 || len(view.EffectiveConsents) != 1 || view.EffectiveConsents[0].Effective {
		t.Fatalf("persisted consents: %+v", view)
	}
	if len(view.MediaDeletions) != 1 || view.MediaDeletions[0].Status != "queued" {
		t.Fatalf("persisted deletions: %+v", view.MediaDeletions)
	}
	if len(view.DSRequests) != 1 || len(view.Policies) != 1 || len(view.Acknowledgements) != 1 || len(view.LegalTemplates) != 1 {
		t.Fatalf("persisted sections: %+v", view)
	}
	if view.AccessCount != 1 {
		t.Fatalf("access count: %d", view.AccessCount)
	}
	again, err := svc.Overview(ctx, tenant, branch, "auditor-pg", fullRead())
	if err != nil || again.AccessCount != 2 || len(again.Consents) != 2 {
		t.Fatalf("second overview: %+v %v", again, err)
	}

	// Optimistic version conflict is reported, not overwritten.
	stale, err := store.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatal(err)
	}
	state, err := store.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatal(err)
	}
	state.Audit = append(state.Audit, AuditEvent{ID: "a-1", Actor: "x", Action: "test", Detail: "conflict", At: now})
	if _, err := store.Save(ctx, tenant, branch, "x", state.Version, state); err != nil {
		t.Fatalf("first save: %v", err)
	}
	stale.Audit = append(stale.Audit, AuditEvent{ID: "a-2", Actor: "x", Action: "test", Detail: "stale", At: now})
	if _, err := store.Save(ctx, tenant, branch, "x", stale.Version, stale); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save: %v", err)
	}

	// Branch isolation: the other branch and another tenant see nothing.
	empty, err := store.Load(ctx, tenant, otherBranch)
	if err != nil || len(empty.Consents) != 0 || empty.Version != 0 {
		t.Fatalf("other branch load: %+v %v", empty, err)
	}
	if _, err := svc.RecordConsent(ctx, otherTenant, branch, "principal-pg", ConsentInput{
		OperationID: "pg-cross", SubjectType: "student", SubjectID: studentID, Purpose: "sms", PolicyVersion: "v1", Decision: ConsentGranted,
	}); err == nil {
		t.Fatal("cross-tenant write must fail RLS")
	}
	_ = template
}
