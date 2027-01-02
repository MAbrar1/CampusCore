package desktopworkspace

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

// MemoryStore is the unit-test store. It has the same priority and branch
// filtering rules as PostgresStore.
type MemoryStore struct {
	Entitlements map[string]Entitlement
	Changes      []Change
}

func (m *MemoryStore) Entitlement(_ context.Context, tenantID, _ string) (Entitlement, error) {
	if m == nil {
		return Entitlement{}, nil
	}
	return m.Entitlements[strings.TrimSpace(tenantID)], nil
}

func (m *MemoryStore) FirstSyncPlan(_ context.Context, tenantID, branchID string) (map[string]Bucket, error) {
	plan := make(map[string]Bucket, len(PriorityOrder))
	if m == nil {
		return plan, nil
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	for _, change := range m.Changes {
		if strings.TrimSpace(change.TenantID) != tenant || strings.TrimSpace(change.BranchID) != branch {
			continue
		}
		priority := PriorityForEntityType(change.EntityType)
		bucket := plan[priority]
		bucket.Priority = priority
		bucket.Count++
		bucket.EstimatedBytes += change.PayloadBytes
		plan[priority] = bucket
	}
	return plan, nil
}

func (m *MemoryStore) FirstSyncChanges(_ context.Context, tenantID, branchID, priority string, after int64, limit int) ([]Change, error) {
	if m == nil {
		return []Change{}, nil
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	out := make([]Change, 0)
	for _, change := range m.Changes {
		if strings.TrimSpace(change.TenantID) != tenant || strings.TrimSpace(change.BranchID) != branch {
			continue
		}
		if PriorityForEntityType(change.EntityType) != priority || change.CommitIndex <= after {
			continue
		}
		out = append(out, change)
	}
	sortChanges(out)
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

func sortChanges(rows []Change) {
	for i := 1; i < len(rows); i++ {
		for j := i; j > 0 && changeBefore(rows[j], rows[j-1]); j-- {
			rows[j], rows[j-1] = rows[j-1], rows[j]
		}
	}
}

func changeBefore(a, b Change) bool {
	if a.CommitIndex != b.CommitIndex {
		return a.CommitIndex < b.CommitIndex
	}
	return a.OperationID < b.OperationID
}

// PostgresStore reads accepted changes from school.sync_inbox and the tenant
// entitlement snapshot through the tenant-scoped function added in migration 056.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgres(databaseURL string) (*PostgresStore, error) {
	if strings.TrimSpace(databaseURL) == "" {
		return nil, fmt.Errorf("%w: database URL is empty", ErrStore)
	}
	db, err := sql.Open("pgx", databaseURL)
	if err != nil {
		return nil, fmt.Errorf("desktop workspace: open postgres: %w", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("desktop workspace: ping postgres: %w", err)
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

func setTenantContext(ctx context.Context, tx *sql.Tx, tenantID, branchID string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', 'false', true)`, tenantID, branchID)
	return err
}

func (s *PostgresStore) Entitlement(ctx context.Context, tenantID, branchID string) (Entitlement, error) {
	if err := s.ready(); err != nil {
		return Entitlement{}, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return Entitlement{}, ErrInvalid
	}
	ent := Entitlement{}
	err := s.withReadTx(ctx, tenant, branch, func(tx *sql.Tx) error {
		var raw []byte
		if err := tx.QueryRowContext(ctx, `SELECT school.tenant_desktop_entitlement()`).Scan(&raw); err != nil {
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
			return fmt.Errorf("desktop workspace: entitlement payload: %w", err)
		}
		ent = Entitlement{
			Present:         true,
			PlanCode:        strings.TrimSpace(payload.PlanCode),
			PlanPermissions: payload.Permissions,
			Features:        payload.Features,
		}
		return nil
	})
	if err != nil {
		return Entitlement{}, err
	}
	return ent, nil
}

func (s *PostgresStore) FirstSyncPlan(ctx context.Context, tenantID, branchID string) (map[string]Bucket, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrInvalid
	}
	plan := make(map[string]Bucket, len(PriorityOrder))
	err := s.withReadTx(ctx, tenant, branch, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `
			SELECT `+priorityExpression+` AS priority, count(*), COALESCE(SUM(octet_length(payload_json::text)), 0)::bigint
			FROM school.sync_inbox
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND disposition = 'ACCEPTED'
			GROUP BY 1`, tenant, branch)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var bucket Bucket
			if err := rows.Scan(&bucket.Priority, &bucket.Count, &bucket.EstimatedBytes); err != nil {
				return err
			}
			plan[bucket.Priority] = bucket
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return plan, nil
}

func (s *PostgresStore) FirstSyncChanges(ctx context.Context, tenantID, branchID, priority string, after int64, limit int) ([]Change, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" || !validPriority(priority) || after < 0 || limit < 1 {
		return nil, ErrInvalid
	}
	changes := make([]Change, 0, limit)
	err := s.withReadTx(ctx, tenant, branch, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `
			SELECT operation_id::text, branch_id::text, entity_type, entity_id,
			       operation_type, payload_json, revision, commit_index
			FROM school.sync_inbox
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
			  AND disposition = 'ACCEPTED' AND `+priorityExpression+` = $3
			  AND commit_index > $4
			ORDER BY commit_index, operation_id
			LIMIT $5`, tenant, branch, priority, after, limit)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var change Change
			var payload []byte
			if err := rows.Scan(&change.OperationID, &change.BranchID, &change.EntityType,
				&change.EntityID, &change.OperationType, &payload, &change.Revision,
				&change.CommitIndex); err != nil {
				return err
			}
			if len(payload) > 0 {
				if err := json.Unmarshal(payload, &change.Payload); err != nil {
					return fmt.Errorf("desktop workspace: payload for %s: %w", change.OperationID, err)
				}
			}
			if change.Payload == nil {
				change.Payload = map[string]any{}
			}
			change.PayloadBytes = int64(len(payload))
			changes = append(changes, change)
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return changes, nil
}

func (s *PostgresStore) withReadTx(ctx context.Context, tenantID, branchID string, fn func(*sql.Tx) error) error {
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenantID, branchID); err != nil {
		return err
	}
	return fn(tx)
}

// priorityExpression classifies entity_type in SQL with the same keywords as
// PriorityForEntityType. The input is a static SQL fragment, never user text.
const priorityExpression = `(CASE
	WHEN strpos(lower(entity_type), 'timetable') > 0
	  OR strpos(lower(entity_type), 'attendance') > 0
	  OR strpos(lower(entity_type), 'class') > 0
	  OR strpos(lower(entity_type), 'lesson') > 0
	  OR strpos(lower(entity_type), 'schedule') > 0
	  OR strpos(lower(entity_type), 'today') > 0 THEN 'today'
	WHEN strpos(lower(entity_type), 'fee') > 0
	  OR strpos(lower(entity_type), 'voucher') > 0
	  OR strpos(lower(entity_type), 'payment') > 0
	  OR strpos(lower(entity_type), 'receipt') > 0
	  OR strpos(lower(entity_type), 'ledger') > 0
	  OR strpos(lower(entity_type), 'defaulter') > 0 THEN 'fees'
	WHEN strpos(lower(entity_type), 'student') > 0
	  OR strpos(lower(entity_type), 'guardian') > 0
	  OR strpos(lower(entity_type), 'family') > 0
	  OR strpos(lower(entity_type), 'staff') > 0
	  OR strpos(lower(entity_type), 'teacher') > 0 THEN 'people'
	ELSE 'history'
END)`
