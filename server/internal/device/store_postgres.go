package device

import (
	"context"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore persists devices in platform.devices, the tenant epoch in
// platform.revocation_epochs and every issued lease in platform.offline_leases.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgresStore(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrInvalid)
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
		return nil, fmt.Errorf("device: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

const deviceColumns = `id::text, tenant_id::text, coalesce(branch_id::text, ''), device_kind,
	public_key, public_key_sha256, status, registered_at,
	coalesce(last_seen_at, 'epoch'::timestamptz), coalesce(revoked_at, 'epoch'::timestamptz)`

func scanDevice(row interface{ Scan(...any) error }) (Device, error) {
	var (
		d           Device
		kind        string
		status      string
		fingerprint []byte
		lastSeen    time.Time
		revokedAt   time.Time
	)
	if err := row.Scan(&d.ID, &d.TenantID, &d.BranchID, &kind, &d.PublicKey,
		&fingerprint, &status, &d.RegisteredAt, &lastSeen, &revokedAt); err != nil {
		return Device{}, err
	}
	d.Fingerprint = hex.EncodeToString(fingerprint)
	d.Kind = Kind(kind)
	d.Status = Status(status)
	d.RegisteredAt = d.RegisteredAt.UTC()
	if lastSeen.Year() > 1 {
		d.LastSeenAt = lastSeen.UTC()
	}
	if revokedAt.Year() > 1 {
		d.RevokedAt = revokedAt.UTC()
	}
	return d, nil
}

func (s *PostgresStore) Enrol(ctx context.Context, d Device) (Device, error) {
	if s == nil || s.db == nil {
		return Device{}, ErrNoStore
	}
	var branch any
	if d.BranchID != "" {
		branch = d.BranchID
	}
	row := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.devices
			(tenant_id, branch_id, device_kind, public_key, public_key_sha256, status, registered_at)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7)
		RETURNING `+deviceColumns,
		d.TenantID, branch, string(d.Kind), d.PublicKey, fingerprintBytes(d.Fingerprint), string(d.Status), d.RegisteredAt)
	created, err := scanDevice(row)
	if err != nil {
		if strings.Contains(err.Error(), "devices_public_key_sha256_key") {
			return Device{}, ErrExists
		}
		return Device{}, err
	}
	return created, nil
}

func (s *PostgresStore) Get(ctx context.Context, tenantID, deviceID string) (Device, error) {
	if s == nil || s.db == nil {
		return Device{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		SELECT `+deviceColumns+` FROM platform.devices
		WHERE tenant_id = $1::uuid AND id = $2::uuid`, tenantID, deviceID)
	d, err := scanDevice(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, ErrNotFound
	}
	return d, err
}

func (s *PostgresStore) List(ctx context.Context, tenantID string) ([]Device, error) {
	if s == nil || s.db == nil {
		return nil, ErrNoStore
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+deviceColumns+` FROM platform.devices
		WHERE tenant_id = $1::uuid ORDER BY registered_at DESC, id DESC`, tenantID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Device{}
	for rows.Next() {
		d, err := scanDevice(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// Revoke flips the device and raises the tenant epoch in one transaction: any lease issued
// before this commit carries the old epoch and the client locks it.
func (s *PostgresStore) Revoke(ctx context.Context, tenantID, deviceID string, now time.Time) (Device, int64, error) {
	if s == nil || s.db == nil {
		return Device{}, 0, ErrNoStore
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Device{}, 0, err
	}
	defer func() { _ = tx.Rollback() }()

	row := tx.QueryRowContext(ctx, `
		UPDATE platform.devices
		SET status = 'revoked', revoked_at = COALESCE(revoked_at, $3)
		WHERE tenant_id = $1::uuid AND id = $2::uuid
		RETURNING `+deviceColumns, tenantID, deviceID, now.UTC())
	revoked, err := scanDevice(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, 0, ErrNotFound
	}
	if err != nil {
		return Device{}, 0, err
	}

	var epoch int64
	if err := tx.QueryRowContext(ctx, `
		INSERT INTO platform.revocation_epochs (tenant_id, epoch, updated_at)
		VALUES ($1::uuid, 1, $2)
		ON CONFLICT (tenant_id) DO UPDATE
		SET epoch = platform.revocation_epochs.epoch + 1, updated_at = EXCLUDED.updated_at
		RETURNING epoch`, tenantID, now.UTC()).Scan(&epoch); err != nil {
		return Device{}, 0, err
	}
	if err := tx.Commit(); err != nil {
		return Device{}, 0, err
	}
	return revoked, epoch, nil
}

func (s *PostgresStore) Touch(ctx context.Context, tenantID, deviceID string, now time.Time) (Device, error) {
	if s == nil || s.db == nil {
		return Device{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		UPDATE platform.devices SET last_seen_at = $3
		WHERE tenant_id = $1::uuid AND id = $2::uuid
		RETURNING `+deviceColumns, tenantID, deviceID, now.UTC())
	d, err := scanDevice(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, ErrNotFound
	}
	return d, err
}

func (s *PostgresStore) Epoch(ctx context.Context, tenantID string) (int64, error) {
	if s == nil || s.db == nil {
		return 0, ErrNoStore
	}
	var epoch int64
	err := s.db.QueryRowContext(ctx,
		`SELECT epoch FROM platform.revocation_epochs WHERE tenant_id = $1::uuid`, tenantID).Scan(&epoch)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	return epoch, err
}

// SaveLease appends the lease record with the next sequence for the device, under a
// per-device advisory lock so two concurrent issues cannot reuse a sequence.
func (s *PostgresStore) SaveLease(ctx context.Context, rec LeaseRecord) error {
	if s == nil || s.db == nil {
		return ErrNoStore
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtextextended('leases:' || $1::text, 0::bigint))`,
		rec.DeviceID); err != nil {
		return err
	}
	var seq int64
	if err := tx.QueryRowContext(ctx, `
		SELECT COALESCE(MAX(lease_seq), 0) + 1 FROM platform.offline_leases
		WHERE device_id = $1::uuid`, rec.DeviceID).Scan(&seq); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO platform.offline_leases
			(tenant_id, device_id, lease_seq, issued_at, expires_at, server_time_anchor,
			 entitlement_version, revocation_epoch, key_id, claims_hash, signature)
		VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8, $9, $10, $11)`,
		rec.TenantID, rec.DeviceID, seq, rec.IssuedAt, rec.ExpiresAt, rec.ServerTimeAnchor,
		rec.EntitlementVersion, rec.RevocationEpoch, rec.KeyID,
		rec.ClaimsHash, rec.Signature); err != nil {
		return err
	}
	return tx.Commit()
}

func fingerprintBytes(value string) []byte {
	raw, err := hex.DecodeString(value)
	if err != nil {
		return nil
	}
	return raw
}
