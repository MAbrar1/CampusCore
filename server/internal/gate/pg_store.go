package gate

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists gate scans, pickup decisions and collector approval
// history under tenant and branch row-level security.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the gate store and checks connectivity.
func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrInvalid)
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
		return nil, fmt.Errorf("gate: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

// NewPostgresStore wraps an existing database handle.
func NewPostgresStore(db *sql.DB) (*PostgresStore, error) {
	if db == nil {
		return nil, fmt.Errorf("%w: nil database", ErrInvalid)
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

func setGateBranchContext(ctx context.Context, tx *sql.Tx, tenant, branch string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenant, branch)
	return mapGateSQLError(err)
}

type gateSQLStater interface{ SQLState() string }

func mapGateSQLError(err error) error {
	if err == nil {
		return nil
	}
	var state gateSQLStater
	if !errors.As(err, &state) {
		return err
	}
	switch state.SQLState() {
	case "22P02", "23503", "23514":
		return fmt.Errorf("%w: invalid value", ErrInvalid)
	case "23505":
		return ErrConflict
	}
	return err
}

func validateStoreScope(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return "", "", ErrScope
	}
	return tenant, branch, nil
}

func (s *PostgresStore) SaveScan(ctx context.Context, tenantID string, event ScanEvent) (ScanEvent, bool, error) {
	if err := s.ready(); err != nil {
		return ScanEvent{}, false, err
	}
	tenant, branch, err := validateStoreScope(tenantID, event.BranchID)
	if err != nil {
		return ScanEvent{}, false, err
	}
	operation := strings.TrimSpace(event.OperationID)
	credentialRef := strings.TrimSpace(event.CredentialRef)
	studentID := strings.TrimSpace(event.StudentID)
	if operation == "" || credentialRef == "" || studentID == "" {
		return ScanEvent{}, false, fmt.Errorf("%w: operation, credential ref and student id are required", ErrInvalid)
	}
	event.OperationID = operation
	event.CredentialRef = credentialRef
	event.StudentID = studentID
	if event.Direction == "" {
		event.Direction = DirectionOut
	}
	if event.Method == "" {
		event.Method = MethodQR
	}
	if event.DeviceTime.IsZero() {
		event.DeviceTime = time.Now().UTC()
	}
	if event.ReceivedAt.IsZero() {
		event.ReceivedAt = time.Now().UTC()
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ScanEvent{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setGateBranchContext(ctx, tx, tenant, branch); err != nil {
		return ScanEvent{}, false, err
	}
	var id string
	var received time.Time
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.gate_scans
		  (tenant_id, branch_id, operation_id, credential_ref, student_id, direction, method,
		   gate_device_id, device_time, cache_age_seconds, verified_fresh, freshness, warning, received_at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5::uuid, $6, $7, $8, $9, $10, $11, $12, $13, $14)
		ON CONFLICT (tenant_id, operation_id) DO NOTHING
		RETURNING id::text, received_at`,
		tenant, branch, operation, credentialRef, studentID, event.Direction, event.Method,
		strings.TrimSpace(event.GateDeviceID), event.DeviceTime.UTC(), event.CacheAgeSeconds,
		event.VerifiedFresh, event.Freshness, strings.TrimSpace(event.Warning), event.ReceivedAt.UTC(),
	).Scan(&id, &received)
	if errors.Is(err, sql.ErrNoRows) {
		existing, found, findErr := findGateScan(ctx, tx, tenant, operation)
		if findErr != nil {
			return ScanEvent{}, false, findErr
		}
		if !found || existing.BranchID != branch || existing.CredentialRef != credentialRef ||
			existing.StudentID != studentID || existing.Direction != event.Direction || existing.Method != event.Method {
			return ScanEvent{}, false, ErrConflict
		}
		if err := tx.Commit(); err != nil {
			return ScanEvent{}, false, mapGateSQLError(err)
		}
		return existing, false, nil
	}
	if err != nil {
		return ScanEvent{}, false, mapGateSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return ScanEvent{}, false, mapGateSQLError(err)
	}
	event.ID = id
	event.TenantID = tenant
	event.BranchID = branch
	event.ReceivedAt = received.UTC()
	return event, true, nil
}

func findGateScan(ctx context.Context, tx *sql.Tx, tenant, operation string) (ScanEvent, bool, error) {
	var out ScanEvent
	var studentID, branch string
	var received time.Time
	err := tx.QueryRowContext(ctx, `
		SELECT id::text, branch_id::text, operation_id, credential_ref, student_id::text,
		       direction, method, gate_device_id, device_time, cache_age_seconds,
		       verified_fresh, freshness, warning, received_at
		FROM school.gate_scans
		WHERE tenant_id = $1::uuid AND operation_id = $2`,
		tenant, operation).Scan(
		&out.ID, &branch, &out.OperationID, &out.CredentialRef, &studentID,
		&out.Direction, &out.Method, &out.GateDeviceID, &out.DeviceTime, &out.CacheAgeSeconds,
		&out.VerifiedFresh, &out.Freshness, &out.Warning, &received,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return ScanEvent{}, false, nil
	}
	if err != nil {
		return ScanEvent{}, false, mapGateSQLError(err)
	}
	out.TenantID = tenant
	out.BranchID = branch
	out.StudentID = studentID
	out.ReceivedAt = received.UTC()
	out.DeviceTime = out.DeviceTime.UTC()
	return out, true, nil
}

func (s *PostgresStore) SavePickup(ctx context.Context, tenantID string, pickup Pickup) (Pickup, bool, error) {
	if err := s.ready(); err != nil {
		return Pickup{}, false, err
	}
	tenant, branch, err := validateStoreScope(tenantID, pickup.BranchID)
	if err != nil {
		return Pickup{}, false, err
	}
	operation := strings.TrimSpace(pickup.OperationID)
	scanID := strings.TrimSpace(pickup.ScanID)
	studentID := strings.TrimSpace(pickup.StudentID)
	collectorID := strings.TrimSpace(pickup.CollectorID)
	if operation == "" || scanID == "" || studentID == "" || collectorID == "" {
		return Pickup{}, false, fmt.Errorf("%w: operation, scan, student and collector are required", ErrInvalid)
	}
	pickup.OperationID, pickup.ScanID, pickup.StudentID, pickup.CollectorID = operation, scanID, studentID, collectorID
	if pickup.DeviceTime.IsZero() {
		pickup.DeviceTime = time.Now().UTC()
	}
	if pickup.RecordedAt.IsZero() {
		pickup.RecordedAt = time.Now().UTC()
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Pickup{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setGateBranchContext(ctx, tx, tenant, branch); err != nil {
		return Pickup{}, false, err
	}
	var id string
	var recorded time.Time
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.gate_pickups
		  (tenant_id, branch_id, operation_id, scan_id, student_id, collector_id, collector_name,
		   status, reason, escalated, freshness, warning, device_time, cache_age_seconds, recorded_at)
		VALUES ($1::uuid, $2::uuid, $3, $4::uuid, $5::uuid, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
		ON CONFLICT (tenant_id, operation_id) DO NOTHING
		RETURNING id::text, recorded_at`,
		tenant, branch, operation, scanID, studentID, collectorID, strings.TrimSpace(pickup.CollectorName),
		pickup.Status, strings.TrimSpace(pickup.Reason), pickup.Escalated, pickup.Freshness,
		strings.TrimSpace(pickup.Warning), pickup.DeviceTime.UTC(), pickup.CacheAgeSeconds,
		pickup.RecordedAt.UTC(),
	).Scan(&id, &recorded)
	if errors.Is(err, sql.ErrNoRows) {
		existing, found, findErr := findGatePickup(ctx, tx, tenant, operation)
		if findErr != nil {
			return Pickup{}, false, findErr
		}
		if !found || existing.BranchID != branch || existing.CollectorID != collectorID ||
			existing.StudentID != studentID || existing.ScanID != scanID {
			return Pickup{}, false, ErrConflict
		}
		if err := tx.Commit(); err != nil {
			return Pickup{}, false, mapGateSQLError(err)
		}
		return existing, false, nil
	}
	if err != nil {
		return Pickup{}, false, mapGateSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return Pickup{}, false, mapGateSQLError(err)
	}
	pickup.ID = id
	pickup.TenantID = tenant
	pickup.BranchID = branch
	pickup.RecordedAt = recorded.UTC()
	return pickup, true, nil
}

func findGatePickup(ctx context.Context, tx *sql.Tx, tenant, operation string) (Pickup, bool, error) {
	var out Pickup
	var branch, studentID string
	var recorded time.Time
	err := tx.QueryRowContext(ctx, `
		SELECT id::text, branch_id::text, operation_id, scan_id::text, student_id::text,
		       collector_id, collector_name, status, reason, escalated, freshness, warning,
		       device_time, cache_age_seconds, recorded_at
		FROM school.gate_pickups
		WHERE tenant_id = $1::uuid AND operation_id = $2`,
		tenant, operation).Scan(
		&out.ID, &branch, &out.OperationID, &out.ScanID, &studentID,
		&out.CollectorID, &out.CollectorName, &out.Status, &out.Reason, &out.Escalated,
		&out.Freshness, &out.Warning, &out.DeviceTime, &out.CacheAgeSeconds, &recorded,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return Pickup{}, false, nil
	}
	if err != nil {
		return Pickup{}, false, mapGateSQLError(err)
	}
	out.TenantID = tenant
	out.BranchID = branch
	out.StudentID = studentID
	out.RecordedAt = recorded.UTC()
	out.DeviceTime = out.DeviceTime.UTC()
	return out, true, nil
}

func (s *PostgresStore) SaveCollector(ctx context.Context, tenantID, branchID, studentID string, collector Collector) error {
	if err := s.ready(); err != nil {
		return err
	}
	tenant, branch, err := validateStoreScope(tenantID, branchID)
	if err != nil {
		return err
	}
	student := strings.TrimSpace(studentID)
	collectorID := strings.TrimSpace(collector.ID)
	displayName := strings.TrimSpace(collector.DisplayName)
	if student == "" || collectorID == "" || displayName == "" {
		return fmt.Errorf("%w: student, collector id and name are required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setGateBranchContext(ctx, tx, tenant, branch); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.gate_collector_approvals
		  (tenant_id, branch_id, student_id, collector_id, display_name, relationship, approved, recorded_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, clock_timestamp())`,
		tenant, branch, student, collectorID, displayName,
		strings.TrimSpace(collector.Relationship), collector.Approved,
	); err != nil {
		return mapGateSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return mapGateSQLError(err)
	}
	return nil
}

func (s *PostgresStore) ListCollectors(ctx context.Context, tenantID, branchID, studentID string) ([]Collector, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant, branch, err := validateStoreScope(tenantID, branchID)
	if err != nil {
		return nil, err
	}
	student := strings.TrimSpace(studentID)
	if student == "" {
		return nil, fmt.Errorf("%w: student id is required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setGateBranchContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT collector_id, display_name, relationship, approved
		FROM (
			SELECT DISTINCT ON (collector_id)
			       collector_id, display_name, relationship, approved
			FROM school.gate_collector_approvals
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND student_id = $3::uuid
			ORDER BY collector_id, approval_seq DESC
		) latest
		ORDER BY collector_id`,
		tenant, branch, student)
	if err != nil {
		return nil, mapGateSQLError(err)
	}
	defer rows.Close()
	out := make([]Collector, 0)
	for rows.Next() {
		var collector Collector
		if err := rows.Scan(&collector.ID, &collector.DisplayName, &collector.Relationship, &collector.Approved); err != nil {
			return nil, mapGateSQLError(err)
		}
		out = append(out, collector)
	}
	if err := rows.Err(); err != nil {
		return nil, mapGateSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return nil, mapGateSQLError(err)
	}
	return out, nil
}

var _ Store = (*PostgresStore)(nil)
