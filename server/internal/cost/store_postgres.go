package cost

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

// PostgresStore persists the platform cost center in platform.cost_* tables.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgresStore(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("cost: empty connection string")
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
		return nil, fmt.Errorf("cost: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func (s *PostgresStore) Targets(ctx context.Context) ([]TenantTarget, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT t.id::text, t.tenant_code, COALESCE(b.id::text,''), COALESCE(b.branch_code,''), COALESCE(b.branch_name,'')
		FROM platform.tenants t
		LEFT JOIN platform.tenant_branches b ON b.tenant_id = t.id
		ORDER BY t.tenant_code, b.branch_code`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]TenantTarget, 0)
	index := map[string]int{}
	for rows.Next() {
		var tenantID, code, branchID, branchCode, branchName string
		if err := rows.Scan(&tenantID, &code, &branchID, &branchCode, &branchName); err != nil {
			return nil, err
		}
		pos, ok := index[tenantID]
		if !ok {
			out = append(out, TenantTarget{ID: tenantID, Code: code, Branches: []BranchTarget{}})
			pos = len(out) - 1
			index[tenantID] = pos
		}
		if branchID != "" {
			out[pos].Branches = append(out[pos].Branches, BranchTarget{ID: branchID, Code: branchCode, Name: branchName})
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) ResolveScope(ctx context.Context, tenantID, branchID string) error {
	var ok bool
	if branchID == "" {
		if err := s.db.QueryRowContext(ctx,
			`SELECT EXISTS(SELECT 1 FROM platform.tenants WHERE id = $1::uuid)`, tenantID).Scan(&ok); err != nil {
			return err
		}
	} else {
		if err := s.db.QueryRowContext(ctx, `
			SELECT EXISTS(SELECT 1 FROM platform.tenant_branches WHERE id = $2::uuid AND tenant_id = $1::uuid)`,
			tenantID, branchID).Scan(&ok); err != nil {
			return err
		}
	}
	if !ok {
		return ErrNotFound
	}
	return nil
}

const meterColumns = `id::text, tenant_id::text, COALESCE(branch_id::text,''), month, category, provider,
	metric_key, quantity::float8, unit, unit_rate_minor, currency, native_currency, fx_rate::float8,
	fx_captured_at, amount_minor, classification, allocation_method, invoice_ref, reconciliation_status,
	occurred_at, idempotency_key, created_by, created_at`

func scanMeter(scan func(...any) error) (MeterEvent, error) {
	var ev MeterEvent
	err := scan(&ev.ID, &ev.TenantID, &ev.BranchID, &ev.Month, &ev.Category, &ev.Provider,
		&ev.MetricKey, &ev.Quantity, &ev.Unit, &ev.UnitRateMinor, &ev.Currency, &ev.NativeCurrency,
		&ev.ExchangeRate, &ev.FxCapturedAt, &ev.AmountMinor, &ev.Classification, &ev.AllocationMethod,
		&ev.InvoiceRef, &ev.ReconciliationStatus, &ev.OccurredAt, &ev.IdempotencyKey, &ev.CreatedBy, &ev.CreatedAt)
	return ev, err
}

func (s *PostgresStore) InsertMeterEvent(ctx context.Context, ev MeterEvent) (MeterEvent, bool, error) {
	var id string
	var createdAt time.Time
	err := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.cost_meter_events
		  (tenant_id, branch_id, month, category, provider, metric_key, quantity, unit, unit_rate_minor,
		   currency, native_currency, fx_rate, fx_captured_at, amount_minor, classification,
		   allocation_method, invoice_ref, reconciliation_status, occurred_at, idempotency_key, created_by)
		VALUES ($1::uuid, NULLIF($2,'')::uuid, $3, $4, $5, $6, $7::numeric, $8, $9,
		        $10, $11, $12::numeric, $13, $14, $15, $16, $17, $18, $19, $20, $21)
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
		RETURNING id::text, created_at`,
		ev.TenantID, ev.BranchID, ev.Month, ev.Category, ev.Provider, ev.MetricKey,
		fmt.Sprintf("%.4f", ev.Quantity), ev.Unit, ev.UnitRateMinor, ev.Currency, ev.NativeCurrency,
		fmt.Sprintf("%.6f", ev.ExchangeRate), ev.FxCapturedAt, ev.AmountMinor, ev.Classification,
		ev.AllocationMethod, ev.InvoiceRef, ev.ReconciliationStatus, ev.OccurredAt,
		ev.IdempotencyKey, ev.CreatedBy).Scan(&id, &createdAt)
	if err == nil {
		ev.ID = id
		ev.CreatedAt = createdAt.UTC()
		return ev, false, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return MeterEvent{}, false, err
	}
	existing, err := scanMeter(s.db.QueryRowContext(ctx,
		`SELECT `+meterColumns+` FROM platform.cost_meter_events WHERE tenant_id = $1::uuid AND idempotency_key = $2`,
		ev.TenantID, ev.IdempotencyKey).Scan)
	if err != nil {
		return MeterEvent{}, false, err
	}
	return existing, true, nil
}

func (s *PostgresStore) ListMeterEvents(ctx context.Context, tenantID, month string) ([]MeterEvent, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+meterColumns+` FROM platform.cost_meter_events
		WHERE tenant_id = $1::uuid AND month = $2
		ORDER BY occurred_at, id`, tenantID, month)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]MeterEvent, 0)
	for rows.Next() {
		ev, err := scanMeter(rows.Scan)
		if err != nil {
			return nil, err
		}
		out = append(out, ev)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

const poolColumns = `id::text, tenant_id::text, COALESCE(branch_id::text,''), month, category, provider,
	description, total_minor, currency, classification, allocation_method, basis_metric_key,
	invoice_ref, reconciliation_status, idempotency_key, created_by, created_at`

func scanPool(scan func(...any) error) (SharedPool, error) {
	var pool SharedPool
	err := scan(&pool.ID, &pool.TenantID, &pool.BranchID, &pool.Month, &pool.Category, &pool.Provider,
		&pool.Description, &pool.TotalMinor, &pool.Currency, &pool.Classification,
		&pool.AllocationMethod, &pool.BasisMetricKey, &pool.InvoiceRef, &pool.ReconciliationStatus,
		&pool.IdempotencyKey, &pool.CreatedBy, &pool.CreatedAt)
	return pool, err
}

func (s *PostgresStore) InsertSharedPool(ctx context.Context, pool SharedPool) (SharedPool, bool, error) {
	var id string
	var createdAt time.Time
	err := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.cost_shared_pools
		  (tenant_id, branch_id, month, category, provider, description, total_minor, currency,
		   classification, allocation_method, basis_metric_key, invoice_ref, reconciliation_status,
		   idempotency_key, created_by)
		VALUES ($1::uuid, NULLIF($2,'')::uuid, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
		RETURNING id::text, created_at`,
		pool.TenantID, pool.BranchID, pool.Month, pool.Category, pool.Provider, pool.Description,
		pool.TotalMinor, pool.Currency, pool.Classification, pool.AllocationMethod,
		pool.BasisMetricKey, pool.InvoiceRef, pool.ReconciliationStatus, pool.IdempotencyKey,
		pool.CreatedBy).Scan(&id, &createdAt)
	if err == nil {
		pool.ID = id
		pool.CreatedAt = createdAt.UTC()
		return pool, false, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return SharedPool{}, false, err
	}
	existing, err := scanPool(s.db.QueryRowContext(ctx,
		`SELECT `+poolColumns+` FROM platform.cost_shared_pools WHERE tenant_id = $1::uuid AND idempotency_key = $2`,
		pool.TenantID, pool.IdempotencyKey).Scan)
	if err != nil {
		return SharedPool{}, false, err
	}
	return existing, true, nil
}

func (s *PostgresStore) ListSharedPools(ctx context.Context, tenantID, month string) ([]SharedPool, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+poolColumns+` FROM platform.cost_shared_pools
		WHERE tenant_id = $1::uuid AND month = $2 ORDER BY created_at, id`, tenantID, month)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]SharedPool, 0)
	for rows.Next() {
		pool, err := scanPool(rows.Scan)
		if err != nil {
			return nil, err
		}
		out = append(out, pool)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

const budgetColumns = `id::text, tenant_id::text, COALESCE(branch_id::text,''), soft_warning_minor,
	hard_cap_minor, auto_throttle, throttle_channels, currency, enabled, version,
	last_operation_id, updated_by, updated_at`

func scanBudget(scan func(...any) error) (Budget, error) {
	var b Budget
	var channelsRaw []byte
	err := scan(&b.ID, &b.TenantID, &b.BranchID, &b.SoftWarningMinor, &b.HardCapMinor,
		&b.AutoThrottle, &channelsRaw, &b.Currency, &b.Enabled, &b.Version,
		&b.LastOperationID, &b.UpdatedBy, &b.UpdatedAt)
	if err != nil {
		return Budget{}, err
	}
	if len(channelsRaw) > 0 {
		if err := json.Unmarshal(channelsRaw, &b.ThrottleChannels); err != nil {
			return Budget{}, fmt.Errorf("cost: throttle_channels: %w", err)
		}
	}
	if b.ThrottleChannels == nil {
		b.ThrottleChannels = []string{}
	}
	return b, nil
}

func (s *PostgresStore) SaveBudget(ctx context.Context, in Budget, expectedVersion int64) (Budget, bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Budget{}, false, err
	}
	defer func() { _ = tx.Rollback() }()

	var id, lastOp string
	var version int64
	err = tx.QueryRowContext(ctx, `
		SELECT id::text, version, last_operation_id FROM platform.cost_budgets
		WHERE tenant_id = $1::uuid AND branch_id IS NOT DISTINCT FROM NULLIF($2,'')::uuid
		FOR UPDATE`, in.TenantID, in.BranchID).Scan(&id, &version, &lastOp)
	switch {
	case err == nil:
		if lastOp == in.LastOperationID {
			existing, err := scanBudget(tx.QueryRowContext(ctx,
				`SELECT `+budgetColumns+` FROM platform.cost_budgets WHERE id = $1::uuid`, id).Scan)
			if err != nil {
				return Budget{}, false, err
			}
			if err := tx.Commit(); err != nil {
				return Budget{}, false, err
			}
			return existing, true, nil
		}
		if expectedVersion != version {
			return Budget{}, false, ErrConflict
		}
		channels, _ := json.Marshal(in.ThrottleChannels)
		var updatedAt time.Time
		err = tx.QueryRowContext(ctx, `
			UPDATE platform.cost_budgets
			SET soft_warning_minor = $2, hard_cap_minor = $3, auto_throttle = $4,
			    throttle_channels = $5::jsonb, currency = $6, enabled = $7,
			    version = version + 1, last_operation_id = $8, updated_by = $9, updated_at = now()
			WHERE id = $1::uuid
			RETURNING version, updated_at`,
			id, in.SoftWarningMinor, in.HardCapMinor, in.AutoThrottle, string(channels),
			in.Currency, in.Enabled, in.LastOperationID, in.UpdatedBy).Scan(&version, &updatedAt)
		if err != nil {
			return Budget{}, false, err
		}
		in.ID = id
		in.Version = version
		in.UpdatedAt = updatedAt.UTC()
		if err := tx.Commit(); err != nil {
			return Budget{}, false, err
		}
		return in, false, nil
	case errors.Is(err, sql.ErrNoRows):
		if expectedVersion != 0 {
			return Budget{}, false, ErrConflict
		}
		channels, _ := json.Marshal(in.ThrottleChannels)
		var updatedAt time.Time
		err = tx.QueryRowContext(ctx, `
			INSERT INTO platform.cost_budgets
			  (tenant_id, branch_id, soft_warning_minor, hard_cap_minor, auto_throttle,
			   throttle_channels, currency, enabled, last_operation_id, updated_by)
			VALUES ($1::uuid, NULLIF($2,'')::uuid, $3, $4, $5, $6::jsonb, $7, $8, $9, $10)
			RETURNING id::text, version, updated_at`,
			in.TenantID, in.BranchID, in.SoftWarningMinor, in.HardCapMinor, in.AutoThrottle,
			string(channels), in.Currency, in.Enabled, in.LastOperationID, in.UpdatedBy).
			Scan(&id, &version, &updatedAt)
		if err != nil {
			if costSQLState(err) == "23505" {
				return Budget{}, false, ErrConflict
			}
			return Budget{}, false, err
		}
		in.ID = id
		in.Version = version
		in.UpdatedAt = updatedAt.UTC()
		if err := tx.Commit(); err != nil {
			return Budget{}, false, err
		}
		return in, false, nil
	default:
		return Budget{}, false, err
	}
}

func (s *PostgresStore) ListBudgets(ctx context.Context, tenantID, branchID string) ([]Budget, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+budgetColumns+` FROM platform.cost_budgets
		WHERE tenant_id = $1::uuid
		  AND (NULLIF($2,'')::uuid IS NULL OR branch_id IS NULL OR branch_id = NULLIF($2,'')::uuid)
		ORDER BY branch_id NULLS FIRST, id`, tenantID, branchID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Budget, 0)
	for rows.Next() {
		b, err := scanBudget(rows.Scan)
		if err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) InsertAlerts(ctx context.Context, alerts []Alert) error {
	for _, a := range alerts {
		if _, err := s.db.ExecContext(ctx, `
			INSERT INTO platform.cost_alerts (budget_id, tenant_id, branch_id, month, level, spent_minor)
			VALUES ($1::uuid, $2::uuid, NULLIF($3,'')::uuid, $4, $5, $6)
			ON CONFLICT (budget_id, month, level) DO NOTHING`,
			a.BudgetID, a.TenantID, a.BranchID, a.Month, a.Level, a.SpentMinor); err != nil {
			return err
		}
	}
	return nil
}

func (s *PostgresStore) ListAlerts(ctx context.Context, budgetIDs []string, month string) ([]Alert, error) {
	out := make([]Alert, 0)
	if len(budgetIDs) == 0 {
		return out, nil
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT id::text, budget_id::text, tenant_id::text, COALESCE(branch_id::text,''), month,
		       level, spent_minor, created_at
		FROM platform.cost_alerts
		WHERE month = $2 AND budget_id::text = ANY(string_to_array($1, ','))
		ORDER BY created_at, id`, strings.Join(budgetIDs, ","), month)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var a Alert
		if err := rows.Scan(&a.ID, &a.BudgetID, &a.TenantID, &a.BranchID, &a.Month,
			&a.Level, &a.SpentMinor, &a.CreatedAt); err != nil {
			return nil, err
		}
		a.CreatedAt = a.CreatedAt.UTC()
		out = append(out, a)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) SaveActiveStudents(ctx context.Context, count ActiveStudentCount) (ActiveStudentCount, error) {
	var updatedAt time.Time
	err := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.cost_active_student_counts
		  (tenant_id, branch_id, month, active_students, updated_by)
		VALUES ($1::uuid, NULLIF($2,'')::uuid, $3, $4, $5)
		ON CONFLICT (tenant_id, (COALESCE(branch_id, '00000000-0000-0000-0000-000000000000'::uuid)), month)
		DO UPDATE SET active_students = EXCLUDED.active_students, updated_by = EXCLUDED.updated_by, updated_at = now()
		RETURNING id::text, updated_at`,
		count.TenantID, count.BranchID, count.Month, count.ActiveStudents, count.UpdatedBy).Scan(&count.ID, &updatedAt)
	if err != nil {
		return ActiveStudentCount{}, err
	}
	count.UpdatedAt = updatedAt.UTC()
	return count, nil
}

type costSQLStater interface{ SQLState() string }

func costSQLState(err error) string {
	var state costSQLStater
	if errors.As(err, &state) {
		return state.SQLState()
	}
	return ""
}

func (s *PostgresStore) ListActiveStudents(ctx context.Context, tenantID, month string) ([]ActiveStudentCount, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT id::text, tenant_id::text, COALESCE(branch_id::text,''), month, active_students,
		       updated_by, updated_at
		FROM platform.cost_active_student_counts
		WHERE tenant_id = $1::uuid AND month = $2 ORDER BY branch_id NULLS FIRST, id`, tenantID, month)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]ActiveStudentCount, 0)
	for rows.Next() {
		var c ActiveStudentCount
		if err := rows.Scan(&c.ID, &c.TenantID, &c.BranchID, &c.Month, &c.ActiveStudents,
			&c.UpdatedBy, &c.UpdatedAt); err != nil {
			return nil, err
		}
		c.UpdatedAt = c.UpdatedAt.UTC()
		out = append(out, c)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}
