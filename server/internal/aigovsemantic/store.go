package semantic

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// MemoryStore is a small in-memory store used by unit and HTTP tests.
type MemoryStore struct {
	mu     sync.Mutex
	rows   []Row
	stages map[string]int
}

// NewMemoryStore builds a store with obviously fake sample rows.
func NewMemoryStore(rows []Row, stages map[string]int) *MemoryStore {
	return &MemoryStore{rows: append([]Row(nil), rows...), stages: stages}
}

func allowedBranch(scope Scope, branch string) bool {
	if scope.TenantAdmin && len(scope.Branches) == 0 {
		return true
	}
	for _, allowed := range scope.Branches {
		if strings.EqualFold(strings.TrimSpace(allowed), branch) {
			return true
		}
	}
	return false
}

func allowedClass(scope Scope, rowClass string) bool {
	if filter := strings.TrimSpace(scope.Filters["class"]); filter != "" {
		if !strings.EqualFold(rowClass, filter) {
			return false
		}
	}
	if len(scope.Classes) == 0 {
		return true
	}
	for _, allowed := range scope.Classes {
		if strings.EqualFold(rowClass, allowed) {
			return true
		}
	}
	return false
}

func (m *MemoryStore) FeeDues(_ context.Context, scope Scope) ([]Row, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	minDue := int64(0)
	if raw := strings.TrimSpace(scope.Filters["min_due"]); raw != "" {
		if _, err := fmt.Sscan(raw, &minDue); err != nil || minDue < 0 {
			return nil, fmt.Errorf("semantic: invalid min_due")
		}
	}
	out := make([]Row, 0)
	for _, row := range m.rows {
		if row.Status != "" && row.Status != "active" {
			continue
		}
		if !allowedClass(scope, row.Class) || row.DueMinor <= 0 || row.DueMinor < minDue {
			continue
		}
		if !m.branchAllowed(scope, row) {
			continue
		}
		out = append(out, row)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].DueMinor != out[j].DueMinor {
			return out[i].DueMinor > out[j].DueMinor
		}
		return out[i].Name < out[j].Name
	})
	return limitRows(out, scope.Limit), nil
}

func (m *MemoryStore) branchAllowed(scope Scope, row Row) bool {
	if row.Branch == "" {
		return true
	}
	return allowedBranch(scope, row.Branch)
}

func (m *MemoryStore) AttendanceSummary(_ context.Context, scope Scope) ([]Row, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Row, 0)
	for _, row := range m.rows {
		if row.Status != "" && row.Status != "active" {
			continue
		}
		if !allowedClass(scope, row.Class) || row.Sessions <= 0 {
			continue
		}
		if !m.branchAllowed(scope, row) {
			continue
		}
		out = append(out, row)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].AttendancePct != out[j].AttendancePct {
			return out[i].AttendancePct < out[j].AttendancePct
		}
		return out[i].Name < out[j].Name
	})
	return limitRows(out, scope.Limit), nil
}

func (m *MemoryStore) StudentProfile(_ context.Context, scope Scope) ([]Row, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	needle := strings.ToLower(strings.TrimSpace(scope.Filters["name"]))
	out := make([]Row, 0)
	for _, row := range m.rows {
		if !allowedClass(scope, row.Class) {
			continue
		}
		if !m.branchAllowed(scope, row) {
			continue
		}
		if needle != "" && !strings.Contains(strings.ToLower(row.Name), needle) &&
			!strings.Contains(strings.ToLower(row.NameUrdu), needle) {
			continue
		}
		out = append(out, row)
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return limitRows(out, scope.Limit), nil
}

func (m *MemoryStore) AdmissionsPipeline(_ context.Context, scope Scope) ([]Row, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	stages := make(map[string]int, len(m.stages))
	for stage, count := range m.stages {
		stages[stage] = count
	}
	if len(stages) == 0 {
		for _, row := range m.rows {
			if row.Stage != "" {
				stages[row.Stage]++
			}
		}
	}
	keys := make([]string, 0, len(stages))
	for stage := range stages {
		keys = append(keys, stage)
	}
	sort.Strings(keys)
	out := make([]Row, 0, len(keys))
	for _, stage := range keys {
		out = append(out, Row{Stage: stage, Count: stages[stage]})
	}
	return limitRows(out, scope.Limit), nil
}

func limitRows(rows []Row, limit int) []Row {
	if limit > 0 && len(rows) > limit {
		return rows[:limit]
	}
	return rows
}

// PostgresStore runs the semantic queries under row-level security with the
// tenant context set in every transaction. Every statement also filters on
// tenant, branch and class explicitly.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the semantic read store.
func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, errors.New("semantic: empty connection string")
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(8)
	db.SetMaxIdleConns(4)
	db.SetConnMaxLifetime(5 * time.Minute)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("semantic: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func (s *PostgresStore) read(ctx context.Context, scope Scope, fn func(*sql.Tx) error) error {
	if s == nil || s.db == nil {
		return errors.New("semantic: store is not configured")
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	admin := "false"
	if scope.TenantAdmin {
		admin = "true"
	}
	if _, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', $3, true)`,
		scope.TenantID, strings.Join(scope.Branches, ","), admin); err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit()
}

// where builds the explicit tenant, branch and class predicates. Tenant and
// branch values are parameters; class labels are computed by the database.
type where struct {
	clauses []string
	args    []any
}

func (w *where) add(clause string, value any) string {
	w.args = append(w.args, value)
	return fmt.Sprintf(clause, len(w.args))
}

func scopeWhere(scope Scope, studentAlias string, branchColumn string, classExpr string) (string, []any) {
	c := studentAlias + ".class_label"
	sec := "coalesce(" + studentAlias + ".section_label, '')"
	skipClass := classExpr == "ignore-class"
	if skipClass {
		c, sec = "s.class_label", "''"
	}
	clauses := []string{fmt.Sprintf("%s.tenant_id = $1::uuid", studentAlias)}
	args := []any{scope.TenantID}
	if len(scope.Branches) > 0 {
		placeholders := make([]string, 0, len(scope.Branches))
		for _, branch := range scope.Branches {
			args = append(args, branch)
			placeholders = append(placeholders, fmt.Sprintf("$%d::uuid", len(args)))
		}
		clauses = append(clauses, fmt.Sprintf("%s IN (%s)", branchColumn, strings.Join(placeholders, ", ")))
	}
	if filter := strings.TrimSpace(scope.Filters["class"]); filter != "" && !skipClass {
		grade, section := splitClass(filter)
		args = append(args, grade)
		clauses = append(clauses, fmt.Sprintf("upper(trim(%s)) = $%d", c, len(args)))
		if section != "" {
			args = append(args, section)
			clauses = append(clauses, fmt.Sprintf("upper(trim(%s)) = $%d", sec, len(args)))
		}
	}
	if !skipClass && len(scope.Classes) > 0 {
		parts := make([]string, 0, len(scope.Classes))
		for _, class := range scope.Classes {
			grade, section := splitClass(class)
			args = append(args, grade)
			g := fmt.Sprintf("upper(trim(%s)) = $%d", c, len(args))
			if section != "" {
				args = append(args, section)
				parts = append(parts, fmt.Sprintf("(%s AND upper(trim(%s)) = $%d)", g, sec, len(args)))
			} else {
				parts = append(parts, "("+g+")")
			}
		}
		clauses = append(clauses, "("+strings.Join(parts, " OR ")+")")
	}
	return strings.Join(clauses, " AND "), args
}

func splitClass(value string) (string, string) {
	grade, section, has := strings.Cut(strings.ToUpper(strings.TrimSpace(value)), "-")
	if !has {
		return grade, ""
	}
	return grade, section
}

func classExprFor(alias string) string {
	return fmt.Sprintf("upper(trim(%s.class_label)) || CASE WHEN coalesce(%s.section_label, '') <> '' THEN '-' || upper(trim(%s.section_label)) ELSE '' END", alias, alias, alias)
}

func (s *PostgresStore) FeeDues(ctx context.Context, scope Scope) ([]Row, error) {
	minDue := int64(0)
	if raw := strings.TrimSpace(scope.Filters["min_due"]); raw != "" {
		if _, err := fmt.Sscan(raw, &minDue); err != nil || minDue < 0 {
			return nil, errors.New("semantic: invalid min_due")
		}
	}
	whereSQL, args := scopeWhere(scope, "s", "s.branch_id", classExprFor("s"))
	args = append(args, minDue)
	minPlaceholder := len(args)
	args = append(args, scope.Limit)
	limitPlaceholder := len(args)
	query := `
WITH balances AS (
  SELECT e.student_id,
    COALESCE(SUM(CASE
      WHEN e.entry_type IN ('charge','adjustment') THEN e.amount_minor
      WHEN e.entry_type = 'reversal' AND o.entry_type IN ('charge','adjustment') THEN e.amount_minor
      ELSE 0 END), 0) -
    COALESCE(SUM(CASE
      WHEN e.entry_type IN ('payment','discount','waiver','refund') THEN e.amount_minor
      WHEN e.entry_type = 'reversal' AND o.entry_type IN ('payment','discount','waiver','refund') THEN e.amount_minor
      ELSE 0 END), 0) AS due_minor
  FROM school.fee_ledger_entries e
  LEFT JOIN school.fee_ledger_entries o
    ON o.tenant_id = e.tenant_id AND o.id = e.reverses_entry_id
  WHERE e.tenant_id = $1::uuid
  GROUP BY e.student_id
)
SELECT s.id::text, s.legal_name, coalesce(s.urdu_name, ''), s.admission_number,
  ` + classExprFor("s") + `, s.status, b.due_minor
FROM school.students s
JOIN balances b ON b.student_id = s.id
WHERE ` + whereSQL + ` AND s.status = 'active' AND b.due_minor > 0 AND b.due_minor >= $` + fmt.Sprint(minPlaceholder) + `
ORDER BY b.due_minor DESC, s.legal_name ASC
LIMIT $` + fmt.Sprint(limitPlaceholder)
	var out []Row
	err := s.read(ctx, scope, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var row Row
			if err := rows.Scan(&row.StudentID, &row.Name, &row.NameUrdu, &row.AdmissionNumber, &row.Class, &row.Status, &row.DueMinor); err != nil {
				return err
			}
			out = append(out, row)
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) AttendanceSummary(ctx context.Context, scope Scope) ([]Row, error) {
	whereSQL, args := scopeWhere(scope, "s", "s.branch_id", classExprFor("s"))
	args = append(args, scope.From, scope.To)
	from := len(args) - 1
	to := len(args)
	args = append(args, scope.Limit)
	limit := len(args)
	query := `
SELECT s.id::text, s.legal_name, coalesce(s.urdu_name, ''), s.admission_number, ` + classExprFor("s") + `,
  count(ev.id)::int AS sessions,
  count(ev.id) FILTER (WHERE ev.status IN ('present','late'))::int AS present,
  CASE WHEN count(ev.id) = 0 THEN 0
       ELSE round(100.0 * count(ev.id) FILTER (WHERE ev.status IN ('present','late')) / count(ev.id))::int END AS pct
FROM school.attendance_events ev
JOIN school.attendance_sessions ses
  ON ses.tenant_id = ev.tenant_id AND ses.id = ev.session_id
JOIN school.students s
  ON s.tenant_id = ev.tenant_id AND s.id = ev.student_id
WHERE ` + whereSQL + ` AND s.status = 'active'
  AND ev.event_at >= $` + fmt.Sprint(from) + ` AND ev.event_at < $` + fmt.Sprint(to) + `
GROUP BY s.id, s.legal_name, s.urdu_name, s.admission_number, s.class_label, s.section_label
ORDER BY pct ASC, s.legal_name ASC
LIMIT $` + fmt.Sprint(limit)
	var out []Row
	err := s.read(ctx, scope, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var row Row
			if err := rows.Scan(&row.StudentID, &row.Name, &row.NameUrdu, &row.AdmissionNumber, &row.Class, &row.Sessions, &row.Present, &row.AttendancePct); err != nil {
				return err
			}
			out = append(out, row)
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) StudentProfile(ctx context.Context, scope Scope) ([]Row, error) {
	whereSQL, args := scopeWhere(scope, "s", "s.branch_id", classExprFor("s"))
	needle := strings.ToLower(strings.TrimSpace(scope.Filters["name"]))
	if needle != "" {
		pattern := "%" + escapeLike(needle) + "%"
		args = append(args, pattern)
		placeholder := len(args)
		whereSQL += fmt.Sprintf(` AND (lower(s.legal_name) LIKE lower($%d) ESCAPE '\' OR lower(coalesce(s.urdu_name,'')) LIKE lower($%d) ESCAPE '\' OR lower(coalesce(s.preferred_name,'')) LIKE lower($%d) ESCAPE '\')`, placeholder, placeholder, placeholder)
	}
	args = append(args, scope.From, scope.To)
	attendanceFrom := len(args) - 1
	attendanceTo := len(args)
	args = append(args, scope.Limit)
	limit := len(args)
	query := `
WITH balances AS (
  SELECT e.student_id,
    COALESCE(SUM(CASE
      WHEN e.entry_type IN ('charge','adjustment') THEN e.amount_minor
      WHEN e.entry_type = 'reversal' AND o.entry_type IN ('charge','adjustment') THEN e.amount_minor
      ELSE 0 END), 0) -
    COALESCE(SUM(CASE
      WHEN e.entry_type IN ('payment','discount','waiver','refund') THEN e.amount_minor
      WHEN e.entry_type = 'reversal' AND o.entry_type IN ('payment','discount','waiver','refund') THEN e.amount_minor
      ELSE 0 END), 0) AS due_minor
  FROM school.fee_ledger_entries e
  LEFT JOIN school.fee_ledger_entries o
    ON o.tenant_id = e.tenant_id AND o.id = e.reverses_entry_id
  WHERE e.tenant_id = $1::uuid
  GROUP BY e.student_id
),
attendance AS (
  SELECT ev.student_id,
    count(ev.id)::int AS sessions,
    count(ev.id) FILTER (WHERE ev.status IN ('present','late'))::int AS present
  FROM school.attendance_events ev
  WHERE ev.tenant_id = $1::uuid AND ev.event_at >= $` + fmt.Sprint(attendanceFrom) + ` AND ev.event_at < $` + fmt.Sprint(attendanceTo) + `
  GROUP BY ev.student_id
)
SELECT s.id::text, s.legal_name, coalesce(s.urdu_name, ''), s.admission_number, ` + classExprFor("s") + `, s.status,
  coalesce(b.due_minor, 0), coalesce(a.sessions, 0), coalesce(a.present, 0)
FROM school.students s
LEFT JOIN balances b ON b.student_id = s.id
LEFT JOIN attendance a ON a.student_id = s.id
WHERE ` + whereSQL + `
ORDER BY s.legal_name ASC
LIMIT $` + fmt.Sprint(limit)
	var out []Row
	err := s.read(ctx, scope, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var row Row
			if err := rows.Scan(&row.StudentID, &row.Name, &row.NameUrdu, &row.AdmissionNumber, &row.Class, &row.Status, &row.DueMinor, &row.Sessions, &row.Present); err != nil {
				return err
			}
			if row.Sessions > 0 {
				row.AttendancePct = int(float64(row.Present)*100/float64(row.Sessions) + 0.5)
			}
			out = append(out, row)
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) AdmissionsPipeline(ctx context.Context, scope Scope) ([]Row, error) {
	whereSQL, args := scopeWhere(scope, "s", "s.branch_id", "ignore-class")
	if filter := strings.TrimSpace(scope.Filters["class"]); filter != "" {
		grade, _ := splitClass(filter)
		args = append(args, filter, grade)
		whereSQL += fmt.Sprintf(" AND (upper(trim(s.class_label)) = upper($%d) OR upper(trim(s.class_label)) = upper($%d))", len(args)-1, len(args))
	}
	args = append(args, scope.Limit)
	limit := len(args)
	query := `
SELECT s.stage, count(*)::int
FROM school.admission_enquiries s
WHERE ` + whereSQL + `
GROUP BY s.stage
ORDER BY s.stage ASC
LIMIT $` + fmt.Sprint(limit)
	var out []Row
	err := s.read(ctx, scope, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var row Row
			if err := rows.Scan(&row.Stage, &row.Count); err != nil {
				return err
			}
			out = append(out, row)
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

func escapeLike(value string) string {
	replacer := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return replacer.Replace(value)
}
