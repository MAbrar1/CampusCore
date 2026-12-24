package teacher

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists teacher marks revisions in the tenant schema. Every
// query runs inside a transaction that sets the tenant and branch context, so
// row-level security applies exactly as for the API.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the store and checks connectivity.
func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrScope)
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	db.SetMaxIdleConns(2)
	db.SetConnMaxLifetime(5 * time.Minute)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("teacher: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

// NewPostgresStore wraps an existing database handle.
func NewPostgresStore(db *sql.DB) (*PostgresStore, error) {
	if db == nil {
		return nil, ErrStore
	}
	return &PostgresStore{db: db}, nil
}

// Close releases the connections.
func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func (s *PostgresStore) ready() error {
	if s == nil || s.db == nil {
		return ErrStore
	}
	return nil
}

func setTenantContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenant, branch)
	return err
}

type sqlStater interface{ SQLState() string }

func sqlStateOf(err error) string {
	var state sqlStater
	if errors.As(err, &state) {
		return state.SQLState()
	}
	return ""
}

func mapSQLError(err error) error {
	if err == nil {
		return nil
	}
	switch sqlStateOf(err) {
	case "22P02":
		return fmt.Errorf("%w: invalid id value", ErrInvalid)
	case "23505":
		return ErrRevisionConflict
	}
	return err
}

const classLabelExpr = `cg.grade_label || CASE WHEN cg.section_label <> '' THEN '-' || cg.section_label ELSE '' END`

// ListPeriods returns one period per active class assessment in the branch.
func (s *PostgresStore) ListPeriods(ctx context.Context, tenantID, branchID, _ string) ([]Period, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT a.id::text, a.class_group_id::text, `+classLabelExpr+`, sub.name,
		       a.id::text, a.title, (a.state = 'published')
		FROM school.assessments a
		JOIN school.class_groups cg
		  ON cg.tenant_id = a.tenant_id AND cg.id = a.class_group_id
		JOIN school.subjects sub
		  ON sub.tenant_id = a.tenant_id AND sub.id = a.subject_id
		WHERE a.tenant_id = $1::uuid AND a.branch_id = $2::uuid
		  AND cg.branch_id = $2::uuid AND cg.status = 'active'
		ORDER BY cg.grade_label, cg.section_label, sub.name, a.title, a.id`, tenant, branch)
	if err != nil {
		return nil, mapSQLError(err)
	}
	defer rows.Close()
	periods := make([]Period, 0)
	for rows.Next() {
		var p Period
		if err := rows.Scan(&p.ID, &p.ClassGroupID, &p.ClassLabel, &p.Subject,
			&p.AssessmentID, &p.AssessmentTitle, &p.TaskDone); err != nil {
			return nil, err
		}
		periods = append(periods, p)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return periods, nil
}

// rosterTx returns active enrolled students for the class group today.
func rosterTx(ctx context.Context, tx *sql.Tx, tenant, branch, classGroup string) ([]Student, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT s.id::text, s.legal_name, coalesce(e.roll_number, s.roll_number, '')
		FROM school.enrolments e
		JOIN school.students s
		  ON s.tenant_id = e.tenant_id AND s.id = e.student_id AND s.branch_id = e.branch_id
		WHERE e.tenant_id = $1::uuid AND e.branch_id = $2::uuid AND e.class_group_id = $3::uuid
		  AND s.status <> 'archived'
		  AND e.starts_on <= CURRENT_DATE AND (e.ends_on IS NULL OR e.ends_on >= CURRENT_DATE)
		ORDER BY coalesce(e.roll_number, s.roll_number, ''), s.legal_name, s.id`,
		tenant, branch, classGroup)
	if err != nil {
		return nil, mapSQLError(err)
	}
	defer rows.Close()
	students := make([]Student, 0)
	for rows.Next() {
		var st Student
		if err := rows.Scan(&st.ID, &st.Name, &st.RollNumber); err != nil {
			return nil, err
		}
		students = append(students, st)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return students, nil
}

type assessmentMeta struct {
	classGroupID string
	classLabel   string
	subject      string
	title        string
	maxMarksX100 int
}

func loadAssessmentTx(ctx context.Context, tx *sql.Tx, tenant, branch, classGroup, assessment string, lock bool) (assessmentMeta, error) {
	query := `
		SELECT a.class_group_id::text, ` + classLabelExpr + `, sub.name, a.title, a.max_marks_x100
		FROM school.assessments a
		JOIN school.class_groups cg
		  ON cg.tenant_id = a.tenant_id AND cg.id = a.class_group_id
		JOIN school.subjects sub
		  ON sub.tenant_id = a.tenant_id AND sub.id = a.subject_id
		WHERE a.tenant_id = $1::uuid AND a.branch_id = $2::uuid
		  AND a.class_group_id = $3::uuid AND a.id = $4::uuid
		  AND cg.branch_id = $2::uuid AND cg.status = 'active'`
	if lock {
		query += ` FOR UPDATE OF a`
	}
	var meta assessmentMeta
	err := tx.QueryRowContext(ctx, query, tenant, branch, classGroup, assessment).Scan(
		&meta.classGroupID, &meta.classLabel, &meta.subject, &meta.title, &meta.maxMarksX100)
	if errors.Is(err, sql.ErrNoRows) {
		return assessmentMeta{}, fmt.Errorf("%w: assessment %s", ErrNotFound, assessment)
	}
	if err != nil {
		return assessmentMeta{}, mapSQLError(err)
	}
	return meta, nil
}

// LoadMarks returns the class roster and the full revision history.
func (s *PostgresStore) LoadMarks(ctx context.Context, tenantID, branchID, classGroupID, assessmentID string) (MarksSheet, error) {
	if err := s.ready(); err != nil {
		return MarksSheet{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	classGroup, assessment := strings.TrimSpace(classGroupID), strings.TrimSpace(assessmentID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return MarksSheet{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return MarksSheet{}, err
	}
	meta, err := loadAssessmentTx(ctx, tx, tenant, branch, classGroup, assessment, false)
	if err != nil {
		return MarksSheet{}, err
	}
	students, err := rosterTx(ctx, tx, tenant, branch, classGroup)
	if err != nil {
		return MarksSheet{}, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT student_id::text, revision, marks_x100, absent,
		       coalesce(change_reason, ''), entered_by::text, entered_at
		FROM school.mark_revisions
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND assessment_id = $3::uuid
		ORDER BY revision, student_id, id`, tenant, branch, assessment)
	if err != nil {
		return MarksSheet{}, mapSQLError(err)
	}
	defer rows.Close()
	byRevision := make(map[int]*Revision)
	order := make([]int, 0)
	for rows.Next() {
		var studentID, reason, enteredBy string
		var revision int
		var marksX100 sql.NullInt64
		var absent bool
		var enteredAt time.Time
		if err := rows.Scan(&studentID, &revision, &marksX100, &absent, &reason, &enteredBy, &enteredAt); err != nil {
			return MarksSheet{}, err
		}
		rev, ok := byRevision[revision]
		if !ok {
			rev = &Revision{
				Revision: revision, Marks: make(map[string]*int),
				PublishedAt: enteredAt.UTC(), PublishedBy: enteredBy, Reason: reason,
			}
			order = append(order, revision)
			byRevision[revision] = rev
		}
		if absent || !marksX100.Valid {
			rev.Marks[studentID] = nil
		} else {
			value := int(marksX100.Int64 / 100)
			rev.Marks[studentID] = &value
		}
	}
	if err := rows.Err(); err != nil {
		return MarksSheet{}, err
	}
	revisions := make([]Revision, 0, len(order))
	for _, number := range order {
		revisions = append(revisions, cloneRevision(*byRevision[number]))
	}
	if err := tx.Commit(); err != nil {
		return MarksSheet{}, err
	}
	return MarksSheet{
		ClassGroupID: meta.classGroupID, AssessmentID: assessment,
		ClassLabel: meta.classLabel, Subject: meta.subject, Title: meta.title,
		MaxMarks: meta.maxMarksX100 / 100, Students: students, Revisions: revisions,
	}, nil
}

// SubmitMarks appends one revision for every roster student in one transaction.
// A repeated operation id returns the stored revision; a stale revision number
// is refused so two devices never overwrite each other.
func (s *PostgresStore) SubmitMarks(ctx context.Context, tenantID, branchID, actorID string, in SubmitInput) (Revision, error) {
	if err := s.ready(); err != nil {
		return Revision{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	classGroup, assessment := strings.TrimSpace(in.ClassGroupID), strings.TrimSpace(in.AssessmentID)
	operation := strings.TrimSpace(in.OperationID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Revision{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Revision{}, err
	}
	// Serialise retries of the same operation across assessments and branches,
	// so two concurrent requests with one operation id cannot both insert.
	if _, err := tx.ExecContext(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`,
		tenant+"|"+operation); err != nil {
		return Revision{}, mapSQLError(err)
	}
	meta, err := loadAssessmentTx(ctx, tx, tenant, branch, classGroup, assessment, true)
	if err != nil {
		return Revision{}, err
	}

	// Idempotent retry: one operation id names one assessment revision and payload.
	var existingAssessment string
	var existingRevision int
	err = tx.QueryRowContext(ctx, `
		SELECT assessment_id::text, revision
		FROM school.mark_revisions
		WHERE tenant_id = $1::uuid AND operation_id = $2::uuid
		LIMIT 1`, tenant, operation).Scan(&existingAssessment, &existingRevision)
	if err == nil {
		if existingAssessment != assessment || existingRevision != in.Revision {
			return Revision{}, ErrOperationConflict
		}
		rev, rerr := loadRevisionTx(ctx, tx, tenant, assessment, in.Revision)
		if rerr != nil {
			return Revision{}, rerr
		}
		if rev.PublishedBy != actorID || rev.Reason != strings.TrimSpace(in.Reason) || !sameMarks(rev.Marks, in.Marks) {
			return Revision{}, ErrOperationConflict
		}
		if err := tx.Commit(); err != nil {
			return Revision{}, err
		}
		return rev, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return Revision{}, mapSQLError(err)
	}

	students, err := rosterTx(ctx, tx, tenant, branch, classGroup)
	if err != nil {
		return Revision{}, err
	}
	roster := make(map[string]bool, len(students))
	for _, student := range students {
		roster[student.ID] = true
	}
	maxWhole := meta.maxMarksX100 / 100
	for studentID, value := range in.Marks {
		if !roster[studentID] {
			return Revision{}, fmt.Errorf("%w: student %s is not in this class", ErrInvalid, studentID)
		}
		if value != nil && (*value < 0 || *value*100 > meta.maxMarksX100) {
			return Revision{}, fmt.Errorf("%w: mark %d is outside 0..%d", ErrInvalid, *value, maxWhole)
		}
	}

	var current int
	if err := tx.QueryRowContext(ctx, `
		SELECT coalesce(max(revision), 0) FROM school.mark_revisions
		WHERE tenant_id = $1::uuid AND assessment_id = $2::uuid`,
		tenant, assessment).Scan(&current); err != nil {
		return Revision{}, mapSQLError(err)
	}
	if in.Revision != current+1 {
		return Revision{}, ErrRevisionConflict
	}

	reason := strings.TrimSpace(in.Reason)
	var reasonArg any
	if reason != "" {
		reasonArg = reason
	}
	enteredAt := in.At.UTC()
	if enteredAt.IsZero() {
		enteredAt = time.Now().UTC()
	}
	for _, student := range students {
		value := in.Marks[student.ID]
		var marksX100 any
		absent := value == nil
		if value != nil {
			marksX100 = *value * 100
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.mark_revisions
			  (tenant_id, branch_id, assessment_id, student_id, revision,
			   marks_x100, absent, entered_by, change_reason, entered_at, operation_id)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8::uuid, $9, $10, $11::uuid)`,
			tenant, branch, assessment, student.ID, in.Revision,
			marksX100, absent, actorID, reasonArg, enteredAt, operation); err != nil {
			return Revision{}, mapSQLError(err)
		}
	}
	rev, err := loadRevisionTx(ctx, tx, tenant, assessment, in.Revision)
	if err != nil {
		return Revision{}, err
	}
	if err := tx.Commit(); err != nil {
		return Revision{}, err
	}
	return rev, nil
}

func loadRevisionTx(ctx context.Context, tx *sql.Tx, tenant, assessment string, revision int) (Revision, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT student_id::text, marks_x100, absent, coalesce(change_reason, ''),
		       entered_by::text, entered_at
		FROM school.mark_revisions
		WHERE tenant_id = $1::uuid AND assessment_id = $2::uuid AND revision = $3
		ORDER BY student_id, id`, tenant, assessment, revision)
	if err != nil {
		return Revision{}, mapSQLError(err)
	}
	defer rows.Close()
	out := Revision{Revision: revision, Marks: make(map[string]*int)}
	seen := false
	for rows.Next() {
		var studentID, reason, enteredBy string
		var marksX100 sql.NullInt64
		var absent bool
		var enteredAt time.Time
		if err := rows.Scan(&studentID, &marksX100, &absent, &reason, &enteredBy, &enteredAt); err != nil {
			return Revision{}, err
		}
		if !seen {
			out.PublishedAt = enteredAt.UTC()
			out.PublishedBy = enteredBy
			out.Reason = reason
			seen = true
		}
		if absent || !marksX100.Valid {
			out.Marks[studentID] = nil
		} else {
			value := int(marksX100.Int64 / 100)
			out.Marks[studentID] = &value
		}
	}
	if err := rows.Err(); err != nil {
		return Revision{}, err
	}
	if !seen {
		return Revision{}, fmt.Errorf("%w: revision %d", ErrNotFound, revision)
	}
	return out, nil
}
