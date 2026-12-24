package attendance

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore writes sessions and append-only events to the tenant schema.
// Every query runs inside a transaction that sets the tenant and branch
// context, so the row-level security policies apply as for the API.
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
		return nil, fmt.Errorf("attendance: ping postgres: %w", err)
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

func postgresScope(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return "", "", err
	}
	return tenant, branch, nil
}

// UpsertSession returns the session for one class, date and code. A repeated
// roll call reuses the same session row.
func (s *PostgresStore) UpsertSession(ctx context.Context, tenantID string, session Session) (Session, error) {
	if err := s.ready(); err != nil {
		return Session{}, err
	}
	tenant, branch, err := postgresScope(tenantID, session.BranchID)
	if err != nil {
		return Session{}, err
	}
	classGroup := strings.TrimSpace(session.ClassGroupID)
	createdBy := strings.TrimSpace(session.CreatedBy)
	if !isUUID(classGroup) || !isUUID(createdBy) {
		return Session{}, fmt.Errorf("%w: classGroupId and actor must be UUIDs", ErrInvalid)
	}
	if _, err := time.Parse("2006-01-02", session.SessionDate); err != nil {
		return Session{}, fmt.Errorf("%w: sessionDate must be YYYY-MM-DD", ErrInvalid)
	}
	code := strings.TrimSpace(session.SessionCode)
	if code == "" || len(code) > 32 {
		return Session{}, fmt.Errorf("%w: sessionCode is required and must be 32 characters or fewer", ErrInvalid)
	}
	state := strings.TrimSpace(session.State)
	if state == "" {
		state = StateOpen
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Session{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Session{}, err
	}
	var out Session
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.attendance_sessions
		  (tenant_id, branch_id, class_group_id, session_date, session_code, state, created_by)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::date, $5, $6, $7::uuid)
		ON CONFLICT (tenant_id, branch_id, class_group_id, session_date, session_code)
		DO UPDATE SET state = school.attendance_sessions.state
		RETURNING id::text, tenant_id::text, branch_id::text, class_group_id::text,
		          to_char(session_date, 'YYYY-MM-DD'), session_code, state, created_by::text`,
		tenant, branch, classGroup, session.SessionDate, code, state, createdBy,
	).Scan(
		&out.ID, &out.TenantID, &out.BranchID, &out.ClassGroupID,
		&out.SessionDate, &out.SessionCode, &out.State, &out.CreatedBy,
	)
	if err != nil {
		return Session{}, mapSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return Session{}, err
	}
	return out, nil
}

// InsertEvent appends one event. A repeated operation id returns the stored
// event with Created=false; reusing it with different data is ErrConflict.
func (s *PostgresStore) InsertEvent(ctx context.Context, tenantID string, event Event) (Event, bool, error) {
	if err := s.ready(); err != nil {
		return Event{}, false, err
	}
	tenant, branch, err := postgresScope(tenantID, event.BranchID)
	if err != nil {
		return Event{}, false, err
	}
	if !isUUID(event.SessionID) || !isUUID(event.StudentID) ||
		!isUUID(event.ActorUserID) || !isUUID(event.OperationID) {
		return Event{}, false, fmt.Errorf("%w: session, student, actor and operation must be UUIDs", ErrInvalid)
	}
	if !validStatus(event.Status) {
		return Event{}, false, fmt.Errorf("%w: unknown status %q", ErrInvalid, event.Status)
	}
	if !validSource(event.Source) {
		return Event{}, false, fmt.Errorf("%w: unknown source %q", ErrInvalid, event.Source)
	}
	if event.EventAt.IsZero() {
		event.EventAt = time.Now().UTC()
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Event{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return Event{}, false, err
	}
	var id string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.attendance_events
		  (tenant_id, branch_id, session_id, student_id, status, actor_user_id,
		   reason, source, event_at, operation_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6::uuid, $7, $8, $9, $10::uuid)
		ON CONFLICT (tenant_id, operation_id) DO NOTHING
		RETURNING id::text`,
		tenant, event.BranchID, event.SessionID, event.StudentID, event.Status,
		event.ActorUserID, nullableText(event.Reason), event.Source, event.EventAt, event.OperationID,
	).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		existing, getErr := getEventByOperation(ctx, tx, tenant, event.OperationID)
		if getErr != nil {
			return Event{}, false, getErr
		}
		if existing.SessionID != event.SessionID || existing.StudentID != event.StudentID ||
			existing.Status != event.Status || existing.ActorUserID != event.ActorUserID {
			return Event{}, false, ErrConflict
		}
		if err := tx.Commit(); err != nil {
			return Event{}, false, err
		}
		return existing, false, nil
	}
	if err != nil {
		return Event{}, false, mapSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return Event{}, false, err
	}
	event.ID = id
	event.TenantID = tenant
	return event, true, nil
}

func getEventByOperation(ctx context.Context, tx *sql.Tx, tenant, operationID string) (Event, error) {
	var out Event
	err := tx.QueryRowContext(ctx, `
		SELECT id::text, tenant_id::text, branch_id::text, session_id::text, student_id::text,
		       status, actor_user_id::text, coalesce(reason, ''), source, event_at, operation_id::text
		FROM school.attendance_events
		WHERE tenant_id = $1::uuid AND operation_id = $2::uuid`,
		tenant, operationID,
	).Scan(
		&out.ID, &out.TenantID, &out.BranchID, &out.SessionID, &out.StudentID,
		&out.Status, &out.ActorUserID, &out.Reason, &out.Source, &out.EventAt, &out.OperationID,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return Event{}, ErrNotFound
	}
	return out, mapSQLError(err)
}

// ListEvents returns all events for one session in event order.
func (s *PostgresStore) ListEvents(ctx context.Context, tenantID, branchID, sessionID string) ([]Event, error) {
	if err := s.ready(); err != nil {
		return nil, err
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
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, tenant_id::text, branch_id::text, session_id::text, student_id::text,
		       status, actor_user_id::text, coalesce(reason, ''), source, event_at, operation_id::text
		FROM school.attendance_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND session_id = $3::uuid
		ORDER BY event_at, operation_id, id`,
		tenant, branch, sessionID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	events := make([]Event, 0)
	for rows.Next() {
		var event Event
		if err := rows.Scan(
			&event.ID, &event.TenantID, &event.BranchID, &event.SessionID, &event.StudentID,
			&event.Status, &event.ActorUserID, &event.Reason, &event.Source, &event.EventAt, &event.OperationID,
		); err != nil {
			return nil, err
		}
		events = append(events, event)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return events, nil
}

// ListRoster returns the students with an active enrolment in the class group
// on the date, ordered by roll number and legal name.
func (s *PostgresStore) ListRoster(ctx context.Context, tenantID, branchID, classGroupID, date string) ([]RosterStudent, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant, branch, err := postgresScope(tenantID, branchID)
	if err != nil {
		return nil, err
	}
	classGroup := strings.TrimSpace(classGroupID)
	if !isUUID(classGroup) {
		return nil, fmt.Errorf("%w: classGroupId must be a UUID", ErrInvalid)
	}
	day := strings.TrimSpace(date)
	if _, err := time.Parse("2006-01-02", day); err != nil {
		return nil, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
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
		SELECT s.id::text, s.admission_number, s.legal_name, coalesce(s.preferred_name, ''),
		       coalesce(e.roll_number, s.roll_number, '')
		FROM school.enrolments e
		JOIN school.students s
		  ON s.tenant_id = e.tenant_id AND s.id = e.student_id AND s.branch_id = e.branch_id
		WHERE e.tenant_id = $1::uuid AND e.branch_id = $2::uuid AND e.class_group_id = $3::uuid
		  AND s.status <> 'archived'
		  AND e.starts_on <= $4::date AND (e.ends_on IS NULL OR e.ends_on >= $4::date)
		ORDER BY coalesce(e.roll_number, s.roll_number, ''), s.legal_name, s.id`,
		tenant, branch, classGroup, day)
	if err != nil {
		return nil, mapSQLError(err)
	}
	defer rows.Close()
	items := make([]RosterStudent, 0)
	for rows.Next() {
		var item RosterStudent
		if err := rows.Scan(&item.StudentID, &item.AdmissionNumber, &item.LegalName, &item.CallName, &item.RollNumber); err != nil {
			return nil, err
		}
		items = append(items, item)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return items, nil
}

// ClaimAbsenceAlert records one alert claim per student and date. It uses the
// existing tenant idempotency table (school.sync_deduplication) with a
// deterministic operation id, so a retry or a restart finds the same claim and
// sends no second alert. No new migration is needed.
func (s *PostgresStore) ClaimAbsenceAlert(ctx context.Context, tenantID, branchID, studentID, date string) (bool, error) {
	if err := s.ready(); err != nil {
		return false, err
	}
	tenant, branch, err := postgresScope(tenantID, branchID)
	if err != nil {
		return false, err
	}
	if !isUUID(studentID) {
		return false, fmt.Errorf("%w: studentId must be a UUID", ErrInvalid)
	}
	if _, err := time.Parse("2006-01-02", date); err != nil {
		return false, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	key := strings.Join([]string{"attendance.absence_alert", tenant, branch, studentID, date}, "|")
	sum := sha256.Sum256([]byte(key))
	operationID := uuidFromHash(sum[:16])
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return false, err
	}
	res, err := tx.ExecContext(ctx, `
		INSERT INTO school.sync_deduplication
		  (tenant_id, operation_id, payload_sha256, disposition)
		VALUES ($1::uuid, $2::uuid, $3, 'attendance.absence_alert')
		ON CONFLICT (tenant_id, operation_id) DO NOTHING`,
		tenant, operationID, sum[:],
	)
	if err != nil {
		return false, mapSQLError(err)
	}
	affected, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	if err := tx.Commit(); err != nil {
		return false, err
	}
	return affected == 1, nil
}

func uuidFromHash(b []byte) string {
	var v [16]byte
	copy(v[:], b)
	v[6] = (v[6] & 0x0f) | 0x50
	v[8] = (v[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", v[0:4], v[4:6], v[6:8], v[8:10], v[10:16])
}

type sqlStater interface{ SQLState() string }

func sqlStateOf(err error) string {
	var state sqlStater
	if errors.As(err, &state) {
		return state.SQLState()
	}
	return ""
}

// mapSQLError turns common database constraint failures into attendance errors
// the HTTP layer already knows how to report.
func mapSQLError(err error) error {
	if err == nil {
		return nil
	}
	switch sqlStateOf(err) {
	case "22P02":
		return fmt.Errorf("%w: invalid id value", ErrInvalid)
	case "23503":
		return fmt.Errorf("%w: class group, student or session not found", ErrNotFound)
	case "23505":
		return fmt.Errorf("%w: duplicate attendance record", ErrConflict)
	}
	return err
}

func nullableText(value string) any {
	if strings.TrimSpace(value) == "" {
		return nil
	}
	return strings.TrimSpace(value)
}
