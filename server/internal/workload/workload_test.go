package workload

import (
	"bytes"
	"context"
	"encoding/json"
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

func newService() (*MemoryStore, *Service, *time.Time) {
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

func TestWorkloadPermissionsScopeAndOverview(t *testing.T) {
	_, svc, _ := newService()
	writer := principal(testTenant, "hr-1", []string{testBranch}, ActionRead, ActionWrite)
	reader := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	noPerm := principal(testTenant, "teacher-1", []string{testBranch})
	otherBranchUser := principal(testTenant, "hr-2", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}

	slotBody := map[string]any{
		"branchId": testBranch, "operationId": "slot-1", "staffId": "t-1",
		"subject": "math", "day": "mon", "period": 1,
	}
	code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/workload/slots", slotBody)
	if code != http.StatusCreated {
		t.Fatalf("add slot status %d: %v", code, out)
	}
	slot := asMap(t, out)
	if slot["id"] == "" || slot["staffId"] != "t-1" {
		t.Fatalf("slot = %v", slot)
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodPost, "/v1/workload/slots", slotBody); code != http.StatusForbidden {
		t.Fatalf("auditor write status = %d, want 403", code)
	}
	if code, out := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/workload?branchId="+testBranch, nil); code != http.StatusOK {
		t.Fatalf("auditor overview status %d: %v", code, out)
	} else {
		view := asMap(t, out)
		loads, _ := view["loads"].([]any)
		if len(loads) != 1 || view["slots"] == nil {
			t.Fatalf("overview = %v", view)
		}
		load := asMap(t, loads[0])
		if load["periodsPerWeek"].(float64) != 1 || load["maxPeriods"].(float64) != MaxPeriodsPerWeek || load["freePeriods"].(float64) != MaxPeriodsPerWeek-1 {
			t.Fatalf("load = %v", load)
		}
	}
	if code, _ := call(t, handlerFor(t, noPerm, svc), http.MethodGet, "/v1/workload?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("no-permission status = %d, want 403", code)
	}
	if code, _ := call(t, handlerFor(t, otherBranchUser, svc), http.MethodGet, "/v1/workload?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other-branch status = %d, want 403", code)
	}
	if code, _ := call(t, handlerFor(t, platform, svc), http.MethodGet, "/v1/workload?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status = %d, want 403", code)
	}
	if code, _ := call(t, unauthHandler(t, svc), http.MethodGet, "/v1/workload?branchId="+testBranch, nil); code != http.StatusUnauthorized {
		t.Fatalf("unauth status = %d, want 401", code)
	}
	// Replaying the same operation returns the first slot, not a second one.
	code, out = call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/workload/slots", slotBody)
	if code != http.StatusCreated || asMap(t, out)["id"] != slot["id"] {
		t.Fatalf("replay = %d %v", code, out)
	}
	// Same teacher, same day and period is refused.
	code, out = call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/workload/slots",
		map[string]any{"branchId": testBranch, "operationId": "slot-2", "staffId": "t-1", "subject": "science", "day": "mon", "period": 1})
	if code != http.StatusConflict || asMap(t, out)["code"] != "slot_conflict" {
		t.Fatalf("conflict = %d %v", code, out)
	}
}

func TestWorkloadLoadWarningSubstitutionAlertsAndDuties(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	// t-1 teaches math on mon period 1; t-2 teaches math and is free at mon period 1;
	// t-3 teaches math and is free at mon period 1 too. t-2 already covers one job,
	// so fairness picks t-3 for the second request.
	slots := []SlotInput{
		{OperationID: "s1", StaffID: "t-1", Subject: "math", Day: DayMon, Period: 1},
		{OperationID: "s2", StaffID: "t-2", Subject: "math", Day: DayMon, Period: 2},
		{OperationID: "s3", StaffID: "t-3", Subject: "math", Day: DayMon, Period: 3},
		{OperationID: "s4", StaffID: "t-3", Subject: "science", Day: DayTue, Period: 1},
	}
	for _, slot := range slots {
		slot.BranchID = testBranch
		if _, err := svc.AddSlot(ctx, testTenant, testBranch, "hr-1", slot); err != nil {
			t.Fatalf("add slot: %v", err)
		}
	}
	// Overload t-2 above the policy limit and warn on the load view.
	for i := 1; i <= MaxPeriodsPerWeek+1; i++ {
		_, err := svc.AddSlot(ctx, testTenant, testBranch, "hr-1", SlotInput{
			OperationID: "over-" + string(rune('a'+i%26)) + "-" + time.Duration(i).String(),
			StaffID:     "t-over", Subject: "math", Day: days[(i-1)/SlotsPerDay], Period: (i-1)%SlotsPerDay + 1,
		})
		if err != nil {
			t.Fatalf("overload slot %d: %v", i, err)
		}
	}

	first, err := svc.CreateSubstitution(ctx, testTenant, testBranch, "hr-1", SubstitutionInput{
		OperationID: "sub-1", AbsentStaffID: "t-1", Date: "2027-03-15", Day: DayMon, Period: 1,
		Subject: "math", Reason: "Medical leave",
	})
	if err != nil {
		t.Fatalf("substitution: %v", err)
	}
	if first.SuggestedStaffID != "t-2" || first.Status != StatusRequested {
		t.Fatalf("first substitution = %+v", first)
	}
	second, err := svc.CreateSubstitution(ctx, testTenant, testBranch, "hr-1", SubstitutionInput{
		OperationID: "sub-2", AbsentStaffID: "t-1", Date: "2027-03-16", Day: DayMon, Period: 1,
		Subject: "math", Reason: "Medical leave",
	})
	if err != nil {
		t.Fatalf("second substitution: %v", err)
	}
	if second.SuggestedStaffID != "t-3" {
		t.Fatalf("fairness suggestion = %s, want t-3", second.SuggestedStaffID)
	}
	if _, err := svc.CreateSubstitution(ctx, testTenant, testBranch, "hr-1", SubstitutionInput{
		OperationID: "sub-dup", AbsentStaffID: "t-1", Date: "2027-03-15", Day: DayMon, Period: 1,
		Subject: "math", Reason: "Duplicate",
	}); err == nil {
		t.Fatal("duplicate substitution request was accepted")
	}
	decided, err := svc.DecideSubstitution(ctx, testTenant, testBranch, "teacher-t2", first.ID, DecisionInput{
		OperationID: "sub-decide", Decision: "accept",
	})
	if err != nil || decided.Status != StatusAccepted {
		t.Fatalf("decide substitution = %+v err=%v", decided, err)
	}
	// Replay returns the stored decision without a second alert.
	replayed, err := svc.DecideSubstitution(ctx, testTenant, testBranch, "teacher-t2", first.ID, DecisionInput{
		OperationID: "sub-decide", Decision: "accept",
	})
	if err != nil || replayed.ID != first.ID {
		t.Fatalf("replay = %+v err=%v", replayed, err)
	}

	duty, err := svc.AddDuty(ctx, testTenant, testBranch, "hr-1", DutyInput{
		OperationID: "duty-1", StaffID: "t-1", Kind: KindGate, Date: "2027-03-15", Note: "Morning gate",
	})
	if err != nil {
		t.Fatalf("add duty: %v", err)
	}
	swap, err := svc.RequestSwap(ctx, testTenant, testBranch, "t-1", SwapInput{
		OperationID: "swap-1", DutyID: duty.ID, ToStaffID: "t-2", Reason: "Class clash",
	})
	if err != nil || swap.Status != StatusPending {
		t.Fatalf("request swap = %+v err=%v", swap, err)
	}
	approved, err := svc.DecideSwap(ctx, testTenant, testBranch, "hr-1", swap.ID, DecisionInput{
		OperationID: "swap-decide", Decision: "approve", Reason: "Agreed",
	})
	if err != nil || approved.Status != StatusApproved {
		t.Fatalf("approve swap = %+v err=%v", approved, err)
	}
	view, err := svc.Overview(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Duties) != 1 || view.Duties[0].StaffID != "t-2" {
		t.Fatalf("duty after swap = %+v", view.Duties)
	}
	if len(view.Alerts) != 4 {
		t.Fatalf("alerts = %+v, want 4 (2 substitution requests, 1 decision, 1 swap)", view.Alerts)
	}
	overloaded := false
	for _, load := range view.Loads {
		if load.StaffID == "t-over" {
			overloaded = load.Overloaded && load.PeriodsPerWeek == MaxPeriodsPerWeek+1 && load.FreePeriods == 0
		}
	}
	if !overloaded {
		t.Fatalf("overload warning missing: %+v", view.Loads)
	}
	if len(view.Fairness.DutyCounts) != 1 || view.Fairness.DutyCounts[0].StaffID != "t-2" {
		t.Fatalf("fairness = %+v", view.Fairness)
	}
	if _, err := svc.AddDuty(ctx, testTenant, testBranch, "hr-1", DutyInput{
		OperationID: "duty-2", StaffID: "t-2", Kind: KindGate, Date: "2027-03-15",
	}); err == nil {
		t.Fatal("duplicate duty was accepted")
	}
}
