//go:build integration

package safety

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedSafetyBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Safety Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "sf"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresSafetyPersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedSafetyBranch(t, owner, tenant)
	otherBranch := seedSafetyBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()

	incidentInput := IncidentInput{
		OperationID: "pg-inc", Kind: "injury", Severity: "medium", Title: "PG Incident", Description: "Persisted incident.",
	}
	incident, err := svc.RecordIncident(ctx, tenant, branch, "safe-1", incidentInput)
	if err != nil {
		t.Fatalf("incident: %v", err)
	}
	pc, err := svc.OpenProtectionCase(ctx, tenant, branch, "safe-1", ProtectionInput{
		OperationID: "pg-case", StudentID: "s-1", Concern: "PG concern", Severity: "high", SafeguardingLead: "Ms Lead",
	})
	if err != nil {
		t.Fatalf("case: %v", err)
	}
	if _, err := svc.RecordHealthConsent(ctx, tenant, branch, "safe-1", ConsentInput{
		OperationID: "pg-consent", StudentID: "s-1", GuardianID: "g-1", Granted: true,
	}); err != nil {
		t.Fatalf("consent: %v", err)
	}
	visit, err := svc.RecordHealthVisit(ctx, tenant, branch, "safe-1", HealthVisitInput{
		OperationID: "pg-visit", StudentID: "s-1", Complaint: "Headache", Care: "Rest",
	})
	if err != nil {
		t.Fatalf("visit: %v", err)
	}

	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer restarted.Close()
	restartedSvc := &Service{Store: restarted, Now: func() time.Time { return now }}
	view, err := restartedSvc.Overview(ctx, tenant, branch, "safe-1", fullSections())
	if err != nil {
		t.Fatalf("overview after restart: %v", err)
	}
	if len(view.Incidents) != 1 || view.Incidents[0].ID != incident.ID || len(view.ProtectionCases) != 1 ||
		view.ProtectionCases[0].ID != pc.ID || len(view.HealthVisits) != 1 || view.HealthVisits[0].ID != visit.ID {
		t.Fatalf("persisted view = %+v", view)
	}
	replayed, err := restartedSvc.RecordIncident(ctx, tenant, branch, "safe-1", incidentInput)
	if err != nil || replayed.ID != incident.ID {
		t.Fatalf("incident replay after restart = %+v err=%v", replayed, err)
	}
	view, _ = restartedSvc.Overview(ctx, tenant, branch, "safe-1", fullSections())
	if len(view.Incidents) != 1 {
		t.Fatalf("replay duplicated incident: %+v", view.Incidents)
	}
	// Access log recorded each restricted read across both calls.
	if view.AccessCount != 8 {
		t.Fatalf("access count = %d, want 8", view.AccessCount)
	}

	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "safe-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	other, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(other.Incidents) != 0 || len(other.Operations) != 0 {
		t.Fatalf("other branch = %+v err=%v", other, err)
	}
	if otherTenantState, err := restarted.Load(ctx, otherTenant, branch); err != nil || len(otherTenantState.Incidents) != 0 {
		t.Fatalf("other tenant = %+v err=%v", otherTenantState, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.safety_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.safety_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, otherBranch); err != nil {
		t.Fatalf("branch context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.safety_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-branch visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, tenant, branch); err != nil {
		t.Fatalf("tenant context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.safety_state`).Scan(&visible); err != nil || visible != 1 {
		t.Fatalf("tenant visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM school.safety_state`); err == nil {
		t.Fatalf("runtime delete succeeded")
	}
}
