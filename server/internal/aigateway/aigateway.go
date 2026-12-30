// Package aigateway is the copilot gateway (FAM-23: R-11, R-12, R-13, R-14,
// R-25). It answers plain-language questions from permitted records through the
// governed semantic layer, prepares actions for the asker's own approval,
// never executes money, marks or role changes, keeps a role skills library,
// and reports the active fallback level. The model never sees tables or SQL.
package aigateway

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

	"campuscore/server/internal/ai"
	"campuscore/server/internal/aigovsemantic"
	"campuscore/server/internal/aiplan"
	"campuscore/server/internal/identity"
)

const (
	ActionRead   = "ai.read"
	ActionUse    = "ai.use"
	ActionManage = "ai.manage"

	FallbackCloud  = "cloud"
	FallbackLocal  = "local"
	FallbackSearch = "search"
	FallbackPlain  = "plain"
	FallbackOff    = "off"

	PlanPrepared = "prepared"
	PlanExecuted = "executed"
	PlanRejected = "rejected"
	PlanUndone   = "undone"

	MessageUser      = "user"
	MessageAssistant = "assistant"

	DefaultThreshold = 60
	maxQuestionLen   = 1000
)

var (
	ErrInvalid    = errors.New("aigateway: invalid request")
	ErrNotFound   = errors.New("aigateway: not found")
	ErrConflict   = errors.New("aigateway: state changed on another device")
	ErrOpConflict = errors.New("aigateway: operation id was used for another payload")
	ErrStore      = errors.New("aigateway: store is not configured")
	ErrScope      = errors.New("aigateway: tenant and branch are required")
	ErrSemantic   = errors.New("aigateway: semantic layer is not configured")
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "aigateway rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

var (
	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	keyPattern  = regexp.MustCompile(`^[a-z0-9][a-z0-9_]{0,59}$`)
)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// Caller is the verified staff user and their token scope.
type Caller struct {
	ID          string
	Roles       []string
	Permissions []string
	Branches    []string
	TenantAdmin bool
	ClassScope  []string
}

func (c Caller) has(permission string) bool {
	for _, perm := range c.Permissions {
		trimmed := strings.TrimSpace(perm)
		if trimmed == "*" || trimmed == permission {
			return true
		}
	}
	return false
}

func (c Caller) principal() aiplan.Principal {
	perms := make(map[string]bool, len(c.Permissions))
	for _, perm := range c.Permissions {
		if trimmed := strings.TrimSpace(perm); trimmed != "" {
			perms[trimmed] = true
		}
	}
	branches := make(map[string]bool)
	for _, raw := range c.Branches {
		branch := strings.TrimSpace(raw)
		if branch == "" {
			continue
		}
		if branch == "*" {
			continue
		}
		branches[branch] = true
	}
	classes := make(map[string]bool)
	for _, raw := range c.ClassScope {
		if class := strings.TrimSpace(raw); class != "" {
			classes[class] = true
		}
	}
	return aiplan.Principal{
		TenantID: "", UserID: strings.TrimSpace(c.ID), Permissions: perms,
		BranchIDs: branches, TenantAdmin: c.TenantAdmin, ClassScope: classes,
	}
}

// Source is one citation shown on the answer card.
type Source struct {
	Kind string `json:"kind"` // metric, table, scope, fallback
	Ref  string `json:"ref"`
}

// Table is the structured result shown with an answer.
type Table struct {
	Columns   []string   `json:"columns"`
	Rows      [][]string `json:"rows"`
	Truncated bool       `json:"truncated,omitempty"`
}

// ActionTarget is one affected record on a plan card.
type ActionTarget struct {
	StudentID string `json:"studentId"`
	Name      string `json:"name"`
	DueMinor  int64  `json:"dueMinor,omitempty"`
}

// ActionPlan is a prepared action. Nothing runs until the asker approves it.
type ActionPlan struct {
	ID          string         `json:"id"`
	ThreadID    string         `json:"threadId,omitempty"`
	Actor       string         `json:"-"`
	Kind        string         `json:"kind"`
	Title       string         `json:"title"`
	Summary     string         `json:"summary"`
	Targets     []ActionTarget `json:"targets,omitempty"`
	TargetCount int            `json:"targetCount"`
	Status      string         `json:"status"`
	Version     int64          `json:"-"`
	ApprovedBy  string         `json:"approvedBy,omitempty"`
	DecidedAt   string         `json:"decidedAt,omitempty"`
	UndoneAt    string         `json:"undoneAt,omitempty"`
	CreatedAt   string         `json:"createdAt"`
}

// ActionEvent is an append-only record of a queued or cancelled reminder.
type ActionEvent struct {
	ID        string    `json:"id"`
	PlanID    string    `json:"planId"`
	StudentID string    `json:"studentId"`
	Event     string    `json:"event"` // queued or cancelled
	Actor     string    `json:"actor"`
	At        time.Time `json:"at"`
}

// Answer is the assistant response stored with a message.
type Answer struct {
	ID            string      `json:"id"`
	ThreadID      string      `json:"threadId"`
	Role          string      `json:"role"`
	Language      string      `json:"language"`
	Text          string      `json:"text"`
	Metric        string      `json:"metric,omitempty"`
	QueryPlan     string      `json:"queryPlan,omitempty"`
	Table         *Table      `json:"table,omitempty"`
	Sources       []Source    `json:"sources"`
	Confidence    int         `json:"confidence"`
	Fallback      string      `json:"fallback"`
	Refused       bool        `json:"refused,omitempty"`
	RefusalReason string      `json:"refusalReason,omitempty"`
	Abstained     bool        `json:"abstained,omitempty"`
	RowCount      int         `json:"rowCount"`
	ActionPlan    *ActionPlan `json:"actionPlan,omitempty"`
}

// Message is one chat message in a thread.
type Message struct {
	ID        string  `json:"id"`
	ThreadID  string  `json:"threadId"`
	Role      string  `json:"role"`
	Language  string  `json:"language"`
	Text      string  `json:"text"`
	Answer    *Answer `json:"answer,omitempty"`
	CreatedAt string  `json:"createdAt"`
}

// Thread is a saved conversation owned by one actor.
type Thread struct {
	ID           string `json:"id"`
	Actor        string `json:"-"`
	Title        string `json:"title"`
	Language     string `json:"language"`
	CreatedAt    string `json:"createdAt"`
	UpdatedAt    string `json:"updatedAt"`
	MessageCount int    `json:"messageCount,omitempty"`
}

// ThreadView is one thread with its messages.
type ThreadView struct {
	Thread   Thread    `json:"thread"`
	Messages []Message `json:"messages"`
}

// Skill declares one prompt shortcut: the data it may read and the actions it
// may prepare. Skills are visible, versioned and switchable per role.
type Skill struct {
	Key                 string   `json:"key"`
	Name                string   `json:"name"`
	Description         string   `json:"description,omitempty"`
	Prompt              string   `json:"prompt"`
	Roles               []string `json:"roles"`
	Metrics             []string `json:"metrics"`
	Actions             []string `json:"actions,omitempty"`
	Enabled             bool     `json:"enabled"`
	BuiltIn             bool     `json:"builtIn"`
	Version             int      `json:"version"`
	ConfidenceThreshold int      `json:"confidenceThreshold,omitempty"`
}

// State is the branch copilot configuration document.
type State struct {
	Version          int64   `json:"-"`
	DefaultThreshold int     `json:"defaultThreshold"`
	Skills           []Skill `json:"skills"`
}

// OperationRecord is one idempotent command outcome.
type OperationRecord struct {
	ID     string          `json:"-"`
	Kind   string          `json:"kind"`
	Hash   string          `json:"hash"`
	Result json.RawMessage `json:"result"`
}

// AuditEvent is one append-only copilot audit line. It never holds personal data.
type AuditEvent struct {
	ID     string    `json:"id"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Detail string    `json:"detail"`
	At     time.Time `json:"at"`
}

// AskInput asks a question or runs a skill shortcut.
type AskInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	ThreadID    string `json:"threadId,omitempty"`
	Question    string `json:"question"`
	Language    string `json:"language,omitempty"`
	Skill       string `json:"skill,omitempty"`
}

// AskResult is the saved answer with the new user message.
type AskResult struct {
	ThreadID    string  `json:"threadId"`
	UserMessage Message `json:"userMessage"`
	Answer      Answer  `json:"answer"`
}

// DecisionInput approves or rejects one prepared plan.
type DecisionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Decision    string `json:"decision"`
}

// UndoInput undoes one executed plan.
type UndoInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}

// SkillInput adds, edits, enables or disables one skill.
type SkillInput struct {
	BranchID            string   `json:"branchId"`
	OperationID         string   `json:"operationId"`
	Key                 string   `json:"key"`
	Name                string   `json:"name"`
	Description         string   `json:"description,omitempty"`
	Prompt              string   `json:"prompt"`
	Roles               []string `json:"roles"`
	Metrics             []string `json:"metrics"`
	Actions             []string `json:"actions,omitempty"`
	Enabled             bool     `json:"enabled"`
	ConfidenceThreshold int      `json:"confidenceThreshold,omitempty"`
}

// Overview is the copilot screen read model.
type Overview struct {
	Fallback         string   `json:"fallback"`
	FallbackMessage  string   `json:"fallbackMessage,omitempty"`
	KillSwitch       bool     `json:"killSwitch"`
	BudgetExceeded   bool     `json:"budgetExceeded"`
	DefaultThreshold int      `json:"defaultThreshold"`
	Skills           []Skill  `json:"skills"`
	ManageSkills     []Skill  `json:"manageSkills,omitempty"`
	Threads          []Thread `json:"threads"`
	Metrics          []string `json:"metrics"`
	ActionKinds      []string `json:"actionKinds"`
	GeneratedAt      string   `json:"generatedAt"`
}

// Governance reads the existing AI governance status and budget (FAM-17) so
// the copilot reuses one kill switch, budget cap and provider setting.
type Governance interface {
	Status(ctx context.Context, tenant, branch, actor string) (ai.StatusView, ai.BudgetMeter, error)
}

// AIGovernance implements Governance over the existing AI service.
type AIGovernance struct {
	Service *ai.Service
}

func (g AIGovernance) Status(ctx context.Context, tenant, branch, actor string) (ai.StatusView, ai.BudgetMeter, error) {
	if g.Service == nil {
		return ai.StatusView{}, ai.BudgetMeter{}, ErrStore
	}
	overview, err := g.Service.Overview(ctx, tenant, branch, actor)
	if err != nil {
		return ai.StatusView{}, ai.BudgetMeter{}, err
	}
	return overview.Status, overview.Budget, nil
}

// Adapter is one model provider adapter for phrasing an answer from approved
// facts. It never receives tables, SQL or unredacted personal data.
type AdapterRequest struct {
	Question      string
	Language      string
	Metric        string
	MetricLabel   string
	RowCount      int
	TotalDueMinor int64
	Fallback      string
	Facts         []string
}

// AdapterResponse is one phrased answer.
type AdapterResponse struct {
	Text       string
	Confidence int
}

// Adapter is the provider adapter interface.
type Adapter interface {
	Phrase(ctx context.Context, req AdapterRequest) (AdapterResponse, error)
}

func builtInSkills() []Skill {
	return []Skill{
		{
			Key: "owner_morning_review", Name: "Owner morning review",
			Description: "Total unpaid fees across the school, with the families who owe most.",
			Prompt:      "Total dues school-wide", Roles: []string{"tenant_admin"},
			Metrics: []string{semantic.MetricFeeDues}, Enabled: true, BuiltIn: true, Version: 1,
		},
		{
			Key: "principal_attendance_check", Name: "Principal attendance check",
			Description: "Lowest attendance this month for the branch.",
			Prompt:      "Lowest attendance this month", Roles: []string{"principal", "vice_principal", "branch_manager"},
			Metrics: []string{semantic.MetricAttendance}, Enabled: true, BuiltIn: true, Version: 1,
		},
		{
			Key: "accountant_defaulter_followup", Name: "Accountant defaulter follow-up",
			Description: "Prepare fee reminders for every family with unpaid dues. Nothing is queued until you approve.",
			Prompt:      "Send fee reminders to defaulters", Roles: []string{"accountant", "tenant_admin", "principal"},
			Metrics: []string{semantic.MetricFeeDues}, Actions: []string{semantic.ActionSendReminders},
			Enabled: true, BuiltIn: true, Version: 1,
		},
		{
			Key: "registrar_admission_pipeline", Name: "Registrar admission pipeline",
			Description: "Admission enquiries counted by stage.",
			Prompt:      "Show admission pipeline", Roles: []string{"registrar", "admissions_officer", "principal", "tenant_admin"},
			Metrics: []string{semantic.MetricAdmissions}, Enabled: true, BuiltIn: true, Version: 1,
		},
		{
			Key: "teacher_class_summary", Name: "Teacher weekly class summary",
			Description: "Lowest attendance this month for the branch scope.",
			Prompt:      "Lowest attendance this month", Roles: []string{"teacher", "vice_principal", "principal"},
			Metrics: []string{semantic.MetricAttendance}, Enabled: true, BuiltIn: true, Version: 1,
		},
		{
			Key: "cashier_day_end_check", Name: "Cashier day-end check",
			Description: "Outstanding dues summary for the end of the day.",
			Prompt:      "Total dues school-wide", Roles: []string{"fee_cashier", "accountant"},
			Metrics: []string{semantic.MetricFeeDues}, Enabled: true, BuiltIn: true, Version: 1,
		},
	}
}

func builtInKeys() map[string]bool {
	out := make(map[string]bool)
	for _, skill := range builtInSkills() {
		out[skill.Key] = true
	}
	return out
}

func ensureState(state *State) {
	if state.DefaultThreshold <= 0 || state.DefaultThreshold > 100 {
		state.DefaultThreshold = DefaultThreshold
	}
	if state.Skills == nil {
		state.Skills = []Skill{}
	}
}

// mergedSkills applies branch overrides over the built-in library.
func mergedSkills(state State) []Skill {
	byKey := make(map[string]Skill)
	for _, skill := range builtInSkills() {
		byKey[skill.Key] = skill
	}
	for _, override := range state.Skills {
		if builtInKeys()[override.Key] {
			override.BuiltIn = true
		}
		byKey[override.Key] = override
	}
	keys := make([]string, 0, len(byKey))
	for key := range byKey {
		keys = append(keys, key)
	}
	sortStrings(keys)
	out := make([]Skill, 0, len(keys))
	for _, key := range keys {
		out = append(out, byKey[key])
	}
	return out
}

func sortStrings(values []string) {
	for i := 1; i < len(values); i++ {
		for j := i; j > 0 && values[j] < values[j-1]; j-- {
			values[j], values[j-1] = values[j-1], values[j]
		}
	}
}

func findSkill(skills []Skill, key string) *Skill {
	for i := range skills {
		if skills[i].Key == key {
			copy := skills[i]
			return &copy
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
			if role == strings.ToLower(strings.TrimSpace(allowed)) {
				return true
			}
		}
	}
	return false
}

func validateRole(role string) bool {
	_, ok := identity.TenantRolePermissions[strings.ToLower(strings.TrimSpace(role))]
	return ok
}

func fmtMinor(minor int64) string {
	negative := minor < 0
	if negative {
		minor = -minor
	}
	major := minor / 100
	rest := minor % 100
	digits := fmt.Sprintf("%d", major)
	var b strings.Builder
	for i, ch := range digits {
		if i > 0 && (len(digits)-i)%3 == 0 {
			b.WriteByte(',')
		}
		b.WriteRune(ch)
	}
	out := b.String()
	if rest != 0 {
		out += fmt.Sprintf(".%02d", rest)
	}
	if negative {
		return "-Rs " + out
	}
	return "Rs " + out
}
