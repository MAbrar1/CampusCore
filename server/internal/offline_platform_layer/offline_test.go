package offlineplatform

import (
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
	testTenant      = "11111111-1111-4111-8111-111111111111"
	testBranch      = "22222222-2222-4222-8222-222222222222"
	testOtherBranch = "33333333-3333-4333-8333-333333333333"
	testActor       = "44444444-4444-4444-8444-444444444444"
	testTeacher     = "55555555-5555-4555-8555-555555555555"
	testAuditor     = "66666666-6666-4666-8666-666666666666"
)

func newTestService() (*Service, *MemoryStore) {
	store := NewMemoryStore()
	store.Branches[testTenant] = map[string]bool{testBranch: true, testOtherBranch: true}
	store.Entitlements[testTenant] = Entitlement{
		Present:         true,
		PlanCode:        "standard",
		PlanPermissions: []string{ActionRead, ActionWrite},
		Features:        map[string]bool{FeatureOfflinePlatform: true},
	}
	now := time.Date(2027, 6, 1, 9, 0, 0, 0, time.UTC)
	store.Now = func() time.Time { return now }
	return &Service{Store: store, Now: func() time.Time { return now }}, store
}

func validOCRInput() OCRConfirmInput {
	return OCRConfirmInput{
		OperationID:  "ocr-op-1",
		BranchID:     testBranch,
		DocumentKind: DocumentRegister,
		Fields: []OCRField{
			{Key: "name", Value: "محمد احمد", Confidence: 91, Confirmed: true},
			{Key: "admission_no", Value: "2027-001", Confidence: 84, Confirmed: true},
		},
	}
}

func allPassChecks() []ProbeCheck {
	checks := make([]ProbeCheck, 0, len(RequiredProbes))
	for _, name := range RequiredProbes {
		checks = append(checks, ProbeCheck{
			Name: name, Status: ProbePass, Detail: "probe answered", Observed: true,
		})
	}
	return checks
}

func validSelfTestInput() SelfTestInput {
	return SelfTestInput{
		OperationID: "self-op-1",
		BranchID:    testBranch,
		DeviceID:    "device-1",
		Checks:      allPassChecks(),
	}
}

func TestTierRegistryHasOneValidTierPerFeature(t *testing.T) {
	registry := (&Service{}).TierRegistry()
	if registry.Total != len(CatalogueTiers) || registry.Total == 0 {
		t.Fatalf("registry total = %d, generated rows = %d", registry.Total, len(CatalogueTiers))
	}
	if registry.Counts["T1"]+registry.Counts["T2"]+registry.Counts["T3"] != registry.Total {
		t.Fatalf("tier counts do not add up: %+v", registry.Counts)
	}
	seen := map[string]bool{}
	for _, entry := range registry.Features {
		if entry.ID == "" || entry.Name == "" || entry.Module == "" {
			t.Fatalf("incomplete registry entry: %+v", entry)
		}
		if seen[entry.ID] {
			t.Fatalf("duplicate feature id %s", entry.ID)
		}
		seen[entry.ID] = true
		if entry.Tier != "T1" && entry.Tier != "T2" && entry.Tier != "T3" {
			t.Fatalf("invalid tier for %s: %q", entry.ID, entry.Tier)
		}
	}
	for _, id := range []string{"OF-03", "OF-08", "OF-15"} {
		tier, ok := TierFor(id)
		if !ok || tier != "T1" {
			t.Fatalf("%s tier = %q ok=%v, want T1", id, tier, ok)
		}
	}
	if _, ok := TierFor("OF-999"); ok {
		t.Fatal("unknown feature must have no tier")
	}
}

func TestOCRConfirmRequiresHumanConfirmationReplayConflictAndAudit(t *testing.T) {
	svc, store := newTestService()
	ctx := context.Background()
	input := validOCRInput()
	row, created, err := svc.ConfirmOCR(ctx, testTenant, testActor, input)
	if err != nil || !created || row.ID == "" || row.DocumentKind != DocumentRegister {
		t.Fatalf("confirm: %+v created=%v err=%v", row, created, err)
	}
	if row.CreatedAt != "2027-06-01T09:00:00Z" || row.ActorID != testActor {
		t.Fatalf("stamp or actor wrong: %+v", row)
	}
	replay, created, err := svc.ConfirmOCR(ctx, testTenant, testActor, input)
	if err != nil || created || replay.ID != row.ID {
		t.Fatalf("replay: %+v created=%v err=%v", replay, created, err)
	}
	changed := input
	changed.Fields = []OCRField{{Key: "name", Value: "Different", Confidence: 90, Confirmed: true}}
	if _, _, err := svc.ConfirmOCR(ctx, testTenant, testActor, changed); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("operation conflict: %v", err)
	}
	unconfirmed := validOCRInput()
	unconfirmed.OperationID = "ocr-unconfirmed"
	unconfirmed.Fields[0].Confirmed = false
	if _, _, err := svc.ConfirmOCR(ctx, testTenant, testActor, unconfirmed); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unconfirmed field: %v", err)
	}
	badCNIC := OCRConfirmInput{
		OperationID: "ocr-bad-cnic", BranchID: testBranch, DocumentKind: DocumentCNIC,
		Fields: []OCRField{{Key: "cnic", Value: "12345", Confidence: 80, Confirmed: true}},
	}
	if _, _, err := svc.ConfirmOCR(ctx, testTenant, testActor, badCNIC); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad cnic: %v", err)
	}
	unknownBranch := validOCRInput()
	unknownBranch.OperationID = "ocr-branch"
	unknownBranch.BranchID = "77777777-7777-4777-8777-777777777777"
	if _, _, err := svc.ConfirmOCR(ctx, testTenant, testActor, unknownBranch); !errors.Is(err, ErrUnknownBranch) {
		t.Fatalf("unknown branch: %v", err)
	}

	store.Entitlements[testTenant] = Entitlement{}
	if _, _, err := svc.ConfirmOCR(ctx, testTenant, testActor, OCRConfirmInput{
		OperationID: "ocr-no-ent", BranchID: testBranch, DocumentKind: DocumentRegister,
		Fields: []OCRField{{Key: "name", Value: "A", Confidence: 80, Confirmed: true}},
	}); !errors.Is(err, ErrEntitlementMissing) {
		t.Fatalf("missing entitlement: %v", err)
	}
	store.Entitlements[testTenant] = Entitlement{
		Present: true, PlanPermissions: []string{ActionWrite}, Features: map[string]bool{},
	}
	if _, _, err := svc.ConfirmOCR(ctx, testTenant, testActor, OCRConfirmInput{
		OperationID: "ocr-disabled", BranchID: testBranch, DocumentKind: DocumentRegister,
		Fields: []OCRField{{Key: "name", Value: "A", Confidence: 80, Confirmed: true}},
	}); !errors.Is(err, ErrFeatureDisabled) {
		t.Fatalf("feature disabled: %v", err)
	}
	store.Entitlements[testTenant] = Entitlement{
		Present: true, PlanPermissions: []string{ActionRead}, Features: map[string]bool{FeatureOfflinePlatform: true},
	}
	if _, _, err := svc.ConfirmOCR(ctx, testTenant, testActor, OCRConfirmInput{
		OperationID: "ocr-plan-denied", BranchID: testBranch, DocumentKind: DocumentRegister,
		Fields: []OCRField{{Key: "name", Value: "A", Confidence: 80, Confirmed: true}},
	}); !errors.Is(err, ErrEntitlementDenied) {
		t.Fatalf("plan denied: %v", err)
	}

	rows, err := svc.ListOCRConfirmations(ctx, testTenant, testBranch)
	if err != nil || len(rows) != 1 || rows[0].ID != row.ID {
		t.Fatalf("list: %+v err=%v", rows, err)
	}
	if other, err := svc.ListOCRConfirmations(ctx, testTenant, testOtherBranch); err != nil || len(other) != 0 {
		t.Fatalf("other branch saw rows: %+v err=%v", other, err)
	}
	found := false
	for _, event := range store.Audit {
		if event.Action == "offline.ocr.confirmed" && event.TargetID == row.ID &&
			event.ActorID == testActor && event.BranchID == testBranch {
			found = true
		}
	}
	if !found {
		t.Fatalf("audit event missing: %+v", store.Audit)
	}
}

func TestSelfTestRequiresAllProbesAndComputesHealthy(t *testing.T) {
	svc, store := newTestService()
	ctx := context.Background()
	input := validSelfTestInput()
	report, created, err := svc.SubmitSelfTest(ctx, testTenant, testActor, input)
	if err != nil || !created || !report.Healthy || report.Summary[ProbePass] != len(RequiredProbes) {
		t.Fatalf("self-test: %+v created=%v err=%v", report, created, err)
	}
	if report.ID == "" || report.CreatedAt == "" {
		t.Fatalf("missing report metadata: %+v", report)
	}
	replay, created, err := svc.SubmitSelfTest(ctx, testTenant, testActor, input)
	if err != nil || created || replay.ID != report.ID {
		t.Fatalf("replay: %+v created=%v err=%v", replay, created, err)
	}

	missing := input
	missing.OperationID = "self-missing"
	missing.Checks = allPassChecks()[:7]
	if _, _, err := svc.SubmitSelfTest(ctx, testTenant, testActor, missing); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing probe: %v", err)
	}
	unobserved := input
	unobserved.OperationID = "self-unobserved"
	unobserved.Checks = allPassChecks()
	unobserved.Checks[0].Observed = false
	if _, _, err := svc.SubmitSelfTest(ctx, testTenant, testActor, unobserved); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unobserved probe: %v", err)
	}
	noRemediation := input
	noRemediation.OperationID = "self-warn"
	noRemediation.Checks = allPassChecks()
	noRemediation.Checks[1].Status = ProbeWarn
	if _, _, err := svc.SubmitSelfTest(ctx, testTenant, testActor, noRemediation); !errors.Is(err, ErrInvalid) {
		t.Fatalf("warn without remediation: %v", err)
	}
	warned := noRemediation
	warned.OperationID = "self-warn-ok"
	warned.Checks[1].Remediation = "Refresh the device lease."
	warnReport, _, err := svc.SubmitSelfTest(ctx, testTenant, testActor, warned)
	if err != nil || warnReport.Healthy || warnReport.Summary[ProbeWarn] != 1 {
		t.Fatalf("warn report: %+v err=%v", warnReport, err)
	}

	latest, err := svc.LatestSelfTest(ctx, testTenant, testBranch)
	if err != nil || latest == nil || latest.ID != warnReport.ID {
		t.Fatalf("latest: %+v err=%v", latest, err)
	}
	if other, err := svc.LatestSelfTest(ctx, testTenant, testOtherBranch); err != nil || other != nil {
		t.Fatalf("other branch latest: %+v err=%v", other, err)
	}
	if len(store.Audit) != 2 {
		t.Fatalf("audit rows: %+v", store.Audit)
	}
}

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func offlineHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func call(t *testing.T, handler http.Handler, method, path, body string) (int, map[string]any) {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = strings.NewReader(body)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	out := map[string]any{}
	if rec.Body.Len() > 0 {
		dec := jsonDecoder(rec.Body)
		_ = dec.Decode(&out)
	}
	return rec.Code, out
}

func TestHTTPRoutesPermissionsBranchScopeAndEntitlement(t *testing.T) {
	svc, store := newTestService()
	_ = svc
	writer := offlineHandler(t, &httpx.Principal{
		Subject: testActor, TenantID: testTenant,
		Branches: []string{testBranch}, Permissions: []string{ActionRead, ActionWrite},
	}, store)
	teacher := offlineHandler(t, &httpx.Principal{
		Subject: testTeacher, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: []string{"students.read"},
	}, store)
	auditor := offlineHandler(t, &httpx.Principal{
		Subject: testAuditor, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: []string{ActionRead},
	}, store)
	platform := offlineHandler(t, &httpx.Principal{
		Subject: testActor, Platform: true, Permissions: []string{"*"},
	}, store)
	anonymous := offlineHandler(t, nil, store)

	if code, _ := call(t, writer, http.MethodGet, "/v1/offline/tiers", ""); code != http.StatusOK {
		t.Fatalf("tiers status %d", code)
	}
	if code, _ := call(t, teacher, http.MethodGet, "/v1/offline/tiers", ""); code != http.StatusForbidden {
		t.Fatalf("teacher tiers status %d", code)
	}
	if code, _ := call(t, anonymous, http.MethodGet, "/v1/offline/tiers", ""); code != http.StatusUnauthorized {
		t.Fatalf("anonymous status %d", code)
	}
	if code, _ := call(t, platform, http.MethodGet, "/v1/offline/tiers", ""); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}

	ocrBody := `{"operationId":"http-ocr-1","branchId":"` + testBranch + `","documentKind":"cnic","fields":[{"key":"cnic","value":"35202-1234567-1","confidence":88,"confirmed":true}]}`
	if code, _ := call(t, auditor, http.MethodPost, "/v1/offline/ocr-confirmations", ocrBody); code != http.StatusForbidden {
		t.Fatalf("auditor OCR write status %d", code)
	}
	if code, body := call(t, writer, http.MethodPost, "/v1/offline/ocr-confirmations", ocrBody); code != http.StatusCreated {
		t.Fatalf("OCR create %d %+v", code, body)
	}
	if code, _ := call(t, writer, http.MethodPost, "/v1/offline/ocr-confirmations", ocrBody); code != http.StatusOK {
		t.Fatalf("OCR replay status %d", code)
	}
	otherBranchBody := strings.Replace(ocrBody, testBranch, testOtherBranch, 1)
	if code, _ := call(t, writer, http.MethodPost, "/v1/offline/ocr-confirmations", otherBranchBody); code != http.StatusForbidden {
		t.Fatalf("wrong branch status %d", code)
	}
	unconfirmedBody := strings.Replace(ocrBody, `"confirmed":true`, `"confirmed":false`, 1)
	if code, _ := call(t, writer, http.MethodPost, "/v1/offline/ocr-confirmations", unconfirmedBody); code != http.StatusBadRequest {
		t.Fatalf("unconfirmed HTTP status %d", code)
	}
	if code, body := call(t, auditor, http.MethodGet, "/v1/offline/ocr-confirmations?branchId="+testBranch, ""); code != http.StatusOK {
		t.Fatalf("auditor OCR list %d %+v", code, body)
	} else if rows, _ := body["rows"].([]any); len(rows) != 1 {
		t.Fatalf("OCR rows: %+v", body)
	}

	selfBody := `{"operationId":"http-self-1","branchId":"` + testBranch + `","deviceId":"device-1","checks":[{"name":"local_database","status":"pass","detail":"ok","observed":true}]}`
	if code, _ := call(t, writer, http.MethodPost, "/v1/offline/self-tests", selfBody); code != http.StatusBadRequest {
		t.Fatalf("incomplete self-test status %d", code)
	}
	fullChecks := `[`
	for i, name := range RequiredProbes {
		if i > 0 {
			fullChecks += ","
		}
		fullChecks += `{"name":"` + name + `","status":"pass","detail":"ok","observed":true}`
	}
	fullChecks += `]`
	fullBody := `{"operationId":"http-self-2","branchId":"` + testBranch + `","deviceId":"device-1","checks":` + fullChecks + `}`
	if code, body := call(t, writer, http.MethodPost, "/v1/offline/self-tests", fullBody); code != http.StatusCreated || body["healthy"] != true {
		t.Fatalf("self-test create %d %+v", code, body)
	}
	if code, body := call(t, auditor, http.MethodGet, "/v1/offline/self-tests/latest?branchId="+testBranch, ""); code != http.StatusOK {
		t.Fatalf("latest self-test %d %+v", code, body)
	} else if report, _ := body["report"].(map[string]any); report["healthy"] != true {
		t.Fatalf("latest report: %+v", body)
	}
	if code, _ := call(t, auditor, http.MethodPost, "/v1/offline/self-tests", fullBody); code != http.StatusForbidden {
		t.Fatalf("auditor self-test write status %d", code)
	}

	store.Entitlements[testTenant] = Entitlement{Present: true, Features: map[string]bool{}, PlanPermissions: []string{"*"}}
	if code, body := call(t, writer, http.MethodGet, "/v1/offline/ocr-confirmations?branchId="+testBranch, ""); code != http.StatusForbidden || body["code"] != "feature_disabled" {
		t.Fatalf("feature disabled HTTP %d %+v", code, body)
	}
}

func jsonDecoder(r io.Reader) *json.Decoder { return json.NewDecoder(r) }
