//go:build integration

package ai

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedAIBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'AI Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "ai"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresAIPersistenceReplayBudgetAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedAIBranch(t, owner, tenant)
	otherBranch := seedAIBranch(t, owner, tenant)
	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	ctx := context.Background()
	caller := Caller{ID: "principal-pg", Roles: []string{"principal"}}

	if _, err := svc.ConfigureSettings(ctx, tenant, branch, "principal-pg", SettingsInput{
		OperationID: "pg-set", RedactionRules: []string{"Sample Student"},
	}); err != nil {
		t.Fatalf("settings: %v", err)
	}
	provider, err := svc.UpsertProvider(ctx, tenant, branch, "principal-pg", ProviderInput{
		OperationID: "pg-prov", Name: "Metered", Mode: ModeLocal, Adapter: AdapterLocalRules,
		Model: "metered-v1", InputMinorPer1k: 1000, OutputMinorPer1k: 1000, Enabled: true,
	})
	if err != nil {
		t.Fatalf("provider: %v", err)
	}
	if _, err := svc.UpsertSkill(ctx, tenant, branch, "principal-pg", SkillInput{
		OperationID: "pg-skill", Key: "attendance_summary", Name: "Attendance summary",
		Roles: []string{"principal"}, DataScopes: []string{"attendance"}, ProviderID: provider.ID,
		MonthlyBudgetMinor: 100000, Enabled: true,
	}); err != nil {
		t.Fatalf("skill: %v", err)
	}
	invoke := InvokeInput{
		OperationID: "pg-inv", Skill: "attendance_summary",
		Prompt: "Student: Ali Raza, phone 0300-1234567. Summarise attendance for Sample Student.",
	}
	first, err := svc.Invoke(ctx, tenant, branch, caller, invoke)
	if err != nil {
		t.Fatalf("invoke: %v", err)
	}
	if first.Draft.Status != DraftPending || first.Usage.CostMinor <= 0 || first.Usage.Month != "2027-03" {
		t.Fatalf("invoke result: %+v", first)
	}
	replay, err := svc.Invoke(ctx, tenant, branch, caller, invoke)
	if err != nil || replay.Draft.ID != first.Draft.ID {
		t.Fatalf("replay: %+v %v", replay, err)
	}
	reviewed, err := svc.ReviewDraft(ctx, tenant, branch, "principal-pg", first.Draft.ID, ReviewInput{
		OperationID: "pg-rev", Decision: "approve", Note: "Checked.",
	})
	if err != nil || reviewed.Status != DraftApproved {
		t.Fatalf("review: %+v %v", reviewed, err)
	}
	// A fresh service over the same store sees the saved records.
	reloaded := &Service{Store: store, Now: func() time.Time { return now }}
	overview, err := reloaded.Overview(ctx, tenant, branch, "auditor-pg")
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	if len(overview.Drafts) != 1 || overview.Drafts[0].Status != DraftApproved || overview.Queue.Approved != 1 ||
		overview.Usage.Calls != 1 || overview.Budget.SpentMinor != first.Usage.CostMinor {
		t.Fatalf("reloaded overview: %+v", overview)
	}
	if (now.Format("2006-01")) != overview.Budget.Month {
		t.Fatalf("budget month: %+v", overview.Budget)
	}
	// Semantic refusals and answers append to the same append-only audit trail.
	if err := store.AppendAudit(ctx, tenant, branch, AuditEvent{
		ID: newID(), Actor: "principal-pg", Action: "ai.semantic.refused", Detail: "reason=unknown_metric", At: now,
	}); err != nil {
		t.Fatalf("append audit: %v", err)
	}
	afterAudit, err := reloaded.Overview(ctx, tenant, branch, "auditor-pg")
	if err != nil || afterAudit.AuditCount != overview.AuditCount+1 {
		t.Fatalf("audit count after append: %d want %d err=%v", afterAudit.AuditCount, overview.AuditCount+1, err)
	}

	// Hard cap persisted: a cap equal to the spend blocks the next call.
	if _, err := svc.ConfigureSettings(ctx, tenant, branch, "principal-pg", SettingsInput{
		OperationID: "pg-cap", MonthlyCapMinor: first.Usage.CostMinor,
	}); err != nil {
		t.Fatalf("cap: %v", err)
	}
	if _, err := svc.Invoke(ctx, tenant, branch, caller, InvokeInput{
		OperationID: "pg-inv-2", Skill: "attendance_summary", Prompt: "Another question.",
	}); err == nil {
		t.Fatal("monthly cap must refuse the next call")
	}

	// Copilot threads persist messages and stay branch scoped.
	thread, err := store.SaveThreadTurn(ctx, tenant, branch, "teacher-pg", "", "Class question", []Message{
		{ID: newID(), Role: "user", Body: map[string]any{"text": "How many students?"}, At: now.Format(time.RFC3339)},
		{ID: newID(), Role: "assistant", Body: map[string]any{"answer": map[string]any{"metric": "student_count"}}, At: now.Format(time.RFC3339)},
	})
	if err != nil || len(thread.Messages) != 2 || thread.ID == "" {
		t.Fatalf("save thread: %+v %v", thread, err)
	}
	threads, err := store.ListThreads(ctx, tenant, branch)
	if err != nil || len(threads) != 1 || threads[0].ID != thread.ID {
		t.Fatalf("list threads: %+v %v", threads, err)
	}
	loadedThread, err := store.LoadThread(ctx, tenant, branch, thread.ID)
	if err != nil || len(loadedThread.Messages) != 2 || loadedThread.Messages[0].Role != "user" {
		t.Fatalf("load thread: %+v %v", loadedThread, err)
	}
	if otherThreads, err := store.ListThreads(ctx, tenant, otherBranch); err != nil || len(otherThreads) != 0 {
		t.Fatalf("other branch threads: %+v %v", otherThreads, err)
	}

	// Optimistic version conflict is reported, not overwritten.
	stale, err := store.LoadConfig(ctx, tenant, branch)
	if err != nil {
		t.Fatal(err)
	}
	fresh, err := store.LoadConfig(ctx, tenant, branch)
	if err != nil {
		t.Fatal(err)
	}
	fresh.Settings.RedactionRules = append(fresh.Settings.RedactionRules, "Conflict Rule")
	if _, err := store.SaveConfig(ctx, tenant, branch, "x", fresh.Version, fresh,
		OperationRecord{ID: "pg-conf-1", Kind: "test.conflict", Hash: "h1", ResultID: "r1"},
		AuditEvent{ID: newID(), Actor: "x", Action: "test.conflict", Detail: "conflict", At: now}); err != nil {
		t.Fatalf("first save: %v", err)
	}
	stale.Settings.RedactionRules = append(stale.Settings.RedactionRules, "Stale Rule")
	if _, err := store.SaveConfig(ctx, tenant, branch, "x", stale.Version, stale,
		OperationRecord{ID: "pg-conf-2", Kind: "test.conflict", Hash: "h2", ResultID: "r2"},
		AuditEvent{ID: newID(), Actor: "x", Action: "test.conflict", Detail: "stale", At: now}); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save: %v", err)
	}

	// Branch and tenant isolation: other branch sees nothing; cross-tenant fails RLS.
	empty, err := store.LoadConfig(ctx, tenant, otherBranch)
	if err != nil || empty.Version != 0 {
		t.Fatalf("other branch config: %+v %v", empty, err)
	}
	emptyData, err := store.LoadOverview(ctx, tenant, otherBranch)
	if err != nil || len(emptyData.Drafts) != 0 || len(emptyData.Usage) != 0 {
		t.Fatalf("other branch overview: %+v %v", emptyData, err)
	}
	if _, err := svc.ConfigureSettings(ctx, otherTenant, branch, "principal-pg", SettingsInput{
		OperationID: "pg-cross", KillSwitch: true,
	}); err == nil {
		t.Fatal("cross-tenant write must fail RLS")
	}
}
