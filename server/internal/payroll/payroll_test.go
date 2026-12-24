package payroll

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
	testTenant  = "11111111-1111-1111-1111-111111111111"
	testBranch  = "22222222-2222-2222-2222-222222222222"
	otherBranch = "33333333-3333-3333-3333-333333333333"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func newTestService() (*MemoryStore, *Service, *time.Time) {
	store := NewMemoryStore()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	return store, svc, &now
}

func handlerFor(t *testing.T, p *httpx.Principal, svc *Service) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
}

func unauthHandler(t *testing.T, svc *Service) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, nil, 1<<20)
}

func call(t *testing.T, h http.Handler, method, path string, payload any) (int, any) {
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
	var out any
	if rec.Body.Len() > 0 && strings.Contains(rec.Header().Get("Content-Type"), "json") {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func asMap(t *testing.T, value any) map[string]any {
	t.Helper()
	m, ok := value.(map[string]any)
	if !ok {
		t.Fatalf("expected JSON object, got %T: %v", value, value)
	}
	return m
}

func standardRules() RulesInput {
	return RulesInput{
		OperationID: "rules-1", Version: "2027.1", EffectiveFrom: "2027-01",
		EobiEmployeePaisa: 37000, EobiEmployerPaisa: 100000,
		SessiEmployeePaisa: 20000, SessiEmployerPaisa: 40000,
		TaxSlabs: []TaxSlab{
			{FromPaisa: 0, ToPaisa: 5000000, RateBps: 0},
			{FromPaisa: 5000000, ToPaisa: 0, RateBps: 500},
		},
	}
}

func standardSalary() SalaryInput {
	return SalaryInput{
		OperationID: "salary-1", StaffID: "staff-1", EffectiveFrom: "2027-01",
		BasicPaisa: 5000000, PaidDays: 30, WorkingDays: 30,
		Allowances:   []PayComponent{{Name: "House rent", AmountPaisa: 500000}},
		Deductions:   []PayComponent{{Name: "Union", AmountPaisa: 100000}},
		AdvancePaisa: 200000, ArrearsPaisa: 50000,
	}
}

func seedPayroll(t *testing.T, svc *Service) PayrollRun {
	t.Helper()
	ctx := context.Background()
	rules := standardRules()
	rules.BranchID = testBranch
	if _, err := svc.SetRules(ctx, testTenant, testBranch, "hr-1", rules); err != nil {
		t.Fatalf("set rules: %v", err)
	}
	salary := standardSalary()
	salary.BranchID = testBranch
	if _, err := svc.SetSalary(ctx, testTenant, testBranch, "hr-1", salary); err != nil {
		t.Fatalf("set salary: %v", err)
	}
	run, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "run-1", Period: "2027-03"})
	if err != nil {
		t.Fatalf("run payroll: %v", err)
	}
	return run
}

func TestPayrollPermissionsScopeAndValidation(t *testing.T) {
	_, svc, _ := newTestService()
	ctx := context.Background()
	writer := principal(testTenant, "hr-1", []string{testBranch}, ActionRead, ActionWrite)
	approver := principal(testTenant, "principal-1", []string{testBranch}, ActionRead, ActionApprove)
	reader := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	noPerm := principal(testTenant, "teacher-1", []string{testBranch})
	otherBranchUser := principal(testTenant, "hr-2", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}

	rules := standardRules()
	rules.BranchID = testBranch
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/rules", rules); code != http.StatusCreated {
		t.Fatalf("set rules status %d: %v", code, out)
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodPost, "/v1/payroll/rules", rules); code != http.StatusForbidden {
		t.Fatalf("auditor write status = %d, want 403", code)
	}
	salary := standardSalary()
	salary.BranchID = testBranch
	code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/salaries", salary)
	if code != http.StatusCreated {
		t.Fatalf("set salary status %d: %v", code, out)
	}
	profile := asMap(t, out)
	if profile["id"] == "" || profile["staffId"] != "staff-1" {
		t.Fatalf("profile = %v", profile)
	}
	// Replaying the same operation returns the first profile, not a second one.
	code, out = call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/salaries", salary)
	if code != http.StatusCreated || asMap(t, out)["id"] != profile["id"] {
		t.Fatalf("replay = %d %v", code, out)
	}
	// Same operation id with a changed payload is refused.
	changed := salary
	changed.BasicPaisa = 1
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/salaries", changed); code != http.StatusConflict || asMap(t, out)["code"] != "operation_conflict" {
		t.Fatalf("operation conflict = %d %v", code, out)
	}

	if code, out := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/payroll?branchId="+testBranch, nil); code != http.StatusOK {
		t.Fatalf("auditor overview status %d: %v", code, out)
	} else {
		view := asMap(t, out)
		profiles, _ := view["profiles"].([]any)
		if len(profiles) != 1 || len(view["rules"].([]any)) != 1 {
			t.Fatalf("overview = %v", view)
		}
	}
	if code, _ := call(t, handlerFor(t, noPerm, svc), http.MethodGet, "/v1/payroll?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("no-permission status = %d, want 403", code)
	}
	if code, _ := call(t, handlerFor(t, otherBranchUser, svc), http.MethodGet, "/v1/payroll?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other-branch status = %d, want 403", code)
	}
	if code, _ := call(t, handlerFor(t, platform, svc), http.MethodGet, "/v1/payroll?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status = %d, want 403", code)
	}
	if code, _ := call(t, unauthHandler(t, svc), http.MethodGet, "/v1/payroll?branchId="+testBranch, nil); code != http.StatusUnauthorized {
		t.Fatalf("unauth status = %d, want 401", code)
	}
	if code, _ := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/runs", map[string]any{
		"branchId": testBranch, "operationId": "bad-period", "period": "2027-13",
	}); code != http.StatusBadRequest {
		t.Fatalf("bad period status = %d, want 400", code)
	}
	// Reviewer cannot approve without the approver permission.
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodPost, "/v1/payroll/runs/run-x/approve", map[string]any{
		"branchId": testBranch, "operationId": "approve-x", "decision": "approve", "secondFactor": "123456",
	}); code != http.StatusForbidden {
		t.Fatalf("reader approve status = %d, want 403", code)
	}
	_ = approver

	if _, err := svc.SetSalary(ctx, testTenant, testBranch, "hr-1", SalaryInput{
		OperationID: "bad-salary", StaffID: "staff-9", EffectiveFrom: "2027-01", BasicPaisa: 10, PaidDays: 31, WorkingDays: 30,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid paid days error = %v", err)
	}
	if _, err := svc.SetSalary(ctx, testTenant, testBranch, "hr-1", SalaryInput{
		OperationID: "huge-salary", StaffID: "staff-9", EffectiveFrom: "2027-01", BasicPaisa: maxMoneyPaisa + 1, PaidDays: 30, WorkingDays: 30,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("amount above the safe maximum error = %v", err)
	}
	if _, err := svc.SetSalary(ctx, testTenant, testBranch, "hr-1", SalaryInput{
		OperationID: "huge-component", StaffID: "staff-9", EffectiveFrom: "2027-01", BasicPaisa: 10, PaidDays: 30, WorkingDays: 30,
		Allowances: []PayComponent{{Name: "Huge", AmountPaisa: maxMoneyPaisa + 1}},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("component above the safe maximum error = %v", err)
	}
	if _, err := svc.SetRules(ctx, testTenant, testBranch, "hr-1", RulesInput{
		OperationID: "bad-rules", Version: "2027.1", EffectiveFrom: "2027-02",
	}); err == nil || !strings.Contains(err.Error(), "rules_version_exists") && !isRule(err, "rules_version_exists") {
		t.Fatalf("duplicate rules version error = %v", err)
	}
	if _, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "run-0", Period: "2026-01"}); err == nil || !isRule(err, "no_salaries") {
		t.Fatalf("no salaries error = %v", err)
	}
}

func isRule(err error, code string) bool {
	var rule *RuleError
	return errors.As(err, &rule) && rule.Code == code
}

func TestPayrollRunCalculationApprovalReleaseAndPayslip(t *testing.T) {
	_, svc, _ := newTestService()
	ctx := context.Background()
	rules := standardRules()
	rules.BranchID = testBranch
	if _, err := svc.SetRules(ctx, testTenant, testBranch, "hr-1", rules); err != nil {
		t.Fatalf("set rules: %v", err)
	}
	salary := standardSalary()
	salary.BranchID = testBranch
	if _, err := svc.SetSalary(ctx, testTenant, testBranch, "hr-1", salary); err != nil {
		t.Fatalf("set salary: %v", err)
	}

	// Dry run: no stored run, exact paisa totals.
	preview, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "preview-1", Period: "2027-03", DryRun: true})
	if err != nil {
		t.Fatalf("dry run: %v", err)
	}
	if preview.Status != RunPreview || preview.ID != "" {
		t.Fatalf("preview identity = %+v", preview)
	}
	if len(preview.Lines) != 1 {
		t.Fatalf("preview lines = %+v", preview.Lines)
	}
	line := preview.Lines[0]
	if line.BasicPaisa != 5000000 || line.GrossPaisa != 5550000 || line.TaxPaisa != 24650 ||
		line.TotalDeductionsPaisa != 381650 || line.NetPaisa != 5168350 || line.EmployerEobiPaisa != 100000 {
		t.Fatalf("payslip = %+v", line)
	}
	if line.GrossPaisa-line.TotalDeductionsPaisa != line.NetPaisa {
		t.Fatalf("net must equal gross minus deductions: %+v", line)
	}
	if len(line.TaxLines) != 2 || line.TaxLines[0].TaxPaisa != 0 || line.TaxLines[1].TaxablePaisa != 493000 || line.TaxLines[1].TaxPaisa != 24650 {
		t.Fatalf("tax lines = %+v", line.TaxLines)
	}
	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil || len(view.Runs) != 0 {
		t.Fatalf("dry run stored a run: %+v err=%v", view.Runs, err)
	}

	// Stored run is appended with exact totals.
	run, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "run-1", Period: "2027-03"})
	if err != nil {
		t.Fatalf("run payroll: %v", err)
	}
	if run.Status != RunDraft || run.PreparedBy != "hr-1" || run.GrossTotal != 5550000 || run.DeductionsTotal != 381650 || run.NetTotal != 5168350 || run.EmployerCostTotal != 140000 {
		t.Fatalf("stored run = %+v", run)
	}
	if run.RuleVersion != "2027.1" {
		t.Fatalf("rule version = %q", run.RuleVersion)
	}
	// Running the period again with another operation returns the identical run.
	again, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "run-2", Period: "2027-03"})
	if err != nil {
		t.Fatalf("rerun: %v", err)
	}
	if again.ID != run.ID || again.NetTotal != run.NetTotal || again.GrossTotal != run.GrossTotal {
		t.Fatalf("rerun changed the result: %+v vs %+v", again, run)
	}
	// Replaying the original operation returns the same run.
	replay, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "run-1", Period: "2027-03"})
	if err != nil || replay.ID != run.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
	// Same operation id with a changed period conflicts.
	if _, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "run-1", Period: "2027-04"}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict error = %v", err)
	}

	// Approval controls: preparer blocked, second factor required, approver allowed.
	if _, err := svc.ApproveRun(ctx, testTenant, testBranch, "hr-1", run.ID, ApprovalInput{OperationID: "approve-1", Decision: "approve", SecondFactor: "123456"}); !isRule(err, "approver_is_preparer") {
		t.Fatalf("preparer approval error = %v", err)
	}
	if _, err := svc.ApproveRun(ctx, testTenant, testBranch, "principal-1", run.ID, ApprovalInput{OperationID: "approve-1", Decision: "approve"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing second factor error = %v", err)
	}
	if _, err := svc.ApproveRun(ctx, testTenant, testBranch, "principal-1", run.ID, ApprovalInput{OperationID: "approve-1", Decision: "approve", SecondFactor: "12"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("short second factor error = %v", err)
	}
	approved, err := svc.ApproveRun(ctx, testTenant, testBranch, "principal-1", run.ID, ApprovalInput{OperationID: "approve-1", Decision: "approve", SecondFactor: "123456"})
	if err != nil || approved.Status != RunApproved || approved.ApprovedBy != "principal-1" {
		t.Fatalf("approve = %+v err=%v", approved, err)
	}
	// Release controls: preparer blocked, cash payout needs an acknowledgement.
	if _, err := svc.ReleaseRun(ctx, testTenant, testBranch, "hr-1", run.ID, ReleaseInput{OperationID: "release-1"}); !isRule(err, "releaser_is_preparer") {
		t.Fatalf("preparer release error = %v", err)
	}
	if _, err := svc.ReleaseRun(ctx, testTenant, testBranch, "principal-1", run.ID, ReleaseInput{OperationID: "release-1", CashPayout: true}); !isRule(err, "payout_ack_required") {
		t.Fatalf("cash payout error = %v", err)
	}
	released, err := svc.ReleaseRun(ctx, testTenant, testBranch, "principal-1", run.ID, ReleaseInput{OperationID: "release-1", CashPayout: true, PayoutAck: "OTP-123456", Reason: "March payroll"})
	if err != nil || released.Status != RunReleased || !released.PayoutAcknowledged || released.ReleasedBy != "principal-1" {
		t.Fatalf("release = %+v err=%v", released, err)
	}
	// Month lock: no new salary profile for a locked period; re-run still returns the run.
	if _, err := svc.SetSalary(ctx, testTenant, testBranch, "hr-1", SalaryInput{
		OperationID: "locked-salary", StaffID: "staff-1", EffectiveFrom: "2027-03", BasicPaisa: 6000000, PaidDays: 30, WorkingDays: 30,
	}); !isRule(err, "period_locked") {
		t.Fatalf("locked salary error = %v", err)
	}
	if rerun, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{OperationID: "run-3", Period: "2027-03"}); err != nil || rerun.ID != run.ID {
		t.Fatalf("locked rerun = %+v err=%v", rerun, err)
	}

	// Payslip status needs a reason for held and disputed; paid is allowed.
	if _, err := svc.SetPayslipStatus(ctx, testTenant, testBranch, "hr-1", run.ID, "staff-1", PayslipStatusInput{OperationID: "status-1", Status: PayslipHeld}); !isRule(err, "reason_required") {
		t.Fatalf("held without reason error = %v", err)
	}
	paid, err := svc.SetPayslipStatus(ctx, testTenant, testBranch, "hr-1", run.ID, "staff-1", PayslipStatusInput{OperationID: "status-1", Status: PayslipPaid})
	if err != nil || paid.Status != PayslipPaid {
		t.Fatalf("paid status = %+v err=%v", paid, err)
	}
	replayPaid, err := svc.SetPayslipStatus(ctx, testTenant, testBranch, "hr-1", run.ID, "staff-1", PayslipStatusInput{OperationID: "status-1", Status: PayslipPaid})
	if err != nil || replayPaid.Status != PayslipPaid {
		t.Fatalf("status replay = %+v err=%v", replayPaid, err)
	}
	confirmed, err := svc.ConfirmPayslip(ctx, testTenant, testBranch, "staff-1", run.ID, "staff-1", PayslipConfirmInput{OperationID: "confirm-1", Confirmed: true})
	if err != nil || !confirmed.Confirmed || confirmed.ConfirmedBy != "staff-1" || confirmed.ConfirmedAt == nil {
		t.Fatalf("confirm = %+v err=%v", confirmed, err)
	}
	if _, err := svc.ConfirmPayslip(ctx, testTenant, testBranch, "staff-1", run.ID, "staff-1", PayslipConfirmInput{OperationID: "confirm-2", Confirmed: false}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unconfirmed error = %v", err)
	}

	// Payslip opening is watermarked and logged.
	doc, err := svc.OpenPayslip(ctx, testTenant, testBranch, "staff-1", run.ID, "staff-1", PayslipOpenInput{Language: "ur"})
	if err != nil {
		t.Fatalf("open payslip: %v", err)
	}
	if doc.Language != "ur" || !strings.Contains(doc.Watermark, "CONFIDENTIAL PAYSLIP") || !strings.Contains(doc.Watermark, "2027-03") || doc.AccessID == "" {
		t.Fatalf("document = %+v", doc)
	}
	if len(doc.Lines) < 5 || doc.Lines[0].LabelUr == "" {
		t.Fatalf("bilingual lines = %+v", doc.Lines)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch)
	if err != nil || len(view.Accesses) != 1 || view.Accesses[0].ViewedBy != "staff-1" || view.Accesses[0].Watermark != doc.Watermark {
		t.Fatalf("access log = %+v err=%v", view.Accesses, err)
	}
	if len(view.Events) != 2 {
		t.Fatalf("payslip events = %+v, want status and confirm", view.Events)
	}
	if view.AuditCount == 0 {
		t.Fatal("expected audit trail for payroll changes")
	}

	// What-if preview: increment, tax change and hire change only the preview.
	whatIf, err := svc.RunPayroll(ctx, testTenant, testBranch, "hr-1", RunInput{
		OperationID: "what-if-1", Period: "2027-03", DryRun: true,
		WhatIf: &WhatIfInput{
			Increments: []IncrementInput{{StaffID: "staff-1", DeltaBasicPaisa: 1000000}},
			Hires: []HireInput{{StaffID: "staff-2", BasicPaisa: 3000000, PaidDays: 30, WorkingDays: 30}},
			TaxSlabs:  []TaxSlab{{FromPaisa: 0, ToPaisa: 0, RateBps: 1000}},
		},
	})
	if err != nil {
		t.Fatalf("what-if: %v", err)
	}
	if len(whatIf.Lines) != 2 || whatIf.Lines[0].StaffID != "staff-1" || whatIf.Lines[1].StaffID != "staff-2" {
		t.Fatalf("what-if lines = %+v", whatIf.Lines)
	}
	if whatIf.Lines[0].BasicPaisa != 6000000 || whatIf.Lines[0].TaxPaisa != 649300 || whatIf.Lines[1].NetPaisa <= 0 {
		t.Fatalf("what-if payslips = %+v", whatIf.Lines)
	}
	view, _ = svc.Overview(ctx, testTenant, testBranch)
	if len(view.Runs) != 1 || view.Runs[0].NetTotal != run.NetTotal {
		t.Fatalf("what-if changed the stored run: %+v", view.Runs)
	}

	// Statutory advisory explains the tax bands.
	advisory, err := svc.Advisory(ctx, testTenant, testBranch, "2027-03", 5493000)
	if err != nil {
		t.Fatalf("advisory: %v", err)
	}
	if advisory.RuleVersion != "2027.1" || advisory.TaxPaisa != 24650 || len(advisory.TaxLines) != 2 || advisory.TaxLines[1].TaxPaisa != 24650 || advisory.Explanation == "" ||
		!strings.Contains(advisory.Explanation, "2027.1") {
		t.Fatalf("advisory = %+v", advisory)
	}
	if advisory.EobiEmployeePaisa != 37000 || advisory.SessiEmployeePaisa != 20000 {
		t.Fatalf("advisory statutory = %+v", advisory)
	}
}

func TestPayrollHTTPApproveReleaseAndPayslipRoutes(t *testing.T) {
	_, svc, _ := newTestService()
	run := seedPayroll(t, svc)
	writer := principal(testTenant, "hr-1", []string{testBranch}, ActionRead, ActionWrite)
	approver := principal(testTenant, "principal-1", []string{testBranch}, ActionRead, ActionApprove)
	reader := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)

	// Dry run is 200 and does not store a run.
	code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/runs", map[string]any{
		"branchId": testBranch, "operationId": "http-preview", "period": "2027-04", "dryRun": true,
	})
	if code != http.StatusOK || asMap(t, out)["status"] != RunPreview {
		t.Fatalf("dry run route = %d %v", code, out)
	}
	if code, _ := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/runs/"+run.ID+"/approve", map[string]any{
		"branchId": testBranch, "operationId": "http-approve-0", "decision": "approve", "secondFactor": "123456",
	}); code != http.StatusForbidden {
		t.Fatalf("writer approve status = %d, want 403", code)
	}
	if code, _ := call(t, handlerFor(t, approver, svc), http.MethodPost, "/v1/payroll/runs/"+run.ID+"/approve", map[string]any{
		"branchId": testBranch, "operationId": "http-approve-1", "decision": "approve",
	}); code != http.StatusBadRequest {
		t.Fatalf("approve without second factor status = %d, want 400", code)
	}
	code, out = call(t, handlerFor(t, approver, svc), http.MethodPost, "/v1/payroll/runs/"+run.ID+"/approve", map[string]any{
		"branchId": testBranch, "operationId": "http-approve-1", "decision": "approve", "secondFactor": "123456",
	})
	if code != http.StatusOK || asMap(t, out)["status"] != RunApproved {
		t.Fatalf("approve route = %d %v", code, out)
	}
	code, out = call(t, handlerFor(t, approver, svc), http.MethodPost, "/v1/payroll/runs/"+run.ID+"/release", map[string]any{
		"branchId": testBranch, "operationId": "http-release-1", "cashPayout": true, "payoutAck": "SIG-7788", "reason": "Paid",
	})
	if code != http.StatusOK || asMap(t, out)["status"] != RunReleased {
		t.Fatalf("release route = %d %v", code, out)
	}
	code, out = call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/runs/"+run.ID+"/payslips/staff-1/status", map[string]any{
		"branchId": testBranch, "operationId": "http-status-1", "status": "disputed", "reason": "Net pay query",
	})
	if code != http.StatusOK || asMap(t, out)["status"] != PayslipDisputed {
		t.Fatalf("payslip status route = %d %v", code, out)
	}
	code, out = call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/payroll/runs/"+run.ID+"/payslips/staff-1/confirm", map[string]any{
		"branchId": testBranch, "operationId": "http-confirm-1", "confirmed": true,
	})
	if code != http.StatusOK || asMap(t, out)["confirmed"] != true {
		t.Fatalf("confirm route = %d %v", code, out)
	}
	code, out = call(t, handlerFor(t, reader, svc), http.MethodPost, "/v1/payroll/runs/"+run.ID+"/payslips/staff-1/open", map[string]any{
		"branchId": testBranch, "language": "en",
	})
	if code != http.StatusOK {
		t.Fatalf("open route = %d %v", code, out)
	}
	doc := asMap(t, out)
	if !strings.Contains(doc["watermark"].(string), "CONFIDENTIAL PAYSLIP") {
		t.Fatalf("open watermark = %v", doc)
	}
	code, out = call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/payroll/advisory?branchId="+testBranch+"&period=2027-03&taxablePaisa=5493000", nil)
	if code != http.StatusOK || asMap(t, out)["taxPaisa"].(float64) != 24650 {
		t.Fatalf("advisory route = %d %v", code, out)
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/payroll/advisory?branchId="+testBranch+"&period=2027-03&taxablePaisa=-1", nil); code != http.StatusBadRequest {
		t.Fatalf("negative taxable advisory status = %d, want 400", code)
	}
}
