package students

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists students, guardians and identity reviews in the tenant
// schema. Every query runs inside a transaction that sets the tenant and branch
// context, so the row-level security policies apply exactly as for the API.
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
	db.SetMaxOpenConns(8)
	db.SetMaxIdleConns(4)
	db.SetConnMaxLifetime(5 * time.Minute)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("students: ping postgres: %w", err)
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
		       set_config('app.branch_ids', $2, true)`, tenant, branch)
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

func nullable(value string) any {
	if strings.TrimSpace(value) == "" {
		return nil
	}
	return value
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanStudentRow(row rowScanner) (Student, error) {
	var st Student
	err := row.Scan(
		&st.ID, &st.TenantID, &st.BranchID, &st.AdmissionNumber,
		&st.LegalName, &st.CallName, &st.UrduName,
		&st.AcademicYear, &st.ClassLabel, &st.SectionLabel, &st.RollNumber,
		&st.Status, &st.ProfileRevision,
	)
	return st, err
}

func getStudentTx(ctx context.Context, tx *sql.Tx, tenant, branch, studentID string) (Student, error) {
	st, err := scanStudentRow(tx.QueryRowContext(ctx, `
		SELECT id::text, tenant_id::text, branch_id::text, admission_number,
		       legal_name, coalesce(preferred_name, ''), coalesce(urdu_name, ''),
		       coalesce(academic_year, ''), coalesce(class_label, ''),
		       coalesce(section_label, ''), coalesce(roll_number, ''),
		       status, profile_revision
		FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenant, branch, studentID))
	if errors.Is(err, sql.ErrNoRows) || sqlStateOf(err) == "22P02" {
		return Student{}, fmt.Errorf("%w: %s", ErrNotFound, studentID)
	}
	if err != nil {
		return Student{}, err
	}
	guardians, err := listGuardiansTx(ctx, tx, tenant, studentID)
	if err != nil {
		return Student{}, err
	}
	st.Guardians = guardians
	return st, nil
}

func listGuardiansTx(ctx context.Context, tx *sql.Tx, tenant, studentID string) ([]Guardian, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT g.id::text, g.display_name, coalesce(g.phone_e164, ''),
		       sg.relationship_code, sg.is_primary, coalesce(sg.rights, '{}'::jsonb)
		FROM school.student_guardians sg
		JOIN school.guardians g
		  ON g.tenant_id = sg.tenant_id AND g.id = sg.guardian_id
		WHERE sg.tenant_id = $1::uuid AND sg.student_id = $2::uuid
		ORDER BY sg.is_primary DESC, g.display_name, g.id`, tenant, studentID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Guardian, 0)
	for rows.Next() {
		var g Guardian
		var rightsRaw []byte
		if err := rows.Scan(&g.ID, &g.DisplayName, &g.PhoneE164,
			&g.Relationship, &g.IsPrimary, &rightsRaw); err != nil {
			return nil, err
		}
		if len(rightsRaw) > 0 {
			if err := json.Unmarshal(rightsRaw, &g.Rights); err != nil {
				return nil, fmt.Errorf("students: read guardian rights: %w", err)
			}
		}
		out = append(out, g)
	}
	return out, rows.Err()
}

func insertGuardianTx(
	ctx context.Context, tx *sql.Tx, tenant, branch, studentID string, g Guardian,
) error {
	rights, err := json.Marshal(g.Rights)
	if err != nil {
		return err
	}
	state := "unknown"
	if g.Rights.Consent {
		state = "granted"
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.guardians
		  (id, tenant_id, display_name, phone_e164, has_custody, contact_consent_state)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6)`,
		g.ID, tenant, g.DisplayName, nullable(g.PhoneE164), g.Rights.Custody, state); err != nil {
		if sqlStateOf(err) == "23505" || sqlStateOf(err) == "22P02" {
			return fmt.Errorf("%w: guardian id or phone is invalid", ErrGuardian)
		}
		return mapStudentSQLError(err, tenant, branch)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.student_guardians
		  (tenant_id, student_id, guardian_id, relationship_code, is_primary,
		   authorised_pickup, rights)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7::jsonb)`,
		tenant, studentID, g.ID, g.Relationship, g.IsPrimary, g.Rights.Pickup, rights); err != nil {
		if sqlStateOf(err) == "23503" || sqlStateOf(err) == "22P02" {
			return fmt.Errorf("%w: student %s", ErrNotFound, studentID)
		}
		return mapStudentSQLError(err, tenant, branch)
	}
	return nil
}

func mapStudentSQLError(err error, tenant, branch string) error {
	if err == nil {
		return nil
	}
	if sqlStateOf(err) == "23503" || sqlStateOf(err) == "22P02" {
		if strings.Contains(err.Error(), "branch") {
			return fmt.Errorf("%w: branch %s", ErrScope, branch)
		}
		if strings.Contains(err.Error(), "tenant") {
			return fmt.Errorf("%w: tenant %s", ErrScope, tenant)
		}
		return fmt.Errorf("%w: %v", ErrStudent, err)
	}
	return err
}

func scanReviewRow(row rowScanner) (IdentityChange, error) {
	var r IdentityChange
	var legal, call, urdu, decidedBy, decisionReason sql.NullString
	var decidedAt sql.NullTime
	if err := row.Scan(
		&r.ID, &r.TenantID, &r.BranchID, &r.StudentID, &r.BaseRevision,
		&legal, &call, &urdu, &r.Reason, &r.RequestedBy, &r.RequestedAt,
		&r.State, &decidedBy, &decisionReason, &decidedAt,
	); err != nil {
		return IdentityChange{}, err
	}
	r.LegalName = stringPointer(legal)
	r.CallName = stringPointer(call)
	r.UrduName = stringPointer(urdu)
	r.DecidedBy = decidedBy.String
	r.DecisionReason = decisionReason.String
	if decidedAt.Valid {
		t := decidedAt.Time.UTC()
		r.DecidedAt = &t
	}
	r.RequestedAt = r.RequestedAt.UTC()
	return r, nil
}

func stringPointer(v sql.NullString) *string {
	if !v.Valid {
		return nil
	}
	value := v.String
	return &value
}

// CreateStudent saves the learner and every guardian in one transaction.
func (s *PostgresStore) CreateStudent(
	ctx context.Context, tenantID, branchID string, st Student,
) (Student, error) {
	if err := s.ready(); err != nil {
		return Student{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Student{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Student{}, err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.students
		  (id, tenant_id, branch_id, admission_number, legal_name, preferred_name,
		   urdu_name, academic_year, class_label, section_label, roll_number,
		   status, profile_revision)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)`,
		st.ID, tenant, branch, st.AdmissionNumber, st.LegalName,
		nullable(st.CallName), nullable(st.UrduName), nullable(st.AcademicYear),
		nullable(st.ClassLabel), nullable(st.SectionLabel), nullable(st.RollNumber),
		st.Status, st.ProfileRevision); err != nil {
		if sqlStateOf(err) == "23505" {
			if strings.Contains(err.Error(), "roll") {
				return Student{}, fmt.Errorf("%w: roll number is already used in this class and section", ErrPlacement)
			}
			return Student{}, fmt.Errorf("%w: admission number is already used", ErrStudent)
		}
		return Student{}, mapStudentSQLError(err, tenant, branch)
	}
	for _, g := range st.Guardians {
		if err := insertGuardianTx(ctx, tx, tenant, branch, st.ID, g); err != nil {
			return Student{}, err
		}
	}
	saved, err := getStudentTx(ctx, tx, tenant, branch, st.ID)
	if err != nil {
		return Student{}, err
	}
	if err := tx.Commit(); err != nil {
		return Student{}, err
	}
	return saved, nil
}

// GetStudent reads one learner with guardians.
func (s *PostgresStore) GetStudent(
	ctx context.Context, tenantID, branchID, studentID string,
) (Student, error) {
	if err := s.ready(); err != nil {
		return Student{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Student{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Student{}, err
	}
	st, err := getStudentTx(ctx, tx, tenant, branch, strings.TrimSpace(studentID))
	if err != nil {
		return Student{}, err
	}
	return st, tx.Commit()
}

// UpdateStudent compares the expected revision inside one transaction, so a
// second device editing the same base revision gets a conflict, never a merge.
func (s *PostgresStore) UpdateStudent(
	ctx context.Context, tenantID, branchID string, st Student, expectedRevision int64,
) (Student, error) {
	if err := s.ready(); err != nil {
		return Student{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Student{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Student{}, err
	}
	if err := updateStudentRevisionTx(ctx, tx, tenant, branch, st, expectedRevision); err != nil {
		return Student{}, err
	}
	updated, err := getStudentTx(ctx, tx, tenant, branch, st.ID)
	if err != nil {
		return Student{}, err
	}
	if err := tx.Commit(); err != nil {
		return Student{}, err
	}
	return updated, nil
}

func updateStudentRevisionTx(
	ctx context.Context, tx *sql.Tx, tenant, branch string, st Student, expectedRevision int64,
) error {
	res, err := tx.ExecContext(ctx, `
		UPDATE school.students
		SET legal_name = $4, preferred_name = $5, urdu_name = $6,
		    academic_year = $7, class_label = $8, section_label = $9, roll_number = $10,
		    status = $11, profile_revision = $12, updated_at = now()
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		  AND profile_revision = $13`,
		tenant, branch, st.ID, st.LegalName, nullable(st.CallName), nullable(st.UrduName),
		nullable(st.AcademicYear), nullable(st.ClassLabel), nullable(st.SectionLabel),
		nullable(st.RollNumber), st.Status, st.ProfileRevision, expectedRevision)
	if err != nil {
		if sqlStateOf(err) == "23505" && strings.Contains(err.Error(), "roll") {
			return fmt.Errorf("%w: roll number is already used in this class and section", ErrPlacement)
		}
		return mapStudentSQLError(err, tenant, branch)
	}
	affected, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if affected == 0 {
		var current int64
		err := tx.QueryRowContext(ctx, `
			SELECT profile_revision FROM school.students
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
			tenant, branch, st.ID).Scan(&current)
		if errors.Is(err, sql.ErrNoRows) {
			return fmt.Errorf("%w: %s", ErrNotFound, st.ID)
		}
		if err != nil {
			return err
		}
		return &ConflictError{
			StudentID: st.ID, BaseRevision: expectedRevision,
			CurrentRevision: current, Reason: "stale_revision",
		}
	}
	return nil
}

// RollTaken reports whether another learner in the branch already has the roll.
func (s *PostgresStore) RollTaken(
	ctx context.Context, tenantID, branchID, academicYear, classLabel, sectionLabel, roll, exceptStudentID string,
) (bool, error) {
	if err := s.ready(); err != nil {
		return false, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return false, err
	}
	var taken bool
	err = tx.QueryRowContext(ctx, `
		SELECT EXISTS (
		  SELECT 1 FROM school.students
		  WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		    AND academic_year IS NOT DISTINCT FROM NULLIF($3, '')
		    AND class_label IS NOT DISTINCT FROM NULLIF($4, '')
		    AND section_label IS NOT DISTINCT FROM NULLIF($5, '')
		    AND roll_number = $6
		    AND id IS DISTINCT FROM NULLIF($7, '')::uuid
		)`, tenant, branch, strings.TrimSpace(academicYear), strings.TrimSpace(classLabel),
		strings.TrimSpace(sectionLabel), strings.TrimSpace(roll), strings.TrimSpace(exceptStudentID)).Scan(&taken)
	if err != nil {
		return false, err
	}
	return taken, tx.Commit()
}

// AddGuardian saves one guardian and links them to the learner in one transaction.
func (s *PostgresStore) AddGuardian(
	ctx context.Context, tenantID, branchID, studentID string, g Guardian,
) (Guardian, error) {
	if err := s.ready(); err != nil {
		return Guardian{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Guardian{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Guardian{}, err
	}
	var exists bool
	if err := tx.QueryRowContext(ctx, `
		SELECT EXISTS (SELECT 1 FROM school.students
		 WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid)`,
		tenant, branch, strings.TrimSpace(studentID)).Scan(&exists); err != nil {
		if sqlStateOf(err) == "22P02" {
			return Guardian{}, fmt.Errorf("%w: %s", ErrNotFound, studentID)
		}
		return Guardian{}, err
	}
	if !exists {
		return Guardian{}, fmt.Errorf("%w: %s", ErrNotFound, studentID)
	}
	if err := insertGuardianTx(ctx, tx, tenant, branch, strings.TrimSpace(studentID), g); err != nil {
		return Guardian{}, err
	}
	if err := tx.Commit(); err != nil {
		return Guardian{}, err
	}
	return g, nil
}

// CreateReview stores a pending identity change. A second pending review for
// the same learner is refused by the unique index and returned as a conflict.
func (s *PostgresStore) CreateReview(
	ctx context.Context, tenantID, branchID string, r IdentityChange,
) (IdentityChange, error) {
	if err := s.ready(); err != nil {
		return IdentityChange{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return IdentityChange{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return IdentityChange{}, err
	}
	proposed := func(v *string) any {
		if v == nil {
			return nil
		}
		return strings.TrimSpace(*v)
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.student_identity_reviews
		  (id, tenant_id, branch_id, student_id, base_revision,
		   proposed_legal_name, proposed_call_name, proposed_urdu_name,
		   reason, requested_by, requested_at, state)
		VALUES ($1, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9, $10, $11, $12)`,
		r.ID, tenant, branch, r.StudentID, r.BaseRevision,
		proposed(r.LegalName), proposed(r.CallName), proposed(r.UrduName),
		r.Reason, r.RequestedBy, r.RequestedAt, r.State)
	if err != nil {
		if sqlStateOf(err) == "23505" {
			// The failed insert aborted this transaction. Read the waiting
			// review in a fresh transaction before returning the conflict.
			_ = tx.Rollback()
			pendingID, current, rerr := pendingConflictInfo(ctx, s.db, tenant, branch, r.StudentID)
			if rerr != nil {
				return IdentityChange{}, rerr
			}
			reason := "review_already_pending"
			if pendingID == "" {
				reason = "stale_revision"
			}
			return IdentityChange{}, &ConflictError{
				StudentID: r.StudentID, BaseRevision: r.BaseRevision,
				CurrentRevision: current, PendingRequest: pendingID, Reason: reason,
			}
		}
		return IdentityChange{}, mapStudentSQLError(err, tenant, branch)
	}
	if err := tx.Commit(); err != nil {
		return IdentityChange{}, err
	}
	return r, nil
}

func pendingConflictInfo(
	ctx context.Context, db *sql.DB, tenant, branch, studentID string,
) (pendingID string, current int64, err error) {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return "", 0, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return "", 0, err
	}
	_ = tx.QueryRowContext(ctx, `
		SELECT id FROM school.student_identity_reviews
		WHERE tenant_id = $1::uuid AND student_id = $2::uuid AND state = 'pending'
		LIMIT 1`, tenant, studentID).Scan(&pendingID)
	if err := tx.QueryRowContext(ctx, `
		SELECT profile_revision FROM school.students
		WHERE tenant_id = $1::uuid AND id = $2::uuid`, tenant, studentID).Scan(&current); err != nil {
		return "", 0, err
	}
	return pendingID, current, tx.Commit()
}

const reviewColumns = `id, tenant_id::text, branch_id::text, student_id::text,
	base_revision, proposed_legal_name, proposed_call_name, proposed_urdu_name,
	reason, requested_by, requested_at, state, decided_by, decision_reason, decided_at`

// GetReview reads one identity review.
func (s *PostgresStore) GetReview(
	ctx context.Context, tenantID, branchID, reviewID string,
) (IdentityChange, error) {
	if err := s.ready(); err != nil {
		return IdentityChange{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return IdentityChange{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return IdentityChange{}, err
	}
	r, err := scanReviewRow(tx.QueryRowContext(ctx, `
		SELECT `+reviewColumns+` FROM school.student_identity_reviews
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3`,
		tenant, branch, strings.TrimSpace(reviewID)))
	if errors.Is(err, sql.ErrNoRows) {
		return IdentityChange{}, fmt.Errorf("%w: %s", ErrReviewNotFound, reviewID)
	}
	if err != nil {
		return IdentityChange{}, err
	}
	return r, tx.Commit()
}

// PendingReviewForStudent returns the waiting review, when one exists.
func (s *PostgresStore) PendingReviewForStudent(
	ctx context.Context, tenantID, branchID, studentID string,
) (IdentityChange, bool, error) {
	if err := s.ready(); err != nil {
		return IdentityChange{}, false, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return IdentityChange{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return IdentityChange{}, false, err
	}
	r, err := scanReviewRow(tx.QueryRowContext(ctx, `
		SELECT `+reviewColumns+` FROM school.student_identity_reviews
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND student_id = $3::uuid
		  AND state = 'pending'
		LIMIT 1`, tenant, branch, strings.TrimSpace(studentID)))
	if errors.Is(err, sql.ErrNoRows) {
		return IdentityChange{}, false, tx.Commit()
	}
	if err != nil {
		return IdentityChange{}, false, err
	}
	return r, true, tx.Commit()
}

// UpdateReview records a rejection. Only a pending review can change.
func (s *PostgresStore) UpdateReview(
	ctx context.Context, tenantID, branchID string, r IdentityChange,
) error {
	if err := s.ready(); err != nil {
		return err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return err
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE school.student_identity_reviews
		SET state = $4, decided_by = $5, decision_reason = $6, decided_at = $7
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3
		  AND state = 'pending'`,
		tenant, branch, r.ID, r.State, r.DecidedBy, r.DecisionReason, r.DecidedAt)
	if err != nil {
		return mapStudentSQLError(err, tenant, branch)
	}
	affected, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if affected == 0 {
		var state string
		err := tx.QueryRowContext(ctx, `
			SELECT state FROM school.student_identity_reviews
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3`,
			tenant, branch, r.ID).Scan(&state)
		if errors.Is(err, sql.ErrNoRows) {
			return fmt.Errorf("%w: %s", ErrReviewNotFound, r.ID)
		}
		if err != nil {
			return err
		}
		return ErrAlreadyDecided
	}
	return tx.Commit()
}

// ApplyApprovedReview updates the student and marks the review approved in one
// transaction. A stale revision or an already decided review rolls both back.
func (s *PostgresStore) ApplyApprovedReview(
	ctx context.Context, tenantID, branchID string, st Student, expectedRevision int64, r IdentityChange,
) error {
	if err := s.ready(); err != nil {
		return err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return err
	}
	if err := updateStudentRevisionTx(ctx, tx, tenant, branch, st, expectedRevision); err != nil {
		return err
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE school.student_identity_reviews
		SET state = $4, decided_by = $5, decision_reason = $6, decided_at = $7
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3
		  AND state = 'pending'`,
		tenant, branch, r.ID, r.State, r.DecidedBy, r.DecisionReason, r.DecidedAt)
	if err != nil {
		return mapStudentSQLError(err, tenant, branch)
	}
	affected, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if affected == 0 {
		return ErrAlreadyDecided
	}
	return tx.Commit()
}

// ListReviews returns the review history for one learner, newest first.
func (s *PostgresStore) ListReviews(
	ctx context.Context, tenantID, branchID, studentID string,
) ([]IdentityChange, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	id := strings.TrimSpace(studentID)
	if !isUUID(id) {
		return nil, fmt.Errorf("%w: %s", ErrNotFound, id)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT `+reviewColumns+` FROM school.student_identity_reviews
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND student_id = $3::uuid
		ORDER BY requested_at DESC, id`, tenant, branch, id)
	if err != nil {
		if sqlStateOf(err) == "22P02" {
			return nil, fmt.Errorf("%w: %s", ErrNotFound, studentID)
		}
		return nil, err
	}
	defer rows.Close()
	out := make([]IdentityChange, 0)
	for rows.Next() {
		r, err := scanReviewRow(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, tx.Commit()
}

// ListStudents returns up to 50 active learners in one branch. An empty query
// matches all; otherwise the legal, call or Urdu name, or admission number, is
// matched without case.
func (s *PostgresStore) ListStudents(
	ctx context.Context, tenantID, branchID, query string,
) ([]Student, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	needle := strings.TrimSpace(query)
	pattern := "%" + escapeLike(needle) + "%"
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, tenant_id::text, branch_id::text, admission_number,
		       legal_name, coalesce(preferred_name, ''), coalesce(urdu_name, ''),
		       coalesce(academic_year, ''), coalesce(class_label, ''),
		       coalesce(section_label, ''), coalesce(roll_number, ''),
		       status, profile_revision
		FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND status <> 'archived'
		  AND ($3 = ''
		       OR legal_name ILIKE $4 ESCAPE '\'
		       OR coalesce(preferred_name, '') ILIKE $4 ESCAPE '\'
		       OR coalesce(urdu_name, '') ILIKE $4 ESCAPE '\'
		       OR admission_number ILIKE $4 ESCAPE '\')
		ORDER BY legal_name, id
		LIMIT 50`, tenant, branch, needle, pattern)
	if err != nil {
		return nil, err
	}
	students := make([]Student, 0)
	for rows.Next() {
		st, err := scanStudentRow(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		students = append(students, st)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for i := range students {
		guardians, err := listGuardiansTx(ctx, tx, tenant, students[i].ID)
		if err != nil {
			return nil, err
		}
		students[i].Guardians = guardians
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return students, nil
}

func escapeLike(value string) string {
	value = strings.ReplaceAll(value, `\`, `\\`)
	value = strings.ReplaceAll(value, `%`, `\%`)
	value = strings.ReplaceAll(value, `_`, `\_`)
	return value
}
