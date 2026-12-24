package brand

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists tenant brand versions and append-only activations
// under tenant row-level security.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgres opens the brand store and checks connectivity.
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
		return nil, fmt.Errorf("brand: ping postgres: %w", err)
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

type brandSQLStater interface{ SQLState() string }

func mapBrandSQLError(err error) error {
	if err == nil {
		return nil
	}
	var state brandSQLStater
	if !errors.As(err, &state) {
		return err
	}
	switch state.SQLState() {
	case "22P02", "23503", "23514", "23505":
		return fmt.Errorf("%w: invalid value", ErrInvalid)
	}
	return err
}

func setBrandTenantContext(ctx context.Context, tx *sql.Tx, tenant string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.tenant_admin', 'true', true)`, tenant)
	return mapBrandSQLError(err)
}

func lockBrandTenant(ctx context.Context, tx *sql.Tx, tenant string) error {
	_, err := tx.ExecContext(ctx, `SELECT pg_advisory_xact_lock(hashtextextended('brands:' || $1, 0::bigint))`, tenant)
	return mapBrandSQLError(err)
}

// SaveVersion assigns the next version under a per-tenant lock and appends the
// publish activation in one transaction.
func (s *PostgresStore) SaveVersion(ctx context.Context, version Version) (Version, error) {
	if err := s.ready(); err != nil {
		return Version{}, err
	}
	tenant := strings.TrimSpace(version.TenantID)
	if tenant == "" {
		return Version{}, fmt.Errorf("%w: tenant is required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Version{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setBrandTenantContext(ctx, tx, tenant); err != nil {
		return Version{}, err
	}
	if err := lockBrandTenant(ctx, tx, tenant); err != nil {
		return Version{}, err
	}
	var next int
	if err := tx.QueryRowContext(ctx, `
		SELECT COALESCE(MAX(version), 0) + 1
		FROM school.brand_versions WHERE tenant_id = $1::uuid`, tenant).Scan(&next); err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	version.Version = next
	version.TenantID = tenant
	version.Active = true
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.brand_versions
		  (tenant_id, version, name_latin, name_urdu, logo_url, primary_color,
		   receipt_footer, id_footer, published_at, published_by)
		VALUES ($1::uuid, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
		tenant, next, version.NameLatin, version.NameUrdu, version.LogoURL, version.PrimaryColor,
		version.ReceiptFooter, version.IDFooter, version.PublishedAt.UTC(), version.PublishedBy,
	); err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.brand_activations (tenant_id, version, action, activated_at, activated_by)
		VALUES ($1::uuid, $2, 'publish', $3, $4)`,
		tenant, next, version.PublishedAt.UTC(), version.PublishedBy,
	); err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	return version, nil
}

// ListVersions returns all versions with the active flag from the latest
// activation.
func (s *PostgresStore) ListVersions(ctx context.Context, tenantID string) ([]Version, error) {
	if err := s.ready(); err != nil {
		return nil, err
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return nil, fmt.Errorf("%w: tenant is required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setBrandTenantContext(ctx, tx, tenant); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT v.version, v.tenant_id::text, v.name_latin, v.name_urdu, v.logo_url,
		       v.primary_color, v.receipt_footer, v.id_footer, v.published_at, v.published_by,
		       v.version = COALESCE((
		         SELECT a.version FROM school.brand_activations a
		         WHERE a.tenant_id = $1::uuid
		         ORDER BY a.activation_seq DESC LIMIT 1
		       ), 0) AS active
		FROM school.brand_versions v
		WHERE v.tenant_id = $1::uuid
		ORDER BY v.version`, tenant)
	if err != nil {
		return nil, mapBrandSQLError(err)
	}
	defer rows.Close()
	out := make([]Version, 0)
	for rows.Next() {
		version, scanErr := scanBrandVersion(rows)
		if scanErr != nil {
			return nil, scanErr
		}
		out = append(out, version)
	}
	if err := rows.Err(); err != nil {
		return nil, mapBrandSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return nil, mapBrandSQLError(err)
	}
	return out, nil
}

// Active returns the version named by the latest activation.
func (s *PostgresStore) Active(ctx context.Context, tenantID string) (Version, error) {
	if err := s.ready(); err != nil {
		return Version{}, err
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return Version{}, fmt.Errorf("%w: tenant is required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Version{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setBrandTenantContext(ctx, tx, tenant); err != nil {
		return Version{}, err
	}
	row := tx.QueryRowContext(ctx, `
		SELECT v.version, v.tenant_id::text, v.name_latin, v.name_urdu, v.logo_url,
		       v.primary_color, v.receipt_footer, v.id_footer, v.published_at, v.published_by,
		       true AS active
		FROM school.brand_versions v
		JOIN school.brand_activations a
		  ON a.tenant_id = v.tenant_id AND a.version = v.version
		WHERE v.tenant_id = $1::uuid
		ORDER BY a.activation_seq DESC
		LIMIT 1`, tenant)
	version, err := scanBrandVersion(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Version{}, ErrNotFound
	}
	if err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	return version, nil
}

// Rollback appends a rollback activation for an existing version.
func (s *PostgresStore) Rollback(ctx context.Context, tenantID string, versionNumber int, actor string) (Version, error) {
	if err := s.ready(); err != nil {
		return Version{}, err
	}
	tenant := strings.TrimSpace(tenantID)
	if tenant == "" {
		return Version{}, fmt.Errorf("%w: tenant is required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Version{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setBrandTenantContext(ctx, tx, tenant); err != nil {
		return Version{}, err
	}
	if err := lockBrandTenant(ctx, tx, tenant); err != nil {
		return Version{}, err
	}
	row := tx.QueryRowContext(ctx, `
		SELECT version, tenant_id::text, name_latin, name_urdu, logo_url,
		       primary_color, receipt_footer, id_footer, published_at, published_by, true
		FROM school.brand_versions
		WHERE tenant_id = $1::uuid AND version = $2`, tenant, versionNumber)
	version, err := scanBrandVersion(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Version{}, ErrNotFound
	}
	if err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.brand_activations (tenant_id, version, action, activated_at, activated_by)
		VALUES ($1::uuid, $2, 'rollback', clock_timestamp(), $3)`,
		tenant, versionNumber, actor); err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	if err := tx.Commit(); err != nil {
		return Version{}, mapBrandSQLError(err)
	}
	return version, nil
}

type brandScanner interface{ Scan(dest ...any) error }

func scanBrandVersion(row brandScanner) (Version, error) {
	var version Version
	var published time.Time
	if err := row.Scan(
		&version.Version, &version.TenantID, &version.NameLatin, &version.NameUrdu,
		&version.LogoURL, &version.PrimaryColor, &version.ReceiptFooter, &version.IDFooter,
		&published, &version.PublishedBy, &version.Active,
	); err != nil {
		return Version{}, err
	}
	version.PublishedAt = published.UTC()
	return version, nil
}

var _ Store = (*PostgresStore)(nil)
