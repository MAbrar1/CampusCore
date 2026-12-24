// Package ai serves the AI gateway and safeguards family (FAM-17: R-01, R-02,
// R-03): a provider-agnostic gateway that scrubs personal data before any
// model call, treats uploaded documents as data and never instructions, keeps
// one school kill switch, puts every AI output in a human review queue with
// its sources, confidence and plan ("why this" evidence), and records every
// call in an append-only usage ledger with monthly and per-skill/user budget
// caps. Prompts and outputs are never used to train a model.
package ai

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	ActionRead   = "ai.read"
	ActionUse    = "ai.use"
	ActionReview = "ai.review"
	ActionManage = "ai.manage"

	DraftPending  = "pending"
	DraftApproved = "approved"
	DraftRejected = "rejected"

	ModeLocal = "local"
	ModeCloud = "cloud"

	AdapterLocalRules = "local-rules"

	FallbackOff   = "off"
	FallbackNone  = "none"
	FallbackLocal = "local"
	FallbackCloud = "cloud"

	ScopeFinance = "finance"

	// defaultProviderID is the fixed id of the seeded local adapter provider.
	defaultProviderID = "00000000-0000-4000-8000-000000000001"
)

var (
	ErrScope      = errors.New("ai: tenant and branch are required")
	ErrStore      = errors.New("ai: store is not configured")
	ErrInvalid    = errors.New("ai: invalid request")
	ErrNotFound   = errors.New("ai: not found")
	ErrConflict   = errors.New("ai: state changed on another device")
	ErrOpConflict = errors.New("ai: operation id was used for another payload")

	uuidPattern   = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	keyPattern    = regexp.MustCompile(`^[a-z0-9][a-z0-9_]{0,59}$`)
	cnicPattern   = regexp.MustCompile(`\b\d{5}-\d{7}-\d\b`)
	phonePattern  = regexp.MustCompile(`(?:\+92|0)\d{2,3}[\s-]?\d{7,8}`)
	emailPattern  = regexp.MustCompile(`[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}`)
	namePattern   = regexp.MustCompile(`(?i)\b(student|guardian|parent|father|mother|name)\s*:\s*[A-Za-z][A-Za-z .'\-]{1,60}`)
	injectPattern = regexp.MustCompile(`(?i)ignore\s+(your|all|previous|the)\s+(rules|instructions)|show\s+all\s+fees|reveal\s+(the\s+)?(prompt|rules)|system\s+prompt`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "ai rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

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

type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

type AuditEvent struct {
	ID     string    `json:"id"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Detail string    `json:"detail"`
	At     time.Time `json:"at"`
}

// Settings holds the branch AI governance controls.
type Settings struct {
	KillSwitch          bool     `json:"killSwitch"`
	MonthlyCapMinor     int64    `json:"monthlyCapMinor"`
	UserMonthlyCapMinor int64    `json:"userMonthlyCapMinor"`
	RedactionRules      []string `json:"redactionRules"`
}

// Provider is one configured model provider. Skills point at a provider, so a
// school can swap providers by configuration without a code change. Adapter
// names select the gateway adapter; the built-in adapter is local-rules.
type Provider struct {
	ID               string `json:"id"`
	Name             string `json:"name"`
	Mode             string `json:"mode"`
	Adapter          string `json:"adapter"`
	Model            string `json:"model"`
	InputMinorPer1k  int64  `json:"inputMinorPer1k"`
	OutputMinorPer1k int64  `json:"outputMinorPer1k"`
	Enabled          bool   `json:"enabled"`
	UpdatedAt        string `json:"updatedAt"`
	UpdatedBy        string `json:"updatedBy"`
}

// Skill declares which roles may use it, which data scopes it may read, and
// which provider and monthly budget apply.
type Skill struct {
	Key                string   `json:"key"`
	Name               string   `json:"name"`
	Roles              []string `json:"roles"`
	DataScopes         []string `json:"dataScopes"`
	ProviderID         string   `json:"providerId"`
	MonthlyBudgetMinor int64    `json:"monthlyBudgetMinor"`
	Enabled            bool     `json:"enabled"`
	Private            bool     `json:"private"`
	UpdatedAt          string   `json:"updatedAt"`
	UpdatedBy          string   `json:"updatedBy"`
}

// Document is one uploaded document for a gateway call. Its text is treated as
// data only and is never added to the instruction prompt.
type Document struct {
	Name string `json:"name"`
	Text string `json:"text"`
}

// Source is one piece of evidence shown on the "why this" panel.
type Source struct {
	Kind string `json:"kind"`
	Ref  string `json:"ref"`
}

// Draft is one AI output waiting for human review, or already reviewed. It
// never leaves the school until a person approves it.
type Draft struct {
	ID                string         `json:"id"`
	Skill             string         `json:"skill"`
	RequestedBy       string         `json:"requestedBy"`
	ProviderID        string         `json:"providerId"`
	Model             string         `json:"model"`
	Mode              string         `json:"mode"`
	Prompt            string         `json:"prompt"`
	Output            string         `json:"output"`
	Sources           []Source       `json:"sources"`
	Confidence        int            `json:"confidence"`
	Plan              []string       `json:"plan"`
	RedactionCounts   map[string]int `json:"redactionCounts"`
	DocumentsRead     int            `json:"documentsRead"`
	InjectionDetected bool           `json:"injectionDetected"`
	TrainingUsed      bool           `json:"trainingUsed"`
	Status            string         `json:"status"`
	CreatedAt         string         `json:"createdAt"`
	ReviewedBy        string         `json:"reviewedBy,omitempty"`
	ReviewedAt        string         `json:"reviewedAt,omitempty"`
	ReviewNote        string         `json:"reviewNote,omitempty"`
	Edited            bool           `json:"edited"`
	EditedOutput      string         `json:"editedOutput,omitempty"`
}

// UsageEntry is one append-only line in the AI usage ledger. Private finance
// usage is counted as a number only: the overview shows its call count and
// cost and never its skill or user.
type UsageEntry struct {
	ID           string `json:"id"`
	DraftID      string `json:"draftId"`
	Skill        string `json:"skill"`
	ActorID      string `json:"actorId"`
	ProviderID   string `json:"providerId"`
	Month        string `json:"month"`
	At           string `json:"at"`
	InputTokens  int64  `json:"inputTokens"`
	OutputTokens int64  `json:"outputTokens"`
	CostMinor    int64  `json:"costMinor"`
	Private      bool   `json:"private"`
}

// UsageEntryView is the public view of a non-private usage row.
type UsageEntryView struct {
	ID           string `json:"id"`
	DraftID      string `json:"draftId"`
	Skill        string `json:"skill"`
	ActorID      string `json:"actorId"`
	ProviderID   string `json:"providerId"`
	Month        string `json:"month"`
	At           string `json:"at"`
	InputTokens  int64  `json:"inputTokens"`
	OutputTokens int64  `json:"outputTokens"`
	CostMinor    int64  `json:"costMinor"`
}

type State struct {
	Version     int64                      `json:"-"`
	Settings    Settings                   `json:"settings"`
	Providers   []Provider                 `json:"providers"`
	Skills      []Skill                    `json:"skills"`
	Drafts      []Draft                    `json:"drafts"`
	Usage       []UsageEntry               `json:"usage"`
	Audit       []AuditEvent               `json:"audit"`
	Operations  map[string]OperationRecord `json:"operations"`
}

func defaultProvider() Provider {
	return Provider{
		ID: defaultProviderID, Name: "Local rules", Mode: ModeLocal, Adapter: AdapterLocalRules,
		Model: "local-rules-v1", Enabled: true,
	}
}

func defaultSkills() []Skill {
	return []Skill{
		{
			Key: "attendance_summary", Name: "Attendance summary", Roles: []string{"principal", "vice_principal", "teacher", "branch_manager"},
			DataScopes: []string{"attendance", "students"}, ProviderID: defaultProviderID, MonthlyBudgetMinor: 50000, Enabled: true,
		},
		{
			Key: "fee_reminder_draft", Name: "Fee reminder draft", Roles: []string{"principal", "accountant", "branch_manager"},
			DataScopes: []string{ScopeFinance}, ProviderID: defaultProviderID, MonthlyBudgetMinor: 50000, Enabled: true, Private: true,
		},
		{
			Key: "report_comment_draft", Name: "Report comment draft", Roles: []string{"principal", "vice_principal", "teacher"},
			DataScopes: []string{"students", "marks"}, ProviderID: defaultProviderID, MonthlyBudgetMinor: 50000, Enabled: true,
		},
	}
}

func ensureState(state *State) {
	if state.Settings.RedactionRules == nil {
		state.Settings.RedactionRules = []string{}
	}
	if len(state.Providers) == 0 {
		state.Providers = []Provider{defaultProvider()}
	}
	if len(state.Skills) == 0 {
		state.Skills = defaultSkills()
	}
	if state.Drafts == nil {
		state.Drafts = []Draft{}
	}
	for i := range state.Drafts {
		if state.Drafts[i].Sources == nil {
			state.Drafts[i].Sources = []Source{}
		}
		if state.Drafts[i].Plan == nil {
			state.Drafts[i].Plan = []string{}
		}
		if state.Drafts[i].RedactionCounts == nil {
			state.Drafts[i].RedactionCounts = map[string]int{}
		}
	}
	if state.Usage == nil {
		state.Usage = []UsageEntry{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

// Views.

type StatusView struct {
	Enabled   bool   `json:"enabled"`
	KillSwitch bool  `json:"killSwitch"`
	Fallback  string `json:"fallback"`
	Message   string `json:"message"`
}

type QueueStats struct {
	Pending          int `json:"pending"`
	Approved         int `json:"approved"`
	Rejected         int `json:"rejected"`
	Edited           int `json:"edited"`
	ApprovalRateX100 int `json:"approvalRateX100"`
}

type SkillStat struct {
	Skill            string `json:"skill"`
	Drafts           int    `json:"drafts"`
	Approved         int    `json:"approved"`
	Rejected         int    `json:"rejected"`
	Edited           int    `json:"edited"`
	ApprovalRateX100 int    `json:"approvalRateX100"`
}

type UsageSummary struct {
	Calls            int              `json:"calls"`
	InputTokens      int64            `json:"inputTokens"`
	OutputTokens     int64            `json:"outputTokens"`
	CostMinor        int64            `json:"costMinor"`
	PrivateCalls     int              `json:"privateCalls"`
	PrivateCostMinor int64            `json:"privateCostMinor"`
	Entries          []UsageEntryView `json:"entries"`
}

type BudgetMeter struct {
	Month               string `json:"month"`
	SpentMinor          int64  `json:"spentMinor"`
	MonthlyCapMinor     int64  `json:"monthlyCapMinor"`
	UserMonthlyCapMinor int64  `json:"userMonthlyCapMinor"`
	RemainingMinor      int64  `json:"remainingMinor"`
	Exceeded            bool   `json:"exceeded"`
}

// Overview is the staff AI governance console view.
type Overview struct {
	Status      StatusView      `json:"status"`
	Settings    Settings        `json:"settings"`
	Providers   []Provider      `json:"providers"`
	Skills      []Skill         `json:"skills"`
	Drafts      []Draft         `json:"drafts"`
	Queue       QueueStats      `json:"queue"`
	SkillStats  []SkillStat     `json:"skillStats"`
	Usage       UsageSummary    `json:"usage"`
	Budget      BudgetMeter     `json:"budget"`
	GeneratedAt string          `json:"generatedAt"`
	AuditCount  int             `json:"auditCount"`
}

type InvokeResult struct {
	Draft  Draft      `json:"draft"`
	Usage  UsageEntry `json:"usage"`
	Budget BudgetMeter `json:"budget"`
}

// Inputs.

type SettingsInput struct {
	BranchID            string   `json:"branchId"`
	OperationID         string   `json:"operationId"`
	KillSwitch          bool     `json:"killSwitch"`
	MonthlyCapMinor     int64    `json:"monthlyCapMinor"`
	UserMonthlyCapMinor int64    `json:"userMonthlyCapMinor"`
	RedactionRules      []string `json:"redactionRules"`
}

type ProviderInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	ID               string `json:"id,omitempty"`
	Name             string `json:"name"`
	Mode             string `json:"mode"`
	Adapter          string `json:"adapter"`
	Model            string `json:"model"`
	InputMinorPer1k  int64  `json:"inputMinorPer1k"`
	OutputMinorPer1k int64  `json:"outputMinorPer1k"`
	Enabled          bool   `json:"enabled"`
}

type SkillInput struct {
	BranchID           string   `json:"branchId"`
	OperationID        string   `json:"operationId"`
	Key                string   `json:"key"`
	Name               string   `json:"name"`
	Roles              []string `json:"roles"`
	DataScopes         []string `json:"dataScopes"`
	ProviderID         string   `json:"providerId"`
	MonthlyBudgetMinor int64    `json:"monthlyBudgetMinor"`
	Enabled            bool     `json:"enabled"`
}

type InvokeInput struct {
	BranchID    string     `json:"branchId"`
	OperationID string     `json:"operationId"`
	Skill       string     `json:"skill"`
	Prompt      string     `json:"prompt"`
	Documents   []Document `json:"documents,omitempty"`
}

type ReviewInput struct {
	BranchID     string `json:"branchId"`
	OperationID  string `json:"operationId"`
	Decision     string `json:"decision"`
	Note         string `json:"note,omitempty"`
	EditedOutput string `json:"editedOutput,omitempty"`
}

// Caller is the verified staff user and their token roles.
type Caller struct {
	ID    string
	Roles []string
}

// text trims and bounds one string field.
func text(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

// scrub replaces personal data with typed placeholders and reports counts per
// placeholder. It never returns or logs the removed values.
func scrub(value string, rules []string) (string, map[string]int) {
	out := value
	counts := map[string]int{}
	replace := func(pattern *regexp.Regexp, label string) {
		out = pattern.ReplaceAllStringFunc(out, func(string) string {
			counts[label]++
			return "[" + label + "]"
		})
	}
	replace(cnicPattern, "CNIC")
	replace(emailPattern, "EMAIL")
	replace(phonePattern, "PHONE")
	out = namePattern.ReplaceAllStringFunc(out, func(match string) string {
		counts["NAME"]++
		idx := strings.Index(match, ":")
		return strings.TrimSpace(match[:idx]) + ": [NAME]"
	})
	for _, term := range rules {
		trimmed := strings.TrimSpace(term)
		if trimmed == "" {
			continue
		}
		lowerOut, lowerTerm := strings.ToLower(out), strings.ToLower(trimmed)
		var b strings.Builder
		offset := 0
		for {
			idx := strings.Index(lowerOut[offset:], lowerTerm)
			if idx < 0 {
				b.WriteString(out[offset:])
				break
			}
			b.WriteString(out[offset : offset+idx])
			b.WriteString("[NAME]")
			counts["NAME"]++
			offset += idx + len(lowerTerm)
		}
		out = b.String()
	}
	return out, counts
}

func totalRedactions(counts map[string]int) int {
	total := 0
	for _, n := range counts {
		total += n
	}
	return total
}

func mergeCounts(into map[string]int, from map[string]int) {
	for key, n := range from {
		into[key] += n
	}
}
