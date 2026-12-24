package principal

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
	studentID   = "44444444-4444-4444-4444-444444444444"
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

func metricInput(op, key string, value int64, unit string) MetricInput {
	return MetricInput{
		OperationID: op, Key: key, Label: strings.ReplaceAll(key, "_", " "), Value: value, Unit: unit,
		PeriodDate: "2027-03-10", Definition: "Recorded figure for " + key + ".",
		SourceTables: []string{"school.attendance_events", "school.fee_ledger"},
	}
}

func TestMetricSnapshotsFreshnessDefinitionsAndHealthScore(t *testing.T) {
	_, svc, now := newService()
	ctx := context.Background()
	actor := "principal-1"

	attendance, err := svc.RecordMetric(ctx, testTenant, testBranch, actor, metricInput("m-1", "attendance_rate", 94, "percent"))
	if err != nil || attendance.ID == "" || attendance.Stale || attendance.Freshness != FreshnessFresh {
		t.Fatalf("attendance metric: %+v %v", attendance, err)
	}
	if attendance.Definition == "" || len(attendance.SourceTables) != 2 || attendance.RefreshedAt != "2027-03-10T08:00:00Z" {
		t.Fatalf("metric provenance: %+v", attendance)
	}
	replay, err := svc.RecordMetric(ctx, testTenant, testBranch, actor, metricInput("m-1", "attendance_rate", 94, "percent"))
	if err != nil || replay.ID != attendance.ID {
		t.Fatalf("metric replay: %+v %v", replay, err)
	}
	if _, err := svc.RecordMetric(ctx, testTenant, testBranch, actor, metricInput("m-1", "attendance_rate", 80, "percent")); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("metric operation conflict: %v", err)
	}
	// A newer snapshot for the same key replaces the shown figure, never edits it.
	*now = now.Add(10 * time.Minute)
	if _, err := svc.RecordMetric(ctx, testTenant, testBranch, actor, metricInput("m-2", "attendance_rate", 95, "percent")); err != nil {
		t.Fatalf("newer attendance: %v", err)
	}
	for _, in := range []MetricInput{
		metricInput("m-3", "collection_rate", 80, "percent"),
		metricInput("m-4", "salary_status", 100, "percent"),
		metricInput("m-5", "app_reach", 60, "percent"),
		metricInput("m-6", "collection_today", 84250000, "minor_units"),
	} {
		if _, err := svc.RecordMetric(ctx, testTenant, testBranch, actor, in); err != nil {
			t.Fatalf("%s: %v", in.Key, err)
		}
	}
	view, err := svc.Overview(ctx, testTenant, testBranch, actor)
	if err != nil {
		t.Fatal(err)
	}
	if len(view.Metrics) != 5 || view.StaleMetrics != 0 {
		t.Fatalf("latest metrics: %d stale=%d", len(view.Metrics), view.StaleMetrics)
	}
	for _, metric := range view.Metrics {
		if metric.Key == "attendance_rate" && metric.Value != 95 {
			t.Fatalf("latest attendance: %+v", metric)
		}
	}
	// Health score averages the four percent figures: (95+80+100+60)/4 = 83.75 -> 84.
	if view.HealthScore != 84 || strings.Join(view.HealthBasis, ",") != "attendance_rate,collection_rate,salary_status,app_reach" {
		t.Fatalf("health score: %d %v", view.HealthScore, view.HealthBasis)
	}
	if view.GeneratedAt != now.Format(time.RFC3339) || view.AuditCount == 0 {
		t.Fatalf("overview meta: %+v", view)
	}

	// After the freshness window the figures are stale and never look live.
	*now = now.Add(staleAfter + time.Minute)
	view, err = svc.Overview(ctx, testTenant, testBranch, actor)
	if err != nil {
		t.Fatal(err)
	}
	if view.StaleMetrics != len(view.Metrics) {
		t.Fatalf("stale count: %d of %d", view.StaleMetrics, len(view.Metrics))
	}
	for _, metric := range view.Metrics {
		if !metric.Stale || metric.Freshness != FreshnessStale || metric.AgeSeconds <= 0 {
			t.Fatalf("metric must be stale: %+v", metric)
		}
	}

	bad := []MetricInput{
		{OperationID: "b1", Key: "Bad Key", Label: "L", Value: 1, Unit: "percent", PeriodDate: "2027-03-10", Definition: "d", SourceTables: []string{"t"}},
		{OperationID: "b2", Key: "attendance_rate", Label: "", Value: 1, Unit: "percent", PeriodDate: "2027-03-10", Definition: "d", SourceTables: []string{"t"}},
		{OperationID: "b3", Key: "attendance_rate", Label: "L", Value: 101, Unit: "percent", PeriodDate: "2027-03-10", Definition: "d", SourceTables: []string{"t"}},
		{OperationID: "b4", Key: "dues", Label: "L", Value: -1, Unit: "minor_units", PeriodDate: "2027-03-10", Definition: "d", SourceTables: []string{"t"}},
		{OperationID: "b5", Key: "dues", Label: "L", Value: 1, Unit: "rupees", PeriodDate: "2027-03-10", Definition: "d", SourceTables: []string{"t"}},
		{OperationID: "b6", Key: "dues", Label: "L", Value: 1, Unit: "count", PeriodDate: "10-03-2027", Definition: "d", SourceTables: []string{"t"}},
		{OperationID: "b7", Key: "dues", Label: "L", Value: 1, Unit: "count", PeriodDate: "2027-03-10", Definition: "", SourceTables: []string{"t"}},
		{OperationID: "b8", Key: "dues", Label: "L", Value: 1, Unit: "count", PeriodDate: "2027-03-10", Definition: "d", SourceTables: nil},
		{OperationID: "", Key: "dues", Label: "L", Value: 1, Unit: "count", PeriodDate: "2027-03-10", Definition: "d", SourceTables: []string{"t"}},
	}
	for i, in := range bad {
		if _, err := svc.RecordMetric(ctx, testTenant, testBranch, actor, in); !errors.Is(err, ErrInvalid) {
			t.Fatalf("bad metric %d: %v", i, err)
		}
	}
	if _, err := svc.Overview(ctx, testTenant, testBranch, ""); !errors.Is(err, ErrInvalid) {
		t.Fatalf("empty actor: %v", err)
	}
}

func TestPrincipalConsoleAttentionItems(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	actor := "principal-1"

	item, err := svc.AddAttention(ctx, testTenant, testBranch, actor, AttentionInput{
		OperationID: "a-1", ClassName: "Class 7-B", Reason: "No attendance marked yet today.",
	})
	if err != nil || item.ID == "" || item.ClassName != "Class 7-B" || item.By != actor {
		t.Fatalf("attention: %+v %v", item, err)
	}
	replay, err := svc.AddAttention(ctx, testTenant, testBranch, actor, AttentionInput{
		OperationID: "a-1", ClassName: "Class 7-B", Reason: "No attendance marked yet today.",
	})
	if err != nil || replay.ID != item.ID {
		t.Fatalf("attention replay: %+v %v", replay, err)
	}
	if _, err := svc.AddAttention(ctx, testTenant, testBranch, actor, AttentionInput{OperationID: "a-2", ClassName: "", Reason: "x"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing class: %v", err)
	}
	if _, err := svc.AddAttention(ctx, testTenant, testBranch, actor, AttentionInput{OperationID: "a-3", ClassName: "Class 6-A", Reason: ""}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing reason: %v", err)
	}
	view, err := svc.Overview(ctx, testTenant, testBranch, actor)
	if err != nil || len(view.AttentionClasses) != 1 || view.AttentionClasses[0].ID != item.ID {
		t.Fatalf("overview attention: %+v %v", view.AttentionClasses, err)
	}
}

func TestRiskRadarRankingOwnerCallAndResolution(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	actor := "principal-1"

	low, err := svc.CreateRisk(ctx, testTenant, testBranch, actor, RiskInput{
		OperationID: "r-1", Category: "expiry", Title: "Document expiring", Reason: "Staff document expires in 20 days.",
		SuggestedAction: "Ask for a renewed copy.", Factors: []string{"expires_in_20_days"}, Score: 30,
	})
	if err != nil || low.ID == "" || low.Status != RiskOpen || len(low.Factors) != 1 {
		t.Fatalf("low risk: %+v %v", low, err)
	}
	replay, err := svc.CreateRisk(ctx, testTenant, testBranch, actor, RiskInput{
		OperationID: "r-1", Category: "expiry", Title: "Document expiring", Reason: "Staff document expires in 20 days.",
		SuggestedAction: "Ask for a renewed copy.", Factors: []string{"expires_in_20_days"}, Score: 30,
	})
	if err != nil || replay.ID != low.ID {
		t.Fatalf("risk replay: %+v %v", replay, err)
	}
	high, err := svc.CreateRisk(ctx, testTenant, testBranch, actor, RiskInput{
		OperationID: "r-2", Category: "repeated_absence", Title: "Repeated absence", Reason: "Student absent 5 days in a row.",
		SuggestedAction: "Call the guardian today.", Factors: []string{"5 consecutive absences", "no guardian contact"},
		Score: 85, SubjectType: "student", SubjectID: studentID, OwnerCall: true,
	})
	if err != nil || !high.OwnerCall || high.SubjectID != studentID {
		t.Fatalf("high risk: %+v %v", high, err)
	}
	if _, err := svc.CreateRisk(ctx, testTenant, testBranch, actor, RiskInput{
		OperationID: "r-3", Category: "unpaid_salaries", Title: "Unpaid salary run", Reason: "March run not released.",
		SuggestedAction: "Release the approved run.", Score: 70, OwnerCall: true,
	}); err != nil {
		t.Fatal(err)
	}
	// Eleven more callable risks: the owner call list keeps the top ten by score.
	for i := 0; i < 11; i++ {
		if _, err := svc.CreateRisk(ctx, testTenant, testBranch, actor, RiskInput{
			OperationID: "r-extra-" + string(rune('a'+i)), Category: "cash_mismatch", Title: "Cash variance", Reason: "Counter variance.",
			SuggestedAction: "Check the slip.", Score: 10 + i, OwnerCall: true,
		}); err != nil {
			t.Fatal(err)
		}
	}
	view, err := svc.Overview(ctx, testTenant, testBranch, actor)
	if err != nil {
		t.Fatal(err)
	}
	if len(view.Risks) != 14 || view.OpenRisks != 14 || len(view.OwnerCallList) != 10 {
		t.Fatalf("ranked risks: %d open=%d call=%d", len(view.Risks), view.OpenRisks, len(view.OwnerCallList))
	}
	if view.Risks[0].ID != high.ID || view.Risks[0].Score != 85 {
		t.Fatalf("highest score first: %+v", view.Risks[0])
	}
	if view.OwnerCallList[0].ID != high.ID {
		t.Fatalf("owner call list order: %+v", view.OwnerCallList[0])
	}
	for i := 1; i < len(view.OwnerCallList); i++ {
		if view.OwnerCallList[i-1].Score < view.OwnerCallList[i].Score {
			t.Fatalf("owner call list not ranked: %d < %d", view.OwnerCallList[i-1].Score, view.OwnerCallList[i].Score)
		}
	}

	resolved, err := svc.ResolveRisk(ctx, testTenant, testBranch, actor, low.ID, RiskResolveInput{
		OperationID: "rr-1", Note: "Renewed copy received.",
	})
	if err != nil || resolved.Status != RiskResolved || len(resolved.Events) != 1 || resolved.Events[0].By != actor {
		t.Fatalf("resolve risk: %+v %v", resolved, err)
	}
	resolvedAgain, err := svc.ResolveRisk(ctx, testTenant, testBranch, actor, low.ID, RiskResolveInput{
		OperationID: "rr-1", Note: "Renewed copy received.",
	})
	if err != nil || resolvedAgain.Status != RiskResolved || len(resolvedAgain.Events) != 1 {
		t.Fatalf("resolve replay: %+v %v", resolvedAgain, err)
	}
	if _, err := svc.ResolveRisk(ctx, testTenant, testBranch, actor, low.ID, RiskResolveInput{OperationID: "rr-2", Note: "Again."}); !isRule(err, "already_resolved") {
		t.Fatalf("double resolve: %v", err)
	}
	if _, err := svc.ResolveRisk(ctx, testTenant, testBranch, actor, "88888888-8888-8888-8888-888888888888", RiskResolveInput{OperationID: "rr-3", Note: "x"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing risk: %v", err)
	}
	if _, err := svc.ResolveRisk(ctx, testTenant, testBranch, actor, low.ID, RiskResolveInput{OperationID: "rr-4", Note: ""}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("resolve without note: %v", err)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch, actor)
	if err != nil {
		t.Fatal(err)
	}
	if view.OpenRisks != 13 || view.Risks[len(view.Risks)-1].ID != low.ID || view.Risks[len(view.Risks)-1].Status != RiskResolved {
		t.Fatalf("resolved risk ordering: open=%d last=%+v", view.OpenRisks, view.Risks[len(view.Risks)-1])
	}

	for _, in := range []RiskInput{
		{OperationID: "b1", Category: "unknown", Title: "T", Reason: "R", SuggestedAction: "A", Score: 10},
		{OperationID: "b2", Category: "expiry", Title: "", Reason: "R", SuggestedAction: "A", Score: 10},
		{OperationID: "b3", Category: "expiry", Title: "T", Reason: "", SuggestedAction: "A", Score: 10},
		{OperationID: "b4", Category: "expiry", Title: "T", Reason: "R", SuggestedAction: "", Score: 10},
		{OperationID: "b5", Category: "expiry", Title: "T", Reason: "R", SuggestedAction: "A", Score: 101},
		{OperationID: "b6", Category: "expiry", Title: "T", Reason: "R", SuggestedAction: "A", Score: 10, SubjectType: "robot", SubjectID: studentID},
		{OperationID: "b7", Category: "expiry", Title: "T", Reason: "R", SuggestedAction: "A", Score: 10, SubjectType: "student", SubjectID: "bad"},
	} {
		if _, err := svc.CreateRisk(ctx, testTenant, testBranch, actor, in); !errors.Is(err, ErrInvalid) {
			t.Fatalf("bad risk %s: %v", in.OperationID, err)
		}
	}
	// Audit detail names the record and category, never the free-text reason.
	state, err := svc.Store.Load(ctx, testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	for _, event := range state.Audit {
		if strings.Contains(event.Detail, "Student absent 5 days") || strings.Contains(event.Detail, "Renewed copy") {
			t.Fatalf("audit leaked free text: %+v", event)
		}
	}
}

func TestAnomalyDetectionRankingAndReview(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	actor := "principal-1"

	// Below threshold is refused and appends nothing.
	if _, err := svc.DetectAnomaly(ctx, testTenant, testBranch, actor, AnomalyInput{
		OperationID: "an-low", Kind: "unusual_cash", Observed: 105, Baseline: 100, ThresholdPercent: 20,
	}); !isRule(err, "below_threshold") {
		t.Fatalf("below threshold: %v", err)
	}
	small, err := svc.DetectAnomaly(ctx, testTenant, testBranch, actor, AnomalyInput{
		OperationID: "an-1", Kind: "waiver_outside_policy", Observed: 145, Baseline: 100, ThresholdPercent: 20,
		SubjectRef: "Class 8-A", Detail: "Three waivers above policy.",
	})
	if err != nil {
		t.Fatalf("anomaly: %v", err)
	}
	if small.DeviationPercent != 45 || small.Score != 45 || small.Status != AnomalyOpen || small.Explanation == "" {
		t.Fatalf("anomaly fields: %+v", small)
	}
	if !strings.Contains(small.Explanation, "45%") || !strings.Contains(small.Explanation, "145 vs 100") {
		t.Fatalf("explanation: %s", small.Explanation)
	}
	replay, err := svc.DetectAnomaly(ctx, testTenant, testBranch, actor, AnomalyInput{
		OperationID: "an-1", Kind: "waiver_outside_policy", Observed: 145, Baseline: 100, ThresholdPercent: 20,
		SubjectRef: "Class 8-A", Detail: "Three waivers above policy.",
	})
	if err != nil || replay.ID != small.ID {
		t.Fatalf("anomaly replay: %+v %v", replay, err)
	}
	big, err := svc.DetectAnomaly(ctx, testTenant, testBranch, actor, AnomalyInput{
		OperationID: "an-2", Kind: "salary_variance", Observed: 250, Baseline: 100, ThresholdPercent: 30,
	})
	if err != nil || big.DeviationPercent != 150 || big.Score != 100 {
		t.Fatalf("big anomaly: %+v %v", big, err)
	}
	// Zero baseline: anything observed scores 100, nothing observed is below threshold.
	if _, err := svc.DetectAnomaly(ctx, testTenant, testBranch, actor, AnomalyInput{
		OperationID: "an-zero", Kind: "mass_export", Observed: 0, Baseline: 0, ThresholdPercent: 50,
	}); !isRule(err, "below_threshold") {
		t.Fatalf("zero baseline: %v", err)
	}
	zero, err := svc.DetectAnomaly(ctx, testTenant, testBranch, actor, AnomalyInput{
		OperationID: "an-zero-2", Kind: "mass_export", Observed: 40, Baseline: 0, ThresholdPercent: 50,
	})
	if err != nil || zero.DeviationPercent != 100 {
		t.Fatalf("zero baseline anomaly: %+v %v", zero, err)
	}

	view, err := svc.Overview(ctx, testTenant, testBranch, actor)
	if err != nil || len(view.Anomalies) != 3 || view.OpenAnomalies != 3 {
		t.Fatalf("anomalies: %+v %v", view.Anomalies, err)
	}
	if view.Anomalies[0].ID != big.ID || view.Anomalies[0].Score < view.Anomalies[1].Score {
		t.Fatalf("anomalies not ranked: %+v", view.Anomalies)
	}

	reviewed, err := svc.ReviewAnomaly(ctx, testTenant, testBranch, actor, small.ID, AnomalyReviewInput{
		OperationID: "ar-1", Decision: AnomalyAcknowledged, Note: "Checked with the accountant.",
	})
	if err != nil || reviewed.Status != AnomalyAcknowledged || len(reviewed.Reviews) != 1 {
		t.Fatalf("review: %+v %v", reviewed, err)
	}
	replayReview, err := svc.ReviewAnomaly(ctx, testTenant, testBranch, actor, small.ID, AnomalyReviewInput{
		OperationID: "ar-1", Decision: AnomalyAcknowledged, Note: "Checked with the accountant.",
	})
	if err != nil || len(replayReview.Reviews) != 1 {
		t.Fatalf("review replay: %+v %v", replayReview, err)
	}
	dismissed, err := svc.ReviewAnomaly(ctx, testTenant, testBranch, actor, small.ID, AnomalyReviewInput{
		OperationID: "ar-2", Decision: AnomalyDismissed, Note: "Policy update approved by the board.",
	})
	if err != nil || dismissed.Status != AnomalyDismissed || len(dismissed.Reviews) != 2 {
		t.Fatalf("second review: %+v %v", dismissed, err)
	}
	if _, err := svc.ReviewAnomaly(ctx, testTenant, testBranch, actor, small.ID, AnomalyReviewInput{
		OperationID: "ar-bad", Decision: "ignored", Note: "x",
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad decision: %v", err)
	}
	if _, err := svc.ReviewAnomaly(ctx, testTenant, testBranch, actor, "88888888-8888-8888-8888-888888888888", AnomalyReviewInput{
		OperationID: "ar-missing", Decision: AnomalyDismissed, Note: "x",
	}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing anomaly: %v", err)
	}
	view, err = svc.Overview(ctx, testTenant, testBranch, actor)
	if err != nil || view.OpenAnomalies != 2 {
		t.Fatalf("open anomalies after review: %d %v", view.OpenAnomalies, err)
	}
	if view.Anomalies[len(view.Anomalies)-1].ID != small.ID {
		t.Fatalf("reviewed anomaly must rank after open alerts: %+v", view.Anomalies)
	}

	for _, in := range []AnomalyInput{
		{OperationID: "b1", Kind: "vibes", Observed: 200, Baseline: 100, ThresholdPercent: 20},
		{OperationID: "b2", Kind: "unusual_cash", Observed: -1, Baseline: 100, ThresholdPercent: 20},
		{OperationID: "b3", Kind: "unusual_cash", Observed: 200, Baseline: -5, ThresholdPercent: 20},
		{OperationID: "b4", Kind: "unusual_cash", Observed: 200, Baseline: 100, ThresholdPercent: 0},
		{OperationID: "b5", Kind: "unusual_cash", Observed: 200, Baseline: 100, ThresholdPercent: 101},
	} {
		if _, err := svc.DetectAnomaly(ctx, testTenant, testBranch, actor, in); !errors.Is(err, ErrInvalid) {
			t.Fatalf("bad anomaly %s: %v", in.OperationID, err)
		}
	}
}

func TestPrincipalHTTPPermissionsAndBranchScope(t *testing.T) {
	_, svc, _ := newService()
	ctx := context.Background()
	if _, err := svc.RecordMetric(ctx, testTenant, testBranch, "principal-1", metricInput("seed-m", "attendance_rate", 92, "percent")); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.CreateRisk(ctx, testTenant, testBranch, "principal-1", RiskInput{
		OperationID: "seed-r", Category: "fee_arrears", Title: "Arrears rising", Reason: "Dues above target.",
		SuggestedAction: "Review the defaulter list.", Score: 60,
	}); err != nil {
		t.Fatal(err)
	}

	// Read-only role gets the dashboard but cannot write.
	reader := handlerFor(principal(testTenant, "auditor-1", []string{testBranch}, ActionRead), svc)
	status, body := call(t, reader, http.MethodGet, "/v1/principal?branchId="+testBranch, nil)
	if status != http.StatusOK {
		t.Fatalf("reader overview status %d: %v", status, body)
	}
	view := asMap(t, body)
	if len(view["metrics"].([]any)) != 1 || len(view["risks"].([]any)) != 1 {
		t.Fatalf("reader view: %v", view)
	}
	if status, _ := call(t, reader, http.MethodPost, "/v1/principal/metrics", MetricInput{
		BranchID: testBranch, OperationID: "t-m", Key: "app_reach", Label: "App reach", Value: 50, Unit: "percent",
		PeriodDate: "2027-03-10", Definition: "d", SourceTables: []string{"t"},
	}); status != http.StatusForbidden {
		t.Fatalf("reader write status %d", status)
	}

	// No permission is refused; a platform token is refused.
	nobody := handlerFor(principal(testTenant, "guardian-1", []string{testBranch}), svc)
	if status, _ := call(t, nobody, http.MethodGet, "/v1/principal?branchId="+testBranch, nil); status != http.StatusForbidden {
		t.Fatalf("no permission status %d", status)
	}
	platform := handlerFor(&httpx.Principal{Subject: "super-1", Platform: true, Permissions: []string{"*"}}, svc)
	if status, _ := call(t, platform, http.MethodGet, "/v1/principal?branchId="+testBranch, nil); status != http.StatusForbidden {
		t.Fatalf("platform status %d", status)
	}
	// Branch scope: a token limited to another branch is refused.
	outOfScope := handlerFor(principal(testTenant, "principal-1", []string{otherBranch}, "*"), svc)
	if status, _ := call(t, outOfScope, http.MethodGet, "/v1/principal?branchId="+testBranch, nil); status != http.StatusForbidden {
		t.Fatalf("other branch read status %d", status)
	}
	if status, _ := call(t, outOfScope, http.MethodPost, "/v1/principal/risks", RiskInput{
		BranchID: testBranch, OperationID: "x", Category: "other", Title: "T", Reason: "R", SuggestedAction: "A", Score: 10,
	}); status != http.StatusForbidden {
		t.Fatalf("other branch write status %d", status)
	}

	// Full flow with write permission.
	owner := handlerFor(principal(testTenant, "principal-1", []string{testBranch}, ActionRead, ActionWrite), svc)
	status, body = call(t, owner, http.MethodPost, "/v1/principal/metrics", MetricInput{
		OperationID: "h-m", BranchID: testBranch, Key: "collection_today", Label: "Fees collected today",
		Value: 84250000, Unit: "minor_units", PeriodDate: "2027-03-10",
		Definition: "Sum of posted receipts for the branch day.", SourceTables: []string{"school.fee_ledger"},
	})
	if status != http.StatusCreated {
		t.Fatalf("metric create status %d: %v", status, body)
	}
	if asMap(t, body)["unit"] != "minor_units" || asMap(t, body)["freshness"] != FreshnessFresh {
		t.Fatalf("metric response: %v", body)
	}
	status, body = call(t, owner, http.MethodPost, "/v1/principal/attention", AttentionInput{
		OperationID: "h-a", BranchID: testBranch, ClassName: "Class 7-B", Reason: "Attendance not marked yet.",
	})
	if status != http.StatusCreated {
		t.Fatalf("attention status %d: %v", status, body)
	}
	status, body = call(t, owner, http.MethodPost, "/v1/principal/risks", RiskInput{
		OperationID: "h-r", BranchID: testBranch, Category: "cash_mismatch", Title: "Counter variance",
		Reason: "Evening count is short.", SuggestedAction: "Verify the slips.", Score: 75, OwnerCall: true,
	})
	if status != http.StatusCreated {
		t.Fatalf("risk status %d: %v", status, body)
	}
	riskID := asMap(t, body)["id"].(string)
	status, body = call(t, owner, http.MethodPost, "/v1/principal/risks/"+riskID+"/resolve", RiskResolveInput{
		OperationID: "h-rr", BranchID: testBranch, Note: "Slip was missing; count agrees.",
	})
	if status != http.StatusOK || asMap(t, body)["status"] != RiskResolved {
		t.Fatalf("resolve status %d: %v", status, body)
	}
	if status, _ := call(t, owner, http.MethodPost, "/v1/principal/risks/"+riskID+"/resolve", RiskResolveInput{
		OperationID: "h-rr2", BranchID: testBranch, Note: "Again.",
	}); status != http.StatusConflict {
		t.Fatalf("double resolve status %d", status)
	}
	status, body = call(t, owner, http.MethodPost, "/v1/principal/anomalies", AnomalyInput{
		OperationID: "h-an", BranchID: testBranch, Kind: "edit_after_close", Observed: 12, Baseline: 2, ThresholdPercent: 50,
	})
	if status != http.StatusCreated {
		t.Fatalf("anomaly status %d: %v", status, body)
	}
	anomalyID := asMap(t, body)["id"].(string)
	status, body = call(t, owner, http.MethodPost, "/v1/principal/anomalies/"+anomalyID+"/review", AnomalyReviewInput{
		OperationID: "h-ar", BranchID: testBranch, Decision: AnomalyAcknowledged, Note: "Reviewed with the accountant.",
	})
	if status != http.StatusOK || asMap(t, body)["status"] != AnomalyAcknowledged {
		t.Fatalf("review status %d: %v", status, body)
	}
	if status, _ := call(t, owner, http.MethodPost, "/v1/principal/anomalies", AnomalyInput{
		OperationID: "h-low", BranchID: testBranch, Kind: "unusual_cash", Observed: 101, Baseline: 100, ThresholdPercent: 20,
	}); status != http.StatusConflict {
		t.Fatalf("below threshold status %d", status)
	}
	if status, _ := call(t, owner, http.MethodPost, "/v1/principal/metrics", map[string]any{"unknown": true}); status != http.StatusBadRequest {
		t.Fatalf("unknown field status %d", status)
	}
	if status, _ := call(t, owner, http.MethodGet, "/v1/principal?branchId=bad", nil); status != http.StatusBadRequest {
		t.Fatalf("bad branch status %d", status)
	}
}
