package ai

import (
	"fmt"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/aiplan"
	"campuscore/server/internal/semantic"
)

func copilotTitle(question string) string {
	runes := []rune(strings.TrimSpace(question))
	if len(runes) > 80 {
		runes = runes[:80]
	}
	return string(runes)
}

func (s *Server) copilotThreads(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	threads, err := s.Service.Store.ListThreads(r.Context(), tenant, strings.ToLower(strings.TrimSpace(branch)))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"threads": threads})
}

func (s *Server) copilotThread(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	threadID := strings.TrimSpace(r.PathValue("threadId"))
	if !isUUID(threadID) {
		writeProblem(w, http.StatusBadRequest, "invalid_thread", "threadId must be a valid UUID.")
		return
	}
	thread, err := s.Service.Store.LoadThread(r.Context(), tenant, strings.ToLower(strings.TrimSpace(branch)), threadID)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, thread)
}

func (s *Server) copilotAsk(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionUse)
	if !ok {
		return
	}
	var body CopilotAskInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	branch = strings.ToLower(strings.TrimSpace(branch))
	threadID := strings.TrimSpace(body.ThreadID)
	if threadID != "" && !isUUID(threadID) {
		writeProblem(w, http.StatusBadRequest, "invalid_thread", "threadId must be a valid UUID.")
		return
	}
	if s.Planner == nil || s.Planner.Executor == nil {
		s.failSemantic(w, semantic.ErrNoDatabase)
		return
	}
	actor := subject(r)
	audit := func(action, detail string) error {
		return s.Service.Store.AppendAudit(r.Context(), tenant, branch, AuditEvent{
			ID: newID(), Actor: actor, Action: action, Detail: detail, At: s.Service.now(),
		})
	}
	auditRefusal := func(code string) {
		if err := audit("ai.copilot.refused", "reason="+code); err != nil && s.log != nil {
			s.log.Error("ai copilot refusal audit failed", "kind", fmt.Sprintf("%T", err))
		}
	}
	refuse := func(err error) {
		auditRefusal(semanticRefusalCode(err))
		s.failSemantic(w, err)
	}
	state, err := s.Service.Store.LoadConfig(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	ensureState(&state)
	if state.Settings.KillSwitch {
		auditRefusal("ai_disabled")
		s.fail(w, rule("ai_disabled", "AI is switched off for this school. Screens work without AI."))
		return
	}
	status := statusOf(&state)
	if status.Fallback == FallbackNone {
		auditRefusal("provider_unavailable")
		s.fail(w, rule("provider_unavailable", "No AI provider is enabled. Use the plain screens."))
		return
	}
	question, err := text(body.Question, 2000, "question", true)
	if err != nil {
		s.fail(w, err)
		return
	}
	// Scrub personal data before storage and parsing. Instruction-like text is
	// treated as data and refused instead of widening scope.
	scrubbed, _ := scrub(question, state.Settings.RedactionRules)
	if injectPattern.MatchString(scrubbed) {
		refuse(aiplan.ErrSuspiciousValue)
		return
	}
	parsed, err := semantic.ParseQuestion(scrubbed)
	if err != nil {
		refuse(err)
		return
	}
	plan := parsed.Plan
	if plan.Filters == nil {
		plan.Filters = map[string]string{}
	}
	if requested := strings.ToLower(strings.TrimSpace(plan.Filters["branch"])); requested != "" && requested != branch {
		refuse(aiplan.ErrOutOfScope)
		return
	}
	plan.Filters["branch"] = branch
	result, err := s.Planner.Run(r.Context(), plan, semanticPrincipal(r, tenant))
	if err != nil {
		refuse(err)
		return
	}
	answer := CopilotAnswer{
		Metric: result.Metric, Filters: result.Filters, Limit: result.Limit,
		Sources: result.Sources, Columns: result.Columns, Rows: result.Rows,
		RowCount: result.RowCount, Confidence: parsed.Confidence,
		Why: parsed.Why, Fallback: status.Fallback,
	}
	if answer.Filters == nil {
		answer.Filters = map[string]string{}
	}
	if answer.Sources == nil {
		answer.Sources = []string{}
	}
	if answer.Columns == nil {
		answer.Columns = []string{}
	}
	if answer.Rows == nil {
		answer.Rows = [][]any{}
	}
	if answer.Why == nil {
		answer.Why = []string{}
	}
	now := s.Service.now().Format(time.RFC3339)
	thread, err := s.Service.Store.SaveThreadTurn(r.Context(), tenant, branch, actor, threadID, copilotTitle(scrubbed), []Message{
		{ID: newID(), Role: "user", Body: map[string]any{"text": scrubbed}, At: now},
		{ID: newID(), Role: "assistant", Body: map[string]any{"answer": answer}, At: now},
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	if err := audit("ai.copilot.answer", "metric="+result.Metric); err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, CopilotAskResult{Thread: thread, Answer: answer})
}
