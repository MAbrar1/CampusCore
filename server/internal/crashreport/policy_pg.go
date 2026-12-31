package crashreport

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresPolicyStore persists per-tenant crash-reporting policy in
// platform.crash_report_policies. Missing rows mean allowed.
type PostgresPolicyStore struct {
	db *sql.DB
}

// NewPostgresPolicyStore opens and pings the platform database.
func NewPostgresPolicyStore(connStr string) (*PostgresPolicyStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrPolicyStore)
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	db.SetMaxIdleConns(2)
	db.SetConnMaxLifetime(5 * time.Minute)
	pingCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("crashreport: ping postgres: %w", err)
	}
	return &PostgresPolicyStore{db: db}, nil
}

// Close releases the database handle.
func (s *PostgresPolicyStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

// Allowed reads the tenant row, returning true when no row exists.
func (s *PostgresPolicyStore) Allowed(ctx context.Context, tenantID string) (bool, error) {
	if s == nil || s.db == nil {
		return false, ErrPolicyStore
	}
	trimmed := strings.TrimSpace(tenantID)
	if trimmed == "" {
		return false, ErrTenant
	}
	var allowed bool
	err := s.db.QueryRowContext(ctx, `
		SELECT allowed FROM platform.crash_report_policies
		WHERE tenant_id = $1::uuid`, trimmed).Scan(&allowed)
	if errors.Is(err, sql.ErrNoRows) {
		return true, nil
	}
	if err != nil {
		return false, err
	}
	return allowed, nil
}

// SetAllowed inserts or replaces the tenant decision.
func (s *PostgresPolicyStore) SetAllowed(ctx context.Context, tenantID string, allowed bool) error {
	if s == nil || s.db == nil {
		return ErrPolicyStore
	}
	trimmed := strings.TrimSpace(tenantID)
	if trimmed == "" {
		return ErrTenant
	}
	_, err := s.db.ExecContext(ctx, `
		INSERT INTO platform.crash_report_policies (tenant_id, allowed, updated_at)
		VALUES ($1::uuid, $2, now())
		ON CONFLICT (tenant_id) DO UPDATE
		SET allowed = EXCLUDED.allowed, updated_at = now()`, trimmed, allowed)
	return err
}
