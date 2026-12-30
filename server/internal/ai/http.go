// HTTP routes for the AI gateway and safeguards family (FAM-17: R-01, R-02,
// R-03). Every route needs a verified staff token and tenant scope; management
// routes need ai.manage, the gateway needs ai.use, review needs ai.review and
// reads need ai.read. Tenant identity comes from the verified principal and the
// branch from the token's branch list.
package ai

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"

	"campuscore/server/internal/aiplan"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
	"campuscore/server/internal/semantic"
)

const maxBodyBytes = 1 << 20

// Server mounts the AI governance routes.
type Server struct {
	Service *Service
	Planner *semantic.Planner
	log     *slog.Logger
}

func NewServer(store Store, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, ErrStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Service: &Service{Store: store}, log: logger}, nil
}

// Mount registers the authenticated AI routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/ai", s.overview)
	mux.HandleFunc("POST /v1/ai/settings", s.configureSettings)
	mux.HandleFunc("POST /v1/ai/providers", s.upsertProvider)
	mux.HandleFunc("POST /v1/ai/skills", s.upsertSkill)
	mux.HandleFunc("POST /v1/ai/gateway/invoke", s.invoke)
	mux.HandleFunc("POST /v1/ai/semantic/query", s.semanticQuery)
	mux.HandleFunc("GET /v1/ai/threads", s.copilotThreads)
	mux.HandleFunc("GET /v1/ai/threads/{threadId}", s.copilotThread)
	mux.HandleFunc("POST /v1/ai/copilot/ask", s.copilotAsk)
	mux.HandleFunc("POST /v1/ai/drafts/{draftId}/review", s.reviewDraft)
}

// semanticQueryInput is a proposed plan from a model or client. The server
// validates it against the approved metric dictionary and the caller's scope
// before any query runs.
type semanticQueryInput struct {
	BranchID string            `json:"branchId"`
	Metric   string            `json:"metric"`
	Filters  map[string]string `json:"filters,omitempty"`
	Limit    int               `json:"limit,omitempty"`
}

func semanticRefusalCode(err error) string {
	switch {
	case errors.Is(err, aiplan.ErrUnknownMetric):
		return "unknown_metric"
	case errors.Is(err, aiplan.ErrUnknownFilter):
		return "unknown_filter"
	case errors.Is(err, aiplan.ErrPermission):
		return "permission_denied"
	case errors.Is(err, aiplan.ErrMissingTenant):
		return "tenant_scope"
	case errors.Is(err, aiplan.ErrOutOfScope):
		return "out_of_scope"
	case errors.Is(err, aiplan.ErrSuspiciousValue):
		return "refused_value"
	case errors.Is(err, aiplan.ErrValueTooLong), errors.Is(err, semantic.ErrInvalidFilter):
		return "invalid_filter"
	case errors.Is(err, aiplan.ErrTooManyRows), errors.Is(err, aiplan.ErrInvalidLimit):
		return "invalid_limit"
	case errors.Is(err, semantic.ErrInvalidScope):
		return "invalid_scope"
	case errors.Is(err, semantic.ErrNoDatabase):
		return "semantic_unavailable"
	case errors.Is(err, semantic.ErrUnsupportedQuestion):
		return "unsupported_question"
	default:
		return "internal_error"
	}
}

func semanticStatus(code string) int {
	switch code {
	case "permission_denied", "tenant_scope", "out_of_scope":
		return http.StatusForbidden
	case "unknown_metric", "unknown_filter", "refused_value", "invalid_filter", "invalid_limit", "invalid_scope", "unsupported_question":
		return http.StatusBadRequest
	case "semantic_unavailable":
		return http.StatusServiceUnavailable
	default:
		return http.StatusInternalServerError
	}
}

func semanticPrincipal(r *http.Request, tenantID string) aiplan.Principal {
	who := aiplan.Principal{TenantID: tenantID}
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		return who
	}
	who.UserID = strings.TrimSpace(p.Subject)
	who.TenantAdmin = p.Admin
	who.Permissions = make(map[string]bool, len(p.Permissions))
	for _, perm := range p.Permissions {
		if trimmed := strings.TrimSpace(perm); trimmed != "" {
			who.Permissions[trimmed] = true
		}
	}
	who.BranchIDs = make(map[string]bool, len(p.Branches))
	for _, branch := range p.Branches {
		trimmed := strings.TrimSpace(branch)
		if trimmed == "*" {
			who.TenantAdmin = true
			continue
		}
		if trimmed != "" {
			who.BranchIDs[strings.ToLower(trimmed)] = true
		}
	}
	return who
}

func (s *Server) semanticQuery(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionUse)
	if !ok {
		return
	}
	var body semanticQueryInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	branch = strings.ToLower(strings.TrimSpace(branch))
	actor := subject(r)
	audit := func(action, detail string) error {
		return s.Service.Store.AppendAudit(r.Context(), tenant, branch, AuditEvent{
			ID: newID(), Actor: actor, Action: action, Detail: detail, At: s.Service.now(),
		})
	}
	refuse := func(err error) {
		code := semanticRefusalCode(err)
		if auditErr := audit("ai.semantic.refused", "reason="+code); auditErr != nil && s.log != nil {
			s.log.Error("ai semantic refusal audit failed", "kind", fmt.Sprintf("%T", auditErr))
		}
		s.failSemantic(w, err)
	}
	if s.Planner == nil || s.Planner.Executor == nil {
		s.failSemantic(w, semantic.ErrNoDatabase)
		return
	}
	state, err := s.Service.Store.LoadConfig(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	ensureState(&state)
	if state.Settings.KillSwitch {
		if auditErr := audit("ai.semantic.refused", "reason=ai_disabled"); auditErr != nil && s.log != nil {
			s.log.Error("ai semantic refusal audit failed", "kind", fmt.Sprintf("%T", auditErr))
		}
		s.fail(w, rule("ai_disabled", "AI is switched off for this school. Screens work without AI."))
		return
	}
	plan := aiplan.Plan{
		Metric:  strings.TrimSpace(body.Metric),
		Filters: make(map[string]string, len(body.Filters)+1),
		Limit:   body.Limit,
	}
	for key, value := range body.Filters {
		plan.Filters[strings.TrimSpace(key)] = strings.TrimSpace(value)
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
	if err := audit("ai.semantic.query", "metric="+result.Metric); err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) failSemantic(w http.ResponseWriter, err error) {
	code := semanticRefusalCode(err)
	detail := "The semantic query could not be completed."
	switch code {
	case "unknown_metric":
		detail = "That metric is not in the approved dictionary."
	case "unknown_filter":
		detail = "A filter is not allowed for this metric."
	case "permission_denied":
		detail = "You do not have permission for this metric."
	case "tenant_scope":
		detail = "A tenant token is required."
	case "out_of_scope":
		detail = "The requested branch or class is outside your scope."
	case "refused_value":
		detail = "A filter value looks like an instruction or query, not data."
	case "invalid_filter":
		detail = "A filter value has an invalid shape."
	case "invalid_limit":
		detail = "The requested row limit is not allowed."
	case "invalid_scope":
		detail = "The server scope is not valid."
	case "semantic_unavailable":
		detail = "The semantic query service is not configured on this server."
	case "unsupported_question":
		detail = "The question is not covered by an approved metric. Try asking about students, attendance or fee totals."
	default:
		if s.log != nil {
			s.log.Error("ai semantic route failure", "kind", fmt.Sprintf("%T", err))
		}
	}
	writeProblem(w, semanticStatus(code), code, detail)
}

func (s *Server) overview(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	view, err := s.Service.Overview(r.Context(), tenant, branch, subject(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view)
}

func (s *Server) configureSettings(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body SettingsInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.ConfigureSettings(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) upsertProvider(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body ProviderInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.UpsertProvider(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) upsertSkill(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionManage)
	if !ok {
		return
	}
	var body SkillInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.UpsertSkill(r.Context(), tenant, branch, subject(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) invoke(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionUse)
	if !ok {
		return
	}
	var body InvokeInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.Invoke(r.Context(), tenant, branch, caller(r), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func (s *Server) reviewDraft(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionReview)
	if !ok {
		return
	}
	var body ReviewInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Service.ReviewDraft(r.Context(), tenant, branch, subject(r), r.PathValue("draftId"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

func caller(r *http.Request) Caller {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		return Caller{}
	}
	return Caller{ID: strings.TrimSpace(p.Subject), Roles: append([]string(nil), p.Roles...)}
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return "", false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return "", false
	}
	return p.TenantID, true
}

func branchScope(w http.ResponseWriter, r *http.Request, branchID string) (string, bool) {
	branch := strings.TrimSpace(branchID)
	if branch == "" || !isUUID(branch) {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required and must be a valid UUID.")
		return "", false
	}
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Admin || len(p.Branches) == 0 {
		return branch, true
	}
	for _, permitted := range p.Branches {
		if strings.TrimSpace(permitted) == "*" || strings.EqualFold(permitted, branch) {
			return branch, true
		}
	}
	writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
	return "", false
}

func decode(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return false
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must contain one JSON object.")
		return false
	}
	return true
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	var ruleErr *RuleError
	switch {
	case errors.As(err, &ruleErr):
		writeProblem(w, http.StatusConflict, ruleErr.Code, ruleErr.Message)
	case errors.Is(err, ErrOpConflict):
		writeProblem(w, http.StatusConflict, "operation_conflict", "This operation id was already used with different data.")
	case errors.Is(err, ErrConflict):
		writeProblem(w, http.StatusConflict, "state_conflict", "AI records changed on another device. Reload and try again.")
	case errors.Is(err, ErrNotFound):
		writeProblem(w, http.StatusNotFound, "not_found", "No AI record matches those details.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "Tenant and branch are required.")
	case errors.Is(err, ErrInvalid):
		writeProblem(w, http.StatusBadRequest, "invalid_request", strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
	case errors.Is(err, ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "ai_not_configured", "The AI service is not configured on this server.")
	default:
		if s.log != nil {
			s.log.Error("ai route failure", "kind", fmt.Sprintf("%T", err))
		}
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	})
}
