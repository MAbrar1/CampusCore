//go:build integration

package offlineplatform

import (
	"context"
	"database/sql"
	"testing"

	"campuscore/server/internal/testsupport"
)

func seedOfflineBranch(t *testing.T, db *sql.DB, tenant, branch, code string) {
	t.Helper()
	if _, err := db.Exec(`
		INSERT INTO school.branches (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Offline Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, code); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
}

func TestPostgresOfflineConfirmationsReplayRLSAndAppendOnly(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	operator := testsupport.SeedOperator(t, owner)
	tenant := testsupport.SeedTenant(t, owner, operator)
	branch := testsupport.UUID()
	otherBranch := testsupport.UUID()
	seedOfflineBranch(t, owner, tenant, branch, "o"+branch[:7])
	seedOfflineBranch(t, owner, tenant, otherBranch, "o"+otherBranch[:7])
	t.Cleanup(func() {
		_, _ = owner.Exec(`DELETE FROM school.offline_ocr_confirmations WHERE tenant_id = $1::uuid`, tenant)
		_, _ = owner.Exec(`DELETE FROM school.offline_self_test_reports WHERE tenant_id = $1::uuid`, tenant)
		_, _ = owner.Exec(`DELETE FROM platform.entitlement_snapshots WHERE tenant_id = $1::uuid`, tenant)
		_, _ = owner.Exec(`DELETE FROM school.tenant_audit_events WHERE tenant_id = $1::uuid`, tenant)
		_, _ = owner.Exec(`DELETE FROM school.branches WHERE tenant_id = $1::uuid`, tenant)
	})
	testsupport.Cleanup(t, owner, tenant)

	if _, err := owner.Exec(`
		INSERT INTO platform.entitlement_snapshots
		  (tenant_id, version, policy_hash, payload_json, key_id, signature)
		VALUES ($1::uuid, 1, $2, $3::jsonb, 'test-key', $4)`,
		tenant, []byte{1, 2, 3},
		`{"planCode":"standard","limits":{"students":300,"branches":2},"features":{"offline_platform":true},"permissions":["offline.read","offline.write"]}`,
		[]byte{4, 5, 6}); err != nil {
		t.Fatalf("seed entitlement: %v", err)
	}

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	svc := &Service{Store: store}
	ctx := context.Background()
	actor := testsupport.UUID()

	ocr := OCRConfirmInput{
		OperationID: "pg-ocr-1", BranchID: branch, DocumentKind: DocumentRegister,
		Fields: []OCRField{
			{Key: "name", Value: "Test Learner", Confidence: 92, Confirmed: true},
			{Key: "admission_no", Value: "ADM-1", Confidence: 81, Confirmed: true},
		},
	}
	row, created, err := svc.ConfirmOCR(ctx, tenant, actor, ocr)
	if err != nil || !created || row.ID == "" {
		t.Fatalf("confirm: %+v created=%v err=%v", row, created, err)
	}
	replay, created, err := svc.ConfirmOCR(ctx, tenant, actor, ocr)
	if err != nil || created || replay.ID != row.ID {
		t.Fatalf("replay: %+v created=%v err=%v", replay, created, err)
	}
	changed := ocr
	changed.Fields = []OCRField{{Key: "name", Value: "Changed", Confidence: 90, Confirmed: true}}
	if _, _, err := svc.ConfirmOCR(ctx, tenant, actor, changed); err != ErrOperationConflict {
		t.Fatalf("conflict: %v", err)
	}

	rows, err := svc.ListOCRConfirmations(ctx, tenant, branch)
	if err != nil || len(rows) != 1 || rows[0].ID != row.ID || rows[0].Fields[0].Value != "Test Learner" {
		t.Fatalf("list: %+v err=%v", rows, err)
	}
	if other, err := svc.ListOCRConfirmations(ctx, tenant, otherBranch); err != nil || len(other) != 0 {
		t.Fatalf("other branch rows: %+v err=%v", other, err)
	}

	report, created, err := svc.SubmitSelfTest(ctx, tenant, actor, validSelfTestInputWithBranch(branch))
	if err != nil || !created || !report.Healthy {
		t.Fatalf("self-test: %+v created=%v err=%v", report, created, err)
	}
	latest, err := svc.LatestSelfTest(ctx, tenant, branch)
	if err != nil || latest == nil || latest.ID != report.ID || latest.Summary[ProbePass] != len(RequiredProbes) {
		t.Fatalf("latest: %+v err=%v", latest, err)
	}
	if other, err := svc.LatestSelfTest(ctx, tenant, otherBranch); err != nil || other != nil {
		t.Fatalf("other branch latest: %+v err=%v", other, err)
	}

	var audit int
	if err := owner.QueryRow(`
		SELECT count(*) FROM school.tenant_audit_events
		WHERE tenant_id = $1::uuid AND action IN ('offline.ocr.confirmed','offline.self_test.recorded')`,
		tenant).Scan(&audit); err != nil || audit != 2 {
		t.Fatalf("audit rows = %d err=%v", audit, err)
	}
	if _, err := owner.Exec(`UPDATE school.offline_ocr_confirmations SET operation_id = 'changed' WHERE id = $1::uuid`, row.ID); err == nil {
		t.Fatal("append-only guard accepted an update")
	}
}

func validSelfTestInputWithBranch(branch string) SelfTestInput {
	checks := make([]ProbeCheck, 0, len(RequiredProbes))
	for _, name := range RequiredProbes {
		checks = append(checks, ProbeCheck{Name: name, Status: ProbePass, Detail: "probe answered", Observed: true})
	}
	return SelfTestInput{OperationID: "pg-self-1", BranchID: branch, DeviceID: "device-1", Checks: checks}
}
