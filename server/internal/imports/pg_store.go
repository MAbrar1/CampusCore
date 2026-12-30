package imports

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore writes imported students to school.students. It uses the
// existing unique key (tenant, branch, admission number), so a re-run never
// duplicates a learner and never overwrites an existing record.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the import store and checks connectivity.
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
		return nil, fmt.Errorf("imports: ping postgres: %w", err)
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

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func (s *PostgresStore) ready() error {
	if s == nil || s.db == nil {
		return ErrStore
	}
	return nil
}

func postgresScope(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return "", "", ErrScope
	}
	if !uuidPattern.MatchString(tenant) || !uuidPattern.MatchString(branch) {
		return "", "", fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return tenant, branch, nil
}

func setImportTenant(ctx context.Context, tx *sql.Tx, tenantID, branchID string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenantID, branchID)
	return err
}

// ExistingAdmissionNumbers reads which admissions already exist in the branch.
func (s *PostgresStore) ExistingAdmissionNumbers(
	ctx context.Context, tenantID, branchID string, keys []string,
) (map[string]struct{}, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	found := make(map[string]struct{})
	if len(keys) == 0 {
		return found, nil
	}
	tenant, branch, err := postgresScope(tenantID, branchID)
	if err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setImportTenant(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	placeholders := make([]string, 0, len(keys))
	args := make([]any, 0, len(keys)+2)
	args = append(args, tenant, branch)
	for i, key := range keys {
		args = append(args, key)
		placeholders = append(placeholders, fmt.Sprintf("$%d", i+3))
	}
	query := `SELECT admission_number FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND admission_number IN (` + strings.Join(placeholders, ",") + `)`
	rows, err := tx.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var key string
		if err := rows.Scan(&key); err != nil {
			return nil, err
		}
		found[key] = struct{}{}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return found, nil
}

// InsertStudents writes one chunk in one transaction. A savepoint per row lets
// a duplicate roll number be returned as a row error without losing the rest of
// the chunk. An admission that appeared concurrently is skipped by ON CONFLICT.
func (s *PostgresStore) InsertStudents(
	ctx context.Context, tenantID, branchID string, rows []StudentRow,
) (InsertResult, error) {
	if err := s.ready(); err != nil {
		return InsertResult{}, err
	}
	result := InsertResult{Errors: []RowError{}}
	if len(rows) == 0 {
		return result, nil
	}
	tenant, branch, scopeErr := postgresScope(tenantID, branchID)
	if scopeErr != nil {
		return result, scopeErr
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return result, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setImportTenant(ctx, tx, tenant, branch); err != nil {
		return result, err
	}
	for i, row := range rows {
		savepoint := fmt.Sprintf("import_row_%d", i)
		if _, err := tx.ExecContext(ctx, "SAVEPOINT "+savepoint); err != nil {
			return result, err
		}
		var studentID string
		err = tx.QueryRowContext(ctx, `
			INSERT INTO school.students
			  (tenant_id, branch_id, admission_number, legal_name, preferred_name,
			   urdu_name, academic_year, class_label, section_label, roll_number,
			   status, profile_revision)
			VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8, $9, $10, 'active', 1)
			ON CONFLICT (tenant_id, branch_id, admission_number) DO NOTHING
			RETURNING id::text`,
			tenant, branch, row.AdmissionNumber, row.LegalName,
			nullableText(row.CallName), nullableText(row.UrduName),
			nullableText(row.AcademicYear), nullableText(row.ClassLabel),
			nullableText(row.SectionLabel), nullableText(row.RollNumber)).Scan(&studentID)
		if errors.Is(err, sql.ErrNoRows) {
			if _, releaseErr := tx.ExecContext(ctx, "RELEASE SAVEPOINT "+savepoint); releaseErr != nil {
				return result, releaseErr
			}
			continue
		}
		if err != nil {
			_, _ = tx.ExecContext(ctx, "ROLLBACK TO SAVEPOINT "+savepoint)
			_, _ = tx.ExecContext(ctx, "RELEASE SAVEPOINT "+savepoint)
			if sqlStateOf(err) == "23505" {
				reason := "admission number is already used"
				if strings.Contains(strings.ToLower(err.Error()), "students_roll_unique") {
					reason = "roll number is already used in this class and section"
				}
				result.Errors = append(result.Errors, RowError{
					Row: row.Row, AdmissionNumber: row.AdmissionNumber, Reason: reason,
				})
				continue
			}
			return result, err
		}
		if _, err := tx.ExecContext(ctx, "RELEASE SAVEPOINT "+savepoint); err != nil {
			return result, err
		}
		result.Inserted++
		result.InsertedIDs = append(result.InsertedIDs, studentID)
	}
	if err := tx.Commit(); err != nil {
		return result, err
	}
	return result, nil
}

func uuidArray(ids []string) (string, error) {
	for _, id := range ids {
		if !uuidPattern.MatchString(id) {
			return "", fmt.Errorf("%w: invalid student id", ErrInvalid)
		}
	}
	return "{" + strings.Join(ids, ",") + "}", nil
}

// CreateUndoBundle stores the student ids written by one commit so the import
// can be reversed once without touching earlier records.
func (s *PostgresStore) CreateUndoBundle(
	ctx context.Context, tenantID, branchID, actorID string, studentIDs []string,
) (UndoBundle, error) {
	if err := s.ready(); err != nil {
		return UndoBundle{}, err
	}
	if len(studentIDs) == 0 {
		return UndoBundle{}, fmt.Errorf("%w: an undo bundle needs at least one row", ErrInvalid)
	}
	tenant, branch, err := postgresScope(tenantID, branchID)
	if err != nil {
		return UndoBundle{}, err
	}
	array, err := uuidArray(studentIDs)
	if err != nil {
		return UndoBundle{}, err
	}
	actor := strings.TrimSpace(actorID)
	if actor == "" {
		actor = "import"
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return UndoBundle{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setImportTenant(ctx, tx, tenant, branch); err != nil {
		return UndoBundle{}, err
	}
	var id, status string
	var imported int
	var created time.Time
	if err := tx.QueryRowContext(ctx, `
		INSERT INTO school.import_undo_bundles
		  (id, tenant_id, branch_id, created_by, status, imported_rows)
		VALUES (gen_random_uuid(), $1::uuid, $2::uuid, $3, 'active', $4)
		RETURNING id::text, status, imported_rows, created_at`,
		tenant, branch, actor, len(studentIDs)).Scan(&id, &status, &imported, &created); err != nil {
		return UndoBundle{}, err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.import_undo_bundle_students
		  (tenant_id, branch_id, bundle_id, student_id)
		SELECT $1::uuid, $2::uuid, $3::uuid, unnest($4::uuid[])`,
		tenant, branch, id, array); err != nil {
		return UndoBundle{}, err
	}
	if err := tx.Commit(); err != nil {
		return UndoBundle{}, err
	}
	return UndoBundle{
		ID: id, Status: status, ImportedRows: imported, CreatedBy: actor,
		CreatedAt: created.UTC().Format(time.RFC3339),
	}, nil
}

// UndoImport deletes only the students in one active bundle and marks the
// bundle undone. It refuses a bundle older than UndoWindow (24 hours). The
// bundle rows stay as an audit record.
func (s *PostgresStore) UndoImport(
	ctx context.Context, tenantID, branchID, actorID, bundleID string, now time.Time,
) (UndoBundle, error) {
	if err := s.ready(); err != nil {
		return UndoBundle{}, err
	}
	tenant, branch, err := postgresScope(tenantID, branchID)
	if err != nil {
		return UndoBundle{}, err
	}
	id := strings.TrimSpace(bundleID)
	if !uuidPattern.MatchString(id) {
		return UndoBundle{}, fmt.Errorf("%w: bundleId must be a UUID", ErrInvalid)
	}
	actor := strings.TrimSpace(actorID)
	if actor == "" {
		actor = "import"
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return UndoBundle{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setImportTenant(ctx, tx, tenant, branch); err != nil {
		return UndoBundle{}, err
	}
	var status string
	var imported int
	var created time.Time
	err = tx.QueryRowContext(ctx, `
		SELECT status, imported_rows, created_at FROM school.import_undo_bundles
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		FOR UPDATE`, tenant, branch, id).Scan(&status, &imported, &created)
	if errors.Is(err, sql.ErrNoRows) {
		return UndoBundle{}, ErrBundle
	}
	if err != nil {
		return UndoBundle{}, err
	}
	if status != "active" {
		return UndoBundle{}, ErrUndoConflict
	}
	if now.IsZero() {
		now = time.Now().UTC()
	}
	if now.After(created.Add(UndoWindow)) {
		return UndoBundle{}, ErrUndoExpired
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT set_config('app.import_undo_bundle', $1, true)`, id); err != nil {
		return UndoBundle{}, err
	}
	res, err := tx.ExecContext(ctx, `
		DELETE FROM school.students
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND id IN (
		    SELECT student_id FROM school.import_undo_bundle_students
		    WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND bundle_id = $3::uuid
		  )`, tenant, branch, id)
	if err != nil {
		return UndoBundle{}, err
	}
	affected, err := res.RowsAffected()
	if err != nil {
		return UndoBundle{}, err
	}
	var undoneAt time.Time
	err = tx.QueryRowContext(ctx, `
		UPDATE school.import_undo_bundles
		SET status = 'undone', undone_by = $4, undone_at = now()
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		  AND status = 'active'
		RETURNING undone_at`, tenant, branch, id, actor).Scan(&undoneAt)
	if errors.Is(err, sql.ErrNoRows) {
		return UndoBundle{}, ErrUndoConflict
	}
	if err != nil {
		return UndoBundle{}, err
	}
	if err := tx.Commit(); err != nil {
		return UndoBundle{}, err
	}
	return UndoBundle{
		ID: id, Status: "undone", ImportedRows: imported, RemovedRows: int(affected),
		CreatedAt: created.UTC().Format(time.RFC3339),
		UndoneBy:  actor, UndoneAt: undoneAt.UTC().Format(time.RFC3339),
	}, nil
}

func nullableText(value string) any {
	if strings.TrimSpace(value) == "" {
		return nil
	}
	return strings.TrimSpace(value)
}

type sqlStater interface{ SQLState() string }

func sqlStateOf(err error) string {
	var state sqlStater
	if errors.As(err, &state) {
		return state.SQLState()
	}
	return ""
}
