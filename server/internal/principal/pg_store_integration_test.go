//go:build integration

package principal

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedPrincipalBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Principal Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "pr"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresPrincipalPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedPrincipalBranch(t, owner, tenant)
	otherBranch := seedPrincipalBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	metric, err := svc.RecordMetric(ctx, tenant, branch, "principal-pg", MetricInput{
		OperationID: "pg-m-1", Key: "attendance_rate", Label: "Attendance today", Value: 93, Unit: "percent",
		PeriodDate: "2027-03-10", Definition: "Present share of enrolled students.",
		SourceTables: []string{"school.attendance_events"},
	})
	if err != nil {
		t.Fatalf("metric: %v", err)
	}
	replayMetric, err := svc.RecordMetric(ctx, tenant, branch, "principal-pg", MetricInput{
		OperationID: "pg-m-1", Key: "attendance_rate", Label: "Attendance today", Value: 93, Unit: "percent",
		PeriodDate: "2027-03-10", Definition: "Present share of enrolled students.",
		SourceTables: []string{"school.attendance_events"},
	})
	if err != nil || replayMetric.ID != metric.ID {
		t.Fatalf("metric replay: %+v %v", replayMetric, err)
	}
	attention, err := svc.AddAttention(ctx, tenant, branch, "principal-pg", AttentionInput{
		OperationID: "pg-a-1", ClassName: "Class 7-B", Reason: "Attendance not marked yet.",
	})
	if err != nil {
		t.Fatalf("attention: %v", err)
	}
	replayAttention, err := svc.AddAttention(ctx, tenant, branch, "principal-pg", AttentionInput{
		OperationID: "pg-a-1", ClassName: "Class 7-B", Reason: "Attendance not marked yet.",
	})
	if err != nil || replayAttention.ID != attention.ID {
		t.Fatalf("attention replay: %+v %v", replayAttention, err)
	}
	risk, err := svc.CreateRisk(ctx, tenant, branch, "principal-pg", RiskInput{
		OperationID: "pg-r-1", Category: "repeated_absence", Title: "Repeated absence",
		Reason: "Five consecutive absences.", SuggestedAction: "Call the guardian today.",
		Score: 80, OwnerCall: true,
	})
	if err != nil {
		t.Fatalf("risk: %v", err)
	}
	if _, err := svc.ResolveRisk(ctx, tenant, branch, "principal-pg", risk.ID, RiskResolveInput{
		OperationID: "pg-rr-1", Note: "Guardian contacted.",
	}); err != nil {
		t.Fatalf("resolve risk: %v", err)
	}
	anomaly, err := svc.DetectAnomaly(ctx, tenant, branch, "principal-pg", AnomalyInput{
		OperationID: "pg-an-1", Kind: "unusual_cash", Observed: 180, Baseline: 100, ThresholdPercent: 25,
	})
	if err != nil {
		t.Fatalf("anomaly: %v", err)
	}
	if _, err := svc.ReviewAnomaly(ctx, tenant, branch, "principal-pg", anomaly.ID, AnomalyReviewInput{
		OperationID: "pg-ar-1", Decision: AnomalyAcknowledged, Note: "Reviewed with the cashier.",
	}); err != nil {
		t.Fatalf("review anomaly: %v", err)
	}

	view, err := svc.Overview(ctx, tenant, branch, "auditor-pg")
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(view.Metrics) != 1 || view.Metrics[0].Value != 93 || len(view.AttentionClasses) != 1 {
		t.Fatalf("persisted metrics and attention: %+v", view)
	}
	if len(view.Risks) != 1 || view.Risks[0].Status != RiskResolved || len(view.Risks[0].Events) != 1 {
		t.Fatalf("persisted risk: %+v", view.Risks)
	}
	if len(view.Anomalies) != 1 || view.Anomalies[0].Status != AnomalyAcknowledged || view.Anomalies[0].DeviationPercent != 80 {
		t.Fatalf("persisted anomaly: %+v", view.Anomalies)
	}
	if view.HealthScore != 93 || view.AuditCount == 0 {
		t.Fatalf("derived health score and audit: %+v", view)
	}
	// Freshness moves to stale as the clock advances.
	now = now.Add(staleAfter + time.Minute)
	staleView, err := svc.Overview(ctx, tenant, branch, "auditor-pg")
	if err != nil || staleView.StaleMetrics != 1 || !staleView.Metrics[0].Stale {
		t.Fatalf("stale metric: %+v %v", staleView.Metrics, err)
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
	if err != nil || len(empty.Metrics) != 0 || empty.Version != 0 {
		t.Fatalf("other branch load: %+v %v", empty, err)
	}
	if _, err := svc.RecordMetric(ctx, otherTenant, branch, "principal-pg", MetricInput{
		OperationID: "pg-cross", Key: "attendance_rate", Label: "Attendance", Value: 50, Unit: "percent",
		PeriodDate: "2027-03-10", Definition: "Cross tenant.", SourceTables: []string{"t"},
	}); err == nil {
		t.Fatal("cross-tenant write must fail RLS")
	}
}
