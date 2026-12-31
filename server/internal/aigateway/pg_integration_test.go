//go:build integration

package aigateway

import (
	"context"
	"database/sql"
	"testing"
	"time"

	"campuscore/server/internal/ai"
	"campuscore/server/internal/aigovsemantic"
	"campuscore/server/internal/testsupport"
)

func seedCopilotBranch(t *testing.T, db *sql.DB, tenant string) string {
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
		VALUES ($1::uuid, $2::uuid, $3, 'Copilot Test Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "cp"+branch[:7]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func countCopilotRows(t *testing.T, db *sql.DB, query string, args ...any) int {
	t.Helper()
	var n int
	if err := db.QueryRow(query, args...).Scan(&n); err != nil {
		t.Fatalf("count %q: %v", query, err)
	}
	return n
}

func TestPostgresCopilotAskOrderPlanLifecycleAndSkills(t *testing.T) {
	rawURL := testsupport.URL(t)
	ownerDB := testsupport.Open(t, rawURL)
	defer ownerDB.Close()
	tenant := testsupport.UUID()
	branch := seedCopilotBranch(t, ownerDB, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()

	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	layer := &semantic.Layer{
		Store: semantic.NewMemoryStore([]semantic.Row{
			{Branch: branch, StudentID: testsupport.UUID(), Name: "Ayesha Fake", Class: "7-B", Status: "active", DueMinor: 500000, Sessions: 10, Present: 9, AttendancePct: 90},
			{Branch: branch, StudentID: testsupport.UUID(), Name: "Hassan Fake", Class: "7-B", Status: "active", DueMinor: 250000, Sessions: 10, Present: 8, AttendancePct: 80},
		}, map[string]int{"enquiry": 1}),
		Now: func() time.Time { return now },
	}
	svc := &Service{
		Store:      store,
		Semantic:   layer,
		Governance: stubGovernance{status: ai.StatusView{Enabled: true, Fallback: "local"}},
		Now:        func() time.Time { return now },
	}
	ctx := context.Background()
	caller := Caller{
		ID: "accountant-pg", Roles: []string{"accountant"},
		Permissions: []string{"ai.read", "ai.use", "fees.voucher.read", "students.read"},
		Branches:    []string{branch},
	}
	manager := Caller{ID: "owner-pg", Roles: []string{"tenant_admin"}, Permissions: []string{"*"}, TenantAdmin: true}

	// A read-only question commits the thread, both messages, the operation
	// and the audit trail together.
	firstInput := AskInput{OperationID: "pg-cop-ask-1", Question: "Who has fee due in 7-B?"}
	first, err := svc.Ask(ctx, tenant, branch, caller, firstInput)
	if err != nil {
		t.Fatalf("ask: %v", err)
	}
	if first.Answer.Refused || first.Answer.Abstained || first.Answer.Metric != semantic.MetricFeeDues {
		t.Fatalf("first answer = %+v", first.Answer)
	}
	if first.Answer.RowCount != 2 || first.Answer.Fallback != FallbackLocal {
		t.Fatalf("first answer rows/fallback = %d/%s", first.Answer.RowCount, first.Answer.Fallback)
	}

	// Question and answer share one created_at. seq must keep the answer after
	// the question on read.
	view, err := svc.Thread(ctx, tenant, branch, caller, first.ThreadID)
	if err != nil {
		t.Fatalf("thread: %v", err)
	}
	if len(view.Messages) != 2 {
		t.Fatalf("messages after first ask = %d", len(view.Messages))
	}
	if view.Messages[0].ID != first.UserMessage.ID || view.Messages[0].Role != MessageUser ||
		view.Messages[1].ID != first.Answer.ID || view.Messages[1].Role != MessageAssistant {
		t.Fatalf("message order after first ask = %+v", view.Messages)
	}
	if view.Messages[1].Answer == nil || view.Messages[1].Answer.Text == "" {
		t.Fatalf("stored assistant answer = %+v", view.Messages[1])
	}

	// Replaying the same operation returns the same result and adds no rows.
	replayFirst, err := svc.Ask(ctx, tenant, branch, caller, firstInput)
	if err != nil || replayFirst.Answer.ID != first.Answer.ID {
		t.Fatalf("replay ask = %+v err=%v", replayFirst.Answer, err)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_messages WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND thread_id=$3::uuid`, tenant, branch, first.ThreadID); n != 2 {
		t.Fatalf("messages after replay = %d", n)
	}

	// A reminder request prepares a plan and never queues anything by itself.
	second, err := svc.Ask(ctx, tenant, branch, caller, AskInput{
		OperationID: "pg-cop-ask-2", ThreadID: first.ThreadID, Question: "Send fee reminders to 7-B defaulters",
	})
	if err != nil {
		t.Fatalf("plan ask: %v", err)
	}
	if second.Answer.ActionPlan == nil || second.Answer.ActionPlan.Status != PlanPrepared {
		t.Fatalf("plan answer = %+v", second.Answer)
	}
	plan := *second.Answer.ActionPlan
	if plan.TargetCount != 2 || len(plan.Targets) != 2 {
		t.Fatalf("plan targets = %+v", plan)
	}
	view, err = svc.Thread(ctx, tenant, branch, caller, first.ThreadID)
	if err != nil {
		t.Fatalf("thread after plan ask: %v", err)
	}
	if len(view.Messages) != 4 {
		t.Fatalf("messages after plan ask = %d", len(view.Messages))
	}
	for i, message := range view.Messages {
		wantRole := MessageUser
		if i%2 == 1 {
			wantRole = MessageAssistant
		}
		if message.Role != wantRole {
			t.Fatalf("message %d role = %s, want %s", i, message.Role, wantRole)
		}
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(DISTINCT seq) FROM school.copilot_messages WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND thread_id=$3::uuid AND seq > 0`, tenant, branch, first.ThreadID); n != 4 {
		t.Fatalf("distinct message sequence numbers = %d", n)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_action_events WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND plan_id=$3::uuid`, tenant, branch, plan.ID); n != 0 {
		t.Fatalf("action events before approval = %d", n)
	}

	// Only the asker approves, and approval queues both targets once.
	if _, err := svc.Decide(ctx, tenant, branch, manager, plan.ID, DecisionInput{OperationID: "pg-cop-decision-owner", Decision: "approve"}); err == nil {
		t.Fatal("non-asker approval succeeded")
	}
	decideInput := DecisionInput{OperationID: "pg-cop-decision-1", Decision: "approve"}
	executed, err := svc.Decide(ctx, tenant, branch, caller, plan.ID, decideInput)
	if err != nil {
		t.Fatalf("decide: %v", err)
	}
	if executed.Status != PlanExecuted || executed.ApprovedBy != caller.ID || executed.DecidedAt == "" {
		t.Fatalf("executed plan = %+v", executed)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_action_events WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND plan_id=$3::uuid AND event='queued'`, tenant, branch, plan.ID); n != 2 {
		t.Fatalf("queued events = %d", n)
	}
	replayDecision, err := svc.Decide(ctx, tenant, branch, caller, plan.ID, decideInput)
	if err != nil || replayDecision.Status != PlanExecuted || replayDecision.Version != executed.Version {
		t.Fatalf("replay decision = %+v err=%v", replayDecision, err)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_operations WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND kind='copilot.plan.decision'`, tenant, branch); n != 1 {
		t.Fatalf("decision operations = %d", n)
	}

	// Undo queues the compensating cancelled events and keeps every prior row.
	undone, err := svc.Undo(ctx, tenant, branch, caller, plan.ID, UndoInput{OperationID: "pg-cop-undo-1"})
	if err != nil {
		t.Fatalf("undo: %v", err)
	}
	if undone.Status != PlanUndone || undone.UndoneAt == "" {
		t.Fatalf("undone plan = %+v", undone)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_action_events WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND plan_id=$3::uuid AND event='cancelled'`, tenant, branch, plan.ID); n != 2 {
		t.Fatalf("cancelled events = %d", n)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_audit WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND action='copilot.plan.undone'`, tenant, branch); n != 1 {
		t.Fatalf("undo audit rows = %d", n)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_audit WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND action='copilot.plan.prepared'`, tenant, branch); n != 1 {
		t.Fatalf("prepared audit rows = %d", n)
	}

	// Skill overrides persist in the versioned branch state document.
	skillInput := SkillInput{
		OperationID: "pg-cop-skill-1", Key: "pg_accountant_followup", Name: "Accountant follow-up",
		Description: "Remind fee defaulters.", Prompt: "Send fee reminders to 7-B defaulters",
		Roles: []string{"accountant"}, Metrics: []string{semantic.MetricFeeDues},
		Actions: []string{semantic.ActionSendReminders}, Enabled: true, ConfidenceThreshold: 80,
	}
	saved, err := svc.UpsertSkill(ctx, tenant, branch, manager, skillInput)
	if err != nil {
		t.Fatalf("upsert skill: %v", err)
	}
	if saved.Version != 1 || !saved.Enabled || saved.ConfidenceThreshold != 80 {
		t.Fatalf("saved skill = %+v", saved)
	}
	overview, err := svc.Overview(ctx, tenant, branch, caller)
	if err != nil {
		t.Fatalf("overview: %v", err)
	}
	visible := false
	for _, skill := range overview.Skills {
		if skill.Key == saved.Key {
			visible = true
		}
	}
	if !visible {
		t.Fatalf("saved skill is not visible in overview: %+v", overview.Skills)
	}
	if len(overview.ManageSkills) != 0 {
		t.Fatalf("caller without ai.manage saw manageSkills: %+v", overview.ManageSkills)
	}

	skillInput.OperationID = "pg-cop-skill-2"
	skillInput.Enabled = false
	disabled, err := svc.UpsertSkill(ctx, tenant, branch, manager, skillInput)
	if err != nil {
		t.Fatalf("disable skill: %v", err)
	}
	if disabled.Version != 2 || disabled.Enabled {
		t.Fatalf("disabled skill = %+v", disabled)
	}
	overview, err = svc.Overview(ctx, tenant, branch, caller)
	if err != nil {
		t.Fatalf("overview after disable: %v", err)
	}
	for _, skill := range overview.Skills {
		if skill.Key == saved.Key {
			t.Fatalf("disabled skill still visible: %+v", skill)
		}
	}
	managerOverview, err := svc.Overview(ctx, tenant, branch, manager)
	if err != nil {
		t.Fatalf("manager overview: %v", err)
	}
	foundManaged := false
	for _, skill := range managerOverview.ManageSkills {
		if skill.Key == saved.Key && !skill.Enabled && skill.Version == 2 {
			foundManaged = true
		}
	}
	if !foundManaged {
		t.Fatalf("manager did not see disabled skill: %+v", managerOverview.ManageSkills)
	}
	if n := countCopilotRows(t, ownerDB, `SELECT count(*) FROM school.copilot_state WHERE tenant_id=$1::uuid AND branch_id=$2::uuid AND version=2`, tenant, branch); n != 1 {
		t.Fatalf("copilot_state version rows = %d", n)
	}
}
