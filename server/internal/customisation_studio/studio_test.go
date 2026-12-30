package customisationstudio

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
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func newService() (*MemoryStore, *Service, *time.Time) {
	store := NewMemoryStore()
	now := time.Date(2027, 6, 1, 9, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	return store, svc, &now
}

func handlerFor(p *httpx.Principal, svc *Service) http.Handler {
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
}

func call(t *testing.T, h http.Handler, method, path string, payload any) (int, map[string]any) {
	t.Helper()
	var reader io.Reader
	if payload != nil {
		raw, err := json.Marshal(payload)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	out := map[string]any{}
	if rec.Body.Len() > 0 && strings.Contains(rec.Header().Get("Content-Type"), "json") {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func isRule(err error, code string) bool {
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func TestSetupStepsDependenciesSkipReopenAndMeter(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()

	meter, err := svc.Meter(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("empty meter: %v", err)
	}
	if meter.Total != 9 || meter.Total != len(StepKinds) || meter.Resolved != 0 || meter.ReadinessPercent != 0 ||
		meter.Complete || meter.Started || meter.NextStep != StepCampus || len(meter.Steps) != 9 || meter.AuditCount != 0 {
		t.Fatalf("empty meter = %+v", meter)
	}
	for i, view := range meter.Steps {
		if view.Kind != StepKinds[i] || view.Status != StatusTodo {
			t.Fatalf("step %d = %+v", i, view)
		}
	}
	if len(meter.Steps[1].DependsOn) != 1 || meter.Steps[1].DependsOn[0] != StepCampus {
		t.Fatalf("classes dependsOn = %v", meter.Steps[1].DependsOn)
	}
	if len(meter.Steps[0].Unlocks) == 0 || meter.Steps[0].Unlocks[0] != StepClasses {
		t.Fatalf("campus unlocks = %v", meter.Steps[0].Unlocks)
	}
	if len(meter.Steps[7].DependsOn) != 2 || meter.Steps[7].DependsOn[0] != StepStudents || meter.Steps[7].DependsOn[1] != StepTeachers {
		t.Fatalf("attendance dependsOn = %v", meter.Steps[7].DependsOn)
	}

	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "classes-early", Step: StepClasses, Status: StatusDone, Note: "Class 1-A",
	}); !isRule(err, "dependency_incomplete") || !strings.Contains(err.Error(), "Finish campus first") {
		t.Fatalf("early classes error = %v", err)
	}
	if view, _ := svc.Meter(ctx, testTenant, testBranch); view.Started || view.AuditCount != 0 {
		t.Fatalf("failed dependency changed meter = %+v", view)
	}

	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "skip-campus", Step: StepCampus, Status: StatusSkipped, Note: "Use the old campus sheet",
	}); err != nil {
		t.Fatalf("skip campus: %v", err)
	}
	classes, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "classes-done", Step: StepClasses, Status: StatusDone, Note: "Nursery to Grade 10",
	})
	if err != nil || classes.Status != StatusDone || classes.Note != "Nursery to Grade 10" || classes.UpdatedBy != "admin-1" || classes.UpdatedAt != "2027-06-01T09:00:00Z" {
		t.Fatalf("classes = %+v err=%v", classes, err)
	}
	meter, err = svc.Meter(ctx, testTenant, testBranch)
	if err != nil || meter.Resolved != 2 || meter.ReadinessPercent != 22 || meter.NextStep != StepSubjects || !meter.Started || meter.AuditCount != 2 || meter.Complete {
		t.Fatalf("after two steps meter = %+v err=%v", meter, err)
	}

	reopened, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "reopen-campus", Step: StepCampus, Status: StatusTodo, Note: "ignored note",
	})
	if err != nil || reopened.Status != StatusTodo || reopened.Note != "" || reopened.UpdatedBy != "" || reopened.UpdatedAt != "" {
		t.Fatalf("reopened = %+v err=%v", reopened, err)
	}
	meter, err = svc.Meter(ctx, testTenant, testBranch)
	if err != nil || meter.Resolved != 1 || meter.ReadinessPercent != 11 || meter.NextStep != StepCampus || meter.AuditCount != 3 {
		t.Fatalf("after reopen meter = %+v err=%v", meter, err)
	}

	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "campus-done", Step: StepCampus, Status: StatusDone, Note: "Main campus",
	}); err != nil {
		t.Fatalf("campus done: %v", err)
	}
	for _, step := range StepKinds {
		if step == StepCampus || step == StepClasses {
			continue
		}
		if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
			OperationID: "skip-" + step, Step: step, Status: StatusSkipped,
		}); err != nil {
			t.Fatalf("skip %s: %v", step, err)
		}
	}
	meter, err = svc.Meter(ctx, testTenant, testBranch)
	if err != nil || !meter.Complete || meter.Resolved != 9 || meter.ReadinessPercent != 100 || meter.NextStep != "" || meter.AuditCount != 11 {
		t.Fatalf("complete meter = %+v err=%v", meter, err)
	}
	*clock = clock.Add(time.Hour)
}

func TestSetupStepIdempotencyConflictAndValidation(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	in := StepInput{OperationID: "op-1", BranchID: testBranch, Step: StepCampus, Status: StatusDone, Note: "Saved"}

	first, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", in)
	if err != nil {
		t.Fatalf("save: %v", err)
	}
	replayed, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", in)
	if err != nil || replayed != first {
		t.Fatalf("replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "op-1", BranchID: testBranch, Step: StepCampus, Status: StatusDone, Note: "Changed",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("changed payload error = %v, want ErrOpConflict", err)
	}
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-2", in); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("changed actor error = %v, want ErrOpConflict", err)
	}
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "op-2", BranchID: testBranch, Step: "lunch", Status: StatusDone,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad step error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "op-3", BranchID: testBranch, Step: StepCampus, Status: "half",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad status error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "op-4", BranchID: testBranch, Step: StepCampus, Status: StatusDone, Note: strings.Repeat("n", 501),
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("long note error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, " ", in); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty actor error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: " ", BranchID: testBranch, Step: StepCampus, Status: StatusDone,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty op error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveStep(ctx, "not-a-uuid", testBranch, "admin-1", in); !errors.Is(err, ErrScope) {
		t.Fatalf("bad tenant scope error = %v, want ErrScope", err)
	}
	if _, err := (&Service{}).Meter(ctx, testTenant, testBranch); !errors.Is(err, ErrStore) {
		t.Fatalf("nil store meter error = %v, want ErrStore", err)
	}
}

func testConfigInput(op string) ConfigInput {
	return ConfigInput{
		OperationID: op, BranchID: testBranch,
		Numbering: []NumberingInput{
			{Kind: NumberingAdmission, Pattern: "ADM-{year}-{seq}", NextNumber: 7},
			{Kind: NumberingReceipt, Pattern: "RCP-{seq}/{year}", NextNumber: 42},
			{Kind: NumberingVoucher, Pattern: "VCH-{seq}", NextNumber: 3},
		},
		LateFee: LateFeeRule{Enabled: true, GraceDays: 5, AmountMinor: 25000, Frequency: LateFeeMonthly},
		ReceiptHeader: ReceiptHeader{
			NameLatin: "Al Noor School", NameUrdu: "النور اسکول",
			Address: "Main Road, Lahore", Footer: "Thank you",
		},
	}
}

func TestSetupConfigDefaultsValidationReplayAndMeter(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()

	meter, err := svc.Meter(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("empty meter: %v", err)
	}
	if len(meter.Numbering) != 3 || meter.Numbering[0].Example != "ADM-2027-0001" ||
		meter.Numbering[1].Example != "RCP-2027-0001" || meter.Numbering[2].Example != "VCH-2027-0001" {
		t.Fatalf("default numbering = %+v", meter.Numbering)
	}
	if meter.LateFee.Enabled || meter.LateFee.Frequency != LateFeeOneTime || meter.LateFee.AmountMinor != 0 {
		t.Fatalf("default late fee = %+v", meter.LateFee)
	}
	if meter.Started || meter.AuditCount != 0 {
		t.Fatalf("default config changed meter = %+v", meter)
	}

	in := testConfigInput("cfg-1")
	saved, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", in)
	if err != nil {
		t.Fatalf("save config: %v", err)
	}
	if len(saved.Numbering) != 3 || saved.Numbering[0].Example != "ADM-2027-0007" ||
		!strings.HasPrefix(saved.Numbering[0].Example, "ADM-2027-") ||
		saved.Numbering[1].Example != "RCP-0042/2027" || saved.Numbering[2].Example != "VCH-0003" {
		t.Fatalf("saved numbering = %+v", saved.Numbering)
	}
	if saved.LateFee.AmountMinor != 25000 || saved.LateFee.GraceDays != 5 ||
		saved.LateFee.Frequency != LateFeeMonthly || !saved.LateFee.Enabled {
		t.Fatalf("saved late fee = %+v", saved.LateFee)
	}
	if saved.ReceiptHeader.NameUrdu != "النور اسکول" || saved.ReceiptHeader.Footer != "Thank you" {
		t.Fatalf("saved header = %+v", saved.ReceiptHeader)
	}

	replayed, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", in)
	if err != nil || replayed.Numbering[0] != saved.Numbering[0] || replayed.LateFee != saved.LateFee {
		t.Fatalf("replay = %+v err=%v", replayed, err)
	}
	changed := in
	changed.LateFee.AmountMinor = 50000
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", changed); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("changed config replay error = %v, want ErrOpConflict", err)
	}
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-2", in); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("changed actor error = %v, want ErrOpConflict", err)
	}

	meter, err = svc.Meter(ctx, testTenant, testBranch)
	if err != nil || !meter.Started || meter.AuditCount != 1 || meter.Numbering[0].Example != saved.Numbering[0].Example ||
		meter.LateFee != saved.LateFee || meter.ReceiptHeader != saved.ReceiptHeader {
		t.Fatalf("meter after config = %+v err=%v", meter, err)
	}
	other, err := svc.Meter(ctx, testTenant, otherBranch)
	if err != nil || other.Started || other.AuditCount != 0 || other.Numbering[0].Example != "ADM-2027-0001" || other.ReceiptHeader.NameLatin != "" {
		t.Fatalf("other branch meter = %+v err=%v", other, err)
	}

	invalid := []struct {
		name string
		edit func(*ConfigInput)
	}{
		{"missing seq", func(c *ConfigInput) { c.Numbering[0].Pattern = "ADM-{year}" }},
		{"two seq", func(c *ConfigInput) { c.Numbering[0].Pattern = "ADM-{seq}-{seq}" }},
		{"two year", func(c *ConfigInput) { c.Numbering[0].Pattern = "{year}-{year}-{seq}" }},
		{"unknown token", func(c *ConfigInput) { c.Numbering[0].Pattern = "ADM-{term}-{seq}" }},
		{"long pattern", func(c *ConfigInput) { c.Numbering[0].Pattern = strings.Repeat("a", 90) + "{seq}" }},
		{"wrong kind", func(c *ConfigInput) { c.Numbering[0].Kind = "lunch" }},
		{"duplicate kind", func(c *ConfigInput) { c.Numbering[1].Kind = NumberingAdmission }},
		{"missing kind", func(c *ConfigInput) { c.Numbering = c.Numbering[:2] }},
		{"zero next", func(c *ConfigInput) { c.Numbering[0].NextNumber = 0 }},
		{"grace negative", func(c *ConfigInput) { c.LateFee.GraceDays = -1 }},
		{"grace too high", func(c *ConfigInput) { c.LateFee.GraceDays = 61 }},
		{"negative amount", func(c *ConfigInput) { c.LateFee.AmountMinor = -1 }},
		{"entitled zero fee", func(c *ConfigInput) { c.LateFee.AmountMinor = 0 }},
		{"bad frequency", func(c *ConfigInput) { c.LateFee.Frequency = "daily" }},
		{"long urdu name", func(c *ConfigInput) { c.ReceiptHeader.NameUrdu = strings.Repeat("س", 201) }},
		{"long footer", func(c *ConfigInput) { c.ReceiptHeader.Footer = strings.Repeat("f", 301) }},
	}
	for _, tc := range invalid {
		candidate := testConfigInput("cfg-bad-" + tc.name)
		tc.edit(&candidate)
		if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", candidate); !errors.Is(err, ErrInvalid) {
			t.Fatalf("%s error = %v, want ErrInvalid", tc.name, err)
		}
	}
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, " ", testConfigInput("cfg-actor")); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty actor error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", testConfigInput(" ")); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty op error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveConfig(ctx, "not-a-uuid", testBranch, "admin-1", testConfigInput("cfg-scope")); !errors.Is(err, ErrScope) {
		t.Fatalf("bad scope error = %v, want ErrScope", err)
	}
}

func TestSetupHTTPConfigPermissionsBranchScopeAndJSON(t *testing.T) {
	_, svc, _ := newService()
	admin := principal(testTenant, "admin-1", []string{testBranch}, ActionRead, ActionWrite)
	readOnly := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	otherBranchAdmin := principal(testTenant, "admin-2", []string{otherBranch}, ActionRead, ActionWrite)
	body := map[string]any{
		"operationId": "http-config-1", "branchId": testBranch,
		"numbering": []map[string]any{
			{"kind": "admission", "pattern": "ADM-{year}-{seq}", "nextNumber": 5},
			{"kind": "receipt", "pattern": "RCP-{year}-{seq}", "nextNumber": 9},
			{"kind": "voucher", "pattern": "VCH-{year}-{seq}", "nextNumber": 2},
		},
		"lateFee":       map[string]any{"enabled": true, "graceDays": 3, "amountMinor": 10000, "frequency": "weekly"},
		"receiptHeader": map[string]any{"nameLatin": "Al Noor School", "nameUrdu": "النور اسکول", "address": "Main Road", "footer": "Thank you"},
	}
	code, saved := call(t, handlerFor(admin, svc), http.MethodPost, "/v1/setup/readiness/config", body)
	if code != http.StatusOK || len(saved["numbering"].([]any)) != 3 ||
		saved["numbering"].([]any)[0].(map[string]any)["example"] != "ADM-2027-0005" {
		t.Fatalf("POST config status %d: %v", code, saved)
	}
	code, meter := call(t, handlerFor(admin, svc), http.MethodGet, "/v1/setup/readiness?branchId="+testBranch, nil)
	if code != http.StatusOK || meter["lateFee"].(map[string]any)["frequency"] != "weekly" ||
		meter["receiptHeader"].(map[string]any)["nameUrdu"] != "النور اسکول" {
		t.Fatalf("GET meter config status %d: %v", code, meter)
	}
	code, denied := call(t, handlerFor(readOnly, svc), http.MethodPost, "/v1/setup/readiness/config", body)
	if code != http.StatusForbidden {
		t.Fatalf("read-only POST config status %d: %v", code, denied)
	}
	code, denied = call(t, handlerFor(otherBranchAdmin, svc), http.MethodPost, "/v1/setup/readiness/config", body)
	if code != http.StatusForbidden || denied["code"] != "branch_scope" {
		t.Fatalf("other branch POST config status %d: %v", code, denied)
	}
	badBody := map[string]any{
		"operationId": "http-config-bad", "branchId": testBranch,
		"numbering": []map[string]any{
			{"kind": "admission", "pattern": "ADM", "nextNumber": 5},
			{"kind": "receipt", "pattern": "RCP-{seq}", "nextNumber": 9},
			{"kind": "voucher", "pattern": "VCH-{seq}", "nextNumber": 2},
		},
		"lateFee":       map[string]any{"enabled": false, "graceDays": 0, "amountMinor": 0, "frequency": "one_time"},
		"receiptHeader": map[string]any{"nameLatin": "", "nameUrdu": "", "address": "", "footer": ""},
	}
	code, bad := call(t, handlerFor(admin, svc), http.MethodPost, "/v1/setup/readiness/config", badBody)
	if code != http.StatusBadRequest || bad["code"] != "invalid_request" || !strings.Contains(bad["detail"].(string), "{seq}") {
		t.Fatalf("invalid config status %d: %v", code, bad)
	}
	badBody["extra"] = true
	code, bad = call(t, handlerFor(admin, svc), http.MethodPost, "/v1/setup/readiness/config", badBody)
	if code != http.StatusBadRequest || bad["code"] != "invalid_request" {
		t.Fatalf("unknown config field status %d: %v", code, bad)
	}
	code, bad = call(t, handlerFor(admin, svc), http.MethodPost, "/v1/setup/readiness/config", map[string]any{
		"operationId": "http-config-branch", "branchId": "not-a-uuid",
	})
	if code != http.StatusBadRequest || bad["code"] != "invalid_branch" {
		t.Fatalf("bad config branch status %d: %v", code, bad)
	}
}

func TestSetupHTTPPermissionsBranchScopeAndJSON(t *testing.T) {
	_, svc, _ := newService()
	admin := principal(testTenant, "admin-1", []string{testBranch}, ActionRead, ActionWrite)
	readOnly := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	otherBranchAdmin := principal(testTenant, "admin-2", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "operator", Platform: true, Permissions: []string{"*"}}

	code, body := call(t, handlerFor(admin, svc), http.MethodGet, "/v1/setup/readiness?branchId="+testBranch, nil)
	if code != http.StatusOK || body["total"].(float64) != 9 || body["readinessPercent"].(float64) != 0 || body["nextStep"] != StepCampus {
		t.Fatalf("GET meter status %d: %v", code, body)
	}
	stepBody := map[string]any{
		"operationId": "http-pe", "branchId": testBranch, "step": StepCampus, "status": StatusDone, "note": "Saved",
	}
	code, saved := call(t, handlerFor(admin, svc), http.MethodPost, "/v1/setup/readiness/steps", stepBody)
	if code != http.StatusOK || saved["kind"] != StepCampus || saved["status"] != StatusDone || saved["updatedBy"] != "admin-1" {
		t.Fatalf("POST step status %d: %v", code, saved)
	}
	code, meter := call(t, handlerFor(readOnly, svc), http.MethodGet, "/v1/setup/readiness?branchId="+testBranch, nil)
	if code != http.StatusOK || meter["readinessPercent"].(float64) != 11 || meter["nextStep"] != StepClasses {
		t.Fatalf("read-only GET status %d: %v", code, meter)
	}
	code, denied := call(t, handlerFor(readOnly, svc), http.MethodPost, "/v1/setup/readiness/steps", map[string]any{
		"operationId": "http-ro", "branchId": testBranch, "step": StepClasses, "status": StatusDone,
	})
	if code != http.StatusForbidden {
		t.Fatalf("read-only POST status %d: %v", code, denied)
	}
	code, denied = call(t, handlerFor(otherBranchAdmin, svc), http.MethodGet, "/v1/setup/readiness?branchId="+testBranch, nil)
	if code != http.StatusForbidden || denied["code"] != "branch_scope" {
		t.Fatalf("other branch GET status %d: %v", code, denied)
	}
	code, denied = call(t, handlerFor(platform, svc), http.MethodGet, "/v1/setup/readiness?branchId="+testBranch, nil)
	if code != http.StatusForbidden || denied["code"] != "tenant_scope" {
		t.Fatalf("platform GET status %d: %v", code, denied)
	}
	code, bad := call(t, handlerFor(admin, svc), http.MethodGet, "/v1/setup/readiness?branchId=not-a-uuid", nil)
	if code != http.StatusBadRequest || bad["code"] != "invalid_branch" {
		t.Fatalf("bad branch status %d: %v", code, bad)
	}
	code, bad = call(t, handlerFor(admin, svc), http.MethodPost, "/v1/setup/readiness/steps", map[string]any{
		"operationId": "http-unknown", "branchId": testBranch, "step": StepSubjects, "status": StatusDone, "extra": true,
	})
	if code != http.StatusBadRequest || bad["code"] != "invalid_request" {
		t.Fatalf("unknown field status %d: %v", code, bad)
	}
	code, bad = call(t, handlerFor(admin, svc), http.MethodPost, "/v1/setup/readiness/steps", map[string]any{
		"operationId": "http-dep", "branchId": testBranch, "step": StepSubjects, "status": StatusDone,
	})
	if code != http.StatusConflict || bad["code"] != "dependency_incomplete" || !strings.Contains(bad["detail"].(string), "Finish classes and sections first") {
		t.Fatalf("dependency error status %d: %v", code, bad)
	}
}

func TestNextDocumentNumberUsesSavedPatternAndAdvances(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", testConfigInput("cfg-numbering")); err != nil {
		t.Fatalf("save config: %v", err)
	}
	admission, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", NumberingAdmission)
	if err != nil || admission != "ADM-2027-0007" {
		t.Fatalf("admission number = %q err=%v", admission, err)
	}
	receipt, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", NumberingReceipt)
	if err != nil || receipt != "RCP-0042/2027" {
		t.Fatalf("receipt number = %q err=%v", receipt, err)
	}
	voucher, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", NumberingVoucher)
	if err != nil || voucher != "VCH-0003" {
		t.Fatalf("voucher number = %q err=%v", voucher, err)
	}
	nextAdmission, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", NumberingAdmission)
	if err != nil || nextAdmission != "ADM-2027-0008" {
		t.Fatalf("second admission number = %q err=%v", nextAdmission, err)
	}
	meter, err := svc.Meter(ctx, testTenant, testBranch)
	if err != nil || meter.Numbering[0].NextNumber != 9 || meter.Numbering[0].Example != "ADM-2027-0009" ||
		meter.Numbering[1].NextNumber != 43 || meter.Numbering[2].NextNumber != 4 || meter.AuditCount != 5 {
		t.Fatalf("meter after allocation = %+v err=%v", meter, err)
	}
	if _, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", "lunch"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown kind error = %v, want ErrInvalid", err)
	}
	if _, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, " ", NumberingVoucher); !errors.Is(err, ErrInvalid) {
		t.Fatalf("blank actor error = %v, want ErrInvalid", err)
	}
}

func TestNextDocumentNumberAuditIsCapped(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.SaveStep(ctx, testTenant, testBranch, "admin-1", StepInput{
		OperationID: "step-first", BranchID: testBranch, Step: StepCampus, Status: StatusDone,
	}); err != nil {
		t.Fatalf("save step: %v", err)
	}
	total := maxNumberAuditEvents + 5
	for i := 0; i < total; i++ {
		if _, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", NumberingVoucher); err != nil {
			t.Fatalf("allocate %d: %v", i, err)
		}
	}
	state, err := store.Load(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("load state: %v", err)
	}
	numbers, steps := 0, 0
	oldestDropped, newestKept := true, false
	for _, event := range state.Audit {
		switch event.Action {
		case "number.allocated":
			numbers++
			if event.Detail == "VCH-2027-0001" {
				oldestDropped = false
			}
			if event.Detail == "VCH-2027-0105" {
				newestKept = true
			}
		case "step.done":
			steps++
		}
	}
	if numbers != maxNumberAuditEvents || steps != 1 || !oldestDropped || !newestKept {
		t.Fatalf("audit cap: numbers=%d steps=%d oldestDropped=%v newestKept=%v", numbers, steps, oldestDropped, newestKept)
	}
	meter, err := svc.Meter(ctx, testTenant, testBranch)
	if err != nil || meter.AuditCount != maxNumberAuditEvents+1 {
		t.Fatalf("meter audit count = %d err=%v, want %d", meter.AuditCount, err, maxNumberAuditEvents+1)
	}
}

func TestAdmissionNumberingLengthAndSequenceLimit(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()

	tooLong := testConfigInput("cfg-long-admission")
	tooLong.Numbering[0].Pattern = strings.Repeat("A", 28) + "{year}{seq}"
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", tooLong); !errors.Is(err, ErrInvalid) || !strings.Contains(err.Error(), "40 characters") {
		t.Fatalf("long admission pattern error = %v, want ErrInvalid about 40 characters", err)
	}
	fits := testConfigInput("cfg-fit-admission")
	fits.Numbering[0].Pattern = strings.Repeat("A", 27) + "{year}{seq}"
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", fits); err != nil {
		t.Fatalf("fitting admission pattern: %v", err)
	}

	full := testConfigInput("cfg-full-sequence")
	full.Numbering[0] = NumberingInput{Kind: NumberingAdmission, Pattern: "ADM-{seq}", NextNumber: MaxSequence}
	if _, err := svc.SaveConfig(ctx, testTenant, testBranch, "admin-1", full); err != nil {
		t.Fatalf("save full sequence: %v", err)
	}
	last, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", NumberingAdmission)
	if err != nil || last != "ADM-999999999" {
		t.Fatalf("last admission number = %q err=%v", last, err)
	}
	if _, err := svc.NextDocumentNumber(ctx, testTenant, testBranch, "admin-1", NumberingAdmission); !errors.Is(err, ErrInvalid) || !strings.Contains(err.Error(), "full") {
		t.Fatalf("exhausted sequence error = %v, want ErrInvalid full", err)
	}
}
