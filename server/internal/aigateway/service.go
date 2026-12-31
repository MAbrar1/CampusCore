package aigateway

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"

	"campuscore/server/internal/aigovsemantic"
	"campuscore/server/internal/aiplan"
)

// Store persists the copilot state, threads, messages, plans, action events,
// audit trail and idempotent operations.
type Store interface {
	LoadState(ctx context.Context, tenant, branch string) (State, error)
	SaveState(ctx context.Context, tenant, branch, actor string, expectedVersion int64, state State, op OperationRecord, event AuditEvent) (State, error)
	FindOperation(ctx context.Context, tenant, branch, opID string) (OperationRecord, bool, error)
	ListThreads(ctx context.Context, tenant, branch, actor string, limit int) ([]Thread, error)
	LoadThread(ctx context.Context, tenant, branch, actor, threadID string) (Thread, []Message, error)
	GetPlan(ctx context.Context, tenant, branch, planID string) (ActionPlan, error)
	CommitAsk(ctx context.Context, tenant, branch string, req AskCommit) error
	CommitDecision(ctx context.Context, tenant, branch string, req DecisionCommit) (ActionPlan, error)
	CommitUndo(ctx context.Context, tenant, branch string, req UndoCommit) (ActionPlan, error)
}

// AskCommit is one atomic ask. The thread, both messages, an optional prepared
// plan, the operation record and the audit trail commit together.
type AskCommit struct {
	Thread           Thread
	NewThread        bool
	UserMessage      Message
	AssistantMessage Message
	Plan             *ActionPlan
	Operation        OperationRecord
	Audit            []AuditEvent
}

// DecisionCommit approves or rejects one prepared plan.
type DecisionCommit struct {
	PlanID          string
	Status          string
	Actor           string
	At              time.Time
	ActionEvents    []ActionEvent
	Operation       OperationRecord
	Audit           AuditEvent
	ExpectedVersion int64
}

// UndoCommit undoes one executed plan.
type UndoCommit struct {
	PlanID          string
	Actor           string
	At              time.Time
	ActionEvents    []ActionEvent
	Operation       OperationRecord
	Audit           AuditEvent
	ExpectedVersion int64
}

// Service runs the copilot gateway.
type Service struct {
	Store      Store
	Semantic   *semantic.Layer
	Governance Governance
	Adapters   map[string]Adapter
	Now        func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) requireStore() error {
	if s == nil || s.Store == nil {
		return ErrStore
	}
	return nil
}

func (s *Service) semantic() (*semantic.Layer, error) {
	if s == nil || s.Semantic == nil || s.Semantic.Store == nil {
		return nil, ErrSemantic
	}
	return s.Semantic, nil
}

func (s *Service) adapterFor(fallback string) Adapter {
	if s == nil || s.Adapters == nil {
		return nil
	}
	if fallback != FallbackCloud && fallback != FallbackLocal {
		return nil
	}
	if adapter, ok := s.Adapters[fallback]; ok && adapter != nil {
		return adapter
	}
	return nil
}

func (s *Service) prepare(tenantID, branchID, actorID, operationID string) (string, string, string, string, error) {
	if err := s.requireStore(); err != nil {
		return "", "", "", "", err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return "", "", "", "", fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	actor := strings.TrimSpace(actorID)
	if actor == "" || len(actor) > 200 {
		return "", "", "", "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	op := strings.TrimSpace(operationID)
	if op == "" || len(op) > 200 {
		return "", "", "", "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return tenant, branch, actor, op, nil
}

func (s *Service) fallbackLevel(ctx context.Context, tenant, branch, actor string) (level string, killSwitch, budgetExceeded bool) {
	level = FallbackSearch
	if s == nil || s.Governance == nil {
		return
	}
	status, budget, err := s.Governance.Status(ctx, tenant, branch, actor)
	if err != nil {
		return
	}
	killSwitch = status.KillSwitch
	budgetExceeded = budget.Exceeded
	if killSwitch || budgetExceeded {
		return FallbackSearch, killSwitch, budgetExceeded
	}
	switch status.Fallback {
	case "cloud":
		return FallbackCloud, false, false
	case "local":
		return FallbackLocal, false, false
	default:
		return FallbackSearch, false, false
	}
}

// Overview returns the copilot screen read model.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string, caller Caller) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return Overview{}, ErrScope
	}
	actor := strings.TrimSpace(caller.ID)
	if actor == "" {
		return Overview{}, fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	state, err := s.Store.LoadState(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	level, killSwitch, budgetExceeded := s.fallbackLevel(ctx, tenant, branch, actor)
	merged := mergedSkills(state)
	visible := make([]Skill, 0, len(merged))
	all := make([]Skill, 0, len(merged))
	for _, skill := range merged {
		all = append(all, skill)
		if skill.Enabled && roleAllowed(skill, caller.Roles) {
			visible = append(visible, skill)
		}
	}
	threads, err := s.Store.ListThreads(ctx, tenant, branch, actor, 10)
	if err != nil {
		return Overview{}, err
	}
	if threads == nil {
		threads = []Thread{}
	}
	view := Overview{
		Fallback: level, KillSwitch: killSwitch, BudgetExceeded: budgetExceeded,
		DefaultThreshold: state.DefaultThreshold, Skills: visible, Threads: threads,
		Metrics: semantic.MetricNames(), ActionKinds: []string{semantic.ActionSendReminders},
		GeneratedAt: s.now().Format(time.RFC3339),
	}
	if caller.has(ActionManage) {
		view.ManageSkills = all
	}
	return view, nil
}

// Thread returns one saved conversation owned by the caller.
func (s *Service) Thread(ctx context.Context, tenantID, branchID string, caller Caller, threadID string) (ThreadView, error) {
	if err := s.requireStore(); err != nil {
		return ThreadView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return ThreadView{}, ErrScope
	}
	actor := strings.TrimSpace(caller.ID)
	if actor == "" {
		return ThreadView{}, fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	threadID = strings.TrimSpace(threadID)
	if !isUUID(threadID) {
		return ThreadView{}, fmt.Errorf("%w: threadId must be a UUID", ErrInvalid)
	}
	thread, messages, err := s.Store.LoadThread(ctx, tenant, branch, actor, threadID)
	if err != nil {
		return ThreadView{}, err
	}
	if messages == nil {
		messages = []Message{}
	}
	return ThreadView{Thread: thread, Messages: messages}, nil
}

func (s *Service) replayAsk(ctx context.Context, tenant, branch, actor, op, wantHash string) (AskResult, bool, error) {
	rec, ok, err := s.Store.FindOperation(ctx, tenant, branch, op)
	if err != nil || !ok {
		return AskResult{}, false, err
	}
	if rec.Kind != "copilot.ask" || rec.Hash != wantHash {
		return AskResult{}, false, ErrOpConflict
	}
	var result AskResult
	if err := json.Unmarshal(rec.Result, &result); err != nil {
		return AskResult{}, false, ErrNotFound
	}
	return result, true, nil
}

// Ask answers a question from permitted records or prepares an action plan.
// Nothing is executed or queued until the asker approves the plan.
func (s *Service) Ask(ctx context.Context, tenantID, branchID string, caller Caller, in AskInput) (AskResult, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, caller.ID, in.OperationID)
	if err != nil {
		return AskResult{}, err
	}
	if !caller.has(ActionUse) {
		return AskResult{}, rule("permission_denied", "You do not have permission to ask the copilot.")
	}
	layer, err := s.semantic()
	if err != nil {
		return AskResult{}, err
	}
	question := strings.TrimSpace(in.Question)
	if len(question) > maxQuestionLen {
		return AskResult{}, fmt.Errorf("%w: question is too long", ErrInvalid)
	}
	threadID := strings.TrimSpace(in.ThreadID)
	if threadID != "" && !isUUID(threadID) {
		return AskResult{}, fmt.Errorf("%w: threadId must be a UUID", ErrInvalid)
	}
	state, err := s.Store.LoadState(ctx, tenant, branch)
	if err != nil {
		return AskResult{}, err
	}
	ensureState(&state)

	skillKey := strings.ToLower(strings.TrimSpace(in.Skill))
	var skill *Skill
	if skillKey != "" {
		skill = findSkill(mergedSkills(state), skillKey)
		if skill == nil {
			return AskResult{}, rule("skill_not_found", "That copilot skill is not configured.")
		}
		if !skill.Enabled {
			return AskResult{}, rule("skill_disabled", "That copilot skill is switched off.")
		}
		if !roleAllowed(*skill, caller.Roles) {
			return AskResult{}, rule("role_not_allowed", "Your role cannot use this copilot skill.")
		}
		question = skill.Prompt
	}
	if question == "" {
		return AskResult{}, fmt.Errorf("%w: question is required", ErrInvalid)
	}
	language := semantic.NormalizeLanguage(in.Language)
	if language == "" {
		language = semantic.DetectLanguage(question)
	}
	inputHash := hashOf(map[string]any{
		"op": "copilot.ask", "question": question, "language": language,
		"skill": skillKey, "threadId": threadID, "actor": actor,
	})
	if result, ok, err := s.replayAsk(ctx, tenant, branch, actor, op, inputHash); err != nil {
		return AskResult{}, err
	} else if ok {
		return result, nil
	}

	now := s.now()
	nowText := now.Format(time.RFC3339)
	var thread Thread
	newThread := false
	if threadID == "" {
		threadID = newID()
		newThread = true
		thread = Thread{
			ID: threadID, Actor: actor, Title: threadTitle(question), Language: language,
			CreatedAt: nowText, UpdatedAt: nowText,
		}
	} else {
		existing, _, err := s.Store.LoadThread(ctx, tenant, branch, actor, threadID)
		if err != nil {
			return AskResult{}, err
		}
		thread = existing
		thread.Language = language
		thread.UpdatedAt = nowText
	}

	level, _, _ := s.fallbackLevel(ctx, tenant, branch, actor)
	principal := caller.principal()
	principal.TenantID = tenant
	parsed := semantic.Interpret(question)

	answer := Answer{
		ID: newID(), ThreadID: threadID, Role: MessageAssistant, Language: language,
		Fallback: level, Sources: []Source{},
	}
	var plan *ActionPlan
	var audits []AuditEvent
	audit := func(action, detail string) {
		audits = append(audits, AuditEvent{ID: newID(), Actor: actor, Action: action, Detail: detail, At: now})
	}
	refuse := func(reason string) {
		answer.Refused = true
		answer.RefusalReason = reason
		answer.Confidence = 0
		answer.Table = nil
		answer.ActionPlan = nil
		if reason == "not_in_dictionary" {
			answer.Refused = false
			answer.Abstained = true
			answer.Text = phrase(language, "abstain_unknown")
		} else {
			answer.Text = phrase(language, "refused_"+reason)
		}
		answer.Sources = []Source{{Kind: "guard", Ref: reason}}
		if answer.Abstained {
			audit("copilot.abstain", "reason=no_plan metric="+parsed.Query.Metric)
		} else {
			audit("copilot.refused", "reason="+reason+" metric="+parsed.Query.Metric+" fallback="+level)
		}
	}

	if skill != nil && !parsed.Forbidden {
		scopeCode := ""
		switch {
		case parsed.Action == semantic.ActionSendReminders:
			if !containsString(skill.Actions, parsed.Action) {
				scopeCode = "action"
			}
		case parsed.Matched:
			if !containsString(skill.Metrics, parsed.Query.Metric) {
				scopeCode = "metric"
			}
		default:
			scopeCode = "prompt"
		}
		if scopeCode != "" {
			return AskResult{}, rule("skill_scope", "That skill may read or prepare only the data it declares.")
		}
	}

	switch {
	case parsed.Forbidden:
		refuse("forbidden_action")
		answer.RefusalReason = "forbidden_action"
		answer.Text = phrase(language, "refused_forbidden_action")
		audits = audits[:0]
		audit("copilot.refused", "reason=forbidden_action action="+parsed.Action+" fallback="+level)
	case parsed.Action == semantic.ActionSendReminders:
		res, err := layer.Run(ctx, principal, parsed.Query)
		if err != nil {
			refuse(refusalReason(err))
		} else {
			answer.Metric = res.Metric
			answer.QueryPlan = res.Plan
			answer.RowCount = res.RowCount
			targets := make([]ActionTarget, 0, len(res.Rows))
			for _, row := range res.Rows {
				if row.DueMinor > 0 && row.StudentID != "" {
					targets = append(targets, ActionTarget{StudentID: row.StudentID, Name: row.Name, DueMinor: row.DueMinor})
				}
			}
			if len(targets) == 0 {
				answer.Text = phrase(language, "plan_none")
				answer.Confidence = 75
				answer.Sources = sourcesFor(res)
				audit("copilot.query", "metric=fee_dues rows=0 confidence=75 fallback="+level)
			} else if err := aiplan.MayExecute(aiplan.Action{Kind: semantic.ActionSendReminders, Targets: len(targets)}, principal); err != nil && !errors.Is(err, aiplan.ErrNeedsApproval) {
				refuse("forbidden_action")
			} else {
				plan = &ActionPlan{
					ID: newID(), ThreadID: threadID, Actor: actor, Kind: semantic.ActionSendReminders,
					Title:   phrase(language, "plan_title"),
					Summary: fmt.Sprintf(phrase(language, "plan_summary"), len(targets), fmtMinor(res.TotalDueMinor)),
					Targets: targets, TargetCount: len(targets), Status: PlanPrepared, CreatedAt: nowText,
				}
				answer.ActionPlan = plan
				answer.Text = phrase(language, "plan_prepared") + " " + plan.Summary
				answer.Confidence = 92
				answer.Sources = sourcesFor(res)
				audit("copilot.query", "metric=fee_dues rows="+fmt.Sprint(res.RowCount)+" confidence=92 fallback="+level)
				audit("copilot.plan.prepared", "kind="+plan.Kind+" targets="+fmt.Sprint(plan.TargetCount))
			}
		}
	case parsed.Matched:
		res, err := layer.Run(ctx, principal, parsed.Query)
		if err != nil {
			refuse(refusalReason(err))
		} else {
			text, table := buildRulesAnswer(language, res)
			confidence := 90
			if res.RowCount == 0 {
				confidence = 75
			}
			answer.Text = text
			answer.Table = table
			answer.Metric = res.Metric
			answer.QueryPlan = res.Plan
			answer.RowCount = res.RowCount
			answer.Confidence = confidence
			answer.Sources = sourcesFor(res)
			if adapter := s.adapterFor(level); adapter != nil {
				response, aerr := adapter.Phrase(ctx, AdapterRequest{
					Question: scrubQuestion(question), Language: language, Metric: res.Metric,
					MetricLabel: res.MetricLabel, RowCount: res.RowCount, TotalDueMinor: res.TotalDueMinor,
					Fallback: level, Facts: factsFor(res),
				})
				if aerr != nil {
					level = FallbackSearch
					answer.Fallback = level
				} else if strings.TrimSpace(response.Text) != "" {
					answer.Text = strings.TrimSpace(response.Text)
					confidence = clampPercent(response.Confidence)
				}
			}
			threshold := state.DefaultThreshold
			if skill != nil && skill.ConfidenceThreshold > 0 {
				threshold = skill.ConfidenceThreshold
			}
			answer.Confidence = confidence
			if confidence < threshold {
				answer.Abstained = true
				answer.Text = phrase(language, "abstain_low_confidence")
				answer.Table = nil
				answer.Sources = []Source{}
				answer.ActionPlan = nil
				audit("copilot.abstain", "reason=low_confidence metric="+res.Metric+" rows="+fmt.Sprint(res.RowCount)+" confidence="+fmt.Sprint(confidence)+" threshold="+fmt.Sprint(threshold))
			} else {
				audit("copilot.query", "metric="+res.Metric+" rows="+fmt.Sprint(res.RowCount)+" confidence="+fmt.Sprint(confidence)+" fallback="+level)
			}
		}
	default:
		answer.Abstained = true
		answer.Text = phrase(language, "abstain_unknown")
		answer.Confidence = 0
		answer.Sources = []Source{}
		audit("copilot.abstain", "reason=no_plan fallback="+level)
	}

	userMessage := Message{ID: newID(), ThreadID: threadID, Role: MessageUser, Language: language, Text: question, CreatedAt: nowText}
	assistantMessage := Message{ID: answer.ID, ThreadID: threadID, Role: MessageAssistant, Language: language, Text: answer.Text, Answer: &answer, CreatedAt: nowText}
	thread.MessageCount = 0
	result := AskResult{ThreadID: threadID, UserMessage: userMessage, Answer: answer}
	rawResult, err := json.Marshal(result)
	if err != nil {
		return AskResult{}, err
	}
	commit := AskCommit{
		Thread: thread, NewThread: newThread, UserMessage: userMessage, AssistantMessage: assistantMessage,
		Plan: plan, Operation: OperationRecord{ID: op, Kind: "copilot.ask", Hash: inputHash, Result: rawResult},
		Audit: audits,
	}
	if err := s.Store.CommitAsk(ctx, tenant, branch, commit); err != nil {
		if errors.Is(err, ErrConflict) || errors.Is(err, ErrOpConflict) {
			if replayed, ok, rerr := s.replayAsk(ctx, tenant, branch, actor, op, inputHash); rerr != nil {
				return AskResult{}, rerr
			} else if ok {
				return replayed, nil
			}
		}
		return AskResult{}, err
	}
	return result, nil
}

func threadTitle(question string) string {
	title := strings.TrimSpace(strings.ReplaceAll(strings.ReplaceAll(question, "\n", " "), "\r", " "))
	if title == "" {
		return "Copilot chat"
	}
	runes := []rune(title)
	if len(runes) > 80 {
		return string(runes[:80])
	}
	return title
}

func containsString(values []string, want string) bool {
	for _, value := range values {
		if strings.EqualFold(strings.TrimSpace(value), strings.TrimSpace(want)) {
			return true
		}
	}
	return false
}

func clampPercent(value int) int {
	if value < 0 {
		return 0
	}
	if value > 100 {
		return 100
	}
	return value
}

// planResultJSON stores the internal actor and version beside the API fields
// so a replayed plan decision or undo returns the same plan as the first call.
func planResultJSON(plan ActionPlan) ([]byte, error) {
	return json.Marshal(struct {
		ActionPlan
		Actor   string `json:"actor"`
		Version int64  `json:"version"`
	}{ActionPlan: plan, Actor: plan.Actor, Version: plan.Version})
}

func decodePlanResult(raw []byte, actor string) (ActionPlan, error) {
	var wire struct {
		ActionPlan
		Actor   string `json:"actor"`
		Version int64  `json:"version"`
	}
	if err := json.Unmarshal(raw, &wire); err != nil {
		return ActionPlan{}, ErrNotFound
	}
	plan := wire.ActionPlan
	plan.Actor = wire.Actor
	if plan.Actor == "" {
		plan.Actor = actor
	}
	plan.Version = wire.Version
	if plan.Version == 0 {
		// Operations written before actor/version were stored: a decision is
		// always version 2 and an undo is always version 3.
		plan.Version = 2
		if plan.Status == PlanUndone {
			plan.Version = 3
		}
	}
	return plan, nil
}

func (s *Service) replayPlan(ctx context.Context, tenant, branch, actor, op, kind, wantHash string) (ActionPlan, bool, error) {
	rec, ok, err := s.Store.FindOperation(ctx, tenant, branch, op)
	if err != nil || !ok {
		return ActionPlan{}, false, err
	}
	if rec.Kind != kind || rec.Hash != wantHash {
		return ActionPlan{}, false, ErrOpConflict
	}
	plan, err := decodePlanResult(rec.Result, actor)
	if err != nil {
		return ActionPlan{}, false, err
	}
	return plan, true, nil
}

// Decide approves or rejects a prepared plan. Approval requires the asker's
// own approval and re-checks aiplan.MayExecute. Rejection has zero side effects.
func (s *Service) Decide(ctx context.Context, tenantID, branchID string, caller Caller, planID string, in DecisionInput) (ActionPlan, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, caller.ID, in.OperationID)
	if err != nil {
		return ActionPlan{}, err
	}
	if !caller.has(ActionUse) {
		return ActionPlan{}, rule("permission_denied", "You do not have permission to decide a copilot plan.")
	}
	planID = strings.TrimSpace(planID)
	if !isUUID(planID) {
		return ActionPlan{}, fmt.Errorf("%w: planId must be a UUID", ErrInvalid)
	}
	decision := strings.ToLower(strings.TrimSpace(in.Decision))
	if decision != "approve" && decision != "reject" {
		return ActionPlan{}, fmt.Errorf("%w: decision must be approve or reject", ErrInvalid)
	}
	inputHash := hashOf(map[string]any{"op": "copilot.plan.decision", "planId": planID, "decision": decision, "actor": actor})
	if plan, ok, err := s.replayPlan(ctx, tenant, branch, actor, op, "copilot.plan.decision", inputHash); err != nil {
		return ActionPlan{}, err
	} else if ok {
		return plan, nil
	}
	plan, err := s.Store.GetPlan(ctx, tenant, branch, planID)
	if err != nil {
		return ActionPlan{}, err
	}
	if plan.Status != PlanPrepared {
		return ActionPlan{}, rule("plan_already_decided", "This plan is no longer waiting for a decision.")
	}
	if plan.Actor != actor {
		return ActionPlan{}, rule("needs_asker_approval", "Only the person who asked can approve this plan.")
	}
	now := s.now()
	nowText := now.Format(time.RFC3339)
	expectedVersion := plan.Version
	commit := DecisionCommit{
		PlanID: planID, Actor: actor, At: now, ExpectedVersion: expectedVersion, Status: PlanRejected,
		Operation: OperationRecord{ID: op, Kind: "copilot.plan.decision", Hash: inputHash},
		Audit:     AuditEvent{ID: newID(), Actor: actor, Action: "copilot.plan.rejected", Detail: planID + " " + plan.Kind, At: now},
	}
	if decision == "approve" {
		principal := caller.principal()
		principal.TenantID = tenant
		if err := aiplan.MayExecute(aiplan.Action{Kind: plan.Kind, Targets: plan.TargetCount, ApprovedBy: actor}, principal); err != nil {
			if errors.Is(err, aiplan.ErrNeedsApproval) {
				return ActionPlan{}, rule("needs_asker_approval", "Only the person who asked can approve this plan.")
			}
			return ActionPlan{}, rule("agent_forbidden", "The agent never executes this action.")
		}
		events := make([]ActionEvent, 0, len(plan.Targets))
		for _, target := range plan.Targets {
			events = append(events, ActionEvent{ID: newID(), PlanID: planID, StudentID: target.StudentID, Event: "queued", Actor: actor, At: now})
		}
		commit.Status = PlanExecuted
		commit.ActionEvents = events
		commit.Audit = AuditEvent{ID: newID(), Actor: actor, Action: "copilot.plan.executed", Detail: planID + " " + plan.Kind + " targets=" + fmt.Sprint(plan.TargetCount), At: now}
	}
	plan.Status = commit.Status
	plan.ApprovedBy = actor
	plan.DecidedAt = nowText
	plan.Version = expectedVersion + 1
	raw, err := planResultJSON(plan)
	if err != nil {
		return ActionPlan{}, err
	}
	commit.Operation.Result = raw
	saved, err := s.Store.CommitDecision(ctx, tenant, branch, commit)
	if err != nil {
		if errors.Is(err, ErrConflict) || errors.Is(err, ErrOpConflict) {
			if replayed, ok, rerr := s.replayPlan(ctx, tenant, branch, actor, op, "copilot.plan.decision", inputHash); rerr != nil {
				return ActionPlan{}, rerr
			} else if ok {
				return replayed, nil
			}
		}
		return ActionPlan{}, err
	}
	return saved, nil
}

// Undo cancels the queued items of an executed plan as a compensating action
// and records who undid it. The audit trail and action events are append-only.
func (s *Service) Undo(ctx context.Context, tenantID, branchID string, caller Caller, planID string, in UndoInput) (ActionPlan, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, caller.ID, in.OperationID)
	if err != nil {
		return ActionPlan{}, err
	}
	if !caller.has(ActionUse) {
		return ActionPlan{}, rule("permission_denied", "You do not have permission to undo a copilot plan.")
	}
	planID = strings.TrimSpace(planID)
	if !isUUID(planID) {
		return ActionPlan{}, fmt.Errorf("%w: planId must be a UUID", ErrInvalid)
	}
	inputHash := hashOf(map[string]any{"op": "copilot.plan.undo", "planId": planID, "actor": actor})
	if plan, ok, err := s.replayPlan(ctx, tenant, branch, actor, op, "copilot.plan.undo", inputHash); err != nil {
		return ActionPlan{}, err
	} else if ok {
		return plan, nil
	}
	plan, err := s.Store.GetPlan(ctx, tenant, branch, planID)
	if err != nil {
		return ActionPlan{}, err
	}
	if plan.Actor != actor {
		return ActionPlan{}, rule("needs_asker_approval", "Only the person who asked can undo this plan.")
	}
	if plan.Status != PlanExecuted {
		return ActionPlan{}, rule("plan_not_undoable", "Only an executed plan can be undone.")
	}
	now := s.now()
	nowText := now.Format(time.RFC3339)
	expectedVersion := plan.Version
	events := make([]ActionEvent, 0, len(plan.Targets))
	for _, target := range plan.Targets {
		events = append(events, ActionEvent{ID: newID(), PlanID: planID, StudentID: target.StudentID, Event: "cancelled", Actor: actor, At: now})
	}
	plan.Status = PlanUndone
	plan.UndoneAt = nowText
	plan.Version = expectedVersion + 1
	raw, err := planResultJSON(plan)
	if err != nil {
		return ActionPlan{}, err
	}
	commit := UndoCommit{
		PlanID: planID, Actor: actor, At: now, ExpectedVersion: expectedVersion, ActionEvents: events,
		Operation: OperationRecord{ID: op, Kind: "copilot.plan.undo", Hash: inputHash, Result: raw},
		Audit:     AuditEvent{ID: newID(), Actor: actor, Action: "copilot.plan.undone", Detail: planID + " " + plan.Kind + " targets=" + fmt.Sprint(plan.TargetCount), At: now},
	}
	saved, err := s.Store.CommitUndo(ctx, tenant, branch, commit)
	if err != nil {
		if errors.Is(err, ErrConflict) || errors.Is(err, ErrOpConflict) {
			if replayed, ok, rerr := s.replayPlan(ctx, tenant, branch, actor, op, "copilot.plan.undo", inputHash); rerr != nil {
				return ActionPlan{}, rerr
			} else if ok {
				return replayed, nil
			}
		}
		return ActionPlan{}, err
	}
	return saved, nil
}

// UpsertSkill adds a custom skill or overrides a built-in skill. The same
// safety checks apply to both: declared metrics must exist, declared actions
// must be allowed, forbidden actions are refused, and the prompt must map to
// the declared data. A changed skill increments its version.
func (s *Service) UpsertSkill(ctx context.Context, tenantID, branchID string, caller Caller, in SkillInput) (Skill, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, caller.ID, in.OperationID)
	if err != nil {
		return Skill{}, err
	}
	if !caller.has(ActionManage) {
		return Skill{}, rule("permission_denied", "You do not have permission to manage copilot skills.")
	}
	key := strings.ToLower(strings.TrimSpace(in.Key))
	if !keyPattern.MatchString(key) {
		return Skill{}, fmt.Errorf("%w: key must be lowercase letters, digits or underscores", ErrInvalid)
	}
	name := strings.TrimSpace(in.Name)
	if name == "" || len(name) > 120 {
		return Skill{}, fmt.Errorf("%w: name is required and must be at most 120 characters", ErrInvalid)
	}
	description := strings.TrimSpace(in.Description)
	if len(description) > 400 {
		return Skill{}, fmt.Errorf("%w: description is too long", ErrInvalid)
	}
	prompt := strings.TrimSpace(in.Prompt)
	if prompt == "" || len(prompt) > 500 {
		return Skill{}, fmt.Errorf("%w: prompt is required and must be at most 500 characters", ErrInvalid)
	}
	if in.ConfidenceThreshold < 0 || in.ConfidenceThreshold > 100 {
		return Skill{}, fmt.Errorf("%w: confidenceThreshold must be between 0 and 100", ErrInvalid)
	}
	roles, err := normalizeList(in.Roles, 20, 60)
	if err != nil || len(roles) == 0 {
		return Skill{}, fmt.Errorf("%w: roles must list between 1 and 20 roles", ErrInvalid)
	}
	for _, role := range roles {
		if !validateRole(role) {
			return Skill{}, fmt.Errorf("%w: unknown role %q", ErrInvalid, role)
		}
	}
	metricList, err := normalizeList(in.Metrics, 10, 60)
	if err != nil || len(metricList) == 0 {
		return Skill{}, fmt.Errorf("%w: metrics must list between 1 and 10 approved metrics", ErrInvalid)
	}
	for _, metric := range metricList {
		if _, ok := semantic.MetricInfo(metric); !ok {
			return Skill{}, fmt.Errorf("%w: unknown metric %q", ErrInvalid, metric)
		}
	}
	actions, err := normalizeList(in.Actions, 5, 60)
	if err != nil {
		return Skill{}, fmt.Errorf("%w: actions must list at most 5 actions", ErrInvalid)
	}
	for _, action := range actions {
		if !semantic.AllowedActionKind(action) {
			return Skill{}, rule("forbidden_action", "A skill cannot declare an action the agent may never execute.")
		}
	}
	parsed := semantic.Interpret(prompt)
	if parsed.Forbidden {
		return Skill{}, rule("forbidden_action", "The agent never posts money, marks or roles. A skill cannot ask for that.")
	}
	if parsed.Action == semantic.ActionSendReminders {
		if !containsString(actions, parsed.Action) || !containsString(metricList, semantic.MetricFeeDues) {
			return Skill{}, fmt.Errorf("%w: prompt must declare the action and metric it uses", ErrInvalid)
		}
	} else if parsed.Matched {
		if !containsString(metricList, parsed.Query.Metric) {
			return Skill{}, fmt.Errorf("%w: prompt must use a declared metric", ErrInvalid)
		}
	} else {
		return Skill{}, fmt.Errorf("%w: prompt must map to one of the approved metrics", ErrInvalid)
	}
	inputHash := hashOf(map[string]any{
		"op": "copilot.skill.upsert", "key": key, "name": name, "description": description,
		"prompt": prompt, "roles": roles, "metrics": metricList, "actions": actions,
		"enabled": in.Enabled, "confidenceThreshold": in.ConfidenceThreshold, "actor": actor,
	})
	rec, ok, err := s.Store.FindOperation(ctx, tenant, branch, op)
	if err != nil {
		return Skill{}, err
	}
	if ok {
		if rec.Kind != "copilot.skill.upsert" || rec.Hash != inputHash {
			return Skill{}, ErrOpConflict
		}
		var saved Skill
		if err := json.Unmarshal(rec.Result, &saved); err != nil {
			return Skill{}, ErrNotFound
		}
		return saved, nil
	}
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.LoadState(ctx, tenant, branch)
		if err != nil {
			return Skill{}, err
		}
		ensureState(&state)
		version := 1
		builtIn := builtInKeys()[key]
		existing := findSkill(state.Skills, key)
		if existing == nil && builtIn {
			if base := findSkill(builtInSkills(), key); base != nil {
				version = base.Version + 1
			}
		}
		if existing != nil {
			version = existing.Version + 1
		}
		skill := Skill{
			Key: key, Name: name, Description: description, Prompt: prompt, Roles: roles,
			Metrics: metricList, Actions: actions, Enabled: in.Enabled, BuiltIn: builtIn,
			Version: version, ConfidenceThreshold: in.ConfidenceThreshold,
		}
		rawSkill, err := json.Marshal(skill)
		if err != nil {
			return Skill{}, err
		}
		operation := OperationRecord{ID: op, Kind: "copilot.skill.upsert", Hash: inputHash, Result: rawSkill}
		event := AuditEvent{ID: newID(), Actor: actor, Action: "copilot.skill.upsert", Detail: key + " version=" + fmt.Sprint(version) + " enabled=" + fmt.Sprint(in.Enabled), At: s.now()}
		next := state
		next.Skills = append([]Skill(nil), state.Skills...)
		replaced := false
		for i := range next.Skills {
			if next.Skills[i].Key == key {
				next.Skills[i] = skill
				replaced = true
				break
			}
		}
		if !replaced {
			next.Skills = append(next.Skills, skill)
		}
		sort.SliceStable(next.Skills, func(i, j int) bool { return next.Skills[i].Key < next.Skills[j].Key })
		saved, err := s.Store.SaveState(ctx, tenant, branch, actor, state.Version, next, operation, event)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return Skill{}, err
		}
		_ = saved
		return skill, nil
	}
	return Skill{}, ErrConflict
}

func normalizeList(raw []string, maxItems, maxLen int) ([]string, error) {
	if len(raw) > maxItems {
		return nil, fmt.Errorf("%w: too many items", ErrInvalid)
	}
	out := make([]string, 0, len(raw))
	seen := map[string]bool{}
	for _, item := range raw {
		value := strings.ToLower(strings.TrimSpace(item))
		if value == "" {
			continue
		}
		if len(value) > maxLen {
			return nil, fmt.Errorf("%w: item is too long", ErrInvalid)
		}
		if seen[value] {
			continue
		}
		seen[value] = true
		out = append(out, value)
	}
	return out, nil
}
