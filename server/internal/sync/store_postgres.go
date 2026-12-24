package syncapi

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"

	"campuscore/server/internal/syncproc"
)

// Effects applies the business effect of an accepted operation. It runs in the
// same transaction as the inbox row, so the receipt and the money are written
// together or not at all.
type Effects interface {
	Apply(ctx context.Context, tx *sql.Tx, tenantID string, r Record) error
}

// PostgresStore persists the inbox in school.sync_inbox. A row is written once and
// never changed: replay answers come from it, and the sequence, revision and commit
// counters are derived from accepted rows instead of a second mutable table.
//
// Effects is optional. Nil keeps the inbox-only behaviour, which is what a server
// without a fee ledger needs.
type PostgresStore struct {
	db      *sql.DB
	Effects Effects
}

func NewPostgresStore(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("sync: empty connection string")
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(8)
	db.SetMaxIdleConns(4)
	db.SetConnMaxLifetime(5 * time.Minute)

	pingCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("sync: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

// withTenant runs fn in a transaction that carries the tenant context, so the
// row-level security policies apply even when the connection role is not the owner.
func (s *PostgresStore) withTenant(ctx context.Context, tenantID string, fn func(*sql.Tx) error) error {
	if s == nil || s.db == nil {
		return ErrNoStore
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, "SELECT set_config('app.tenant_id', $1, true)", tenantID); err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *PostgresStore) Recall(ctx context.Context, tenantID string, ids []string) (map[string]Record, error) {
	out := make(map[string]Record, len(ids))
	if len(ids) == 0 {
		return out, nil
	}
	placeholders := make([]string, len(ids))
	args := make([]any, 0, len(ids)+1)
	args = append(args, tenantID)
	for i, id := range ids {
		placeholders[i] = fmt.Sprintf("$%d::uuid", i+2)
		args = append(args, id)
	}
	query := `		SELECT operation_id::text, branch_id::text, device_id::text, device_sequence, actor_id,
		entity_type, entity_id, operation_type, payload_sha256, disposition,
		coalesce(error_code, ''), revision, commit_index, payload_json
		FROM school.sync_inbox
		WHERE tenant_id = $1::uuid AND operation_id IN (` + strings.Join(placeholders, ",") + `)`

	err := s.withTenant(ctx, tenantID, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var (
				r       Record
				id      string
				hash    []byte
				payload []byte
			)
			if err := rows.Scan(&id, &r.BranchID, &r.DeviceID, &r.DeviceSequence, &r.ActorID,
				&r.EntityType, &r.EntityID, &r.OperationType, &hash,
				&r.Disposition, &r.ErrorCode, &r.Revision, &r.CommitIndex, &payload); err != nil {
				return err
			}
			r.PayloadJSON = payload
			if len(hash) != len(r.PayloadSHA256) {
				return fmt.Errorf("sync: stored payload hash for %s is %d bytes", id, len(hash))
			}
			copy(r.PayloadSHA256[:], hash)
			r.OperationID = id
			out[id] = r
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) State(ctx context.Context, tenantID string) (syncproc.State, error) {
	state := syncproc.State{
		LastSequence: make(map[string]int64),
		Versions:     make(map[string]int64),
	}
	err := s.withTenant(ctx, tenantID, func(tx *sql.Tx) error {
		seqRows, err := tx.QueryContext(ctx, `
			SELECT device_id::text, max(device_sequence)
			FROM school.sync_inbox
			WHERE tenant_id = $1::uuid AND disposition = 'ACCEPTED' AND device_sequence > 0
			GROUP BY device_id`, tenantID)
		if err != nil {
			return err
		}
		for seqRows.Next() {
			var device string
			var seq int64
			if err := seqRows.Scan(&device, &seq); err != nil {
				seqRows.Close()
				return err
			}
			state.LastSequence[syncproc.Key(tenantID, device)] = seq
		}
		if err := seqRows.Err(); err != nil {
			seqRows.Close()
			return err
		}
		seqRows.Close()

		versionRows, err := tx.QueryContext(ctx, `
			SELECT entity_type, entity_id, max(revision)
			FROM school.sync_inbox
			WHERE tenant_id = $1::uuid AND disposition = 'ACCEPTED'
			GROUP BY entity_type, entity_id`, tenantID)
		if err != nil {
			return err
		}
		for versionRows.Next() {
			var entityType, entityID string
			var revision int64
			if err := versionRows.Scan(&entityType, &entityID, &revision); err != nil {
				versionRows.Close()
				return err
			}
			state.Versions[syncproc.Key(tenantID, entityType, entityID)] = revision
		}
		if err := versionRows.Err(); err != nil {
			versionRows.Close()
			return err
		}
		versionRows.Close()

		return tx.QueryRowContext(ctx, `
			SELECT coalesce(max(commit_index), 0) FROM school.sync_inbox
			WHERE tenant_id = $1::uuid`, tenantID).Scan(&state.CommitIndex)
	})
	if err != nil {
		return syncproc.State{}, err
	}
	return state, nil
}

func (s *PostgresStore) Commit(ctx context.Context, tenantID string, records []Record) error {
	if len(records) == 0 {
		return nil
	}
	return s.withTenant(ctx, tenantID, func(tx *sql.Tx) error {
		// One writer per tenant at a time, so two batches cannot claim the same
		// device sequence or commit index.
		if _, err := tx.ExecContext(ctx, `SELECT pg_advisory_xact_lock(hashtext($1))`, tenantID); err != nil {
			return err
		}
		for _, r := range records {
			result, err := tx.ExecContext(ctx, `
				INSERT INTO school.sync_inbox
					(tenant_id, operation_id, branch_id, device_id, device_sequence, actor_id,
					 entity_type, entity_id, operation_type, payload_json, payload_sha256,
					 disposition, error_code, revision, commit_index)
				VALUES ($1::uuid, $2::uuid, $14::uuid, $3::uuid, $4, $5, $6, $7, $8,
					COALESCE($15::jsonb, '{}'::jsonb), $9, $10, $11, $12, $13)
				ON CONFLICT (tenant_id, operation_id) DO NOTHING`,
				tenantID, r.OperationID, r.DeviceID, r.DeviceSequence, r.ActorID,
				r.EntityType, r.EntityID, r.OperationType, r.PayloadSHA256[:],
				r.Disposition, nullIfEmpty(r.ErrorCode), r.Revision, r.CommitIndex, r.BranchID,
				nullIfEmptyBytes(r.PayloadJSON))
			if err != nil {
				return fmt.Errorf("sync: insert %s: %w", r.OperationID, err)
			}
			// Only a row this call actually inserted may apply its effect, so two
			// concurrent replays cannot post the money twice.
			inserted, _ := result.RowsAffected()
			if inserted == 1 && r.Disposition == DispositionAccepted && s.Effects != nil {
				if err := s.Effects.Apply(ctx, tx, tenantID, r); err != nil {
					return err
				}
			}
		}
		return nil
	})
}

func (s *PostgresStore) DeviceActive(ctx context.Context, tenantID, deviceID string) (bool, error) {
	if s == nil || s.db == nil {
		return false, ErrNoStore
	}
	var active bool
	err := s.db.QueryRowContext(ctx, `
		SELECT EXISTS (
			SELECT 1 FROM platform.devices
			WHERE tenant_id = $1::uuid AND id = $2::uuid AND status = 'active'
		)`, tenantID, deviceID).Scan(&active)
	if err != nil {
		return false, err
	}
	return active, nil
}

func (s *PostgresStore) PullChanges(ctx context.Context, tenantID string, branches []string, after int64, limit int) ([]Change, error) {
	args := []any{tenantID, after, limit}
	branchFilter := ""
	if len(branches) > 0 {
		placeholders := make([]string, len(branches))
		for i, branch := range branches {
			placeholders[i] = fmt.Sprintf("$%d::uuid", len(args)+1)
			args = append(args, branch)
		}
		branchFilter = " AND branch_id IN (" + strings.Join(placeholders, ",") + ")"
	}
	query := `SELECT operation_id::text, branch_id::text, entity_type, entity_id,
		operation_type, payload_json, revision, commit_index
		FROM school.sync_inbox
		WHERE tenant_id = $1::uuid AND disposition = 'ACCEPTED' AND commit_index > $2
		` + branchFilter + `
		ORDER BY commit_index, operation_id
		LIMIT $3`

	changes := make([]Change, 0, limit)
	err := s.withTenant(ctx, tenantID, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var (
				change  Change
				payload []byte
			)
			if err := rows.Scan(&change.OperationID, &change.BranchID, &change.EntityType,
				&change.EntityID, &change.OperationType, &payload, &change.Revision,
				&change.CommitIndex); err != nil {
				return err
			}
			if len(payload) > 0 {
				if err := json.Unmarshal(payload, &change.Payload); err != nil {
					return fmt.Errorf("sync: payload for %s: %w", change.OperationID, err)
				}
			}
			if change.Payload == nil {
				change.Payload = map[string]any{}
			}
			changes = append(changes, change)
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return changes, nil
}

func (s *PostgresStore) MaxCommit(ctx context.Context, tenantID string) (int64, error) {
	var max int64
	err := s.withTenant(ctx, tenantID, func(tx *sql.Tx) error {
		return tx.QueryRowContext(ctx, `
			SELECT coalesce(max(commit_index), 0) FROM school.sync_inbox
			WHERE tenant_id = $1::uuid AND disposition = 'ACCEPTED'`, tenantID).Scan(&max)
	})
	if err != nil {
		return 0, err
	}
	return max, nil
}

func nullIfEmptyBytes(value []byte) any {
	if len(value) == 0 {
		return nil
	}
	return string(value)
}

func nullIfEmpty(value string) any {
	if strings.TrimSpace(value) == "" {
		return nil
	}
	return value
}

// ProjectionStudents reads the active student rows for the fee-counter
// projection. The tenant context is set inside the transaction, so the same
// row-level security policy that protects the inbox also protects this read.
func (s *PostgresStore) ProjectionStudents(ctx context.Context, tenantID, branchID string, after time.Time, afterID string, limit int) ([]ProjectedStudent, error) {
	const query = `SELECT id::text, branch_id::text, legal_name,
		COALESCE(preferred_name, ''), admission_number, updated_at
		FROM school.students
		WHERE tenant_id = $1::uuid AND status = 'active'
		  AND ($2::text = '' OR branch_id = $2::uuid)
		  AND ($3::timestamptz IS NULL
		       OR updated_at > $3::timestamptz
		       OR (updated_at = $3::timestamptz AND id > $4::uuid))
		ORDER BY updated_at, id
		LIMIT $5`

	var since any
	if !after.IsZero() {
		since = after.UTC()
	}
	cursorID := afterID
	if cursorID == "" {
		cursorID = "00000000-0000-0000-0000-000000000000"
	}
	if limit <= 0 || limit > maxProjectionSize+1 {
		limit = defaultProjectionSize
	}

	students := make([]ProjectedStudent, 0, limit)
	err := s.withTenant(ctx, tenantID, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, query, tenantID, branchID, since, cursorID, limit)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var student ProjectedStudent
			var legalName, preferredName string
			if err := rows.Scan(&student.ID, &student.BranchID, &legalName,
				&preferredName, &student.AdmissionNumber, &student.UpdatedAt); err != nil {
				return err
			}
			student.Name = legalName
			if strings.TrimSpace(preferredName) != "" {
				student.Name = preferredName
			}
			students = append(students, student)
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return students, nil
}
