package golive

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

	setup "campuscore/server/internal/customisation_studio"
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
	setupSvc := &setup.Service{Store: setup.NewMemoryStore(), Now: func() time.Time { return now }}
	svc := &Service{Store: store, Readiness: setupSvc, Now: func() time.Time { return now }}
	return store, svc, &now
}

func completeSetup(t *testing.T, svc *Service, tenant, branch string) {
	t.Helper()
	setupSvc, ok := svc.Readiness.(*setup.Service)
	if !ok {
		t.Fatalf("readiness reader is not a setup service")
	}
	for _, step := range setup.StepKinds {
		if _, err := setupSvc.SaveStep(context.Background(), tenant, branch, "admin-1", setup.StepInput{
			OperationID: "setup-" + step, Step: step, Status: setup.StatusSkipped,
		}); err != nil {
			t.Fatalf("setup step %s: %v", step, err)
		}
	}
}

func handlerFor(p *httpx.Principal, svc *Service) http.Handler {
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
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

func isRule(err error, code string) bool {
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func hasCode(blockers []string, code string) bool {
	for _, item := range blockers {
		if item == code {
			return true
		}
	}
	return false
}

func TestGoLiveGatesReadinessSignoffAndCutover(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()

	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if !view.Empty || view.Status != StatusNotReady || len(view.Gates) != 5 || len(view.Blockers) != 8 {
		t.Fatalf("initial overview = %+v", view)
	}
	for _, gate := range view.Gates {
		if gate.Status != GatePending {
			t.Fatalf("initial gate = %+v", gate)
		}
	}
	if !hasCode(view.Blockers, "gate_data") || !hasCode(view.Blockers, BlockerSetupReadiness+":campus") ||
		!hasCode(view.Blockers, BlockerSignoff) || !hasCode(view.Blockers, BlockerRollback) {
		t.Fatalf("initial blockers = %v", view.Blockers)
	}
	if view.SetupReadiness.Total != len(setup.StepKinds) || view.SetupReadiness.Complete ||
		view.SetupReadiness.NextStep != setup.StepCampus {
		t.Fatalf("initial setup readiness = %+v", view.SetupReadiness)
	}

	if _, err := svc.UpdateGate(ctx, testTenant, testBranch, "onboarding-1", GateInput{
		OperationID: "bad-gate", Gate: "unknown", Status: GateGreen, Owner: "Lead", Evidence: "file",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown gate = %v", err)
	}
	if _, err := svc.UpdateGate(ctx, testTenant, testBranch, "onboarding-1", GateInput{
		OperationID: "no-evidence", Gate: GateData, Status: GateGreen, Owner: "Lead",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("green without evidence = %v", err)
	}
	if _, err := svc.UpdateGate(ctx, testTenant, testBranch, "onboarding-1", GateInput{
		OperationID: "no-reason", Gate: GateApprovals, Status: GateWaived, Owner: "Lead",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("waived without reason = %v", err)
	}

	for _, key := range []string{GateData, GateTraining, GateHardware, GateBackups} {
		gate, err := svc.UpdateGate(ctx, testTenant, testBranch, "onboarding-1", GateInput{
			OperationID: "gate-" + key, Gate: key, Status: GateGreen, Owner: "Onboarding Lead",
			Evidence: key + " checked and signed",
		})
		if err != nil || gate.Status != GateGreen || gate.Evidence == "" || gate.DecidedBy != "onboarding-1" {
			t.Fatalf("green gate %s = %+v err=%v", key, gate, err)
		}
	}
	waived, err := svc.UpdateGate(ctx, testTenant, testBranch, "principal-1", GateInput{
		OperationID: "gate-approvals", Gate: GateApprovals, Status: GateWaived, Owner: "Principal",
		WaiverReason: "Board approval is scheduled for cut-over morning",
	})
	if err != nil || waived.Status != GateWaived || waived.WaiverReason == "" {
		t.Fatalf("waived gate = %+v err=%v", waived, err)
	}
	beforeReplay, _ := svc.Overview(ctx, testTenant, testBranch)
	if _, err := svc.UpdateGate(ctx, testTenant, testBranch, "onboarding-1", GateInput{
		OperationID: "gate-data", Gate: GateData, Status: GateGreen, Owner: "Onboarding Lead",
		Evidence: "data checked and signed",
	}); err != nil {
		t.Fatalf("gate replay: %v", err)
	}
	afterReplay, _ := svc.Overview(ctx, testTenant, testBranch)
	if afterReplay.AuditCount != beforeReplay.AuditCount {
		t.Fatalf("replay added audit events: %d -> %d", beforeReplay.AuditCount, afterReplay.AuditCount)
	}
	if _, err := svc.UpdateGate(ctx, testTenant, testBranch, "onboarding-2", GateInput{
		OperationID: "gate-data", Gate: GateData, Status: GateGreen, Owner: "Onboarding Lead",
		Evidence: "data checked and signed",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("actor-aware replay = %v", err)
	}
	if _, err := svc.UpdateGate(ctx, testTenant, testBranch, "onboarding-1", GateInput{
		OperationID: "gate-data", Gate: GateData, Status: GateGreen, Owner: "Onboarding Lead",
		Evidence: "changed evidence",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("payload replay = %v", err)
	}

	if _, err := svc.Cutover(ctx, testTenant, testBranch, "principal-1", CutoverInput{OperationID: "cut-early"}); !isRule(err, "gates_incomplete") {
		t.Fatalf("cutover before sign-off = %v", err)
	}
	if _, err := svc.SignOff(ctx, testTenant, testBranch, "principal-1", SignoffInput{
		OperationID: "sign-bad", OwnerName: "Owner", RollbackPlan: "",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("sign-off without rollback plan = %v", err)
	}
	signoff, err := svc.SignOff(ctx, testTenant, testBranch, "principal-1", SignoffInput{
		OperationID: "sign-1", OwnerName: "School Owner", RollbackPlan: "Restore Friday snapshot and reopen manual registers",
	})
	if err != nil || signoff.OwnerName != "School Owner" || signoff.SignedOffBy != "principal-1" || signoff.SignedOffAt == "" {
		t.Fatalf("sign-off = %+v err=%v", signoff, err)
	}
	blocked, _ := svc.Overview(ctx, testTenant, testBranch)
	if hasCode(blocked.Blockers, BlockerSignoff) || !hasCode(blocked.Blockers, BlockerSetupReadiness+":campus") {
		t.Fatalf("blockers before setup = %v", blocked.Blockers)
	}
	if _, err := svc.Cutover(ctx, testTenant, testBranch, "principal-1", CutoverInput{OperationID: "cut-setup"}); !isRule(err, "gates_incomplete") {
		t.Fatalf("cutover before setup = %v", err)
	}
	completeSetup(t, svc, testTenant, testBranch)
	ready, _ := svc.Overview(ctx, testTenant, testBranch)
	if ready.Status != StatusReady || len(ready.Blockers) != 0 || ready.Empty || !ready.SetupReadiness.Complete {
		t.Fatalf("ready overview = %+v", ready)
	}
	cutover, err := svc.Cutover(ctx, testTenant, testBranch, "principal-1", CutoverInput{
		OperationID: "cut-1", Note: "Pilot term starts Monday",
	})
	if err != nil || !cutover.Live || cutover.By != "principal-1" {
		t.Fatalf("cutover = %+v err=%v", cutover, err)
	}
	replayed, err := svc.Cutover(ctx, testTenant, testBranch, "principal-1", CutoverInput{
		OperationID: "cut-1", Note: "Pilot term starts Monday",
	})
	if err != nil || !replayed.Live || replayed.At != cutover.At {
		t.Fatalf("cutover replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.Cutover(ctx, testTenant, testBranch, "principal-1", CutoverInput{OperationID: "cut-2"}); !isRule(err, "already_live") {
		t.Fatalf("second cutover = %v", err)
	}
	live, _ := svc.Overview(ctx, testTenant, testBranch)
	if live.Status != StatusLive || !live.Cutover.Live || live.AuditCount == 0 {
		t.Fatalf("live overview = %+v", live)
	}
	other, err := svc.Overview(ctx, testTenant, otherBranch)
	if err != nil || !other.Empty || other.Status != StatusNotReady {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
}

func TestGoLiveParallelRunReconciliationAndVariances(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()

	day, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-1", Date: "2027-06-01", SourceLabel: "Paper register",
		Metrics: []MetricInput{
			{Key: "attendance_present", Label: "Attendance present", RegisterValue: 180, SystemValue: 178},
			{Key: "fees_collected", Label: "Fees collected (paisa)", RegisterValue: 50000, SystemValue: 50000},
		},
	})
	if err != nil {
		t.Fatalf("record day: %v", err)
	}
	if day.Matched || day.VarianceCount != 1 || len(day.Metrics) != 2 || day.Metrics[0].Difference != -2 {
		t.Fatalf("day = %+v", day)
	}
	view, _ := svc.Overview(ctx, testTenant, testBranch)
	if view.OpenVariances != 1 || len(view.Variances) != 1 || len(view.ParallelDays) != 1 || view.Empty {
		t.Fatalf("overview after variance = %+v", view)
	}
	variance := view.Variances[0]
	if variance.Status != VarianceOpen || variance.Difference != -2 || variance.DayID != day.ID || variance.MetricKey != "attendance_present" {
		t.Fatalf("variance = %+v", variance)
	}

	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-dup", Date: "2027-06-01", SourceLabel: "Paper register",
		Metrics: []MetricInput{{Key: "attendance_present", Label: "Attendance present", RegisterValue: 1, SystemValue: 1}},
	}); !isRule(err, "duplicate_day") {
		t.Fatalf("duplicate date = %v", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-bad-date", Date: "2027-02-30", SourceLabel: "Paper register",
		Metrics: []MetricInput{{Key: "present", Label: "Present", RegisterValue: 1, SystemValue: 1}},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad date = %v", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-no-metrics", Date: "2027-06-02", SourceLabel: "Paper register",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("no metrics = %v", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-dup-key", Date: "2027-06-02", SourceLabel: "Paper register",
		Metrics: []MetricInput{
			{Key: "present", Label: "Present", RegisterValue: 1, SystemValue: 1},
			{Key: "present", Label: "Present again", RegisterValue: 1, SystemValue: 1},
		},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("duplicate metric = %v", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-bad-key", Date: "2027-06-02", SourceLabel: "Paper register",
		Metrics: []MetricInput{{Key: "1present", Label: "Present", RegisterValue: 1, SystemValue: 1}},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad metric key = %v", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-negative", Date: "2027-06-02", SourceLabel: "Paper register",
		Metrics: []MetricInput{{Key: "present", Label: "Present", RegisterValue: -1, SystemValue: 1}},
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("negative value = %v", err)
	}

	matched, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-2", Date: "2027-06-02", SourceLabel: "Paper register",
		Metrics: []MetricInput{{Key: "attendance_present", Label: "Attendance present", RegisterValue: 181, SystemValue: 181}},
	})
	if err != nil || !matched.Matched || matched.VarianceCount != 0 {
		t.Fatalf("matched day = %+v err=%v", matched, err)
	}

	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "principal-1", variance.ID, ResolveVarianceInput{
		OperationID: "res-bad", Explanation: " ",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty explanation = %v", err)
	}
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "principal-1", "44444444-4444-4444-8444-444444444444", ResolveVarianceInput{
		OperationID: "res-missing", Explanation: "Reconciled",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing variance = %v", err)
	}
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "principal-1", "not-a-uuid", ResolveVarianceInput{
		OperationID: "res-invalid", Explanation: "Reconciled",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid variance id = %v", err)
	}
	resolved, err := svc.ResolveVariance(ctx, testTenant, testBranch, "principal-1", variance.ID, ResolveVarianceInput{
		OperationID: "res-1", Explanation: "Two absent students were marked late in the paper register.",
	})
	if err != nil || resolved.Status != VarianceResolved || resolved.Explanation == "" || resolved.ResolvedBy != "principal-1" {
		t.Fatalf("resolved = %+v err=%v", resolved, err)
	}
	replayed, err := svc.ResolveVariance(ctx, testTenant, testBranch, "principal-1", variance.ID, ResolveVarianceInput{
		OperationID: "res-1", Explanation: "Two absent students were marked late in the paper register.",
	})
	if err != nil || replayed.Status != VarianceResolved || replayed.ResolvedAt != resolved.ResolvedAt {
		t.Fatalf("variance replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "principal-1", variance.ID, ResolveVarianceInput{
		OperationID: "res-2", Explanation: "Changed explanation",
	}); !isRule(err, "variance_resolved") {
		t.Fatalf("second explanation = %v", err)
	}
	// Replaying the original operation under a different actor is a conflict.
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "principal-2", variance.ID, ResolveVarianceInput{
		OperationID: "res-1", Explanation: "Two absent students were marked late in the paper register.",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("actor replay = %v", err)
	}
	// Day operation replay returns the stored day and adds no second day.
	replayedDay, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "onboarding-1", ParallelDayInput{
		OperationID: "day-1", Date: "2027-06-01", SourceLabel: "Paper register",
		Metrics: []MetricInput{
			{Key: "attendance_present", Label: "Attendance present", RegisterValue: 180, SystemValue: 178},
			{Key: "fees_collected", Label: "Fees collected (paisa)", RegisterValue: 50000, SystemValue: 50000},
		},
	})
	if err != nil || replayedDay.ID != day.ID {
		t.Fatalf("day replay = %+v err=%v", replayedDay, err)
	}
	final, _ := svc.Overview(ctx, testTenant, testBranch)
	if len(final.ParallelDays) != 2 || len(final.Variances) != 1 || final.OpenVariances != 0 {
		t.Fatalf("final overview = %+v", final)
	}
	other, _ := svc.Overview(ctx, testTenant, otherBranch)
	if !other.Empty || len(other.ParallelDays) != 0 || len(other.Variances) != 0 {
		t.Fatalf("other branch = %+v", other)
	}
}

func TestGoLiveHTTPPermissionsScopeValidationAndConflicts(t *testing.T) {
	_, svc, _ := newService()
	full := principal(testTenant, "onboarding-1", []string{testBranch}, ActionRead, ActionWrite, ActionApprove)
	h := handlerFor(full, svc)
	writeOnly := principal(testTenant, "registrar-1", []string{testBranch}, ActionRead, ActionWrite)
	wh := handlerFor(writeOnly, svc)
	auditor := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	ah := handlerFor(auditor, svc)

	code, body := call(t, h, http.MethodGet, "/v1/go-live?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("overview status = %d body=%v", code, body)
	}
	view := asMap(t, body)
	if view["status"] != StatusNotReady || len(view["gates"].([]any)) != 5 || len(view["blockers"].([]any)) != 8 {
		t.Fatalf("overview body = %v", view)
	}

	code, body = call(t, h, http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-gate-data", "branchId": testBranch, "gate": "data", "status": "green",
		"owner": "Onboarding Lead", "evidence": "Import dry run matched",
	})
	if code != http.StatusOK || asMap(t, body)["status"] != GateGreen {
		t.Fatalf("green gate status = %d body=%v", code, body)
	}
	// Registrar may set a gate green but may not waive it.
	if code, _ := call(t, wh, http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-waive-deny", "branchId": testBranch, "gate": "approvals", "status": "waived",
		"owner": "Principal", "waiverReason": "Board meets Monday",
	}); code != http.StatusForbidden {
		t.Fatalf("write-only waiver status = %d", code)
	}
	code, body = call(t, h, http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-waive", "branchId": testBranch, "gate": "approvals", "status": "waived",
		"owner": "Principal", "waiverReason": "Board meets Monday",
	})
	if code != http.StatusOK || asMap(t, body)["status"] != GateWaived {
		t.Fatalf("waive status = %d body=%v", code, body)
	}

	code, body = call(t, wh, http.MethodPost, "/v1/go-live/parallel-days", map[string]any{
		"operationId": "http-day", "branchId": testBranch, "date": "2027-06-01", "sourceLabel": "Paper register",
		"metrics": []map[string]any{
			{"key": "attendance_present", "label": "Attendance present", "registerValue": 100, "systemValue": 98},
		},
	})
	if code != http.StatusCreated {
		t.Fatalf("parallel day status = %d body=%v", code, body)
	}
	varianceID := asMap(t, body)["id"].(string)
	// Fetch the opened variance id from the overview.
	code, body = call(t, ah, http.MethodGet, "/v1/go-live?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("auditor overview status = %d", code)
	}
	variances := asMap(t, body)["variances"].([]any)
	if len(variances) != 1 {
		t.Fatalf("auditor variances = %v", variances)
	}
	openedID := variances[0].(map[string]any)["id"].(string)
	if varianceID == "" || openedID == "" {
		t.Fatal("missing ids")
	}

	// Write-only cannot sign off, cut over or resolve a variance.
	if code, _ := call(t, wh, http.MethodPost, "/v1/go-live/signoff", map[string]any{
		"operationId": "http-sign-deny", "branchId": testBranch, "ownerName": "Owner", "rollbackPlan": "Restore snapshot",
	}); code != http.StatusForbidden {
		t.Fatalf("write-only signoff status = %d", code)
	}
	if code, _ := call(t, wh, http.MethodPost, "/v1/go-live/cutover", map[string]any{
		"operationId": "http-cut-deny", "branchId": testBranch,
	}); code != http.StatusForbidden {
		t.Fatalf("write-only cutover status = %d", code)
	}
	if code, _ := call(t, wh, http.MethodPost, "/v1/go-live/variances/"+openedID+"/resolve", map[string]any{
		"operationId": "http-res-deny", "branchId": testBranch, "explanation": "No",
	}); code != http.StatusForbidden {
		t.Fatalf("write-only resolve status = %d", code)
	}

	// Completing the remaining gates green unlocks sign-off and cut-over.
	for _, key := range []string{"training", "hardware", "backups"} {
		if code, body := call(t, h, http.MethodPost, "/v1/go-live/gates", map[string]any{
			"operationId": "http-gate-" + key, "branchId": testBranch, "gate": key, "status": "green",
			"owner": "Onboarding Lead", "evidence": key + " checked",
		}); code != http.StatusOK {
			t.Fatalf("gate %s status = %d body=%v", key, code, body)
		}
	}
	if code, body := call(t, h, http.MethodPost, "/v1/go-live/signoff", map[string]any{
		"operationId": "http-sign", "branchId": testBranch, "ownerName": "School Owner",
		"rollbackPlan": "Restore Friday snapshot",
	}); code != http.StatusOK || asMap(t, body)["ownerName"] != "School Owner" {
		t.Fatalf("signoff status = %d body=%v", code, body)
	}
	if code, body := call(t, h, http.MethodPost, "/v1/go-live/cutover", map[string]any{
		"operationId": "http-cut-before-setup", "branchId": testBranch,
	}); code != http.StatusConflict {
		t.Fatalf("cutover before setup status = %d body=%v", code, body)
	}
	completeSetup(t, svc, testTenant, testBranch)
	code, body = call(t, h, http.MethodPost, "/v1/go-live/cutover", map[string]any{
		"operationId": "http-cut", "branchId": testBranch, "note": "Pilot starts Monday",
	})
	if code != http.StatusOK || asMap(t, body)["live"] != true {
		t.Fatalf("cutover status = %d body=%v", code, body)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/go-live/cutover", map[string]any{
		"operationId": "http-cut", "branchId": testBranch, "note": "Different note",
	}); code != http.StatusConflict {
		t.Fatalf("cutover operation conflict status = %d", code)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/go-live/cutover", map[string]any{
		"operationId": "http-cut-2", "branchId": testBranch,
	}); code != http.StatusConflict {
		t.Fatalf("second cutover status = %d", code)
	}
	code, body = call(t, h, http.MethodPost, "/v1/go-live/variances/"+openedID+"/resolve", map[string]any{
		"operationId": "http-res", "branchId": testBranch, "explanation": "Two students arrived late and were marked absent on paper.",
	})
	if code != http.StatusOK || asMap(t, body)["status"] != VarianceResolved {
		t.Fatalf("resolve status = %d body=%v", code, body)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/go-live/variances/"+openedID+"/resolve", map[string]any{
		"operationId": "http-res-2", "branchId": testBranch, "explanation": "Changed",
	}); code != http.StatusConflict {
		t.Fatalf("second resolve status = %d", code)
	}

	// Auditor opens read-only and cannot write.
	if code, _ := call(t, ah, http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-aud", "branchId": testBranch, "gate": "data", "status": "green",
		"owner": "Lead", "evidence": "Checked",
	}); code != http.StatusForbidden {
		t.Fatalf("auditor write status = %d", code)
	}
	// A role without golive.read cannot read.
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, "students.read")
	if code, _ := call(t, handlerFor(teacher, svc), http.MethodGet, "/v1/go-live?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("teacher read status = %d", code)
	}

	// Branch scope, platform token, validation and conflicts.
	noBranch := principal(testTenant, "nobranch", nil, ActionRead, ActionWrite, ActionApprove)
	if code, _ := call(t, handlerFor(noBranch, svc), http.MethodGet, "/v1/go-live?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("missing branch list status = %d", code)
	}
	other := principal(testTenant, "other-branch", []string{otherBranch}, ActionRead, ActionWrite, ActionApprove)
	if code, _ := call(t, handlerFor(other, svc), http.MethodGet, "/v1/go-live?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status = %d", code)
	}
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}
	if code, _ := call(t, handlerFor(platform, svc), http.MethodGet, "/v1/go-live?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status = %d", code)
	}
	if code, _ := call(t, h, http.MethodGet, "/v1/go-live?branchId=not-a-uuid", nil); code != http.StatusBadRequest {
		t.Fatalf("invalid branch status = %d", code)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-extra", "branchId": testBranch, "gate": "data", "status": "green",
		"owner": "Lead", "evidence": "Checked", "extra": true,
	}); code != http.StatusBadRequest {
		t.Fatalf("unknown field status = %d", code)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-gate-data", "branchId": testBranch, "gate": "data", "status": "green",
		"owner": "Onboarding Lead", "evidence": "Changed",
	}); code != http.StatusConflict {
		t.Fatalf("operation conflict status = %d", code)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/go-live/parallel-days", map[string]any{
		"operationId": "http-dup-day", "branchId": testBranch, "date": "2027-06-01", "sourceLabel": "Paper register",
		"metrics": []map[string]any{{"key": "present", "label": "Present", "registerValue": 1, "systemValue": 1}},
	}); code != http.StatusConflict {
		t.Fatalf("duplicate day status = %d", code)
	}
	if code, _ := call(t, h, http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-branch-mismatch", "branchId": otherBranch, "gate": "data", "status": "green",
		"owner": "Lead", "evidence": "Checked",
	}); code != http.StatusForbidden {
		t.Fatalf("branch mismatch status = %d", code)
	}
}
