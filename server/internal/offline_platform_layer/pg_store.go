package offlineplatform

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

// PostgresStore persists OCR confirmations and self-test reports under the
// cc_api_runtime role with tenant and branch RLS. State changes append a
// tenant audit event in the same transaction.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgres(databaseURL string) (*PostgresStore, error) {
	if strings.TrimSpace(databaseURL) == "" {
		return nil, fmt.Errorf("%w: database URL is empty", ErrStore)
	}
	db, err := sql.Open("pgx", databaseURL)
	if err != nil {
		return nil, fmt.Errorf("offline platform: open postgres: %w", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("offline platform: ping postgres: %w", err)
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

func (s *PostgresStore) withTx(ctx context.Context, tenantID, branchID string, readOnly bool, fn func(*sql.Tx) error) error {
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: readOnly})
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenantID, branchID); err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		return err
	}
	if readOnly {
		return nil
	}
	return tx.Commit()
}

func (s *PostgresStore) BranchBelongs(ctx context.Context, tenantID, branchID string) (bool, error) {
	if err := s.ready(); err != nil {
		return false, err
	}
	var exists bool
	err := s.withTx(ctx, tenantID, branchID, true, func(tx *sql.Tx) error {
		return tx.QueryRowContext(ctx, `
			SELECT EXISTS (
				SELECT 1 FROM school.branches
				WHERE tenant_id = $1::uuid AND id = $2::uuid
			)`, tenantID, branchID).Scan(&exists)
	})
	return exists, err
}

func (s *PostgresStore) Entitlement(ctx context.Context, tenantID, branchID string) (Entitlement, error) {
	if err := s.ready(); err != nil {
		return Entitlement{}, err
	}
	ent := Entitlement{}
	err := s.withTx(ctx, tenantID, branchID, true, func(tx *sql.Tx) error {
		var raw []byte
		if err := tx.QueryRowContext(ctx, `SELECT school.tenant_offline_entitlement()`).Scan(&raw); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return nil
			}
			return err
		}
		if len(raw) == 0 || strings.TrimSpace(string(raw)) == "null" {
			return nil
		}
		var payload struct {
			PlanCode    string          `json:"planCode"`
			Features    map[string]bool `json:"features"`
			Permissions []string        `json:"permissions"`
		}
		if err := json.Unmarshal(raw, &payload); err != nil {
			return fmt.Errorf("offline platform: entitlement payload: %w", err)
		}
		ent = Entitlement{
			Present:         true,
			PlanCode:        strings.TrimSpace(payload.PlanCode),
			PlanPermissions: payload.Permissions,
			Features:        payload.Features,
		}
		return nil
	})
	return ent, err
}

func (s *PostgresStore) AppendOCRConfirmation(ctx context.Context, tenantID, actorID string, record OCRConfirmation) (OCRConfirmation, bool, error) {
	if err := s.ready(); err != nil {
		return OCRConfirmation{}, false, err
	}
	rawFields, err := json.Marshal(record.Fields)
	if err != nil {
		return OCRConfirmation{}, false, ErrInvalid
	}
	var saved OCRConfirmation
	replayed := false
	err = s.withTx(ctx, tenantID, record.BranchID, false, func(tx *sql.Tx) error {
		var id string
		var createdAt time.Time
		insertErr := tx.QueryRowContext(ctx, `
			INSERT INTO school.offline_ocr_confirmations
			  (tenant_id, branch_id, operation_id, document_kind, fields, payload_hash, actor_user_id)
			VALUES ($1::uuid, $2::uuid, $3, $4, $5::jsonb, $6, $7::uuid)
			ON CONFLICT (tenant_id, operation_id) DO NOTHING
			RETURNING id::text, created_at`,
			tenantID, record.BranchID, record.OperationID, record.DocumentKind,
			string(rawFields), record.Hash, actorID).Scan(&id, &createdAt)
		if errors.Is(insertErr, sql.ErrNoRows) {
			existing, found, findErr := readOCRByOperation(ctx, tx, tenantID, record.OperationID)
			if findErr != nil {
				return findErr
			}
			if !found {
				return ErrOperationConflict
			}
			if existing.Hash != record.Hash {
				return ErrOperationConflict
			}
			saved, replayed = existing, true
			return nil
		}
		if insertErr != nil {
			return mapSQLError(insertErr)
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.tenant_audit_events
			  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
			VALUES ($1::uuid, $2::uuid, $3::uuid, 'offline.ocr.confirmed', 'ocr_confirmation', $4, $5, $6)`,
			tenantID, record.BranchID, actorID, id, "document="+record.DocumentKind, record.OperationID); err != nil {
			return mapSQLError(err)
		}
		saved = record
		saved.ID = id
		saved.ActorID = actorID
		saved.CreatedAt = createdAt.UTC().Format(time.RFC3339)
		return nil
	})
	return saved, !replayed && err == nil, err
}

func readOCRByOperation(ctx context.Context, tx *sql.Tx, tenantID, operationID string) (OCRConfirmation, bool, error) {
	var record OCRConfirmation
	var rawFields []byte
	var createdAt time.Time
	err := tx.QueryRowContext(ctx, `
		SELECT id::text, operation_id, branch_id::text, document_kind, fields, payload_hash, actor_user_id::text, created_at
		FROM school.offline_ocr_confirmations
		WHERE tenant_id = $1::uuid AND operation_id = $2`,
		tenantID, operationID).Scan(
		&record.ID, &record.OperationID, &record.BranchID, &record.DocumentKind,
		&rawFields, &record.Hash, &record.ActorID, &createdAt)
	if errors.Is(err, sql.ErrNoRows) {
		return OCRConfirmation{}, false, nil
	}
	if err != nil {
		return OCRConfirmation{}, false, mapSQLError(err)
	}
	if err := json.Unmarshal(rawFields, &record.Fields); err != nil {
		return OCRConfirmation{}, false, fmt.Errorf("offline platform: OCR fields: %w", err)
	}
	record.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	return record, true, nil
}

func (s *PostgresStore) ListOCRConfirmations(ctx context.Context, tenantID, branchID string) ([]OCRConfirmation, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	out := make([]OCRConfirmation, 0)
	err := s.withTx(ctx, tenantID, branchID, true, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `
			SELECT id::text, operation_id, branch_id::text, document_kind, fields, payload_hash, actor_user_id::text, created_at
			FROM school.offline_ocr_confirmations
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
			ORDER BY created_at, id`, tenantID, branchID)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var record OCRConfirmation
			var rawFields []byte
			var createdAt time.Time
			if err := rows.Scan(&record.ID, &record.OperationID, &record.BranchID, &record.DocumentKind,
				&rawFields, &record.Hash, &record.ActorID, &createdAt); err != nil {
				return err
			}
			if err := json.Unmarshal(rawFields, &record.Fields); err != nil {
				return fmt.Errorf("offline platform: OCR fields: %w", err)
			}
			record.CreatedAt = createdAt.UTC().Format(time.RFC3339)
			out = append(out, record)
		}
		return rows.Err()
	})
	return out, err
}

func (s *PostgresStore) AppendSelfTest(ctx context.Context, tenantID, actorID string, record SelfTestReport) (SelfTestReport, bool, error) {
	if err := s.ready(); err != nil {
		return SelfTestReport{}, false, err
	}
	rawChecks, err := json.Marshal(record.Checks)
	if err != nil {
		return SelfTestReport{}, false, ErrInvalid
	}
	var saved SelfTestReport
	replayed := false
	err = s.withTx(ctx, tenantID, record.BranchID, false, func(tx *sql.Tx) error {
		var id string
		var createdAt time.Time
		insertErr := tx.QueryRowContext(ctx, `
			INSERT INTO school.offline_self_test_reports
			  (tenant_id, branch_id, operation_id, device_id, checks, healthy, payload_hash, actor_user_id)
			VALUES ($1::uuid, $2::uuid, $3, $4, $5::jsonb, $6, $7, $8::uuid)
			ON CONFLICT (tenant_id, operation_id) DO NOTHING
			RETURNING id::text, created_at`,
			tenantID, record.BranchID, record.OperationID, record.DeviceID,
			string(rawChecks), record.Healthy, record.Hash, actorID).Scan(&id, &createdAt)
		if errors.Is(insertErr, sql.ErrNoRows) {
			existing, found, findErr := readSelfTestByOperation(ctx, tx, tenantID, record.OperationID)
			if findErr != nil {
				return findErr
			}
			if !found {
				return ErrOperationConflict
			}
			if existing.Hash != record.Hash {
				return ErrOperationConflict
			}
			saved, replayed = existing, true
			return nil
		}
		if insertErr != nil {
			return mapSQLError(insertErr)
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO school.tenant_audit_events
			  (tenant_id, branch_id, actor_user_id, action, target_type, target_id, reason, request_id)
			VALUES ($1::uuid, $2::uuid, $3::uuid, 'offline.self_test.recorded', 'self_test_report', $4, $5, $6)`,
			tenantID, record.BranchID, actorID, id,
			fmt.Sprintf("healthy=%t probes=%d", record.Healthy, len(record.Checks)), record.OperationID); err != nil {
			return mapSQLError(err)
		}
		saved = record
		saved.ID = id
		saved.ActorID = actorID
		saved.CreatedAt = createdAt.UTC().Format(time.RFC3339)
		return nil
	})
	return saved, !replayed && err == nil, err
}

func readSelfTestByOperation(ctx context.Context, tx *sql.Tx, tenantID, operationID string) (SelfTestReport, bool, error) {
	var record SelfTestReport
	var rawChecks []byte
	var createdAt time.Time
	err := tx.QueryRowContext(ctx, `
		SELECT id::text, operation_id, branch_id::text, device_id, checks, healthy,
		       payload_hash, actor_user_id::text, created_at
		FROM school.offline_self_test_reports
		WHERE tenant_id = $1::uuid AND operation_id = $2`,
		tenantID, operationID).Scan(
		&record.ID, &record.OperationID, &record.BranchID, &record.DeviceID,
		&rawChecks, &record.Healthy, &record.Hash, &record.ActorID, &createdAt)
	if errors.Is(err, sql.ErrNoRows) {
		return SelfTestReport{}, false, nil
	}
	if err != nil {
		return SelfTestReport{}, false, mapSQLError(err)
	}
	if err := json.Unmarshal(rawChecks, &record.Checks); err != nil {
		return SelfTestReport{}, false, fmt.Errorf("offline platform: self-test checks: %w", err)
	}
	record.Summary, record.Healthy = selfTestSummary(record.Checks)
	record.CreatedAt = createdAt.UTC().Format(time.RFC3339)
	return record, true, nil
}

func (s *PostgresStore) LatestSelfTest(ctx context.Context, tenantID, branchID string) (*SelfTestReport, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	var report *SelfTestReport
	err := s.withTx(ctx, tenantID, branchID, true, func(tx *sql.Tx) error {
		var record SelfTestReport
		var rawChecks []byte
		var createdAt time.Time
		err := tx.QueryRowContext(ctx, `
			SELECT id::text, operation_id, branch_id::text, device_id, checks, healthy,
			       payload_hash, actor_user_id::text, created_at
			FROM school.offline_self_test_reports
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
			ORDER BY created_at DESC, id DESC
			LIMIT 1`, tenantID, branchID).Scan(
			&record.ID, &record.OperationID, &record.BranchID, &record.DeviceID,
			&rawChecks, &record.Healthy, &record.Hash, &record.ActorID, &createdAt)
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		if err := json.Unmarshal(rawChecks, &record.Checks); err != nil {
			return fmt.Errorf("offline platform: self-test checks: %w", err)
		}
		record.Summary, record.Healthy = selfTestSummary(record.Checks)
		record.CreatedAt = createdAt.UTC().Format(time.RFC3339)
		report = &record
		return nil
	})
	return report, err
}

func mapSQLError(err error) error {
	if err == nil {
		return nil
	}
	var pgErr interface{ SQLState() string }
	if errors.As(err, &pgErr) {
		switch pgErr.SQLState() {
		case "23505":
			return ErrOperationConflict
		case "22P02", "23503":
			return ErrScope
		}
	}
	return err
}
