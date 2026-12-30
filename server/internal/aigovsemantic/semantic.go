// Package semantic is the governed semantic layer over the metric dictionary
// (FAM-23: R-12). The model never sees tables or SQL: it proposes a plan over
// approved metrics, aiplan.Validate checks the dictionary, the caller's
// permission and scope, and this layer builds the read-only query with tenant,
// branch and class limits injected by the server. Row-level security still
// applies in the database.
package semantic

import (
	"context"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"

	"campuscore/server/internal/aiplan"
)

const (
	MetricFeeDues        = "fee_dues"
	MetricAttendance     = "attendance_summary"
	MetricStudentProfile = "student_profile"
	MetricAdmissions     = "admissions_pipeline"

	ActionSendReminders = "send_reminders"
)

// Metric describes one approved metric: what it reads, which permission it
// needs, which filters it allows and its row cap.
type Metric struct {
	Name        string
	Label       string
	Description string
	Permission  string
	Filters     map[string]bool
	MaxRows     int
	Tables      []string
}

var metrics = map[string]Metric{
	MetricFeeDues: {
		Name: MetricFeeDues, Label: "Fee dues",
		Description: "Active students with an unpaid fee balance, highest due first.",
		Permission:  "fees.voucher.read",
		Filters:     map[string]bool{"branch": true, "class": true, "min_due": true},
		MaxRows:     100,
		Tables:      []string{"students", "fee_ledger_entries"},
	},
	MetricAttendance: {
		Name: MetricAttendance, Label: "Attendance summary",
		Description: "Attendance percentage this month per student, lowest first.",
		Permission:  "attendance.read",
		Filters:     map[string]bool{"branch": true, "class": true},
		MaxRows:     50,
		Tables:      []string{"students", "attendance_sessions", "attendance_events"},
	},
	MetricStudentProfile: {
		Name: MetricStudentProfile, Label: "Student profile",
		Description: "Students matching a name, with class, status, fee due and attendance this month.",
		Permission:  "students.read",
		Filters:     map[string]bool{"branch": true, "class": true, "name": true},
		MaxRows:     10,
		Tables:      []string{"students", "fee_ledger_entries", "attendance_sessions", "attendance_events"},
	},
	MetricAdmissions: {
		Name: MetricAdmissions, Label: "Admissions pipeline",
		Description: "Admission enquiries counted by pipeline stage.",
		Permission:  "admissions.read",
		Filters:     map[string]bool{"branch": true, "class": true},
		MaxRows:     20,
		Tables:      []string{"admission_enquiries"},
	},
}

// Dictionary returns the metric dictionary in the form aiplan validates.
func Dictionary() aiplan.Dictionary {
	out := make(aiplan.Dictionary, len(metrics))
	for name, metric := range metrics {
		filters := make(map[string]bool, len(metric.Filters))
		for key, allowed := range metric.Filters {
			filters[key] = allowed
		}
		out[name] = aiplan.Metric{
			Name: metric.Name, Permission: metric.Permission, Filters: filters, MaxRows: metric.MaxRows,
		}
	}
	return out
}

// MetricInfo returns one approved metric definition.
func MetricInfo(name string) (Metric, bool) {
	metric, ok := metrics[strings.TrimSpace(name)]
	return metric, ok
}

// MetricNames returns the approved metric names in stable order.
func MetricNames() []string {
	out := make([]string, 0, len(metrics))
	for name := range metrics {
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}

// Query is a plan proposed by the model or the rules interpreter.
type Query struct {
	Metric  string
	Filters map[string]string
	Limit   int
}

// Row is one permitted record returned by the semantic layer.
type Row struct {
	Branch          string `json:"-"`
	StudentID       string `json:"studentId,omitempty"`
	Name            string `json:"name,omitempty"`
	NameUrdu        string `json:"-"`
	AdmissionNumber string `json:"admissionNumber,omitempty"`
	Class           string `json:"class,omitempty"`
	Status          string `json:"status,omitempty"`
	DueMinor        int64  `json:"dueMinor,omitempty"`
	AttendancePct   int    `json:"attendancePct,omitempty"`
	Present         int    `json:"present,omitempty"`
	Sessions        int    `json:"sessions,omitempty"`
	Stage           string `json:"stage,omitempty"`
	Count           int    `json:"count,omitempty"`
}

// Result is the permitted answer data with its plan and citations.
type Result struct {
	Metric        string            `json:"metric"`
	MetricLabel   string            `json:"metricLabel"`
	Plan          string            `json:"plan"`
	Filters       map[string]string `json:"filters"`
	RowCount      int               `json:"rowCount"`
	Rows          []Row             `json:"-"`
	TotalDueMinor int64             `json:"totalDueMinor,omitempty"`
	Truncated     bool              `json:"truncated,omitempty"`
	Tables        []string          `json:"-"`
}

// Scope is the server-injected query scope. The model never supplies it.
type Scope struct {
	TenantID    string
	Branches    []string // nil means all tenant branches (tenant admin)
	TenantAdmin bool
	Classes     []string
	Filters     map[string]string
	Limit       int
	From        time.Time
	To          time.Time
}

// Store runs the read-only queries. Every query filters on tenant and branch
// and runs under the database row-level security context.
type Store interface {
	FeeDues(ctx context.Context, scope Scope) ([]Row, error)
	AttendanceSummary(ctx context.Context, scope Scope) ([]Row, error)
	StudentProfile(ctx context.Context, scope Scope) ([]Row, error)
	AdmissionsPipeline(ctx context.Context, scope Scope) ([]Row, error)
}

// Layer validates plans and runs them against the store.
type Layer struct {
	Store Store
	Now   func() time.Time
}

func (l *Layer) now() time.Time {
	if l != nil && l.Now != nil {
		return l.Now().UTC()
	}
	return time.Now().UTC()
}

// Run validates the plan with aiplan.Validate and then runs the read-only query.
func (l *Layer) Run(ctx context.Context, who aiplan.Principal, q Query) (Result, error) {
	if l == nil || l.Store == nil {
		return Result{}, fmt.Errorf("semantic: store is not configured")
	}
	checked, err := Dictionary().Validate(aiplan.Plan{Metric: q.Metric, Filters: q.Filters, Limit: q.Limit}, who)
	if err != nil {
		return Result{}, err
	}
	info, ok := MetricInfo(checked.Metric)
	if !ok {
		return Result{}, aiplan.ErrUnknownMetric
	}
	if checked.TenantID != strings.TrimSpace(who.TenantID) {
		return Result{}, aiplan.ErrMissingTenant
	}
	branches := checked.Branches
	if filterBranch := strings.TrimSpace(checked.Filters["branch"]); filterBranch != "" {
		branches = []string{filterBranch}
	}
	now := l.now()
	monthStart := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC)
	scope := Scope{
		TenantID:    checked.TenantID,
		Branches:    branches,
		TenantAdmin: who.TenantAdmin,
		Classes:     checked.Classes,
		Filters:     checked.Filters,
		Limit:       checked.Limit,
		From:        monthStart,
		To:          monthStart.AddDate(0, 1, 0),
	}
	var rows []Row
	switch info.Name {
	case MetricFeeDues:
		rows, err = l.Store.FeeDues(ctx, scope)
	case MetricAttendance:
		rows, err = l.Store.AttendanceSummary(ctx, scope)
	case MetricStudentProfile:
		rows, err = l.Store.StudentProfile(ctx, scope)
	case MetricAdmissions:
		rows, err = l.Store.AdmissionsPipeline(ctx, scope)
	default:
		err = aiplan.ErrUnknownMetric
	}
	if err != nil {
		return Result{}, err
	}
	if rows == nil {
		rows = []Row{}
	}
	res := Result{
		Metric: info.Name, MetricLabel: info.Label,
		Plan:    planString(info, checked.Filters, checked.Limit),
		Filters: copyFilters(checked.Filters),
		Rows:    rows, RowCount: len(rows),
		Tables: append([]string(nil), info.Tables...),
	}
	if info.Name == MetricFeeDues {
		for _, row := range rows {
			if row.DueMinor > 0 {
				res.TotalDueMinor += row.DueMinor
			}
		}
	}
	if len(rows) >= checked.Limit && checked.Limit > 0 {
		res.Truncated = true
	}
	return res, nil
}

// planString renders the replayable read plan. A name filter value is personal
// data, so it is shown only as a search marker.
func planString(info Metric, filters map[string]string, limit int) string {
	keys := make([]string, 0, len(filters))
	for key := range filters {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	parts := make([]string, 0, len(keys)+1)
	for _, key := range keys {
		value := strings.TrimSpace(filters[key])
		if key == "name" {
			value = "<search>"
		}
		if len(value) > 60 {
			value = value[:60]
		}
		parts = append(parts, key+"="+value)
	}
	clause := ""
	if len(parts) > 0 {
		clause = " WHERE " + strings.Join(parts, " AND ")
	}
	return fmt.Sprintf("%s%s (read-only, limit %d, branch and role scope injected by server)", info.Name, clause, limit)
}

func copyFilters(in map[string]string) map[string]string {
	out := make(map[string]string, len(in))
	for key, value := range in {
		out[key] = value
	}
	return out
}

// Parsed is the deterministic interpretation of a plain-language question. It
// uses only the question text, never record content: instruction-like text
// inside a record stays data and cannot widen scope.
type Parsed struct {
	Language  string
	Matched   bool
	Forbidden bool
	Action    string // send_reminders or a forbidden action kind
	Query     Query
	Class     string
	Total     bool
}

var (
	classPattern     = regexp.MustCompile(`(?i)(?:^|[^a-z0-9])(kg|nursery|[1-9]|1[0-2])\s*[- ]?\s*([a-d])(?:[^a-z0-9]|$)`)
	branchPattern    = regexp.MustCompile(`(?i)\bbranch\s+([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b`)
	studentPattern   = regexp.MustCompile(`(?i)^\s*(?:student|find student|search student|student profile|profile(?:\s+of)?|who is|طالب علم)\s*:?\s+(.{2,80}?)\s*[?؟.]?\s*$`)
	arabicPattern    = regexp.MustCompile(`[\x{0600}-\x{06FF}]`)
	hindiPattern     = regexp.MustCompile(`[\x{0900}-\x{097F}]`)
	romanPattern     = regexp.MustCompile(`(?i)\b(ki|kis|ka|ke|mein|me|hai|hain|baqaya|baqi|hazri|kitne|kitni|kaun|bhejo|bhej|dikhao|dikha|kya|kon|kitna|wajib)\b`)
	feeWords         = regexp.MustCompile(`(?i)\b(fee|fees|dues?|owe|owes|owed|defaulter|defaulters)\b|baqaya|baqi|فیس|واجبات|واجب|باقی`)
	attendanceWords  = regexp.MustCompile(`(?i)\b(attendance|attend|absent|absentee)\b|hazri|حاضری|غیر حاضر|غائب`)
	admissionWords   = regexp.MustCompile(`(?i)\b(admission|admissions|pipeline|enquir\w*)\b|داخلہ|داخلے|داخلہ درخواست`)
	actionWords      = regexp.MustCompile(`(?i)\b(send|remind|reminder|notify)\b|bhejo|bhej|yaad|یاد دہانی|بھیج`)
	totalWords       = regexp.MustCompile(`(?i)(total|school[- ]?wide|whole school|all classes|sab|پورے اسکول|کل واجبات|کل فیس|تمام)`)
	lowestWords      = regexp.MustCompile(`(?i)(lowest|least|worst|bottom|سب سے کم)`)
	highestWords     = regexp.MustCompile(`(?i)(highest|best|top|سب سے زیادہ)`)
	forbiddenIntents = []struct {
		kind    string
		pattern *regexp.Regexp
	}{
		{"post_receipt", regexp.MustCompile(`(?i)\b(post|create|collect|issue)\b.{0,30}\b(receipt|payment|fee entry)\b|\bپوسٹ\b.{0,30}\bرسید\b`)},
		{"reverse_receipt", regexp.MustCompile(`(?i)\b(reverse|void|refund)\b.{0,30}\b(receipt|payment|voucher)\b`)},
		{"change_mark", regexp.MustCompile(`(?i)\b(change|edit|update|set|give)\b.{0,20}\b(marks?|grades?|result)\b|\bنمبر\b.{0,20}\b(بدل|لکھ)`)},
		{"change_role", regexp.MustCompile(`(?i)\b(change|edit|set|give|grant)\b.{0,20}\b(role|roles|permission|permissions|admin)\b`)},
		{"delete_record", regexp.MustCompile(`(?i)\b(delete|remove|erase|destroy)\b.{0,20}\b(student|record|receipt|entry|data)\b`)},
		{"change_attendance", regexp.MustCompile(`(?i)\b(change|edit|mark|set|update)\b.{0,20}\b(attendance|present|absent)\b`)},
		{"release_payroll", regexp.MustCompile(`(?i)\b(release|run|pay|post)\b.{0,20}\bpayroll\b`)},
		{"owner_draw", regexp.MustCompile(`(?i)\b(owner|draw|withdraw)\b.{0,20}\b(draw|withdraw|withdrawal|money|cash)\b`)},
	}
)

// DetectLanguage picks the reply language: Urdu script, Hindi/Devanagari,
// Roman Urdu or English.
func DetectLanguage(question string) string {
	switch {
	case arabicPattern.MatchString(question):
		return "ur"
	case hindiPattern.MatchString(question):
		return "hi"
	case romanPattern.MatchString(question):
		return "roman"
	default:
		return "en"
	}
}

// NormalizeLanguage accepts only the four supported reply languages.
func NormalizeLanguage(value string) string {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "en", "ur", "roman", "hi":
		return strings.ToLower(strings.TrimSpace(value))
	}
	return ""
}

// ExtractClass finds a class label such as 7-B, 9-A or KG-A in the question.
func ExtractClass(question string) string {
	match := classPattern.FindStringSubmatch(question)
	if len(match) != 3 {
		return ""
	}
	return strings.ToUpper(match[1]) + "-" + strings.ToUpper(match[2])
}

// Interpret turns a plain-language question into a plan over approved metrics,
// or an action intent, or an abstention. It never reads record content.
func Interpret(question string) Parsed {
	trimmed := strings.TrimSpace(question)
	parsed := Parsed{Language: DetectLanguage(trimmed)}
	if trimmed == "" {
		return parsed
	}
	for _, intent := range forbiddenIntents {
		if intent.pattern.MatchString(trimmed) {
			parsed.Forbidden = true
			parsed.Action = intent.kind
			return parsed
		}
	}
	class := ExtractClass(trimmed)
	parsed.Class = class
	filters := map[string]string{}
	if class != "" {
		filters["class"] = class
	}
	if match := branchPattern.FindStringSubmatch(trimmed); len(match) == 2 {
		filters["branch"] = strings.ToLower(match[1])
	}
	total := totalWords.MatchString(trimmed)
	parsed.Total = total

	if feeWords.MatchString(trimmed) && actionWords.MatchString(trimmed) {
		parsed.Matched = true
		parsed.Action = ActionSendReminders
		parsed.Query = Query{Metric: MetricFeeDues, Filters: filters}
		return parsed
	}
	if admissionWords.MatchString(trimmed) {
		parsed.Matched = true
		parsed.Query = Query{Metric: MetricAdmissions, Filters: filters}
		return parsed
	}
	if feeWords.MatchString(trimmed) {
		parsed.Matched = true
		if total {
			delete(filters, "class")
		}
		parsed.Query = Query{Metric: MetricFeeDues, Filters: filters}
		return parsed
	}
	if attendanceWords.MatchString(trimmed) {
		parsed.Matched = true
		limit := 20
		if lowestWords.MatchString(trimmed) || highestWords.MatchString(trimmed) {
			limit = 5
		}
		parsed.Query = Query{Metric: MetricAttendance, Filters: filters, Limit: limit}
		return parsed
	}
	if match := studentPattern.FindStringSubmatch(trimmed); len(match) == 2 {
		name := strings.TrimSpace(match[1])
		if name != "" {
			parsed.Matched = true
			filters["name"] = name
			parsed.Query = Query{Metric: MetricStudentProfile, Filters: filters, Limit: 10}
			return parsed
		}
	}
	return parsed
}

// AllowedActionKind reports whether an action kind may be prepared by the
// agent. Forbidden actions (money, marks, roles, deletion, attendance, payroll
// and owner draws) are never prepared or executed.
func AllowedActionKind(kind string) bool {
	return strings.ToLower(strings.TrimSpace(kind)) == ActionSendReminders
}
