package ai

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists the branch AI configuration document and the draft, usage,
// operation and audit tables.
type Store interface {
	LoadConfig(ctx context.Context, tenantID, branchID string) (State, error)
	SaveConfig(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State, op OperationRecord, audit AuditEvent) (State, error)
	FindOperation(ctx context.Context, tenantID, branchID, operationID string) (OperationRecord, bool, error)
	LoadDraft(ctx context.Context, tenantID, branchID, draftID string) (Draft, error)
	LoadOverview(ctx context.Context, tenantID, branchID string) (OverviewData, error)
	MonthlySpend(ctx context.Context, tenantID, branchID, month, skill, actorID string) (branchSpent, skillSpent, userSpent int64, err error)
	CommitInvoke(ctx context.Context, tenantID, branchID string, req InvokeCommit) (InvokeResult, error)
	CommitReview(ctx context.Context, tenantID, branchID string, req ReviewCommit) (Draft, error)
	AppendAudit(ctx context.Context, tenantID, branchID string, event AuditEvent) error
	ListThreads(ctx context.Context, tenantID, branchID string) ([]Thread, error)
	LoadThread(ctx context.Context, tenantID, branchID, threadID string) (Thread, error)
	SaveThreadTurn(ctx context.Context, tenantID, branchID, actor, threadID, title string, messages []Message) (Thread, error)
}

// InvokeCommit carries one validated gateway result for an atomic write.
type InvokeCommit struct {
	Draft       Draft
	Usage       UsageEntry
	Operation   OperationRecord
	Audit       AuditEvent
	CallerRoles []string
}

// ReviewCommit carries one validated draft decision for an atomic write.
type ReviewCommit struct {
	DraftID      string
	Decision     string
	Note         string
	EditedOutput string
	Actor        string
	ReviewedAt   string
	Operation    OperationRecord
	Audit        AuditEvent
}

// AdapterRequest is what the gateway sends to a model adapter. It carries only
// the scrubbed prompt, never uploaded document text and never raw personal data.
type AdapterRequest struct {
	Skill     string
	Model     string
	Prompt    string
	Sources   []Source
	Injection bool
}

// AdapterResponse is the draft output from one adapter.
type AdapterResponse struct {
	Output     string
	Confidence int
}

// Adapter is one model provider adapter. Register it on Service.Adapters to add
// a provider without changing the gateway rules.
type Adapter interface {
	Draft(ctx context.Context, req AdapterRequest) (AdapterResponse, error)
}

type localRulesAdapter struct{}

// localRulesAdapter builds a deterministic draft from the scrubbed prompt with
// no network call. It is the built-in local adapter.
func (localRulesAdapter) Draft(_ context.Context, req AdapterRequest) (AdapterResponse, error) {
	prompt := strings.TrimSpace(req.Prompt)
	if len(prompt) > 600 {
		prompt = prompt[:600]
	}
	confidence := 80
	if req.Injection {
		confidence -= 20
	}
	if len(req.Sources) > 0 {
		confidence += 5
	}
	if confidence > 95 {
		confidence = 95
	}
	return AdapterResponse{
		Output:     fmt.Sprintf("Draft for %s (%s):\n%s", req.Skill, req.Model, prompt),
		Confidence: confidence,
	}, nil
}

// Service applies AI gateway, review queue and usage budget rules.
type Service struct {
	Store    Store
	Now      func() time.Time
	Adapters map[string]Adapter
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

func (s *Service) adapterFor(name string) Adapter {
	if s != nil && s.Adapters != nil {
		if adapter, ok := s.Adapters[name]; ok && adapter != nil {
			return adapter
		}
	}
	if name == AdapterLocalRules {
		return localRulesAdapter{}
	}
	return nil
}

type configChange struct {
	resultID string
	action   string
	detail   string
}

// updateConfig applies a configuration change with optimistic versioning and
// replays an already recorded operation without writing again.
func (s *Service) updateConfig(ctx context.Context, tenant, branch, actor, op, kind, hash string, apply func(*State, time.Time) (configChange, bool, error)) (State, OperationRecord, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.LoadConfig(ctx, tenant, branch)
		if err != nil {
			return State{}, OperationRecord{}, err
		}
		ensureState(&state)
		if rec, ok, err := s.Store.FindOperation(ctx, tenant, branch, op); err != nil {
			return State{}, OperationRecord{}, err
		} else if ok {
			if rec.Kind != kind || rec.Hash != hash {
				return State{}, OperationRecord{}, ErrOpConflict
			}
			return state, rec, nil
		}
		now := s.now()
		change, changed, err := apply(&state, now)
		if err != nil {
			return State{}, OperationRecord{}, err
		}
		if !changed {
			return state, OperationRecord{}, nil
		}
		record := OperationRecord{ID: op, Kind: kind, Hash: hash, ResultID: change.resultID}
		event := AuditEvent{ID: newID(), Actor: actor, Action: change.action, Detail: change.detail, At: now}
		saved, err := s.Store.SaveConfig(ctx, tenant, branch, actor, state.Version, state, record, event)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return State{}, OperationRecord{}, err
		}
		return saved, record, nil
	}
	return State{}, OperationRecord{}, ErrConflict
}

func actorOf(value string) (string, error) {
	actor := strings.TrimSpace(value)
	if actor == "" || len(actor) > 200 {
		return "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return actor, nil
}

func requireOp(value string) (string, error) {
	op := strings.TrimSpace(value)
	if op == "" || len(op) > 200 {
		return "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return op, nil
}

func scopeOf(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if !isUUID(tenant) || !isUUID(branch) {
		return "", "", fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return tenant, branch, nil
}

// prepare validates the common scope, actor and operation fields for a write.
func (s *Service) prepare(tenantID, branchID, actorID, operationID string) (string, string, string, string, error) {
	if err := s.requireStore(); err != nil {
		return "", "", "", "", err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return "", "", "", "", err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return "", "", "", "", err
	}
	op, err := requireOp(operationID)
	if err != nil {
		return "", "", "", "", err
	}
	return tenant, branch, actor, op, nil
}

func normalizeTerms(raw []string) ([]string, error) {
	if len(raw) > 100 {
		return nil, fmt.Errorf("%w: at most 100 redaction rules are allowed", ErrInvalid)
	}
	out := make([]string, 0, len(raw))
	seen := map[string]bool{}
	for _, item := range raw {
		term, err := text(item, 120, "redaction rule", false)
		if err != nil {
			return nil, err
		}
		if term == "" {
			continue
		}
		key := strings.ToLower(term)
		if seen[key] {
			continue
		}
		seen[key] = true
		out = append(out, term)
	}
	return out, nil
}

func normalizeRoles(raw []string) ([]string, error) {
	if len(raw) == 0 || len(raw) > 20 {
		return nil, fmt.Errorf("%w: roles must list between 1 and 20 roles", ErrInvalid)
	}
	out := make([]string, 0, len(raw))
	seen := map[string]bool{}
	for _, item := range raw {
		role, err := text(strings.ToLower(item), 60, "role", true)
		if err != nil {
			return nil, err
		}
		if seen[role] {
			continue
		}
		seen[role] = true
		out = append(out, role)
	}
	return out, nil
}

func normalizeScopes(raw []string) ([]string, error) {
	if len(raw) == 0 || len(raw) > 10 {
		return nil, fmt.Errorf("%w: dataScopes must list between 1 and 10 scopes", ErrInvalid)
	}
	allowed := map[string]bool{"students": true, "attendance": true, "marks": true, ScopeFinance: true, "staff": true, "admissions": true}
	out := make([]string, 0, len(raw))
	seen := map[string]bool{}
	for _, item := range raw {
		scopeCode, err := text(strings.ToLower(item), 40, "dataScope", true)
		if err != nil {
			return nil, err
		}
		if !allowed[scopeCode] {
			return nil, fmt.Errorf("%w: unknown dataScope", ErrInvalid)
		}
		if seen[scopeCode] {
			continue
		}
		seen[scopeCode] = true
		out = append(out, scopeCode)
	}
	return out, nil
}

func normalizeDocuments(raw []Document) ([]Document, error) {
	if len(raw) > 5 {
		return nil, fmt.Errorf("%w: at most 5 documents are allowed", ErrInvalid)
	}
	docs := make([]Document, 0, len(raw))
	for _, doc := range raw {
		name, err := text(doc.Name, 200, "document name", true)
		if err != nil {
			return nil, err
		}
		body, err := text(doc.Text, 20000, "document text", false)
		if err != nil {
			return nil, err
		}
		docs = append(docs, Document{Name: name, Text: body})
	}
	return docs, nil
}

func findSkill(state *State, key string) *Skill {
	for i := range state.Skills {
		if state.Skills[i].Key == key {
			return &state.Skills[i]
		}
	}
	return nil
}

func findProvider(state *State, id string) *Provider {
	for i := range state.Providers {
		if state.Providers[i].ID == id {
			return &state.Providers[i]
		}
	}
	return nil
}

func roleAllowed(skill Skill, roles []string) bool {
	for _, raw := range roles {
		role := strings.ToLower(strings.TrimSpace(raw))
		if role == "tenant_admin" {
			return true
		}
		for _, allowed := range skill.Roles {
			if role == allowed {
				return true
			}
		}
	}
	return false
}

func validateInvoke(state *State, skillKey string, roles []string) (*Skill, *Provider, error) {
	skill := findSkill(state, skillKey)
	if skill == nil {
		return nil, nil, rule("skill_not_found", "That AI skill is not configured.")
	}
	if !skill.Enabled {
		return nil, nil, rule("skill_disabled", "That AI skill is switched off.")
	}
	if !roleAllowed(*skill, roles) {
		return nil, nil, rule("role_not_allowed", "Your role cannot use this AI skill.")
	}
	if state.Settings.KillSwitch {
		return nil, nil, rule("ai_disabled", "AI is switched off for this school.")
	}
	provider := findProvider(state, skill.ProviderID)
	if provider == nil || !provider.Enabled {
		return nil, nil, rule("provider_unavailable", "The provider for this AI skill is not available.")
	}
	return skill, provider, nil
}

func checkBudgets(settings Settings, skill Skill, branchSpent, skillSpent, userSpent, cost int64) error {
	if settings.MonthlyCapMinor > 0 && branchSpent+cost > settings.MonthlyCapMinor {
		return rule("budget_exceeded", "The monthly AI budget cap is reached.")
	}
	if skill.MonthlyBudgetMinor > 0 && skillSpent+cost > skill.MonthlyBudgetMinor {
		return rule("skill_budget_exceeded", "The monthly budget for this AI skill is reached.")
	}
	if settings.UserMonthlyCapMinor > 0 && userSpent+cost > settings.UserMonthlyCapMinor {
		return rule("user_budget_exceeded", "Your monthly AI budget cap is reached.")
	}
	return nil
}

func ceilDiv(value, by int64) int64 {
	if value <= 0 {
		return 0
	}
	return (value + by - 1) / by
}

func tokenCount(value string) int64 {
	return int64(len(value)/4) + 1
}

// ConfigureSettings updates the branch kill switch, budget caps and redaction
// rules.
func (s *Service) ConfigureSettings(ctx context.Context, tenantID, branchID, actorID string, in SettingsInput) (Settings, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, actorID, in.OperationID)
	if err != nil {
		return Settings{}, err
	}
	if in.MonthlyCapMinor < 0 || in.MonthlyCapMinor > 1_000_000_000_000 || in.UserMonthlyCapMinor < 0 || in.UserMonthlyCapMinor > 1_000_000_000_000 {
		return Settings{}, fmt.Errorf("%w: budget caps must be between 0 and 1000000000000", ErrInvalid)
	}
	rules, err := normalizeTerms(in.RedactionRules)
	if err != nil {
		return Settings{}, err
	}
	in.BranchID, in.OperationID, in.RedactionRules = branch, op, rules
	hash := hashOf(in)
	state, _, err := s.updateConfig(ctx, tenant, branch, actor, op, "settings.update", hash, func(state *State, _ time.Time) (configChange, bool, error) {
		state.Settings = Settings{
			KillSwitch: in.KillSwitch, MonthlyCapMinor: in.MonthlyCapMinor,
			UserMonthlyCapMinor: in.UserMonthlyCapMinor, RedactionRules: rules,
		}
		return configChange{
			resultID: branch, action: "ai.settings.update", detail: fmt.Sprintf("killSwitch=%t", in.KillSwitch),
		}, true, nil
	})
	if err != nil {
		return Settings{}, err
	}
	return state.Settings, nil
}

// UpsertProvider adds or updates a model provider record. Swapping a skill to
// another provider needs no code change.
func (s *Service) UpsertProvider(ctx context.Context, tenantID, branchID, actorID string, in ProviderInput) (Provider, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, actorID, in.OperationID)
	if err != nil {
		return Provider{}, err
	}
	in.ID = strings.TrimSpace(in.ID)
	if in.ID != "" && !isUUID(in.ID) {
		return Provider{}, fmt.Errorf("%w: provider id must be a UUID", ErrInvalid)
	}
	if in.Name, err = text(in.Name, 120, "name", true); err != nil {
		return Provider{}, err
	}
	in.Mode = strings.ToLower(strings.TrimSpace(in.Mode))
	if in.Mode != ModeLocal && in.Mode != ModeCloud {
		return Provider{}, fmt.Errorf("%w: mode must be local or cloud", ErrInvalid)
	}
	in.Adapter = strings.TrimSpace(in.Adapter)
	if in.Adapter == "" {
		in.Adapter = AdapterLocalRules
	}
	if s.adapterFor(in.Adapter) == nil {
		return Provider{}, fmt.Errorf("%w: unknown provider adapter", ErrInvalid)
	}
	if in.Model, err = text(in.Model, 120, "model", true); err != nil {
		return Provider{}, err
	}
	if in.InputMinorPer1k < 0 || in.InputMinorPer1k > 1_000_000_000_000 || in.OutputMinorPer1k < 0 || in.OutputMinorPer1k > 1_000_000_000_000 {
		return Provider{}, fmt.Errorf("%w: provider rates must be between 0 and 1000000000000", ErrInvalid)
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)
	state, record, err := s.updateConfig(ctx, tenant, branch, actor, op, "provider.upsert", hash, func(state *State, _ time.Time) (configChange, bool, error) {
		record := Provider{
			Name: in.Name, Mode: in.Mode, Adapter: in.Adapter, Model: in.Model,
			InputMinorPer1k: in.InputMinorPer1k, OutputMinorPer1k: in.OutputMinorPer1k,
			Enabled: in.Enabled,
		}
		if in.ID == "" {
			record.ID = newID()
			state.Providers = append(state.Providers, record)
		} else {
			existing := findProvider(state, in.ID)
			if existing == nil {
				return configChange{}, false, ErrNotFound
			}
			record.ID = in.ID
			*existing = record
		}
		return configChange{resultID: record.ID, action: "ai.provider.upsert", detail: record.ID}, true, nil
	})
	if err != nil {
		return Provider{}, err
	}
	for _, provider := range state.Providers {
		if provider.ID == record.ResultID {
			return provider, nil
		}
	}
	return Provider{}, ErrNotFound
}

// UpsertSkill adds or updates a skill policy: allowed roles, data scopes,
// provider and monthly budget. A finance-scope skill is always marked private.
func (s *Service) UpsertSkill(ctx context.Context, tenantID, branchID, actorID string, in SkillInput) (Skill, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, actorID, in.OperationID)
	if err != nil {
		return Skill{}, err
	}
	in.Key = strings.ToLower(strings.TrimSpace(in.Key))
	if !keyPattern.MatchString(in.Key) {
		return Skill{}, fmt.Errorf("%w: key must be lowercase letters, digits or underscores", ErrInvalid)
	}
	if in.Name, err = text(in.Name, 120, "name", true); err != nil {
		return Skill{}, err
	}
	roles, err := normalizeRoles(in.Roles)
	if err != nil {
		return Skill{}, err
	}
	scopes, err := normalizeScopes(in.DataScopes)
	if err != nil {
		return Skill{}, err
	}
	in.ProviderID = strings.TrimSpace(in.ProviderID)
	if !isUUID(in.ProviderID) {
		return Skill{}, fmt.Errorf("%w: providerId must be a UUID", ErrInvalid)
	}
	if in.MonthlyBudgetMinor < 0 || in.MonthlyBudgetMinor > 1_000_000_000_000 {
		return Skill{}, fmt.Errorf("%w: monthlyBudgetMinor must be between 0 and 1000000000000", ErrInvalid)
	}
	private := false
	for _, scopeCode := range scopes {
		if scopeCode == ScopeFinance {
			private = true
		}
	}
	in.BranchID, in.OperationID, in.Roles, in.DataScopes = branch, op, roles, scopes
	hash := hashOf(in)
	state, record, err := s.updateConfig(ctx, tenant, branch, actor, op, "skill.upsert", hash, func(state *State, _ time.Time) (configChange, bool, error) {
		if provider := findProvider(state, in.ProviderID); provider == nil {
			return configChange{}, false, fmt.Errorf("%w: providerId must name a configured provider", ErrInvalid)
		}
		record := Skill{
			Key: in.Key, Name: in.Name, Roles: roles, DataScopes: scopes, ProviderID: in.ProviderID,
			MonthlyBudgetMinor: in.MonthlyBudgetMinor, Enabled: in.Enabled, Private: private,
		}
		if existing := findSkill(state, in.Key); existing != nil {
			*existing = record
		} else {
			state.Skills = append(state.Skills, record)
		}
		return configChange{resultID: in.Key, action: "ai.skill.upsert", detail: in.Key}, true, nil
	})
	if err != nil {
		return Skill{}, err
	}
	if skill := findSkill(&state, record.ResultID); skill != nil {
		return *skill, nil
	}
	return Skill{}, ErrNotFound
}

func (s *Service) invokeReplay(ctx context.Context, tenant, branch, draftID string) (InvokeResult, error) {
	data, err := s.Store.LoadOverview(ctx, tenant, branch)
	if err != nil {
		return InvokeResult{}, err
	}
	ensureState(&data.State)
	var draft *Draft
	for i := range data.Drafts {
		if data.Drafts[i].ID == draftID {
			copy := data.Drafts[i]
			draft = &copy
			break
		}
	}
	if draft == nil {
		return InvokeResult{}, ErrNotFound
	}
	for _, usage := range data.Usage {
		if usage.DraftID == draftID {
			return InvokeResult{
				Draft: *draft, Usage: usage,
				Budget: budgetMeter(data.State.Settings, data.Usage, s.now()),
			}, nil
		}
	}
	return InvokeResult{}, ErrNotFound
}

// Invoke runs one gateway call: it checks the caller role, kill switch,
// provider, scrubs personal data, treats documents as data, enforces the
// monthly and per-skill/user caps, logs the usage line and queues the draft
// for human review. Nothing is sent to a person by this call.
func (s *Service) Invoke(ctx context.Context, tenantID, branchID string, caller Caller, in InvokeInput) (InvokeResult, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, caller.ID, in.OperationID)
	if err != nil {
		return InvokeResult{}, err
	}
	if len(caller.Roles) == 0 {
		return InvokeResult{}, rule("role_not_allowed", "Your role cannot use this AI skill.")
	}
	in.Skill = strings.ToLower(strings.TrimSpace(in.Skill))
	if !keyPattern.MatchString(in.Skill) {
		return InvokeResult{}, fmt.Errorf("%w: skill is required", ErrInvalid)
	}
	if in.Prompt, err = text(in.Prompt, 8000, "prompt", true); err != nil {
		return InvokeResult{}, err
	}
	docs, err := normalizeDocuments(in.Documents)
	if err != nil {
		return InvokeResult{}, err
	}
	in.Documents = docs
	in.BranchID, in.OperationID = branch, op
	inputHash := hashOf(map[string]any{"input": in, "caller": actor})
	operation := OperationRecord{ID: op, Kind: "gateway.invoke", Hash: inputHash}

	// Replay before calling the adapter so a retry never calls the model again.
	if rec, ok, err := s.Store.FindOperation(ctx, tenant, branch, op); err != nil {
		return InvokeResult{}, err
	} else if ok {
		if rec.Kind != operation.Kind || rec.Hash != inputHash {
			return InvokeResult{}, ErrOpConflict
		}
		return s.invokeReplay(ctx, tenant, branch, rec.ResultID)
	}

	state, err := s.Store.LoadConfig(ctx, tenant, branch)
	if err != nil {
		return InvokeResult{}, err
	}
	ensureState(&state)
	skill, provider, err := validateInvoke(&state, in.Skill, caller.Roles)
	if err != nil {
		return InvokeResult{}, err
	}
	adapter := s.adapterFor(provider.Adapter)
	if adapter == nil {
		return InvokeResult{}, rule("provider_unavailable", "The adapter for this AI provider is not available.")
	}
	// Guardrails: scrub personal data and keep document text out of the
	// instruction prompt. Instruction-like document text is treated as data.
	scrubbed, counts := scrub(in.Prompt, state.Settings.RedactionRules)
	injection := injectPattern.MatchString(scrubbed)
	for _, doc := range docs {
		_, docCounts := scrub(doc.Text, state.Settings.RedactionRules)
		mergeCounts(counts, docCounts)
		if injectPattern.MatchString(doc.Text) {
			injection = true
		}
	}
	sources := make([]Source, 0, len(skill.DataScopes)+len(docs))
	for _, scopeCode := range skill.DataScopes {
		sources = append(sources, Source{Kind: "scope", Ref: scopeCode})
	}
	for _, doc := range docs {
		sources = append(sources, Source{Kind: "document", Ref: doc.Name})
	}
	response, err := adapter.Draft(ctx, AdapterRequest{
		Skill: skill.Key, Model: provider.Model, Prompt: scrubbed, Sources: sources, Injection: injection,
	})
	if err != nil {
		return InvokeResult{}, fmt.Errorf("%w: provider adapter failed", ErrInvalid)
	}
	output, err := text(response.Output, 8000, "output", true)
	if err != nil {
		return InvokeResult{}, err
	}
	confidence := response.Confidence
	if confidence < 0 {
		confidence = 0
	}
	if confidence > 100 {
		confidence = 100
	}
	inputTokens := tokenCount(scrubbed)
	for _, doc := range docs {
		inputTokens += tokenCount(doc.Name)
	}
	outputTokens := tokenCount(output)
	cost := ceilDiv(inputTokens*provider.InputMinorPer1k, 1000) + ceilDiv(outputTokens*provider.OutputMinorPer1k, 1000)
	now := s.now()
	month := now.Format("2006-01")

	branchSpent, skillSpent, userSpent, err := s.Store.MonthlySpend(ctx, tenant, branch, month, skill.Key, actor)
	if err != nil {
		return InvokeResult{}, err
	}
	if err := checkBudgets(state.Settings, *skill, branchSpent, skillSpent, userSpent, cost); err != nil {
		return InvokeResult{}, err
	}

	plan := []string{
		fmt.Sprintf("Allowed role %s to use skill %s.", strings.Join(caller.Roles, ", "), skill.Key),
		"Checked the AI kill switch, provider and budgets.",
		fmt.Sprintf("Redacted %d personal data field(s) before the model call.", totalRedactions(counts)),
		fmt.Sprintf("Treated %d uploaded document(s) as data only.", len(docs)),
	}
	if injection {
		plan = append(plan, "Instruction-like text in the input was ignored; scope did not widen.")
	}
	plan = append(plan,
		fmt.Sprintf("Built a draft with adapter %s (%s); no data was used for training.", provider.Adapter, provider.Mode),
		"Queued the draft for human review; nothing was sent.",
	)
	draft := Draft{
		ID: newID(), Skill: skill.Key, RequestedBy: actor, ProviderID: provider.ID, Model: provider.Model,
		Mode: provider.Mode, Prompt: scrubbed, Output: output, Sources: sources, Confidence: confidence,
		Plan: plan, RedactionCounts: counts, DocumentsRead: len(docs), InjectionDetected: injection,
		TrainingUsed: false, Status: DraftPending, CreatedAt: now.Format(time.RFC3339),
	}
	usage := UsageEntry{
		ID: newID(), DraftID: draft.ID, Skill: skill.Key, ActorID: actor, ProviderID: provider.ID,
		Month: month, At: now.Format(time.RFC3339), InputTokens: inputTokens, OutputTokens: outputTokens,
		CostMinor: cost, Private: skill.Private,
	}
	operation.ResultID = draft.ID
	return s.Store.CommitInvoke(ctx, tenant, branch, InvokeCommit{
		Draft: draft, Usage: usage, Operation: operation,
		Audit:       AuditEvent{ID: newID(), Actor: actor, Action: "ai.gateway.invoke", Detail: draft.ID + " " + skill.Key, At: now},
		CallerRoles: caller.Roles,
	})
}

// ReviewDraft approves or rejects one pending draft. A human decision is
// required before anything is sent; a reviewed draft cannot be reviewed twice.
func (s *Service) ReviewDraft(ctx context.Context, tenantID, branchID, actorID, draftID string, in ReviewInput) (Draft, error) {
	tenant, branch, actor, op, err := s.prepare(tenantID, branchID, actorID, in.OperationID)
	if err != nil {
		return Draft{}, err
	}
	draftID = strings.TrimSpace(draftID)
	if !isUUID(draftID) {
		return Draft{}, fmt.Errorf("%w: draftId must be a UUID", ErrInvalid)
	}
	decision := strings.ToLower(strings.TrimSpace(in.Decision))
	if decision != "approve" && decision != "reject" {
		return Draft{}, fmt.Errorf("%w: decision must be approve or reject", ErrInvalid)
	}
	if in.Note, err = text(in.Note, 500, "note", false); err != nil {
		return Draft{}, err
	}
	if in.EditedOutput, err = text(in.EditedOutput, 8000, "editedOutput", false); err != nil {
		return Draft{}, err
	}
	if decision == "reject" && in.EditedOutput != "" {
		return Draft{}, fmt.Errorf("%w: a rejected draft cannot carry edited output", ErrInvalid)
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(map[string]any{"op": "draft.review", "draftId": draftID, "decision": decision, "note": in.Note, "edited": in.EditedOutput})
	operation := OperationRecord{ID: op, Kind: "draft.review", Hash: hash, ResultID: draftID}
	if rec, ok, err := s.Store.FindOperation(ctx, tenant, branch, op); err != nil {
		return Draft{}, err
	} else if ok {
		if rec.Kind != operation.Kind || rec.Hash != hash {
			return Draft{}, ErrOpConflict
		}
		return s.Store.LoadDraft(ctx, tenant, branch, rec.ResultID)
	}
	now := s.now()
	return s.Store.CommitReview(ctx, tenant, branch, ReviewCommit{
		DraftID: draftID, Decision: decision, Note: in.Note, EditedOutput: in.EditedOutput,
		Actor: actor, ReviewedAt: now.Format(time.RFC3339), Operation: operation,
		Audit: AuditEvent{ID: newID(), Actor: actor, Action: "ai.draft.review", Detail: draftID + " " + decisionWord(decision), At: now},
	})
}

func decisionWord(decision string) string {
	if decision == "approve" {
		return DraftApproved
	}
	return DraftRejected
}

// Overview returns the AI governance console view: status and fallback level,
// settings, providers, skills, the draft review queue, quality stats, the usage
// ledger without private finance detail and the live budget meter.
func (s *Service) Overview(ctx context.Context, tenantID, branchID, actorID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	if _, err := actorOf(actorID); err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	data, err := s.Store.LoadOverview(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&data.State)
	now := s.now()
	view := Overview{
		Status: statusOf(&data.State), Settings: data.State.Settings,
		Providers: append([]Provider(nil), data.State.Providers...),
		Skills:    append([]Skill(nil), data.State.Skills...),
		Drafts:    append([]Draft(nil), data.Drafts...),
		Queue:     queueStats(data.Drafts), SkillStats: skillStats(data.State.Skills, data.Drafts),
		Usage: usageSummary(data.Usage), Budget: budgetMeter(data.State.Settings, data.Usage, now),
		GeneratedAt: now.Format(time.RFC3339), AuditCount: data.AuditCount,
	}
	sort.SliceStable(view.Drafts, func(i, j int) bool { return view.Drafts[i].CreatedAt > view.Drafts[j].CreatedAt })
	sort.SliceStable(view.Providers, func(i, j int) bool { return view.Providers[i].Name < view.Providers[j].Name })
	sort.SliceStable(view.Skills, func(i, j int) bool { return view.Skills[i].Key < view.Skills[j].Key })
	return view, nil
}

func statusOf(state *State) StatusView {
	enabled := !state.Settings.KillSwitch
	hasLocal, hasCloud := false, false
	for _, provider := range state.Providers {
		if !provider.Enabled {
			continue
		}
		if provider.Mode == ModeCloud {
			hasCloud = true
		} else {
			hasLocal = true
		}
	}
	if state.Settings.KillSwitch {
		return StatusView{Enabled: false, KillSwitch: true, Fallback: FallbackOff, Message: "AI is switched off for this school. Screens work without AI."}
	}
	if hasLocal {
		return StatusView{Enabled: enabled, KillSwitch: false, Fallback: FallbackLocal, Message: "Local rules fallback is active. No data leaves the device."}
	}
	if hasCloud {
		return StatusView{Enabled: enabled, KillSwitch: false, Fallback: FallbackCloud, Message: "Cloud provider fallback is active."}
	}
	return StatusView{Enabled: false, KillSwitch: false, Fallback: FallbackNone, Message: "No AI provider is enabled. Screens work without AI."}
}

// approvalRateX100 is approved out of reviewed in basis points (85.00% = 8500).
func approvalRateX100(approved, rejected int) int {
	reviewed := approved + rejected
	if reviewed == 0 {
		return 0
	}
	return approved * 10000 / reviewed
}

func queueStats(drafts []Draft) QueueStats {
	var stats QueueStats
	for _, draft := range drafts {
		switch draft.Status {
		case DraftPending:
			stats.Pending++
		case DraftApproved:
			stats.Approved++
		case DraftRejected:
			stats.Rejected++
		}
		if draft.Edited {
			stats.Edited++
		}
	}
	stats.ApprovalRateX100 = approvalRateX100(stats.Approved, stats.Rejected)
	return stats
}

func skillStats(skills []Skill, drafts []Draft) []SkillStat {
	stats := make([]SkillStat, 0, len(skills))
	for _, skill := range skills {
		stat := SkillStat{Skill: skill.Key}
		for _, draft := range drafts {
			if draft.Skill != skill.Key {
				continue
			}
			stat.Drafts++
			switch draft.Status {
			case DraftApproved:
				stat.Approved++
			case DraftRejected:
				stat.Rejected++
			}
			if draft.Edited {
				stat.Edited++
			}
		}
		stat.ApprovalRateX100 = approvalRateX100(stat.Approved, stat.Rejected)
		stats = append(stats, stat)
	}
	return stats
}

func usageSummary(usage []UsageEntry) UsageSummary {
	summary := UsageSummary{Entries: []UsageEntry{}}
	for _, entry := range usage {
		summary.Calls++
		summary.CostMinor += entry.CostMinor
		if entry.Private {
			summary.PrivateCalls++
			summary.PrivateCostMinor += entry.CostMinor
			continue
		}
		summary.InputTokens += entry.InputTokens
		summary.OutputTokens += entry.OutputTokens
		entry.Private = false
		summary.Entries = append(summary.Entries, entry)
	}
	sort.SliceStable(summary.Entries, func(i, j int) bool { return summary.Entries[i].At > summary.Entries[j].At })
	return summary
}

func newBudgetMeter(settings Settings, month string, spentMinor int64) BudgetMeter {
	meter := BudgetMeter{
		Month: month, SpentMinor: spentMinor, MonthlyCapMinor: settings.MonthlyCapMinor,
		UserMonthlyCapMinor: settings.UserMonthlyCapMinor,
	}
	if meter.MonthlyCapMinor > 0 {
		meter.RemainingMinor = meter.MonthlyCapMinor - meter.SpentMinor
		if meter.RemainingMinor < 0 {
			meter.RemainingMinor = 0
		}
		meter.Exceeded = meter.SpentMinor >= meter.MonthlyCapMinor
	}
	return meter
}

func budgetMeter(settings Settings, usage []UsageEntry, now time.Time) BudgetMeter {
	month := now.UTC().Format("2006-01")
	var spent int64
	for _, entry := range usage {
		if entry.Month == month {
			spent += entry.CostMinor
		}
	}
	return newBudgetMeter(settings, month, spent)
}
