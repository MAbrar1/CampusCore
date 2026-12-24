package ai

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists the branch AI governance document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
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

func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		now := s.now()
		changed, err := apply(&state, now)
		if err != nil {
			return State{}, err
		}
		if !changed {
			return state, nil
		}
		saved, err := s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return State{}, err
		}
		return saved, nil
	}
	return State{}, ErrConflict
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

func remember(state *State, op, kind, hash, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, ResultID: resultID}
}

// freshOperation reports whether op is new. A repeated op with the same kind
// and hash is a replay and returns false.
func freshOperation(state *State, op, kind, hash string) (bool, error) {
	if record, ok := state.Operations[op]; ok {
		if record.Kind != kind || record.Hash != hash {
			return false, ErrOpConflict
		}
		return false, nil
	}
	return true, nil
}

func audit(state *State, now time.Time, actor, action, detail string) {
	state.Audit = append(state.Audit, AuditEvent{ID: newID(), Actor: actor, Action: action, Detail: detail, At: now})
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
	if err := s.requireStore(); err != nil {
		return Settings{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Settings{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Settings{}, err
	}
	op, err := requireOp(in.OperationID)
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
	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "settings.update", hash)
		if err != nil || !fresh {
			return false, err
		}
		state.Settings = Settings{
			KillSwitch: in.KillSwitch, MonthlyCapMinor: in.MonthlyCapMinor,
			UserMonthlyCapMinor: in.UserMonthlyCapMinor, RedactionRules: rules,
		}
		audit(state, now, actor, "ai.settings.update", fmt.Sprintf("killSwitch=%t", in.KillSwitch))
		remember(state, op, "settings.update", hash, branch)
		return true, nil
	})
	if err != nil {
		return Settings{}, err
	}
	return state.Settings, nil
}

// UpsertProvider adds or updates a model provider record. Swapping a skill to
// another provider needs no code change.
func (s *Service) UpsertProvider(ctx context.Context, tenantID, branchID, actorID string, in ProviderInput) (Provider, error) {
	if err := s.requireStore(); err != nil {
		return Provider{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Provider{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Provider{}, err
	}
	op, err := requireOp(in.OperationID)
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
	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "provider.upsert", hash)
		if err != nil || !fresh {
			return false, err
		}
		record := Provider{
			Name: in.Name, Mode: in.Mode, Adapter: in.Adapter, Model: in.Model,
			InputMinorPer1k: in.InputMinorPer1k, OutputMinorPer1k: in.OutputMinorPer1k,
			Enabled: in.Enabled, UpdatedAt: now.Format(time.RFC3339), UpdatedBy: actor,
		}
		if in.ID == "" {
			record.ID = newID()
			state.Providers = append(state.Providers, record)
		} else {
			existing := findProvider(state, in.ID)
			if existing == nil {
				return false, ErrNotFound
			}
			record.ID = in.ID
			*existing = record
		}
		audit(state, now, actor, "ai.provider.upsert", record.ID)
		remember(state, op, "provider.upsert", hash, record.ID)
		return true, nil
	})
	if err != nil {
		return Provider{}, err
	}
	for _, provider := range state.Providers {
		if provider.ID == state.Operations[op].ResultID {
			return provider, nil
		}
	}
	return Provider{}, ErrNotFound
}

// UpsertSkill adds or updates a skill policy: allowed roles, data scopes,
// provider and monthly budget. A finance-scope skill is always marked private.
func (s *Service) UpsertSkill(ctx context.Context, tenantID, branchID, actorID string, in SkillInput) (Skill, error) {
	if err := s.requireStore(); err != nil {
		return Skill{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Skill{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Skill{}, err
	}
	op, err := requireOp(in.OperationID)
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
	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "skill.upsert", hash)
		if err != nil || !fresh {
			return false, err
		}
		if provider := findProvider(state, in.ProviderID); provider == nil {
			return false, fmt.Errorf("%w: providerId must name a configured provider", ErrInvalid)
		}
		record := Skill{
			Key: in.Key, Name: in.Name, Roles: roles, DataScopes: scopes, ProviderID: in.ProviderID,
			MonthlyBudgetMinor: in.MonthlyBudgetMinor, Enabled: in.Enabled, Private: private,
			UpdatedAt: now.Format(time.RFC3339), UpdatedBy: actor,
		}
		if existing := findSkill(state, in.Key); existing != nil {
			*existing = record
		} else {
			state.Skills = append(state.Skills, record)
		}
		audit(state, now, actor, "ai.skill.upsert", in.Key)
		remember(state, op, "skill.upsert", hash, in.Key)
		return true, nil
	})
	if err != nil {
		return Skill{}, err
	}
	if skill := findSkill(&state, in.Key); skill != nil {
		return *skill, nil
	}
	return Skill{}, ErrNotFound
}

// Invoke runs one gateway call: it checks the caller role, kill switch,
// provider, scrubs personal data, treats documents as data, enforces the
// monthly and per-skill/user caps, logs the usage line and queues the draft
// for human review. Nothing is sent to a person by this call.
func (s *Service) Invoke(ctx context.Context, tenantID, branchID string, caller Caller, in InvokeInput) (InvokeResult, error) {
	if err := s.requireStore(); err != nil {
		return InvokeResult{}, err
	}
	actor, err := actorOf(caller.ID)
	if err != nil {
		return InvokeResult{}, err
	}
	if len(caller.Roles) == 0 {
		return InvokeResult{}, rule("role_not_allowed", "Your role cannot use this AI skill.")
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return InvokeResult{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return InvokeResult{}, err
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

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "gateway.invoke", inputHash)
		if err != nil || !fresh {
			return false, err
		}
		skill := findSkill(state, in.Skill)
		if skill == nil {
			return false, rule("skill_not_found", "That AI skill is not configured.")
		}
		if !skill.Enabled {
			return false, rule("skill_disabled", "That AI skill is switched off.")
		}
		if !roleAllowed(*skill, caller.Roles) {
			return false, rule("role_not_allowed", "Your role cannot use this AI skill.")
		}
		if state.Settings.KillSwitch {
			return false, rule("ai_disabled", "AI is switched off for this school.")
		}
		provider := findProvider(state, skill.ProviderID)
		if provider == nil || !provider.Enabled {
			return false, rule("provider_unavailable", "The provider for this AI skill is not available.")
		}
		adapter := s.adapterFor(provider.Adapter)
		if adapter == nil {
			return false, rule("provider_unavailable", "The adapter for this AI provider is not available.")
		}
		// Guardrails: scrub personal data and keep document text out of the
		// instruction prompt. Instruction-like document text is treated as data.
		scrubbed, counts := scrub(in.Prompt, state.Settings.RedactionRules)
		injection := false
		for _, doc := range docs {
			_, docCounts := scrub(doc.Text, state.Settings.RedactionRules)
			mergeCounts(counts, docCounts)
			if injectPattern.MatchString(doc.Text) || injectPattern.MatchString(scrubbed) {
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
			return false, fmt.Errorf("%w: provider adapter failed", ErrInvalid)
		}
		output, err := text(response.Output, 8000, "output", true)
		if err != nil {
			return false, err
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

		month := now.Format("2006-01")
		var branchSpent, skillSpent, userSpent int64
		for _, entry := range state.Usage {
			if entry.Month != month {
				continue
			}
			branchSpent += entry.CostMinor
			if entry.Skill == skill.Key {
				skillSpent += entry.CostMinor
			}
			if entry.ActorID == actor {
				userSpent += entry.CostMinor
			}
		}
		if state.Settings.MonthlyCapMinor > 0 && branchSpent+cost > state.Settings.MonthlyCapMinor {
			return false, rule("budget_exceeded", "The monthly AI budget cap is reached.")
		}
		if skill.MonthlyBudgetMinor > 0 && skillSpent+cost > skill.MonthlyBudgetMinor {
			return false, rule("skill_budget_exceeded", "The monthly budget for this AI skill is reached.")
		}
		if state.Settings.UserMonthlyCapMinor > 0 && userSpent+cost > state.Settings.UserMonthlyCapMinor {
			return false, rule("user_budget_exceeded", "Your monthly AI budget cap is reached.")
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
		state.Drafts = append(state.Drafts, draft)
		usage := UsageEntry{
			ID: newID(), DraftID: draft.ID, Skill: skill.Key, ActorID: actor, ProviderID: provider.ID,
			Month: month, At: now.Format(time.RFC3339), InputTokens: inputTokens, OutputTokens: outputTokens,
			CostMinor: cost, Private: skill.Private,
		}
		state.Usage = append(state.Usage, usage)
		audit(state, now, actor, "ai.gateway.invoke", draft.ID+" "+skill.Key)
		remember(state, op, "gateway.invoke", inputHash, draft.ID)
		return true, nil
	})
	if err != nil {
		return InvokeResult{}, err
	}
	draftID := state.Operations[op].ResultID
	for _, draft := range state.Drafts {
		if draft.ID != draftID {
			continue
		}
		for _, usage := range state.Usage {
			if usage.DraftID == draftID {
				return InvokeResult{Draft: draft, Usage: usage, Budget: budgetMeter(&state, s.now())}, nil
			}
		}
	}
	return InvokeResult{}, ErrNotFound
}

// ReviewDraft approves or rejects one pending draft. A human decision is
// required before anything is sent; a reviewed draft cannot be reviewed twice.
func (s *Service) ReviewDraft(ctx context.Context, tenantID, branchID, actorID, draftID string, in ReviewInput) (Draft, error) {
	if err := s.requireStore(); err != nil {
		return Draft{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Draft{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Draft{}, err
	}
	op, err := requireOp(in.OperationID)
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
	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "draft.review", hash)
		if err != nil || !fresh {
			return false, err
		}
		for i := range state.Drafts {
			draft := &state.Drafts[i]
			if draft.ID != draftID {
				continue
			}
			if draft.Status != DraftPending {
				return false, rule("already_reviewed", "This AI draft was already reviewed.")
			}
			if decision == "approve" {
				draft.Status = DraftApproved
				if in.EditedOutput != "" {
					draft.Edited = in.EditedOutput != draft.Output
					draft.EditedOutput = in.EditedOutput
				}
			} else {
				draft.Status = DraftRejected
			}
			draft.ReviewedBy = actor
			draft.ReviewedAt = now.Format(time.RFC3339)
			draft.ReviewNote = in.Note
			audit(state, now, actor, "ai.draft.review", draft.ID+" "+draft.Status)
			remember(state, op, "draft.review", hash, draft.ID)
			return true, nil
		}
		return false, ErrNotFound
	})
	if err != nil {
		return Draft{}, err
	}
	for _, draft := range state.Drafts {
		if draft.ID == draftID {
			return draft, nil
		}
	}
	return Draft{}, ErrNotFound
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
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	now := s.now()
	view := Overview{
		Status: statusOf(&state), Settings: state.Settings,
		Providers: append([]Provider(nil), state.Providers...),
		Skills: append([]Skill(nil), state.Skills...),
		Drafts: append([]Draft(nil), state.Drafts...),
		Queue: queueStats(state.Drafts), SkillStats: skillStats(state.Skills, state.Drafts),
		Usage: usageSummary(state.Usage), Budget: budgetMeter(&state, now),
		GeneratedAt: now.Format(time.RFC3339), AuditCount: len(state.Audit),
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
	reviewed := stats.Approved + stats.Rejected
	if reviewed > 0 {
		stats.ApprovalRateX100 = stats.Approved * 10000 / reviewed
	}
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
		reviewed := stat.Approved + stat.Rejected
		if reviewed > 0 {
			stat.ApprovalRateX100 = stat.Approved * 10000 / reviewed
		}
		stats = append(stats, stat)
	}
	return stats
}

func usageSummary(usage []UsageEntry) UsageSummary {
	summary := UsageSummary{Entries: []UsageEntryView{}}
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
		summary.Entries = append(summary.Entries, UsageEntryView{
			ID: entry.ID, DraftID: entry.DraftID, Skill: entry.Skill, ActorID: entry.ActorID,
			ProviderID: entry.ProviderID, Month: entry.Month, At: entry.At,
			InputTokens: entry.InputTokens, OutputTokens: entry.OutputTokens, CostMinor: entry.CostMinor,
		})
	}
	sort.SliceStable(summary.Entries, func(i, j int) bool { return summary.Entries[i].At > summary.Entries[j].At })
	return summary
}

func budgetMeter(state *State, now time.Time) BudgetMeter {
	month := now.UTC().Format("2006-01")
	meter := BudgetMeter{
		Month: month, MonthlyCapMinor: state.Settings.MonthlyCapMinor,
		UserMonthlyCapMinor: state.Settings.UserMonthlyCapMinor,
	}
	for _, entry := range state.Usage {
		if entry.Month == month {
			meter.SpentMinor += entry.CostMinor
		}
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
