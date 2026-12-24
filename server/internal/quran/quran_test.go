package quran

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
	testTenant    = "11111111-1111-1111-1111-111111111111"
	testBranch    = "22222222-2222-2222-2222-222222222222"
	otherBranch   = "33333333-3333-3333-3333-333333333333"
	testStudent   = "44444444-4444-4444-8444-444444444444"
	otherStudent  = "55555555-5555-4555-8555-555555555555"
	testGuardian  = "66666666-6666-4666-8666-666666666666"
	otherGuardian = "77777777-7777-4777-8777-777777777777"
	arabic        = "بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func handlerFor(t *testing.T, p *httpx.Principal, svc *Service) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	srv.MountParent(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
}

func unauthHandler(t *testing.T, svc *Service) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := &Server{Service: svc, log: log}
	mux := http.NewServeMux()
	srv.Mount(mux)
	srv.MountParent(mux)
	return httpx.Chain(mux, log, nil, 1<<20)
}

func callParent(t *testing.T, h http.Handler, path, token string) (int, map[string]any) {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	if token != "" {
		req.Header.Set("X-Parent-Session", token)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode parent %s: %v", path, err)
		}
	}
	return rec.Code, out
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
	var out map[string]any
	if rec.Body.Len() > 0 && strings.Contains(rec.Header().Get("Content-Type"), "json") {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func testService() (*MemoryStore, *Service, *time.Time) {
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	return NewMemoryStore(), &Service{Store: NewMemoryStore(), Now: func() time.Time { return now }}, &now
}

func newService() (*MemoryStore, *Service, *time.Time) {
	store := NewMemoryStore()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	return store, &Service{Store: store, Now: func() time.Time { return now }}, &now
}

func TestOfflineReplayRevisionDebtAndNoDoubleCounting(t *testing.T) {
	_, svc, now := newService()
	ctx := context.Background()
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-assign", StudentID: "s-1", QariID: "qari-1", Track: TrackHifz,
	}); err != nil {
		t.Fatal(err)
	}
	log := func(op, kind, portion, date string) (LogEntry, error) {
		return svc.RecordLog(ctx, testTenant, testBranch, "qari-1", LogInput{
			OperationID: op, StudentID: "s-1", Track: TrackHifz, Kind: kind, Portion: portion,
			Para: 1, Ruku: 1, ArabicText: arabic, TajweedRemark: "Ghunnah clear", EntryDate: date,
		})
	}
	first, err := log("op-sabaq-1", KindSabaq, "Al-Fatiha 1-7", "2027-03-09")
	if err != nil {
		t.Fatal(err)
	}
	replay, err := log("op-sabaq-1", KindSabaq, "Al-Fatiha 1-7", "2027-03-09")
	if err != nil || replay.ID != first.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
	if _, err := log("op-sabaq-1b", KindSabaq, "Al-Fatiha 1-7", "2027-03-09"); err == nil {
		t.Fatal("duplicate daily entry accepted")
	} else {
		var rule *RuleError
		if !errors.As(err, &rule) || rule.Code != "duplicate_log" {
			t.Fatalf("duplicate err = %v", err)
		}
	}
	if _, err := log("op-sabaq-2", KindSabaq, "Al-Baqarah 1-5", "2027-03-10"); err != nil {
		t.Fatal(err)
	}
	if _, err := log("op-sabqi-1", KindSabqi, "Al-Fatiha 1-7", "2027-03-10"); err != nil {
		t.Fatal(err)
	}
	if _, err := log("op-manzil-1", KindManzil, "Al-Baqarah 1-5", "2027-03-10"); err != nil {
		t.Fatal(err)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	if len(state.Logs) != 4 {
		t.Fatalf("log count = %d, want 4 without double counting", len(state.Logs))
	}
	progress, err := svc.StudentProgress(ctx, testTenant, testBranch, "s-1")
	if err != nil {
		t.Fatal(err)
	}
	if progress.SabaqCount != 2 || progress.SabqiCount != 1 || progress.ManzilCount != 1 {
		t.Fatalf("progress counts = %+v", progress)
	}
	if progress.RevisionDebt != 0 {
		t.Fatalf("revision debt = %d, want 0 after sabqi and manzil", progress.RevisionDebt)
	}
	if progress.StreakDays != 2 {
		t.Fatalf("streak = %d, want 2 consecutive days", progress.StreakDays)
	}
	if progress.LatestRemark != "Ghunnah clear" {
		t.Fatalf("latest remark = %q", progress.LatestRemark)
	}
	// One more sabaq with no sabqi raises the debt.
	*now = now.AddDate(0, 0, 1)
	if _, err := log("op-sabaq-3", KindSabaq, "Al-Baqarah 6-10", "2027-03-11"); err != nil {
		t.Fatal(err)
	}
	progress, err = svc.StudentProgress(ctx, testTenant, testBranch, "s-1")
	if err != nil {
		t.Fatal(err)
	}
	if progress.RevisionDebt != 1 {
		t.Fatalf("revision debt = %d, want 1", progress.RevisionDebt)
	}
	if progress.StreakDays != 3 {
		t.Fatalf("streak = %d, want 3 consecutive days", progress.StreakDays)
	}
}

func TestArabicDiacriticsRoundTrip(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-a", StudentID: testStudent, QariID: "qari-1",
	}); err != nil {
		t.Fatal(err)
	}
	entry, err := svc.RecordLog(ctx, testTenant, testBranch, "qari-1", LogInput{
		OperationID: "op-log", StudentID: testStudent, Track: TrackNazra, Kind: KindSabaq,
		Portion: "Al-Fatiha 1-7", ArabicText: arabic, EntryDate: "2027-03-10",
	})
	if err != nil {
		t.Fatal(err)
	}
	if entry.ArabicText != arabic {
		t.Fatalf("diacritics changed: %q", entry.ArabicText)
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	raw, _ := json.Marshal(state)
	var decoded State
	if err := json.Unmarshal(raw, &decoded); err != nil {
		t.Fatal(err)
	}
	if len(decoded.Logs) != 1 || decoded.Logs[0].ArabicText != arabic {
		t.Fatalf("stored Arabic text changed: %+v", decoded.Logs)
	}
	// Export keeps the exact diacritics in the HTTP parent detailed view.
	_, _ = svc.SetParentPolicy(ctx, testTenant, testBranch, "admin-1", ParentPolicyInput{OperationID: "policy-1", BranchID: testBranch, Visibility: VisibilityDetailed, ShowRemarks: true})
	store.SeedParent("parent-token", testTenant, testBranch, testGuardian, testStudent)
	code, out := callParent(t, handlerFor(t, nil, svc), "/v1/quran/parent/"+testStudent+"?guardianId="+testGuardian, "parent-token")
	if code != http.StatusOK {
		t.Fatalf("parent view status %d: %v", code, out)
	}
	logs, _ := out["logs"].([]any)
	if len(logs) != 1 || logs[0].(map[string]any)["arabicText"] != arabic {
		t.Fatalf("exported Arabic text = %v", out["logs"])
	}
}

func TestQariAssignmentBalanceHistoryAndSubstitution(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	for _, seed := range []struct{ student, qari string }{{"s-1", "qari-1"}, {"s-2", "qari-2"}} {
		if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
			OperationID: "op-" + seed.student, StudentID: seed.student, QariID: seed.qari,
		}); err != nil {
			t.Fatal(err)
		}
	}
	// Auto-balance picks a least loaded Qari (both have one student).
	balanced, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-s-3", StudentID: "s-3", Track: TrackHifz,
	})
	if err != nil || balanced.Assignment.QariID == "" {
		t.Fatalf("balanced = %+v err=%v", balanced, err)
	}
	counts := map[string]int{}
	for _, load := range balanced.Workloads {
		counts[load.QariID] = load.ActiveStudents
	}
	diff := counts["qari-1"] - counts["qari-2"]
	if diff < -1 || diff > 1 {
		t.Fatalf("workloads not balanced: %+v", balanced.Workloads)
	}
	// Reassign s-1 to qari-2: history kept, revision plan follows the student.
	if _, err := svc.SaveRevision(ctx, testTenant, testBranch, "qari-1", RevisionInput{
		OperationID: "op-rev", StudentID: "s-1", Portion: "Al-Fatiha 1-7", CycleDays: 4, StartDate: "2027-03-10",
	}); err != nil {
		t.Fatal(err)
	}
	moved, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-move", StudentID: "s-1", QariID: "qari-2", Reason: "Substitute cover",
	})
	if err != nil || moved.Assignment.QariID != "qari-2" {
		t.Fatalf("move = %+v err=%v", moved, err)
	}
	state, _ := svc.Store.Load(ctx, testTenant, testBranch)
	history := 0
	active := 0
	for _, item := range state.Assignments {
		if item.StudentID != "s-1" {
			continue
		}
		history++
		if item.Active {
			active++
		} else if item.QariID != "qari-1" || item.ToDate != "2027-03-10" {
			t.Fatalf("closed assignment = %+v", item)
		}
	}
	if history != 2 || active != 1 {
		t.Fatalf("assignment history = %d active=%d", history, active)
	}
	if len(state.Revisions) != 1 || state.Revisions[0].QariID != "qari-2" {
		t.Fatalf("revision plan did not follow substitution: %+v", state.Revisions)
	}
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-same", StudentID: "s-1", QariID: "qari-2",
	}); err == nil {
		t.Fatal("same qari reassignment accepted")
	}
}

func TestMurajaatSpacedReviewAndWeakReinforcement(t *testing.T) {
	_, svc, now := newService()
	ctx := context.Background()
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-a", StudentID: "s-1", QariID: "qari-1",
	}); err != nil {
		t.Fatal(err)
	}
	item, err := svc.SaveRevision(ctx, testTenant, testBranch, "qari-1", RevisionInput{
		OperationID: "op-rev", StudentID: "s-1", Portion: "Al-Mulk", ArabicText: arabic, CycleDays: 4, StartDate: "2027-03-10",
	})
	if err != nil || item.DueDate != "2027-03-10" || item.Status != StatusScheduled {
		t.Fatalf("item = %+v err=%v", item, err)
	}
	if _, err := svc.SaveRevision(ctx, testTenant, testBranch, "qari-1", RevisionInput{
		OperationID: "op-rev-dup", StudentID: "s-1", Portion: "Al-Mulk", CycleDays: 4,
	}); err == nil {
		t.Fatal("duplicate active revision plan accepted")
	}
	due, err := svc.StudentProgress(ctx, testTenant, testBranch, "s-1")
	if err != nil || due.RevisionDue != 1 {
		t.Fatalf("due = %+v err=%v", due, err)
	}
	weak, err := svc.ReviewRevision(ctx, testTenant, testBranch, "qari-1", item.ID, ReviewInput{
		OperationID: "op-weak", Result: ResultWeak, Reason: "Hesitated in Al-Mulk",
	})
	if err != nil || weak.WeakCount != 1 || weak.CycleDays != 2 || weak.DueDate != "2027-03-12" || weak.Status != StatusScheduled {
		t.Fatalf("weak = %+v err=%v", weak, err)
	}
	progress, err := svc.StudentProgress(ctx, testTenant, testBranch, "s-1")
	if err != nil || len(progress.WeakPassages) != 1 || progress.WeakPassages[0] != "Al-Mulk" {
		t.Fatalf("weak passages = %+v err=%v", progress, err)
	}
	var last RevisionItem
	for i := 0; i < 5; i++ {
		*now = now.AddDate(0, 0, 3)
		last, err = svc.ReviewRevision(ctx, testTenant, testBranch, "qari-1", item.ID, ReviewInput{
			OperationID: "op-strong-" + string(rune('a'+i)), Result: ResultStrong,
		})
		if err != nil {
			t.Fatal(err)
		}
	}
	if last.Status != StatusMastered || last.Strength != 5 {
		t.Fatalf("mastered = %+v", last)
	}
	if _, err := svc.ReviewRevision(ctx, testTenant, testBranch, "qari-1", item.ID, ReviewInput{
		OperationID: "op-after-mastered", Result: ResultStrong,
	}); err == nil {
		t.Fatal("mastered portion reviewed again")
	}
	// Replay of the weak review returns the stored result without recalculating.
	replay, err := svc.ReviewRevision(ctx, testTenant, testBranch, "qari-1", item.ID, ReviewInput{
		OperationID: "op-weak", Result: ResultWeak, Reason: "Hesitated in Al-Mulk",
	})
	if err != nil || replay.ID != item.ID {
		t.Fatalf("replay = %+v err=%v", replay, err)
	}
}

func TestParentViewHonoursApprovedVisibility(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-a", StudentID: "s-1", QariID: "qari-1",
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.RecordLog(ctx, testTenant, testBranch, "qari-1", LogInput{
		OperationID: "op-log", StudentID: "s-1", Track: TrackHifz, Kind: KindSabaq, Portion: "Al-Mulk",
		ArabicText: arabic, TajweedRemark: "Keep the madd", EntryDate: "2027-03-10",
	}); err != nil {
		t.Fatal(err)
	}
	summary, err := svc.ParentView(ctx, testTenant, testBranch, "s-1")
	if err != nil || !summary.Visible || summary.Visibility != VisibilitySummary {
		t.Fatalf("default summary = %+v err=%v", summary, err)
	}
	if len(summary.Logs) != 0 || summary.Remark != "Keep the madd" || summary.SabaqCount != 1 {
		t.Fatalf("summary leaked details or lost summary: %+v", summary)
	}
	if _, err := svc.SetParentPolicy(ctx, testTenant, testBranch, "admin-1", ParentPolicyInput{OperationID: "policy-2",
		BranchID: testBranch, Visibility: VisibilitySummary, ShowRemarks: false,
	}); err != nil {
		t.Fatal(err)
	}
	quiet, err := svc.ParentView(ctx, testTenant, testBranch, "s-1")
	if err != nil || quiet.Remark != "" || quiet.ProgressPercent != 0 || !quiet.Visible {
		t.Fatalf("quiet summary = %+v err=%v", quiet, err)
	}
	if _, err := svc.SetParentPolicy(ctx, testTenant, testBranch, "admin-1", ParentPolicyInput{OperationID: "policy-3",
		BranchID: testBranch, Visibility: VisibilityDetailed, ShowRemarks: true,
	}); err != nil {
		t.Fatal(err)
	}
	detailed, err := svc.ParentView(ctx, testTenant, testBranch, "s-1")
	if err != nil || len(detailed.Logs) != 1 || detailed.Logs[0].ArabicText != arabic {
		t.Fatalf("detailed = %+v err=%v", detailed, err)
	}
	if _, err := svc.SetParentPolicy(ctx, testTenant, testBranch, "admin-1", ParentPolicyInput{OperationID: "policy-4",
		BranchID: testBranch, Visibility: VisibilityOff,
	}); err != nil {
		t.Fatal(err)
	}
	off, err := svc.ParentView(ctx, testTenant, testBranch, "s-1")
	if err != nil || off.Visible || off.ProgressPercent != 0 || len(off.Logs) != 0 || off.Track != "" {
		t.Fatalf("off = %+v err=%v", off, err)
	}
}

func TestQuranHTTPPermissionsScopeAndValidation(t *testing.T) {
	_, svc, _ := newService()
	reader := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	writer := principal(testTenant, "writer-1", []string{testBranch}, ActionRead, ActionWrite)
	noPerm := principal(testTenant, "no-perm", []string{testBranch})
	otherBranchUser := principal(testTenant, "other-branch", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}

	body := map[string]any{
		"branchId": testBranch, "operationId": "http-pe", "studentId": "s-1", "qariId": "qari-1", "track": "hifz",
	}
	if code, _ := call(t, handlerFor(t, reader, svc), http.MethodPost, "/v1/quran/assignments", body); code != http.StatusForbidden {
		t.Fatalf("reader write status %d", code)
	}
	if code, _ := call(t, handlerFor(t, noPerm, svc), http.MethodGet, "/v1/quran?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("no permission status %d", code)
	}
	if code, _ := call(t, handlerFor(t, platform, svc), http.MethodGet, "/v1/quran?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}
	if code, _ := call(t, handlerFor(t, otherBranchUser, svc), http.MethodGet, "/v1/quran?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status %d", code)
	}
	if code, _ := call(t, unauthHandler(t, svc), http.MethodGet, "/v1/quran?branchId="+testBranch, nil); code != http.StatusUnauthorized {
		t.Fatalf("unauth status %d", code)
	}
	if code, _ := call(t, handlerFor(t, writer, svc), http.MethodGet, "/v1/quran?branchId=bad", nil); code != http.StatusBadRequest {
		t.Fatalf("bad branch status %d", code)
	}
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/quran/assignments", body); code != http.StatusOK || out["assignment"].(map[string]any)["qariId"] != "qari-1" {
		t.Fatalf("assign status %d: %v", code, out)
	}
	logBody := map[string]any{
		"branchId": testBranch, "operationId": "http-log", "studentId": "s-1", "track": "hifz",
		"kind": "sabaq", "portion": "Al-Mulk", "para": 29, "ruku": 1, "arabicText": arabic, "entryDate": "2027-03-10",
	}
	code, saved := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/quran/logs", logBody)
	if code != http.StatusOK || saved["arabicText"] != arabic {
		t.Fatalf("log status %d: %v", code, saved)
	}
	code, replay := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/quran/logs", logBody)
	if code != http.StatusOK || replay["id"] != saved["id"] {
		t.Fatalf("replay status %d: %v", code, replay)
	}
	if code, out := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/quran/students/s-1/progress?branchId="+testBranch, nil); code != http.StatusOK || out["sabaqCount"].(float64) != 1 {
		t.Fatalf("progress status %d: %v", code, out)
	}
	// The parent route rejects a staff bearer token without a parent session.
	if code, out := call(t, handlerFor(t, reader, svc), http.MethodGet, "/v1/quran/parent/s-1?branchId="+testBranch, nil); code != http.StatusUnauthorized || out["code"] != "parent_session_invalid" {
		t.Fatalf("parent without session status %d: %v", code, out)
	}
	if code, out := call(t, handlerFor(t, otherBranchUser, svc), http.MethodGet, "/v1/quran?branchId="+otherBranch, nil); code != http.StatusOK || len(out["logs"].([]any)) != 0 {
		t.Fatalf("other branch state status %d: %v", code, out)
	}
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/quran/logs", map[string]any{
		"branchId": testBranch, "operationId": "http-bad", "studentId": "s-1", "track": "hifz", "kind": "sabaq",
	}); code != http.StatusBadRequest || out["code"] != "invalid_request" {
		t.Fatalf("bad log status %d: %v", code, out)
	}
	if code, out := call(t, handlerFor(t, writer, svc), http.MethodPost, "/v1/quran/revisions/missing/review", map[string]any{
		"branchId": testBranch, "operationId": "http-missing", "result": "strong",
	}); code != http.StatusNotFound || out["code"] != "not_found" {
		t.Fatalf("missing revision status %d: %v", code, out)
	}
}

func TestQuranValidationAndOperationConflict(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	if err := validateScope("bad", testBranch); !errors.Is(err, ErrScope) {
		t.Fatalf("scope err = %v", err)
	}
	if _, err := svc.RecordLog(ctx, testTenant, testBranch, "qari-1", LogInput{
		OperationID: "op-no-assign", StudentID: "s-1", Track: TrackHifz, Kind: KindSabaq, Portion: "Al-Mulk",
	}); err == nil {
		t.Fatal("log without assignment or qari accepted")
	}
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-first", StudentID: "s-1",
	}); err == nil {
		t.Fatal("auto balance with no known qaris accepted")
	}
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-a", StudentID: "s-1", QariID: "qari-1",
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-a", StudentID: "s-1", QariID: "qari-2",
	}); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("op conflict = %v", err)
	}
	if _, err := svc.SaveRevision(ctx, testTenant, testBranch, "qari-1", RevisionInput{
		OperationID: "op-r", StudentID: "s-1", Portion: "Al-Mulk", CycleDays: 0,
	}); err == nil {
		t.Fatal("zero cycle accepted")
	}
	if _, err := svc.SetParentPolicy(ctx, testTenant, testBranch, "admin-1", ParentPolicyInput{OperationID: "policy-5",
		BranchID: testBranch, Visibility: "public",
	}); err == nil {
		t.Fatal("unknown visibility accepted")
	}
}

func TestQuranParentGuardianAccess(t *testing.T) {
	store, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.AssignQari(ctx, testTenant, testBranch, "admin-1", AssignInput{
		OperationID: "op-assign", StudentID: testStudent, QariID: "qari-1",
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.RecordLog(ctx, testTenant, testBranch, "qari-1", LogInput{
		OperationID: "op-log", StudentID: testStudent, Track: TrackHifz, Kind: KindSabaq,
		Portion: "Al-Mulk", ArabicText: arabic, EntryDate: "2027-03-10",
	}); err != nil {
		t.Fatal(err)
	}
	store.SeedParent("token-a", testTenant, testBranch, testGuardian, testStudent)
	store.SeedParent("token-b", testTenant, testBranch, otherGuardian, otherStudent)
	// The staff/reader handler has a marks.read principal, but the parent route
	// still requires a real parent session.
	h := handlerFor(t, nil, svc)
	path := "/v1/quran/parent/" + testStudent + "?guardianId=" + testGuardian
	if code, out := callParent(t, h, path, "token-a"); code != http.StatusOK || out["visible"] != true || out["sabaqCount"].(float64) != 1 {
		t.Fatalf("guardian read status %d: %v", code, out)
	}
	if code, out := callParent(t, h, path, "token-b"); code != http.StatusForbidden || out["code"] != "scope_denied" {
		t.Fatalf("non-guardian read status %d: %v", code, out)
	}
	if code, out := callParent(t, h, "/v1/quran/parent/"+otherStudent+"?guardianId="+testGuardian, "token-a"); code != http.StatusForbidden || out["code"] != "scope_denied" {
		t.Fatalf("unlinked child read status %d: %v", code, out)
	}
	if code, out := callParent(t, h, "/v1/quran/parent/"+testStudent+"?guardianId="+otherGuardian, "token-b"); code != http.StatusForbidden || out["code"] != "scope_denied" {
		t.Fatalf("wrong guardian id status %d: %v", code, out)
	}
	for _, token := range []string{"", "bad-token"} {
		if code, out := callParent(t, h, path, token); code != http.StatusUnauthorized || out["code"] != "parent_session_invalid" {
			t.Fatalf("token %q status %d: %v", token, code, out)
		}
	}
}
