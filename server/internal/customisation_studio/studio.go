// Package customisationstudio implements the T-19 guided setup readiness meter.
//
// The guided order has nine steps: campus, classes and sections, subjects,
// teachers, fee plans, students, ID cards, attendance and communication. Every
// step can be skipped and revisited. A step can be marked done only after its
// earlier steps are resolved (done or skipped). The go-live gates read this
// meter and keep approval blocked until every step is resolved.
//
// The document is tenant and branch scoped in school.setup_readiness_state
// (tenant migration 048) with RLS and an optimistic version. Every change
// appends an audit event and is idempotent by operation id.
package customisationstudio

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
	"unicode/utf8"
)

const (
	ActionRead  = "settings.read"
	ActionWrite = "settings.write"

	StepCampus        = "campus"
	StepClasses       = "classes"
	StepSubjects      = "subjects"
	StepTeachers      = "teachers"
	StepFeePlans      = "fee_plans"
	StepStudents      = "students"
	StepIDCards       = "id_cards"
	StepAttendance    = "attendance"
	StepCommunication = "communication"

	StatusTodo    = "todo"
	StatusDone    = "done"
	StatusSkipped = "skipped"

	NumberingAdmission = "admission"
	NumberingReceipt   = "receipt"
	NumberingVoucher   = "voucher"

	LateFeeOneTime = "one_time"
	LateFeeWeekly  = "weekly"
	LateFeeMonthly = "monthly"

	// MaxSequence caps one numbering sequence so a printed number stays within
	// the admission number limit and formatting cannot grow without bound.
	MaxSequence = 999999999
	// MaxAdmissionNumberLength matches the student admission number limit.
	MaxAdmissionNumberLength = 40
	// maxNumberAuditEvents caps retained number.allocated audit events per
	// branch so the stored setup document does not grow with every document.
	maxNumberAuditEvents = 100
)

// NumberingKinds is the canonical order of document numbering formats.
var NumberingKinds = []string{NumberingAdmission, NumberingReceipt, NumberingVoucher}

var defaultNumberingPatterns = map[string]string{
	NumberingAdmission: "ADM-{year}-{seq}",
	NumberingReceipt:   "RCP-{year}-{seq}",
	NumberingVoucher:   "VCH-{year}-{seq}",
}

// DefaultNumberingPattern returns the built-in pattern for one document kind.
func DefaultNumberingPattern(kind string) string {
	return defaultNumberingPatterns[kind]
}

// StepKinds is the canonical guided setup order.
var StepKinds = []string{
	StepCampus, StepClasses, StepSubjects, StepTeachers, StepFeePlans,
	StepStudents, StepIDCards, StepAttendance, StepCommunication,
}

var stepDeps = map[string][]string{
	StepCampus:        {},
	StepClasses:       {StepCampus},
	StepSubjects:      {StepClasses},
	StepTeachers:      {StepCampus},
	StepFeePlans:      {StepClasses},
	StepStudents:      {StepClasses},
	StepIDCards:       {StepStudents},
	StepAttendance:    {StepStudents, StepTeachers},
	StepCommunication: {StepStudents},
}

var stepLabels = map[string]string{
	StepCampus:        "campus",
	StepClasses:       "classes and sections",
	StepSubjects:      "subjects",
	StepTeachers:      "teachers",
	StepFeePlans:      "fee plans",
	StepStudents:      "students",
	StepIDCards:       "ID cards",
	StepAttendance:    "attendance",
	StepCommunication: "communication",
}

// StepLabel returns the plain-language name of a guided setup step.
func StepLabel(kind string) string {
	if label, ok := stepLabels[kind]; ok {
		return label
	}
	return kind
}

var (
	ErrScope      = errors.New("setup readiness: tenant and branch are required")
	ErrStore      = errors.New("setup readiness: store is not configured")
	ErrInvalid    = errors.New("setup readiness: invalid request")
	ErrConflict   = errors.New("setup readiness: state changed on another device")
	ErrOpConflict = errors.New("setup readiness: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "setup readiness rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func knownStep(kind string) bool {
	for _, candidate := range StepKinds {
		if candidate == kind {
			return true
		}
	}
	return false
}

func knownStatus(status string) bool {
	return status == StatusTodo || status == StatusDone || status == StatusSkipped
}

func resolved(status string) bool { return status == StatusDone || status == StatusSkipped }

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

func textOf(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

func runeTextOf(value string, max int, field string) (string, error) {
	trimmed := strings.TrimSpace(value)
	if utf8.RuneCountInString(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

func knownNumbering(kind string) bool {
	for _, candidate := range NumberingKinds {
		if candidate == kind {
			return true
		}
	}
	return false
}

func knownFrequency(value string) bool {
	return value == LateFeeOneTime || value == LateFeeWeekly || value == LateFeeMonthly
}

func validateNumberingPattern(pattern string) error {
	if pattern == "" {
		return fmt.Errorf("%w: numbering pattern is required", ErrInvalid)
	}
	if utf8.RuneCountInString(pattern) > 80 {
		return fmt.Errorf("%w: numbering pattern is too long", ErrInvalid)
	}
	if strings.Count(pattern, "{seq}") != 1 {
		return fmt.Errorf("%w: numbering pattern must contain {seq} once", ErrInvalid)
	}
	if strings.Count(pattern, "{year}") > 1 {
		return fmt.Errorf("%w: numbering pattern can contain {year} only once", ErrInvalid)
	}
	rest := strings.NewReplacer("{seq}", "", "{year}", "").Replace(pattern)
	if strings.ContainsAny(rest, "{}") {
		return fmt.Errorf("%w: numbering pattern has an unknown placeholder", ErrInvalid)
	}
	return nil
}

// NumberingRule is the stored format and next number for one document kind.
type NumberingRule struct {
	Pattern    string `json:"pattern"`
	NextNumber int    `json:"nextNumber"`
}

// NumberingInput is one numbering format sent to the server.
type NumberingInput struct {
	Kind       string `json:"kind"`
	Pattern    string `json:"pattern"`
	NextNumber int    `json:"nextNumber"`
}

// NumberingView adds the live example computed from the pattern.
type NumberingView struct {
	Kind       string `json:"kind"`
	Pattern    string `json:"pattern"`
	NextNumber int    `json:"nextNumber"`
	Example    string `json:"example"`
}

// LateFeeRule configures the late fee. AmountMinor is whole paisa (minor units).
type LateFeeRule struct {
	Enabled     bool   `json:"enabled"`
	GraceDays   int    `json:"graceDays"`
	AmountMinor int64  `json:"amountMinor"`
	Frequency   string `json:"frequency"`
}

// ReceiptHeader holds the school receipt header fields shown in the preview.
type ReceiptHeader struct {
	NameLatin string `json:"nameLatin"`
	NameUrdu  string `json:"nameUrdu"`
	Address   string `json:"address"`
	Footer    string `json:"footer"`
}

// Config is the stored numbering, late-fee and receipt-header setup.
type Config struct {
	Numbering     map[string]NumberingRule `json:"numbering"`
	LateFee       LateFeeRule              `json:"lateFee"`
	ReceiptHeader ReceiptHeader            `json:"receiptHeader"`
}

// ConfigInput replaces the branch setup configuration. Every section is sent
// together so the live preview and saved values match.
type ConfigInput struct {
	OperationID   string           `json:"operationId"`
	BranchID      string           `json:"branchId"`
	Numbering     []NumberingInput `json:"numbering"`
	LateFee       LateFeeRule      `json:"lateFee"`
	ReceiptHeader ReceiptHeader    `json:"receiptHeader"`
}

// ConfigView is the saved setup configuration with live numbering examples.
type ConfigView struct {
	Numbering     []NumberingView `json:"numbering"`
	LateFee       LateFeeRule     `json:"lateFee"`
	ReceiptHeader ReceiptHeader   `json:"receiptHeader"`
}

func defaultConfig() Config {
	numbering := make(map[string]NumberingRule, len(NumberingKinds))
	for _, kind := range NumberingKinds {
		numbering[kind] = NumberingRule{Pattern: defaultNumberingPatterns[kind], NextNumber: 1}
	}
	return Config{
		Numbering: numbering,
		LateFee:   LateFeeRule{Frequency: LateFeeOneTime},
	}
}

func ensureConfig(cfg *Config) {
	if cfg.Numbering == nil {
		cfg.Numbering = map[string]NumberingRule{}
	}
	for _, kind := range NumberingKinds {
		rule, ok := cfg.Numbering[kind]
		if !ok || strings.TrimSpace(rule.Pattern) == "" {
			rule.Pattern = defaultNumberingPatterns[kind]
		}
		if rule.NextNumber < 1 {
			rule.NextNumber = 1
		}
		cfg.Numbering[kind] = rule
	}
	if !knownFrequency(cfg.LateFee.Frequency) {
		cfg.LateFee.Frequency = LateFeeOneTime
	}
}

func numberingExample(pattern string, year, next int) string {
	example := strings.ReplaceAll(pattern, "{year}", fmt.Sprintf("%04d", year))
	example = strings.ReplaceAll(example, "{seq}", fmt.Sprintf("%04d", next))
	return example
}

func configView(cfg Config, year int) ConfigView {
	ensureConfig(&cfg)
	views := make([]NumberingView, 0, len(NumberingKinds))
	for _, kind := range NumberingKinds {
		rule := cfg.Numbering[kind]
		views = append(views, NumberingView{
			Kind: kind, Pattern: rule.Pattern, NextNumber: rule.NextNumber,
			Example: numberingExample(rule.Pattern, year, rule.NextNumber),
		})
	}
	return ConfigView{Numbering: views, LateFee: cfg.LateFee, ReceiptHeader: cfg.ReceiptHeader}
}

// StepInput is one status change for a guided setup step.
type StepInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	Step        string `json:"step"`
	Status      string `json:"status"`
	Note        string `json:"note"`
}

// Step is the stored status of one guided setup step.
type Step struct {
	Kind      string `json:"kind"`
	Status    string `json:"status"`
	Note      string `json:"note,omitempty"`
	UpdatedBy string `json:"updatedBy,omitempty"`
	UpdatedAt string `json:"updatedAt,omitempty"`
}

// StepView adds the dependency facts the screen explains in plain words.
type StepView struct {
	Kind      string   `json:"kind"`
	Status    string   `json:"status"`
	Note      string   `json:"note,omitempty"`
	UpdatedBy string   `json:"updatedBy,omitempty"`
	UpdatedAt string   `json:"updatedAt,omitempty"`
	DependsOn []string `json:"dependsOn"`
	Unlocks   []string `json:"unlocks"`
}

// AuditEvent records one setup change.
type AuditEvent struct {
	ID       string `json:"id"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	BranchID string `json:"branchId"`
	Step     string `json:"step"`
	Detail   string `json:"detail"`
	At       string `json:"at"`
}

// OperationRecord makes command replay idempotent.
type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	Actor    string `json:"actor,omitempty"`
	ResultID string `json:"resultId"`
}

// State is the stored setup readiness document.
type State struct {
	Version    int64                      `json:"version"`
	Steps      map[string]Step            `json:"steps"`
	Config     Config                     `json:"config"`
	Audit      []AuditEvent               `json:"audit"`
	Operations map[string]OperationRecord `json:"operations"`
}

// Meter is the readiness meter read by the setup screen and the go-live gates.
type Meter struct {
	GeneratedAt      string          `json:"generatedAt"`
	Steps            []StepView      `json:"steps"`
	Resolved         int             `json:"resolved"`
	Total            int             `json:"total"`
	ReadinessPercent int             `json:"readinessPercent"`
	Complete         bool            `json:"complete"`
	NextStep         string          `json:"nextStep,omitempty"`
	Started          bool            `json:"started"`
	AuditCount       int             `json:"auditCount"`
	Numbering        []NumberingView `json:"numbering"`
	LateFee          LateFeeRule     `json:"lateFee"`
	ReceiptHeader    ReceiptHeader   `json:"receiptHeader"`
}

func ensureState(state *State) {
	ensureConfig(&state.Config)
	if state.Steps == nil {
		state.Steps = map[string]Step{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

func stepOf(state State, kind string) Step {
	if step, ok := state.Steps[kind]; ok && step.Status != "" {
		return step
	}
	return Step{Kind: kind, Status: StatusTodo}
}

func stepsDependingOn(kind string) []string {
	out := []string{}
	for _, candidate := range StepKinds {
		for _, dep := range stepDeps[candidate] {
			if dep == kind {
				out = append(out, candidate)
				break
			}
		}
	}
	return out
}

func stepViews(state State) []StepView {
	views := make([]StepView, 0, len(StepKinds))
	for _, kind := range StepKinds {
		step := stepOf(state, kind)
		deps := append([]string{}, stepDeps[kind]...)
		views = append(views, StepView{
			Kind: step.Kind, Status: step.Status, Note: step.Note,
			UpdatedBy: step.UpdatedBy, UpdatedAt: step.UpdatedAt,
			DependsOn: deps, Unlocks: stepsDependingOn(kind),
		})
	}
	return views
}

// store.go implements Store; the service only needs Load and Save.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies setup readiness rules over a Store.
type Service struct {
	Store Store
	Now   func() time.Time
}

// Reader is the read-only meter contract used by the go-live gates.
type Reader interface {
	Meter(ctx context.Context, tenantID, branchID string) (Meter, error)
}

var _ Reader = (*Service)(nil)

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

func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	if err := s.requireStore(); err != nil {
		return State{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return State{}, err
	}
	ensureState(&state)
	changed, err := apply(&state, s.now())
	if err != nil {
		return State{}, err
	}
	if !changed {
		return state, nil
	}
	return s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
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

func remember(state *State, op, kind, hash, actor, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, Actor: actor, ResultID: resultID}
}

func replay(state *State, op, kind, hash, actor string) (OperationRecord, bool, error) {
	record, ok := state.Operations[op]
	if !ok {
		return OperationRecord{}, false, nil
	}
	if record.Kind != kind || record.Hash != hash || record.Actor != actor {
		return OperationRecord{}, false, ErrOpConflict
	}
	return record, true, nil
}

func addAudit(state *State, branch, actor, action, step, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{
		ID: newID(), Actor: actor, Action: action, BranchID: branch,
		Step: step, Detail: detail, At: at.UTC().Format(time.RFC3339),
	})
	if action == "number.allocated" {
		trimNumberAudit(state)
	}
}

// trimNumberAudit drops the oldest number.allocated events beyond the cap and
// keeps every other audit event.
func trimNumberAudit(state *State) {
	count := 0
	for _, event := range state.Audit {
		if event.Action == "number.allocated" {
			count++
		}
	}
	drop := count - maxNumberAuditEvents
	if drop <= 0 {
		return
	}
	kept := state.Audit[:0]
	for _, event := range state.Audit {
		if event.Action == "number.allocated" && drop > 0 {
			drop--
			continue
		}
		kept = append(kept, event)
	}
	state.Audit = kept
}

// Meter reads the branch setup document and computes the readiness meter.
func (s *Service) Meter(ctx context.Context, tenantID, branchID string) (Meter, error) {
	if err := s.requireStore(); err != nil {
		return Meter{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Meter{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Meter{}, err
	}
	ensureState(&state)
	views := stepViews(state)
	resolvedCount := 0
	next := ""
	for _, view := range views {
		if resolved(view.Status) {
			resolvedCount++
		} else if next == "" {
			next = view.Kind
		}
	}
	total := len(StepKinds)
	now := s.now()
	config := configView(state.Config, now.Year())
	return Meter{
		GeneratedAt:      now.Format(time.RFC3339),
		Steps:            views,
		Resolved:         resolvedCount,
		Total:            total,
		ReadinessPercent: resolvedCount * 100 / total,
		Complete:         resolvedCount == total,
		NextStep:         next,
		Started:          resolvedCount > 0 || len(state.Audit) > 0,
		AuditCount:       len(state.Audit),
		Numbering:        config.Numbering,
		LateFee:          config.LateFee,
		ReceiptHeader:    config.ReceiptHeader,
	}, nil
}

// SaveStep marks one setup step done, skipped or open again (todo).
// Marking done needs every earlier step to be done or skipped first.
func (s *Service) SaveStep(ctx context.Context, tenantID, branchID, actorID string, in StepInput) (Step, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Step{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Step{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Step{}, err
	}
	step := strings.TrimSpace(in.Step)
	if !knownStep(step) {
		return Step{}, fmt.Errorf("%w: step must be one of %s", ErrInvalid, strings.Join(StepKinds, ", "))
	}
	status := strings.TrimSpace(in.Status)
	if !knownStatus(status) {
		return Step{}, fmt.Errorf("%w: status must be todo, done or skipped", ErrInvalid)
	}
	note, err := textOf(in.Note, 500, "note", false)
	if err != nil {
		return Step{}, err
	}
	if status == StatusTodo {
		note = ""
	}
	hash := hashOf(in)
	var result Step
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "step_save", hash, actor); err != nil {
			return false, err
		} else if ok {
			result = stepOf(*state, step)
			return false, nil
		}
		if status == StatusDone {
			for _, dep := range stepDeps[step] {
				if !resolved(stepOf(*state, dep).Status) {
					return false, rule("dependency_incomplete",
						"Finish "+stepLabels[dep]+" first. "+stepLabels[step]+" needs it.")
				}
			}
		}
		result = Step{Kind: step, Status: status}
		if status != StatusTodo {
			result.Note = note
			result.UpdatedBy = actor
			result.UpdatedAt = now.UTC().Format(time.RFC3339)
		}
		state.Steps[step] = result
		remember(state, op, "step_save", hash, actor, step)
		action := "step.reopened"
		if status == StatusDone {
			action = "step.done"
		} else if status == StatusSkipped {
			action = "step.skipped"
		}
		detail := step + " " + status
		if note != "" {
			detail += ": " + note
		}
		addAudit(state, branch, actor, action, step, detail, now)
		return true, nil
	})
	return result, err
}

func validateConfigInput(in ConfigInput) (Config, error) {
	cfg := Config{Numbering: map[string]NumberingRule{}}
	for _, item := range in.Numbering {
		kind := strings.TrimSpace(item.Kind)
		if !knownNumbering(kind) {
			return Config{}, fmt.Errorf("%w: numbering kind must be admission, receipt or voucher", ErrInvalid)
		}
		if _, exists := cfg.Numbering[kind]; exists {
			return Config{}, fmt.Errorf("%w: numbering kind %s is repeated", ErrInvalid, kind)
		}
		pattern := strings.TrimSpace(item.Pattern)
		if err := validateNumberingPattern(pattern); err != nil {
			return Config{}, fmt.Errorf("%w: %s numbering: %s", ErrInvalid, kind, strings.TrimPrefix(err.Error(), ErrInvalid.Error()+": "))
		}
		if kind == NumberingAdmission &&
			utf8.RuneCountInString(numberingExample(pattern, 2026, MaxSequence)) > MaxAdmissionNumberLength {
			return Config{}, fmt.Errorf("%w: admission numbering must give numbers of %d characters or fewer", ErrInvalid, MaxAdmissionNumberLength)
		}
		if item.NextNumber < 1 || item.NextNumber > MaxSequence {
			return Config{}, fmt.Errorf("%w: %s next number must be between 1 and %d", ErrInvalid, kind, MaxSequence)
		}
		cfg.Numbering[kind] = NumberingRule{Pattern: pattern, NextNumber: item.NextNumber}
	}
	if len(cfg.Numbering) != len(NumberingKinds) {
		return Config{}, fmt.Errorf("%w: numbering needs admission, receipt and voucher formats", ErrInvalid)
	}
	late := in.LateFee
	late.Frequency = strings.ToLower(strings.TrimSpace(late.Frequency))
	if !knownFrequency(late.Frequency) {
		return Config{}, fmt.Errorf("%w: late fee frequency must be one_time, weekly or monthly", ErrInvalid)
	}
	if late.GraceDays < 0 || late.GraceDays > 60 {
		return Config{}, fmt.Errorf("%w: late fee grace days must be between 0 and 60", ErrInvalid)
	}
	if late.AmountMinor < 0 || late.AmountMinor > 1000000000 {
		return Config{}, fmt.Errorf("%w: late fee amount must be between 0 and 1000000000 minor units", ErrInvalid)
	}
	if late.Enabled && late.AmountMinor == 0 {
		return Config{}, fmt.Errorf("%w: late fee amount must be positive when enabled", ErrInvalid)
	}
	cfg.LateFee = late

	nameLatin, err := runeTextOf(in.ReceiptHeader.NameLatin, 200, "receipt header nameLatin")
	if err != nil {
		return Config{}, err
	}
	nameUrdu, err := runeTextOf(in.ReceiptHeader.NameUrdu, 200, "receipt header nameUrdu")
	if err != nil {
		return Config{}, err
	}
	address, err := runeTextOf(in.ReceiptHeader.Address, 300, "receipt header address")
	if err != nil {
		return Config{}, err
	}
	footer, err := runeTextOf(in.ReceiptHeader.Footer, 300, "receipt header footer")
	if err != nil {
		return Config{}, err
	}
	cfg.ReceiptHeader = ReceiptHeader{
		NameLatin: nameLatin, NameUrdu: nameUrdu, Address: address, Footer: footer,
	}
	return cfg, nil
}

// Config returns the branch setup configuration. A branch with no saved
// document gets the defaults: built-in numbering patterns, late fee off and an
// empty receipt header.
func (s *Service) Config(ctx context.Context, tenantID, branchID string) (Config, error) {
	if err := s.requireStore(); err != nil {
		return Config{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Config{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Config{}, err
	}
	ensureState(&state)
	return state.Config, nil
}

// NumberingFormat returns the saved format for one document kind.
func (s *Service) NumberingFormat(ctx context.Context, tenantID, branchID, kind string) (NumberingRule, error) {
	if !knownNumbering(kind) {
		return NumberingRule{}, fmt.Errorf("%w: numbering kind must be admission, receipt or voucher", ErrInvalid)
	}
	cfg, err := s.Config(ctx, tenantID, branchID)
	if err != nil {
		return NumberingRule{}, err
	}
	return cfg.Numbering[kind], nil
}

// NextDocumentNumber formats and advances the saved sequence for one document
// kind. The state document is saved with its optimistic version, so two callers
// cannot take the same sequence number; a lost version race reloads and retries.
func (s *Service) NextDocumentNumber(ctx context.Context, tenantID, branchID, actorID, kind string) (string, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return "", err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return "", err
	}
	if !knownNumbering(kind) {
		return "", fmt.Errorf("%w: numbering kind must be admission, receipt or voucher", ErrInvalid)
	}
	for attempt := 0; attempt < 5; attempt++ {
		var number string
		_, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
			ensureConfig(&state.Config)
			rule := state.Config.Numbering[kind]
			if strings.TrimSpace(rule.Pattern) == "" {
				rule.Pattern = defaultNumberingPatterns[kind]
			}
			if rule.NextNumber < 1 {
				rule.NextNumber = 1
			}
			if rule.NextNumber > MaxSequence {
				return false, fmt.Errorf("%w: %s numbering sequence is full", ErrInvalid, kind)
			}
			number = numberingExample(rule.Pattern, now.Year(), rule.NextNumber)
			rule.NextNumber++
			state.Config.Numbering[kind] = rule
			addAudit(state, branch, actor, "number.allocated", kind, number, now)
			return true, nil
		})
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return "", err
		}
		return number, nil
	}
	return "", ErrConflict
}

// SaveConfig replaces the branch numbering formats, late-fee rule and receipt
// header. The whole configuration is validated and saved in one versioned
// change so the preview and the saved values always agree.
func (s *Service) SaveConfig(ctx context.Context, tenantID, branchID, actorID string, in ConfigInput) (ConfigView, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ConfigView{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ConfigView{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ConfigView{}, err
	}
	cfg, err := validateConfigInput(in)
	if err != nil {
		return ConfigView{}, err
	}
	hash := hashOf(in)
	var result ConfigView
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "config_save", hash, actor); err != nil {
			return false, err
		} else if ok {
			result = configView(state.Config, now.Year())
			return false, nil
		}
		state.Config = cfg
		ensureConfig(&state.Config)
		remember(state, op, "config_save", hash, actor, "config")
		addAudit(state, branch, actor, "config.saved", "config",
			"numbering formats, late fee rule and receipt header saved", now)
		result = configView(state.Config, now.Year())
		return true, nil
	})
	if err != nil {
		return ConfigView{}, err
	}
	return result, nil
}
