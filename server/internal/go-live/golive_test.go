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

func isRule(err error, code string) bool {
	var ruleErr *RuleError
	return errors.As(err, &ruleErr) && ruleErr.Code == code
}

func greenGates(t *testing.T, svc *Service, tenant, branch string) {
	t.Helper()
	ctx := context.Background()
	for _, kind := range GateKinds {
		if _, err := svc.SaveGate(ctx, tenant, branch, "lead-1", GateInput{
			OperationID: "gate-" + kind, Kind: kind, Status: GateGreen,
			Owner: "owner-" + kind, Note: "checked",
		}); err != nil {
			t.Fatalf("gate %s: %v", kind, err)
		}
	}
}

func TestGoLiveGatesBlockUntilReadyAndApprovalIsAudited(t *testing.T) {
	_, svc, clock := newService()
	ctx := context.Background()

	if _, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
		OperationID: "bad-kind", Kind: "lunch", Status: GateGreen, Owner: "owner",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown kind error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
		OperationID: "bad-status", Kind: GateData, Status: GatePending, Owner: "owner",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("pending status error = %v, want ErrInvalid", err)
	}
	if _, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
		OperationID: "waive-no-reason", Kind: GateTraining, Status: GateWaived, Owner: "owner",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("waiver without reason error = %v, want ErrInvalid", err)
	}

	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("empty overview: %v", err)
	}
	if !view.Empty || view.Ready || view.ReadinessPercent != 0 || len(view.Gates) != 5 || len(view.Blocking) != 6 {
		t.Fatalf("empty overview = %+v", view)
	}

	if _, err := svc.ApproveGoLive(ctx, testTenant, testBranch, "owner-1", CutoverInput{OperationID: "approve-early"}); !isRule(err, "not_ready") {
		t.Fatalf("early approval error = %v, want not_ready", err)
	}

	dataGate, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
		OperationID: "gate-data", Kind: GateData, Status: GateGreen,
		Owner: "Data Lead", Note: "1,995 students migrated",
	})
	if err != nil || dataGate.Status != GateGreen || dataGate.SignedOffBy != "lead-1" || dataGate.SignedOffAt == "" {
		t.Fatalf("data gate = %+v err=%v", dataGate, err)
	}
	replayed, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
		OperationID: "gate-data", Kind: GateData, Status: GateGreen,
		Owner: "Data Lead", Note: "1,995 students migrated",
	})
	if err != nil || replayed.SignedOffAt != dataGate.SignedOffAt {
		t.Fatalf("gate replay = %+v err=%v", replayed, err)
	}
	if _, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
		OperationID: "gate-data", Kind: GateData, Status: GateGreen, Owner: "Other", Note: "changed",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("operation conflict = %v, want ErrOpConflict", err)
	}
	training, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
		OperationID: "gate-training", Kind: GateTraining, Status: GateWaived,
		Owner: "Training Lead", WaiverReason: "Staff trained on the pilot branch only",
	})
	if err != nil || training.WaiverReason == "" {
		t.Fatalf("waived gate = %+v err=%v", training, err)
	}
	for _, kind := range []string{GateHardware, GateBackups, GateApprovals} {
		if _, err := svc.SaveGate(ctx, testTenant, testBranch, "lead-1", GateInput{
			OperationID: "gate-" + kind, Kind: kind, Status: GateGreen, Owner: "owner-" + kind,
		}); err != nil {
			t.Fatalf("gate %s: %v", kind, err)
		}
	}

	view, err = svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview before plan: %v", err)
	}
	if view.Empty || view.Ready || view.ReadinessPercent != 100 || len(view.Blocking) != 1 || view.Blocking[0] != "rollback_plan_missing" {
		t.Fatalf("overview before plan = %+v", view)
	}
	if _, err := svc.ApproveGoLive(ctx, testTenant, testBranch, "owner-1", CutoverInput{OperationID: "approve-no-plan"}); !isRule(err, "not_ready") {
		t.Fatalf("approval without plan error = %v, want not_ready", err)
	}

	plan, err := svc.SaveRollbackPlan(ctx, testTenant, testBranch, "lead-1", RollbackPlanInput{
		OperationID: "plan-1", Plan: "Restore the Friday backup and re-open paper registers.", Owner: "IT Lead",
	})
	if err != nil || plan.Owner != "IT Lead" || plan.UpdatedBy != "lead-1" {
		t.Fatalf("rollback plan = %+v err=%v", plan, err)
	}
	if _, err := svc.SaveRollbackPlan(ctx, testTenant, testBranch, "lead-1", RollbackPlanInput{
		OperationID: "plan-empty", Plan: " ", Owner: "IT Lead",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty plan error = %v, want ErrInvalid", err)
	}

	day, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "lead-1", ParallelDayInput{
		OperationID: "day-1", Date: "2027-06-07", RegisterCount: 198, CampusCount: 196, Note: "Pilot day one",
	})
	if err != nil || day.Variance != 2 {
		t.Fatalf("parallel day = %+v err=%v", day, err)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview before variance: %v", err)
	}
	if view.Ready || len(view.Blocking) != 1 || view.Blocking[0] != "unresolved_variance:2027-06-07" {
		t.Fatalf("overview before variance = %+v", view)
	}
	if _, err := svc.ApproveGoLive(ctx, testTenant, testBranch, "owner-1", CutoverInput{OperationID: "approve-open-variance"}); !isRule(err, "not_ready") {
		t.Fatalf("approval with open variance error = %v, want not_ready", err)
	}

	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "lead-1", day.ID, VarianceInput{
		OperationID: "resolve-1", Explanation: "Two absent students were marked in the paper register.",
	}); err != nil {
		t.Fatalf("resolve variance: %v", err)
	}
	cutover, err := svc.ApproveGoLive(ctx, testTenant, testBranch, "owner-1", CutoverInput{OperationID: "approve-1"})
	if err != nil || !cutover.Approved || cutover.ApprovedBy != "owner-1" || cutover.ApprovedAt != "2027-06-01T09:00:00Z" {
		t.Fatalf("approve = %+v err=%v", cutover, err)
	}
	replayedCutover, err := svc.ApproveGoLive(ctx, testTenant, testBranch, "owner-1", CutoverInput{OperationID: "approve-1"})
	if err != nil || replayedCutover != cutover {
		t.Fatalf("approve replay = %+v err=%v", replayedCutover, err)
	}
	if _, err := svc.ApproveGoLive(ctx, testTenant, testBranch, "owner-1", CutoverInput{OperationID: "approve-2"}); !isRule(err, "already_live") {
		t.Fatalf("second approval error = %v, want already_live", err)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("final overview: %v", err)
	}
	if !view.Ready || view.Empty || view.ReadinessPercent != 100 || len(view.Blocking) != 0 || !view.Cutover.Approved {
		t.Fatalf("final overview = %+v", view)
	}
	if view.AuditCount != 9 {
		t.Fatalf("audit count = %d, want 9", view.AuditCount)
	}
	*clock = clock.Add(time.Hour)
}

func TestParallelRunVarianceRulesAndScope(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()

	day, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "lead-1", ParallelDayInput{
		OperationID: "day-ok", Date: "2027-06-08", RegisterCount: 100, CampusCount: 100,
	})
	if err != nil || day.Variance != 0 {
		t.Fatalf("zero variance day = %+v err=%v", day, err)
	}
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "lead-1", day.ID, VarianceInput{
		OperationID: "resolve-zero", Explanation: "Nothing to fix",
	}); !isRule(err, "no_variance") {
		t.Fatalf("zero variance resolve error = %v, want no_variance", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "lead-1", ParallelDayInput{
		OperationID: "day-dup", Date: "2027-06-08", RegisterCount: 99, CampusCount: 99,
	}); !isRule(err, "duplicate_day") {
		t.Fatalf("duplicate day error = %v, want duplicate_day", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "lead-1", ParallelDayInput{
		OperationID: "day-bad-date", Date: "08-06-2027", RegisterCount: 1, CampusCount: 1,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad date error = %v, want ErrInvalid", err)
	}
	if _, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "lead-1", ParallelDayInput{
		OperationID: "day-negative", Date: "2027-06-09", RegisterCount: -1, CampusCount: 1,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("negative count error = %v, want ErrInvalid", err)
	}
	shortfall, err := svc.RecordParallelDay(ctx, testTenant, testBranch, "lead-1", ParallelDayInput{
		OperationID: "day-short", Date: "2027-06-09", RegisterCount: 205, CampusCount: 207,
	})
	if err != nil || shortfall.Variance != -2 {
		t.Fatalf("negative variance day = %+v err=%v", shortfall, err)
	}
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "lead-1", shortfall.ID, VarianceInput{
		OperationID: "resolve-short", Explanation: " ",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty explanation error = %v, want ErrInvalid", err)
	}
	resolved, err := svc.ResolveVariance(ctx, testTenant, testBranch, "lead-1", shortfall.ID, VarianceInput{
		OperationID: "resolve-short", Explanation: "Two late admissions were added after the register print.",
	})
	if err != nil || resolved.ResolvedBy != "lead-1" || resolved.Explanation == "" {
		t.Fatalf("resolved day = %+v err=%v", resolved, err)
	}
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "lead-1", shortfall.ID, VarianceInput{
		OperationID: "resolve-again", Explanation: "Second try",
	}); !isRule(err, "already_resolved") {
		t.Fatalf("resolved twice error = %v, want already_resolved", err)
	}
	if _, err := svc.ResolveVariance(ctx, testTenant, testBranch, "lead-1", "44444444-4444-4444-8444-444444444444", VarianceInput{
		OperationID: "resolve-missing", Explanation: "Missing",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing day error = %v, want ErrNotFound", err)
	}
	if _, err := svc.RecordParallelDay(ctx, "", testBranch, "lead-1", ParallelDayInput{
		OperationID: "day-no-tenant", Date: "2027-06-10", RegisterCount: 1, CampusCount: 1,
	}); !errors.Is(err, ErrScope) {
		t.Fatalf("missing tenant error = %v, want ErrScope", err)
	}
	other, err := svc.Overview(ctx, testTenant, otherBranch)
	if err != nil || len(other.ParallelDays) != 0 || !other.Empty {
		t.Fatalf("other branch overview = %+v err=%v", other, err)
	}
}

func TestGoLiveHTTPPermissionsBranchScopeAndJSON(t *testing.T) {
	_, svc, _ := newService()
	writer := principal(testTenant, "lead-1", []string{testBranch}, ActionRead, ActionWrite, ActionApprove)
	h := func() http.Handler { return handlerFor(writer, svc) }
	body := map[string]any{
		"operationId": "http-gate", "branchId": testBranch, "kind": GateData,
		"status": GateGreen, "owner": "Data Lead", "note": "checked",
	}
	code, gate := call(t, h(), http.MethodPost, "/v1/go-live/gates", body)
	if code != http.StatusOK || gate.(map[string]any)["status"] != GateGreen || gate.(map[string]any)["signedOffBy"] != "lead-1" {
		t.Fatalf("save gate status %d: %v", code, gate)
	}
	code, overview := call(t, h(), http.MethodGet, "/v1/go-live?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("overview status %d: %v", code, overview)
	}
	view := overview.(map[string]any)
	if view["empty"] != false || len(view["gates"].([]any)) != 5 || view["readinessPercent"].(float64) != 20 {
		t.Fatalf("overview body = %v", view)
	}
	code, plan := call(t, h(), http.MethodPost, "/v1/go-live/rollback-plan", map[string]any{
		"operationId": "http-plan", "branchId": testBranch, "plan": "Restore backup", "owner": "IT Lead",
	})
	if code != http.StatusOK || plan.(map[string]any)["owner"] != "IT Lead" {
		t.Fatalf("save plan status %d: %v", code, plan)
	}
	code, day := call(t, h(), http.MethodPost, "/v1/go-live/parallel-days", map[string]any{
		"operationId": "http-day", "branchId": testBranch, "date": "2027-06-11",
		"registerCount": 50, "campusCount": 48,
	})
	if code != http.StatusOK || day.(map[string]any)["variance"].(float64) != 2 {
		t.Fatalf("record day status %d: %v", code, day)
	}
	dayID := day.(map[string]any)["id"].(string)
	code, resolved := call(t, h(), http.MethodPost, "/v1/go-live/parallel-days/"+dayID+"/resolve", map[string]any{
		"operationId": "http-resolve", "branchId": testBranch, "explanation": "Two absent learners",
	})
	if code != http.StatusOK || resolved.(map[string]any)["variance"].(float64) != 2 {
		t.Fatalf("resolve status %d: %v", code, resolved)
	}
	code, denied := call(t, handlerFor(principal(testTenant, "auditor-1", []string{testBranch}, ActionRead), svc),
		http.MethodPost, "/v1/go-live/gates", body)
	if code != http.StatusForbidden {
		t.Fatalf("read-only write status %d: %v", code, denied)
	}
	code, denied = call(t, handlerFor(principal(testTenant, "lead-1", []string{otherBranch}, ActionRead, ActionWrite, ActionApprove), svc),
		http.MethodGet, "/v1/go-live?branchId="+testBranch, nil)
	if code != http.StatusForbidden || denied.(map[string]any)["code"] != "branch_scope" {
		t.Fatalf("other branch status %d: %v", code, denied)
	}
	platform := &httpx.Principal{Subject: "operator", Platform: true, Permissions: []string{"*"}}
	code, denied = call(t, handlerFor(platform, svc), http.MethodGet, "/v1/go-live?branchId="+testBranch, nil)
	if code != http.StatusForbidden || denied.(map[string]any)["code"] != "tenant_scope" {
		t.Fatalf("platform status %d: %v", code, denied)
	}
	code, bad := call(t, h(), http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-bad", "branchId": "not-a-uuid", "kind": GateData, "status": GateGreen, "owner": "x",
	})
	if code != http.StatusBadRequest || bad.(map[string]any)["code"] != "invalid_branch" {
		t.Fatalf("bad branch status %d: %v", code, bad)
	}
	code, bad = call(t, h(), http.MethodPost, "/v1/go-live/gates", map[string]any{
		"operationId": "http-unknown", "branchId": testBranch, "unknown": true,
	})
	if code != http.StatusBadRequest || bad.(map[string]any)["code"] != "invalid_request" {
		t.Fatalf("unknown field status %d: %v", code, bad)
	}
	code, approved := call(t, h(), http.MethodPost, "/v1/go-live/approve", map[string]any{
		"operationId": "http-approve", "branchId": testBranch,
	})
	if code != http.StatusConflict || approved.(map[string]any)["code"] != "not_ready" {
		t.Fatalf("blocked approval status %d: %v", code, approved)
	}
}
