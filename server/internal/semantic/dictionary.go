// Package semantic is the read-only query layer for the AI copilot (R-12).
//
// A model proposes an aiplan.Plan over approved metrics. The server checks the
// plan against this dictionary and the caller's permission and scope with
// aiplan.Validate, injects tenant and branch limits itself, and runs a fixed
// parameterised SELECT. The model never sees tables or SQL and cannot write.
package semantic

import (
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

	"campuscore/server/internal/aiplan"
)

var (
	// ErrNoDatabase means no query executor is set on the planner.
	ErrNoDatabase = errors.New("semantic: query executor is not configured")
	// ErrInvalidFilter means a filter value is not in the allowed shape.
	ErrInvalidFilter = errors.New("semantic: filter value is invalid")
	// ErrInvalidScope means a tenant or branch scope id is not a UUID.
	ErrInvalidScope = errors.New("semantic: scope ids must be UUIDs")
)

// Approved metric names.
const (
	MetricStudentCount        = "student_count"
	MetricAttendanceSummary   = "attendance_summary"
	MetricFeeCollectionTotals = "fee_collection_totals"
)

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

// Metric is one approved read-only metric over existing school tables.
type Metric struct {
	Name        string
	Description string
	Permission  string
	Filters     map[string]bool
	MaxRows     int
	Sources     []string
	query       func(checked aiplan.Checked) (string, []any, error)
}

// Dictionary is the approved vocabulary. The model cannot invent metrics or
// filters outside it.
type Dictionary map[string]Metric

// DefaultDictionary returns the approved metrics for slice 1. Each metric uses
// existing tables and existing permissions; no personal data is selected.
func DefaultDictionary() Dictionary {
	return Dictionary{
		MetricStudentCount: {
			Name:        MetricStudentCount,
			Description: "Active students per class and section.",
			Permission:  "students.read",
			Filters:     map[string]bool{"branch": true, "class": true},
			MaxRows:     200,
			Sources:     []string{"school.students"},
			query:       studentCountQuery,
		},
		MetricAttendanceSummary: {
			Name:        MetricAttendanceSummary,
			Description: "Latest attendance mark per student and session, counted by status.",
			Permission:  "attendance.read",
			Filters:     map[string]bool{"branch": true, "class": true, "from": true, "to": true},
			MaxRows:     50,
			Sources: []string{
				"school.attendance_events", "school.attendance_sessions", "school.class_groups",
			},
			query: attendanceSummaryQuery,
		},
		MetricFeeCollectionTotals: {
			Name:        MetricFeeCollectionTotals,
			Description: "Fee ledger totals in integer minor units by entry type.",
			Permission:  "ledger.read",
			Filters:     map[string]bool{"branch": true, "from": true, "to": true},
			MaxRows:     20,
			Sources:     []string{"school.fee_ledger_entries"},
			query:       feeCollectionTotalsQuery,
		},
	}
}

func (d Dictionary) planDictionary() aiplan.Dictionary {
	out := make(aiplan.Dictionary, len(d))
	for key, metric := range d {
		filters := make(map[string]bool, len(metric.Filters))
		for name, allowed := range metric.Filters {
			filters[name] = allowed
		}
		out[key] = aiplan.Metric{
			Name: metric.Name, Permission: metric.Permission,
			Filters: filters, MaxRows: metric.MaxRows,
		}
	}
	return out
}

// queryBuilder collects parameterised predicates. Every filter value is passed
// as an argument; only fixed SQL text from this package is joined into the
// statement.
type queryBuilder struct {
	args  []any
	where []string
}

func (b *queryBuilder) add(clause string) { b.where = append(b.where, clause) }

func (b *queryBuilder) whereSQL() string { return strings.Join(b.where, "\n  AND ") }

func (b *queryBuilder) uuidArg(value string) string {
	b.args = append(b.args, value)
	return fmt.Sprintf("$%d::uuid", len(b.args))
}

func (b *queryBuilder) textArg(value string) string {
	b.args = append(b.args, value)
	return fmt.Sprintf("$%d", len(b.args))
}

func (b *queryBuilder) dateArg(value string) string {
	b.args = append(b.args, value)
	return fmt.Sprintf("$%d::date", len(b.args))
}

func (b *queryBuilder) intArg(value int) string {
	b.args = append(b.args, value)
	return fmt.Sprintf("$%d", len(b.args))
}

func (b *queryBuilder) tenant(column string, checked aiplan.Checked) error {
	if !isUUID(checked.TenantID) {
		return fmt.Errorf("%w: tenant", ErrInvalidScope)
	}
	b.add(column + " = " + b.uuidArg(checked.TenantID))
	return nil
}

func (b *queryBuilder) branch(column string, checked aiplan.Checked) error {
	if filter := strings.TrimSpace(checked.Filters["branch"]); filter != "" {
		if !isUUID(filter) {
			return fmt.Errorf("%w: branch must be a UUID", ErrInvalidFilter)
		}
		b.add(column + " = " + b.uuidArg(filter))
		return nil
	}
	if len(checked.Branches) == 0 {
		return nil
	}
	parts := make([]string, 0, len(checked.Branches))
	for _, branch := range checked.Branches {
		if !isUUID(branch) {
			return fmt.Errorf("%w: branch", ErrInvalidScope)
		}
		parts = append(parts, b.uuidArg(branch))
	}
	b.add(column + " IN (" + strings.Join(parts, ", ") + ")")
	return nil
}

// class matches a class label with or without its section, in the same forms
// used by school notices: "Grade 5", "Grade 5 A" or "Grade 5-A".
func (b *queryBuilder) class(gradeColumn, sectionColumn string, checked aiplan.Checked) {
	match := func(value string) string {
		arg := b.textArg(value)
		return "lower(" + arg + "::text) IN (lower(" + gradeColumn + "), lower(btrim(" + gradeColumn + " || ' ' || " + sectionColumn + ")), lower(btrim(" + gradeColumn + " || '-' || " + sectionColumn + ")))"
	}
	if filter := strings.TrimSpace(checked.Filters["class"]); filter != "" {
		b.add(match(filter))
		return
	}
	if len(checked.Classes) == 0 {
		return
	}
	parts := make([]string, 0, len(checked.Classes))
	for _, class := range checked.Classes {
		parts = append(parts, "("+match(class)+")")
	}
	b.add(strings.Join(parts, " OR "))
}

func dateFilter(checked aiplan.Checked, key string) (string, error) {
	value := strings.TrimSpace(checked.Filters[key])
	if value == "" {
		return "", nil
	}
	if _, err := time.Parse("2006-01-02", value); err != nil {
		return "", fmt.Errorf("%w: %s must be YYYY-MM-DD", ErrInvalidFilter, key)
	}
	return value, nil
}

func studentCountQuery(checked aiplan.Checked) (string, []any, error) {
	var b queryBuilder
	if err := b.tenant("s.tenant_id", checked); err != nil {
		return "", nil, err
	}
	b.add("s.status <> 'archived'")
	if err := b.branch("s.branch_id", checked); err != nil {
		return "", nil, err
	}
	b.class("coalesce(s.class_label, '')", "coalesce(s.section_label, '')", checked)
	limit := b.intArg(checked.Limit)
	sqlText := `SELECT coalesce(s.class_label, '') AS class_label,
       coalesce(s.section_label, '') AS section_label,
       count(*) AS students
FROM school.students s
WHERE ` + b.whereSQL() + `
GROUP BY 1, 2
ORDER BY 1, 2
LIMIT ` + limit
	return sqlText, b.args, nil
}

func attendanceSummaryQuery(checked aiplan.Checked) (string, []any, error) {
	var b queryBuilder
	if err := b.tenant("e.tenant_id", checked); err != nil {
		return "", nil, err
	}
	if err := b.branch("e.branch_id", checked); err != nil {
		return "", nil, err
	}
	b.class("coalesce(g.grade_label, '')", "coalesce(g.section_label, '')", checked)
	from, err := dateFilter(checked, "from")
	if err != nil {
		return "", nil, err
	}
	to, err := dateFilter(checked, "to")
	if err != nil {
		return "", nil, err
	}
	if from != "" {
		b.add("s.session_date >= " + b.dateArg(from))
	}
	if to != "" {
		b.add("s.session_date <= " + b.dateArg(to))
	}
	limit := b.intArg(checked.Limit)
	sqlText := `WITH latest AS (
  SELECT DISTINCT ON (e.session_id, e.student_id) e.status AS status
  FROM school.attendance_events e
  JOIN school.attendance_sessions s
    ON s.tenant_id = e.tenant_id AND s.id = e.session_id
  LEFT JOIN school.class_groups g
    ON g.tenant_id = s.tenant_id AND g.id = s.class_group_id
  WHERE ` + b.whereSQL() + `
  ORDER BY e.session_id, e.student_id, e.event_at DESC, e.id DESC
)
SELECT status, count(*) AS records
FROM latest
GROUP BY status
ORDER BY status
LIMIT ` + limit
	return sqlText, b.args, nil
}

func feeCollectionTotalsQuery(checked aiplan.Checked) (string, []any, error) {
	var b queryBuilder
	if err := b.tenant("f.tenant_id", checked); err != nil {
		return "", nil, err
	}
	if err := b.branch("f.branch_id", checked); err != nil {
		return "", nil, err
	}
	from, err := dateFilter(checked, "from")
	if err != nil {
		return "", nil, err
	}
	to, err := dateFilter(checked, "to")
	if err != nil {
		return "", nil, err
	}
	if from != "" {
		b.add("f.posted_at >= " + b.dateArg(from))
	}
	if to != "" {
		b.add("f.posted_at < (" + b.dateArg(to) + " + 1)")
	}
	limit := b.intArg(checked.Limit)
	sqlText := `SELECT f.entry_type AS entry_type,
       sum(f.amount_minor)::bigint AS amount_minor,
       count(*)::bigint AS entries
FROM school.fee_ledger_entries f
WHERE ` + b.whereSQL() + `
GROUP BY f.entry_type
ORDER BY f.entry_type
LIMIT ` + limit
	return sqlText, b.args, nil
}
