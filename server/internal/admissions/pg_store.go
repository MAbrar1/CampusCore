package admissions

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

// PostgresStore persists admissions records in migration 024 tables. Every
// query runs inside a transaction that sets the tenant and branch context, so
// row-level security applies as for the API.
type PostgresStore struct {
	db *sql.DB
}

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
		return nil, fmt.Errorf("admissions: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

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

// advisoryLock serialises transactions that share one key until commit or
// rollback. It keeps operation-id replay and duplicate-phone checks race-free.
func advisoryLock(ctx context.Context, tx *sql.Tx, key string) error {
	_, err := tx.ExecContext(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`, key)
	return err
}

func operationLockKey(tenantID, branchID, operationID string) string {
	return "admissions-op|" + strings.TrimSpace(tenantID) + "|" + strings.TrimSpace(branchID) + "|" + operationID
}

func phoneLockKey(tenantID, branchID, phone string) string {
	return "admissions-phone|" + strings.TrimSpace(tenantID) + "|" + strings.TrimSpace(branchID) + "|" + phone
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

func jsonBytes(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		return []byte("[]")
	}
	return b
}

type rowScanner interface {
	Scan(dest ...any) error
}

const enquiryColumns = `id::text, reference, tenant_id::text, branch_id::text,
	child_name, coalesce(child_name_urdu, ''), coalesce(previous_school, ''), guardian_name, guardian_phone_e164,
	coalesce(guardian_cnic_hash, ''), source, owner_user_id, class_label,
	coalesce(academic_year, ''), stage, coalesce(notes, ''), coalesce(family_id::text, ''),
	coalesce(lost_reason, ''), revision, coalesce(operation_id, ''),
	coalesce(operation_hash, ''), created_by, created_at, updated_at,
	follow_up_at, coalesce(follow_up_note, ''), stage_entered_at, coalesce(return_token, '')`

func scanEnquiry(row rowScanner) (Enquiry, error) {
	var e Enquiry
	var followUp sql.NullTime
	err := row.Scan(
		&e.ID, &e.Reference, &e.TenantID, &e.BranchID,
		&e.ChildName, &e.ChildNameUrdu, &e.PreviousSchool, &e.GuardianName, &e.GuardianPhone,
		&e.GuardianCNICHash, &e.Source, &e.OwnerUserID, &e.ClassLabel,
		&e.AcademicYear, &e.Stage, &e.Notes, &e.FamilyID,
		&e.LostReason, &e.Revision, &e.OperationID,
		&e.OperationHash, &e.CreatedBy, &e.CreatedAt, &e.UpdatedAt,
		&followUp, &e.FollowUpNote, &e.StageEnteredAt, &e.ReturnToken,
	)
	if followUp.Valid {
		t := followUp.Time
		e.FollowUpAt = &t
	}
	return e, err
}

// CaptureEnquiry writes a root family and its first enquiry in one transaction.
// A transaction-scoped advisory lock on tenant, branch and phone serialises
// concurrent captures so the duplicate-phone re-check cannot race. Any enquiry
// insert failure rolls the family insert back with the same transaction.
func (s *PostgresStore) CaptureEnquiry(ctx context.Context, tenantID, branchID string, e Enquiry, newFamily *Family) (Enquiry, bool, error) {
	if err := s.ready(); err != nil {
		return Enquiry{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Enquiry{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Enquiry{}, false, err
	}
	// Lock order is operation first, then phone, so two concurrent retries of
	// the same operation replay instead of racing the unique index or phone check.
	if e.OperationID != "" {
		if err := advisoryLock(ctx, tx, operationLockKey(tenantID, branchID, e.OperationID)); err != nil {
			return Enquiry{}, false, err
		}
	}
	if newFamily != nil {
		if e.FamilyID != newFamily.ID {
			return Enquiry{}, false, fmt.Errorf("%w: family id mismatch", ErrInvalid)
		}
		if err := advisoryLock(ctx, tx, phoneLockKey(tenantID, branchID, e.GuardianPhone)); err != nil {
			return Enquiry{}, false, err
		}
	}
	if e.OperationID != "" {
		existing, err := scanEnquiry(tx.QueryRowContext(ctx, `
			SELECT `+enquiryColumns+` FROM school.admission_enquiries
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
			tenantID, branchID, e.OperationID))
		if err == nil {
			if existing.OperationHash != e.OperationHash {
				return Enquiry{}, false, ErrOperationConflict
			}
			return existing, true, nil
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return Enquiry{}, false, err
		}
	}
	if newFamily != nil {
		existing, err := duplicatePhoneEnquiriesTx(ctx, tx, tenantID, branchID, e.GuardianPhone, "")
		if err != nil {
			return Enquiry{}, false, err
		}
		if len(existing) > 0 {
			return Enquiry{}, false, &DuplicatePhoneError{Phone: e.GuardianPhone, Existing: existing}
		}
		_, err = tx.ExecContext(ctx, `
			INSERT INTO school.admission_families
			  (id, tenant_id, branch_id, name, phone_e164, cnic_hash, address,
			   guardians, created_by, created_at)
			VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8::jsonb, $9, $10)`,
			newFamily.ID, tenantID, branchID, newFamily.Name, newFamily.PhoneE164, nullable(newFamily.CNICHash),
			nullable(newFamily.Address), jsonBytes(newFamily.Guardians), newFamily.CreatedBy, newFamily.CreatedAt)
		if err != nil {
			if sqlStateOf(err) == "23505" {
				return Enquiry{}, false, fmt.Errorf("%w: family already exists", ErrConflict)
			}
			return Enquiry{}, false, err
		}
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.admission_enquiries
		  (id, reference, tenant_id, branch_id, child_name, child_name_urdu, previous_school,
		   guardian_name, guardian_phone_e164, guardian_cnic_hash, source,
		   owner_user_id, class_label, academic_year, stage, notes, family_id,
		   lost_reason, revision, operation_id, operation_hash, created_by,
		   created_at, updated_at, stage_entered_at, return_token)
		VALUES ($1::uuid, $2, $3::uuid, $4::uuid, $5, $6, $7, $8, $9, $10, $11,
		        $12, $13, $14, $15, $16, NULLIF($17, '')::uuid, $18, $19, $20,
		        $21, $22, $23, $24, $25, $26)`,
		e.ID, e.Reference, tenantID, branchID, e.ChildName, nullable(e.ChildNameUrdu), nullable(e.PreviousSchool),
		e.GuardianName, e.GuardianPhone, nullable(e.GuardianCNICHash), e.Source,
		e.OwnerUserID, e.ClassLabel, nullable(e.AcademicYear), e.Stage, nullable(e.Notes), e.FamilyID,
		nullable(e.LostReason), e.Revision, nullable(e.OperationID), nullable(e.OperationHash), e.CreatedBy,
		e.CreatedAt, e.UpdatedAt, e.StageEnteredAt, nullable(e.ReturnToken))
	if err != nil {
		if sqlStateOf(err) == "23505" {
			return Enquiry{}, false, fmt.Errorf("%w: reference or operation already exists", ErrConflict)
		}
		return Enquiry{}, false, err
	}
	if err := tx.Commit(); err != nil {
		return Enquiry{}, false, err
	}
	return e, false, nil
}

func (s *PostgresStore) GetEnquiry(ctx context.Context, tenantID, branchID, enquiryID string) (Enquiry, error) {
	if err := s.ready(); err != nil {
		return Enquiry{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Enquiry{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Enquiry{}, err
	}
	e, err := scanEnquiry(tx.QueryRowContext(ctx, `
		SELECT `+enquiryColumns+` FROM school.admission_enquiries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenantID, branchID, enquiryID))
	if errors.Is(err, sql.ErrNoRows) || sqlStateOf(err) == "22P02" {
		return Enquiry{}, fmt.Errorf("%w: %s", ErrNotFound, enquiryID)
	}
	return e, err
}

func (s *PostgresStore) FindEnquiryByOperation(ctx context.Context, tenantID, branchID, operationID string) (Enquiry, bool, error) {
	if err := s.ready(); err != nil {
		return Enquiry{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Enquiry{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Enquiry{}, false, err
	}
	e, err := scanEnquiry(tx.QueryRowContext(ctx, `
		SELECT `+enquiryColumns+` FROM school.admission_enquiries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
		tenantID, branchID, operationID))
	if errors.Is(err, sql.ErrNoRows) {
		return Enquiry{}, false, nil
	}
	if err != nil {
		return Enquiry{}, false, err
	}
	return e, true, nil
}

func (s *PostgresStore) DuplicatePhoneEnquiries(ctx context.Context, tenantID, branchID, phone, exceptID string) ([]Enquiry, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	return duplicatePhoneEnquiriesTx(ctx, tx, tenantID, branchID, phone, exceptID)
}

func duplicatePhoneEnquiriesTx(ctx context.Context, tx *sql.Tx, tenantID, branchID, phone, exceptID string) ([]Enquiry, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT `+enquiryColumns+` FROM school.admission_enquiries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND guardian_phone_e164 = $3 AND stage <> 'lost'
		  AND ($4::text = '' OR id::text <> $4)
		ORDER BY reference`, tenantID, branchID, phone, exceptID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Enquiry, 0)
	for rows.Next() {
		e, err := scanEnquiry(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

func (s *PostgresStore) ListEnquiries(ctx context.Context, tenantID, branchID, query string) ([]Enquiry, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	needle := "%" + strings.ToLower(strings.TrimSpace(query)) + "%"
	rows, err := tx.QueryContext(ctx, `
		SELECT `+enquiryColumns+` FROM school.admission_enquiries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND ($3 = '%%'
		       OR lower(child_name) LIKE $3
		       OR lower(coalesce(child_name_urdu, '')) LIKE $3
		       OR lower(guardian_name) LIKE $3
		       OR lower(guardian_phone_e164) LIKE $3
		       OR lower(reference) LIKE $3
		       OR lower(class_label) LIKE $3)
		ORDER BY created_at DESC, reference
		LIMIT 200`, tenantID, branchID, needle)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Enquiry, 0)
	for rows.Next() {
		e, err := scanEnquiry(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

func (s *PostgresStore) UpdateEnquiryStage(ctx context.Context, tenantID, branchID string, e Enquiry, expectedRevision int64, ev StageEvent) (Enquiry, error) {
	if err := s.ready(); err != nil {
		return Enquiry{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Enquiry{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Enquiry{}, err
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE school.admission_enquiries
		SET stage = $1, lost_reason = $2, revision = $3, updated_at = $4, stage_entered_at = $9
		WHERE tenant_id = $5::uuid AND branch_id = $6::uuid AND id = $7::uuid
		  AND revision = $8`, e.Stage, nullable(e.LostReason), e.Revision, e.UpdatedAt,
		tenantID, branchID, e.ID, expectedRevision, e.StageEnteredAt)
	if err != nil {
		return Enquiry{}, err
	}
	affected, _ := res.RowsAffected()
	if affected == 0 {
		var exists bool
		if err := tx.QueryRowContext(ctx, `
			SELECT EXISTS (SELECT 1 FROM school.admission_enquiries
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid)`,
			tenantID, branchID, e.ID).Scan(&exists); err != nil {
			return Enquiry{}, err
		}
		if !exists {
			return Enquiry{}, fmt.Errorf("%w: %s", ErrNotFound, e.ID)
		}
		return Enquiry{}, ErrConflict
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.admission_stage_events
		  (id, tenant_id, branch_id, enquiry_id, from_stage, to_stage, reason, actor_user_id, occurred_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9)`,
		ev.ID, tenantID, branchID, ev.EnquiryID, ev.FromStage, ev.ToStage,
		ev.Reason, ev.ActorUserID, ev.OccurredAt)
	if err != nil {
		return Enquiry{}, err
	}
	if err := tx.Commit(); err != nil {
		return Enquiry{}, err
	}
	return e, nil
}

func (s *PostgresStore) ListStageEvents(ctx context.Context, tenantID, branchID, enquiryID string) ([]StageEvent, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, enquiry_id::text, from_stage, to_stage, reason,
		       actor_user_id::text, occurred_at
		FROM school.admission_stage_events
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND enquiry_id = $3::uuid
		ORDER BY occurred_at DESC, id DESC`, tenantID, branchID, enquiryID)
	if sqlStateOf(err) == "22P02" {
		return nil, fmt.Errorf("%w: %s", ErrNotFound, enquiryID)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]StageEvent, 0)
	for rows.Next() {
		var ev StageEvent
		if err := rows.Scan(&ev.ID, &ev.EnquiryID, &ev.FromStage, &ev.ToStage,
			&ev.Reason, &ev.ActorUserID, &ev.OccurredAt); err != nil {
			return nil, err
		}
		out = append(out, ev)
	}
	return out, rows.Err()
}

func scanScore(row rowScanner) (ScoreEntry, error) {
	var s ScoreEntry
	err := row.Scan(&s.ID, &s.EnquiryID, &s.Kind, &s.ScoreX100, &s.DeviceID,
		&s.EnteredBy, &s.OperationID, &s.EnteredAt)
	return s, err
}

const scoreColumns = `id::text, enquiry_id::text, kind, score_x100,
	coalesce(device_id, ''), entered_by::text, coalesce(operation_id, ''), entered_at`

func (s *PostgresStore) AddScore(ctx context.Context, tenantID, branchID string, entry ScoreEntry) (ScoreEntry, bool, error) {
	if err := s.ready(); err != nil {
		return ScoreEntry{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ScoreEntry{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return ScoreEntry{}, false, err
	}
	if entry.OperationID != "" {
		if err := advisoryLock(ctx, tx, "admissions-score-op|"+strings.TrimSpace(tenantID)+"|"+strings.TrimSpace(branchID)+"|"+entry.OperationID); err != nil {
			return ScoreEntry{}, false, err
		}
		existing, err := scanScore(tx.QueryRowContext(ctx, `
			SELECT `+scoreColumns+` FROM school.admission_scores
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
			tenantID, branchID, entry.OperationID))
		if err == nil {
			if existing.EnquiryID != entry.EnquiryID || existing.Kind != entry.Kind || existing.ScoreX100 != entry.ScoreX100 {
				return ScoreEntry{}, false, ErrOperationConflict
			}
			return existing, true, nil
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return ScoreEntry{}, false, err
		}
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.admission_scores
		  (id, tenant_id, branch_id, enquiry_id, kind, score_x100, device_id,
		   entered_by, operation_id, entered_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9, $10)`,
		entry.ID, tenantID, branchID, entry.EnquiryID, entry.Kind, entry.ScoreX100,
		nullable(entry.DeviceID), entry.EnteredBy, nullable(entry.OperationID), entry.EnteredAt)
	if err != nil {
		if sqlStateOf(err) == "23505" {
			return ScoreEntry{}, false, fmt.Errorf("%w: operation already exists", ErrConflict)
		}
		if sqlStateOf(err) == "22P02" {
			return ScoreEntry{}, false, fmt.Errorf("%w: %s", ErrNotFound, entry.EnquiryID)
		}
		return ScoreEntry{}, false, err
	}
	if err := tx.Commit(); err != nil {
		return ScoreEntry{}, false, err
	}
	return entry, false, nil
}

func (s *PostgresStore) FindScoreByOperation(ctx context.Context, tenantID, branchID, operationID string) (ScoreEntry, bool, error) {
	if err := s.ready(); err != nil {
		return ScoreEntry{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return ScoreEntry{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return ScoreEntry{}, false, err
	}
	entry, err := scanScore(tx.QueryRowContext(ctx, `
		SELECT `+scoreColumns+` FROM school.admission_scores
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND operation_id = $3`,
		tenantID, branchID, operationID))
	if errors.Is(err, sql.ErrNoRows) {
		return ScoreEntry{}, false, nil
	}
	if err != nil {
		return ScoreEntry{}, false, err
	}
	return entry, true, nil
}

func (s *PostgresStore) ListScores(ctx context.Context, tenantID, branchID, enquiryID string) ([]ScoreEntry, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT `+scoreColumns+` FROM school.admission_scores
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND enquiry_id = $3::uuid
		ORDER BY entered_at DESC, id DESC`, tenantID, branchID, enquiryID)
	if sqlStateOf(err) == "22P02" {
		return nil, fmt.Errorf("%w: %s", ErrNotFound, enquiryID)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]ScoreEntry, 0)
	for rows.Next() {
		entry, err := scanScore(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, entry)
	}
	return out, rows.Err()
}

func (s *PostgresStore) CreateFamily(ctx context.Context, tenantID, branchID string, f Family) (Family, error) {
	if err := s.ready(); err != nil {
		return Family{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Family{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Family{}, err
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.admission_families
		  (id, tenant_id, branch_id, name, phone_e164, cnic_hash, address,
		   guardians, created_by, created_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8::jsonb, $9, $10)`,
		f.ID, tenantID, branchID, f.Name, f.PhoneE164, nullable(f.CNICHash),
		nullable(f.Address), jsonBytes(f.Guardians), f.CreatedBy, f.CreatedAt)
	if err != nil {
		if sqlStateOf(err) == "23505" {
			return Family{}, fmt.Errorf("%w: family already exists", ErrConflict)
		}
		return Family{}, err
	}
	if err := tx.Commit(); err != nil {
		return Family{}, err
	}
	return f, nil
}

const familyColumns = `id::text, tenant_id::text, branch_id::text, name,
	phone_e164, coalesce(cnic_hash, ''), coalesce(address, ''), guardians,
	created_by, created_at`

func scanFamily(row rowScanner) (Family, error) {
	var f Family
	var guardians []byte
	err := row.Scan(&f.ID, &f.TenantID, &f.BranchID, &f.Name, &f.PhoneE164,
		&f.CNICHash, &f.Address, &guardians, &f.CreatedBy, &f.CreatedAt)
	if err != nil {
		return Family{}, err
	}
	f.Guardians = []FamilyGuardian{}
	if len(guardians) > 0 {
		if err := json.Unmarshal(guardians, &f.Guardians); err != nil {
			return Family{}, fmt.Errorf("%w: invalid family guardians", ErrInvalid)
		}
	}
	if f.Guardians == nil {
		f.Guardians = []FamilyGuardian{}
	}
	return f, nil
}

func (s *PostgresStore) GetFamily(ctx context.Context, tenantID, branchID, familyID string) (Family, error) {
	if err := s.ready(); err != nil {
		return Family{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Family{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Family{}, err
	}
	f, err := scanFamily(tx.QueryRowContext(ctx, `
		SELECT `+familyColumns+` FROM school.admission_families
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenantID, branchID, familyID))
	if errors.Is(err, sql.ErrNoRows) || sqlStateOf(err) == "22P02" {
		return Family{}, fmt.Errorf("%w: %s", ErrNotFound, familyID)
	}
	return f, err
}

func (s *PostgresStore) ListFamilies(ctx context.Context, tenantID, branchID string) ([]Family, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT `+familyColumns+` FROM school.admission_families
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		ORDER BY id`, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Family, 0)
	for rows.Next() {
		f, err := scanFamily(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

func (s *PostgresStore) ListFeePlans(ctx context.Context, tenantID, branchID, classLabel string) ([]FeePlan, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, name, coalesce(class_label, ''), amount_minor, currency, frequency
		FROM school.fee_plans
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND (class_label = $3 OR (class_label IS NULL AND name = $3))
		ORDER BY name, id`, tenantID, branchID, classLabel)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]FeePlan, 0)
	for rows.Next() {
		var p FeePlan
		if err := rows.Scan(&p.ID, &p.Name, &p.ClassLabel, &p.AmountMinor, &p.Currency, &p.Frequency); err != nil {
			return nil, err
		}
		p.TenantID = tenantID
		p.BranchID = branchID
		out = append(out, p)
	}
	return out, rows.Err()
}

func (s *PostgresStore) GetPackConfig(ctx context.Context, tenantID, branchID, classLabel string) (PackConfig, error) {
	if err := s.ready(); err != nil {
		return PackConfig{}, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return PackConfig{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return PackConfig{}, err
	}
	var c PackConfig
	var books, uniforms []byte
	err = tx.QueryRowContext(ctx, `
		SELECT class_label, form_price_minor, currency, books, uniforms,
		       coalesce(updated_by, ''), updated_at
		FROM school.admission_pack_configs
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND class_label = $3`,
		tenantID, branchID, classLabel).Scan(
		&c.ClassLabel, &c.FormPriceMinor, &c.Currency, &books, &uniforms,
		&c.UpdatedBy, &c.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return PackConfig{}, fmt.Errorf("%w: %s", ErrNotFound, classLabel)
	}
	if err != nil {
		return PackConfig{}, err
	}
	c.Books = []PackItem{}
	c.Uniforms = []PackItem{}
	if err := json.Unmarshal(books, &c.Books); err != nil {
		return PackConfig{}, fmt.Errorf("%w: invalid book list", ErrInvalid)
	}
	if err := json.Unmarshal(uniforms, &c.Uniforms); err != nil {
		return PackConfig{}, fmt.Errorf("%w: invalid uniform list", ErrInvalid)
	}
	return c, nil
}

func (s *PostgresStore) SavePackConfig(ctx context.Context, tenantID, branchID string, c PackConfig) (PackConfig, error) {
	if err := s.ready(); err != nil {
		return PackConfig{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return PackConfig{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return PackConfig{}, err
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.admission_pack_configs
		  (tenant_id, branch_id, class_label, form_price_minor, currency,
		   books, uniforms, updated_by, updated_at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6::jsonb, $7::jsonb, $8, $9)
		ON CONFLICT (tenant_id, branch_id, class_label) DO UPDATE SET
		  form_price_minor = EXCLUDED.form_price_minor,
		  currency = EXCLUDED.currency,
		  books = EXCLUDED.books,
		  uniforms = EXCLUDED.uniforms,
		  updated_by = EXCLUDED.updated_by,
		  updated_at = EXCLUDED.updated_at`,
		tenantID, branchID, c.ClassLabel, c.FormPriceMinor, c.Currency,
		jsonBytes(c.Books), jsonBytes(c.Uniforms), nullable(c.UpdatedBy), c.UpdatedAt)
	if err != nil {
		return PackConfig{}, err
	}
	if err := tx.Commit(); err != nil {
		return PackConfig{}, err
	}
	return c, nil
}

func (s *PostgresStore) UpdateFollowUp(ctx context.Context, tenantID, branchID string, e Enquiry, expectedRevision int64) (Enquiry, error) {
	if err := s.ready(); err != nil {
		return Enquiry{}, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Enquiry{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Enquiry{}, err
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE school.admission_enquiries
		SET follow_up_at = $1, follow_up_note = $2, revision = $3, updated_at = $4
		WHERE tenant_id = $5::uuid AND branch_id = $6::uuid AND id = $7::uuid
		  AND revision = $8`, e.FollowUpAt, nullable(e.FollowUpNote), e.Revision, e.UpdatedAt,
		tenantID, branchID, e.ID, expectedRevision)
	if err != nil {
		return Enquiry{}, err
	}
	affected, _ := res.RowsAffected()
	if affected == 0 {
		var exists bool
		if err := tx.QueryRowContext(ctx, `
			SELECT EXISTS (SELECT 1 FROM school.admission_enquiries
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid)`,
			tenantID, branchID, e.ID).Scan(&exists); err != nil {
			return Enquiry{}, err
		}
		if !exists {
			return Enquiry{}, fmt.Errorf("%w: %s", ErrNotFound, e.ID)
		}
		return Enquiry{}, ErrConflict
	}
	if err := tx.Commit(); err != nil {
		return Enquiry{}, err
	}
	return e, nil
}

func (s *PostgresStore) FindEnquiryByReturnToken(ctx context.Context, tenantID, branchID, token string) (Enquiry, bool, error) {
	if err := s.ready(); err != nil {
		return Enquiry{}, false, err
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return Enquiry{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return Enquiry{}, false, err
	}
	e, err := scanEnquiry(tx.QueryRowContext(ctx, `
		SELECT `+enquiryColumns+` FROM school.admission_enquiries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND return_token = $3`,
		tenantID, branchID, token))
	if errors.Is(err, sql.ErrNoRows) {
		return Enquiry{}, false, nil
	}
	if err != nil {
		return Enquiry{}, false, err
	}
	return e, true, nil
}
