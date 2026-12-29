package receiptblock

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore reads devices from the platform schema and writes blocks into
// school.receipt_blocks. Every school read runs inside a transaction that sets the
// tenant and branch claims first, so row-level security filters it.
type PostgresStore struct {
	db *sql.DB
}

// NewPostgresStore opens the database and checks connectivity.
func NewPostgresStore(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrStore)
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
		return nil, fmt.Errorf("receiptblock: ping postgres: %w", err)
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

// FindDevice returns the device row, or ErrDevice when it is not enrolled in the tenant.
func (s *PostgresStore) FindDevice(ctx context.Context, tenantID, deviceID string) (Device, error) {
	if s == nil || s.db == nil {
		return Device{}, ErrStore
	}
	var d Device
	err := s.db.QueryRowContext(ctx, `
		SELECT id::text, tenant_id::text, status
		FROM platform.devices
		WHERE id = $1::uuid AND tenant_id = $2::uuid`, deviceID, tenantID).
		Scan(&d.ID, &d.TenantID, &d.Status)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, ErrDevice
	}
	if err != nil {
		// A malformed id is not a device either.
		return Device{}, ErrDevice
	}
	return d, nil
}

// NextFreeNumber returns one above the highest block end in the branch.
func (s *PostgresStore) NextFreeNumber(ctx context.Context, tenantID, branchID string) (int64, error) {
	if s == nil || s.db == nil {
		return 0, ErrStore
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setScope(ctx, tx, tenantID, branchID); err != nil {
		return 0, err
	}
	var maxLast int64
	if err := tx.QueryRowContext(ctx, `
		SELECT COALESCE(MAX(last_number), 0)
		FROM school.receipt_blocks
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenantID, branchID).Scan(&maxLast); err != nil {
		return 0, err
	}
	next := maxLast + 1
	if maxLast == 0 {
		// The first block starts at the saved T-19 receipt next number when it
		// is set, so the configured display and the first printed receipt agree.
		var configured int64
		err := tx.QueryRowContext(ctx, `
			SELECT COALESCE(NULLIF(state #>> '{config,numbering,receipt,nextNumber}', '')::bigint, 1)
			FROM school.setup_readiness_state
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid`, tenantID, branchID).Scan(&configured)
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return 0, err
		}
		if configured > 1 {
			next = configured
		} else {
			next = 1
		}
	}
	return next, tx.Commit()
}

// Save writes one signed block. A range that is already covered is ErrOverlap; a
// branch outside the tenant is ErrBranch. The block is append-only: nothing updates
// or deletes a row.
func (s *PostgresStore) Save(ctx context.Context, block Block) (Block, error) {
	if s == nil || s.db == nil {
		return Block{}, ErrStore
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Block{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setScope(ctx, tx, block.TenantID, block.BranchID); err != nil {
		return Block{}, err
	}

	var branchExists bool
	if err := tx.QueryRowContext(ctx, `
		SELECT EXISTS (SELECT 1 FROM school.branches WHERE tenant_id = $1::uuid AND id = $2::uuid)`,
		block.TenantID, block.BranchID).Scan(&branchExists); err != nil {
		return Block{}, err
	}
	if !branchExists {
		return Block{}, ErrBranch
	}

	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.receipt_blocks
		  (tenant_id, branch_id, device_id, first_number, last_number,
		   signature_key_id, signature, issued_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8)
		RETURNING id::text, issued_at`,
		block.TenantID, block.BranchID, block.DeviceID, block.First, block.Last,
		block.KeyID, block.Signature, block.IssuedAt).Scan(&block.ID, &block.IssuedAt)
	if err != nil {
		switch sqlState(err) {
		case "23P01", "23505":
			// The exclusion constraint or a unique index refused the range.
			return Block{}, ErrOverlap
		case "23503", "22P02":
			// Unknown device, branch or a malformed id.
			return Block{}, ErrDevice
		}
		return Block{}, err
	}
	if err := tx.Commit(); err != nil {
		return Block{}, err
	}
	block.IssuedAt = block.IssuedAt.UTC()
	return block, nil
}

func setScope(ctx context.Context, tx *sql.Tx, tenantID, branchID string) error {
	_, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true)`, tenantID, branchID)
	return err
}

type sqlStater interface {
	SQLState() string
}

func sqlState(err error) string {
	var state sqlStater
	if errors.As(err, &state) {
		return state.SQLState()
	}
	return ""
}
