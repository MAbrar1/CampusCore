package entitlement

import (
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// PostgresStore publishes snapshots to platform.entitlement_snapshots and mirrors the
// limits into platform.tenant_entitlements, so branch quota and device caps read the
// same numbers the snapshot was signed with.
type PostgresStore struct {
	db *sql.DB
}

func NewPostgresStore(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("entitlement: empty connection string")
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
		return nil, fmt.Errorf("entitlement: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func (s *PostgresStore) Latest(ctx context.Context, tenantID string) (Snapshot, error) {
	if s == nil || s.db == nil {
		return Snapshot{}, fmt.Errorf("%w: store is closed", ErrInvalid)
	}
	var (
		version int64
		payload []byte
		hash    []byte
		keyID   string
	)
	err := s.db.QueryRowContext(ctx, `
		SELECT version, payload_json, policy_hash, key_id
		FROM platform.entitlement_snapshots
		WHERE tenant_id = $1::uuid
		ORDER BY version DESC LIMIT 1`, tenantID).Scan(&version, &payload, &hash, &keyID)
	if errors.Is(err, sql.ErrNoRows) {
		return Snapshot{}, ErrNoSnapshot
	}
	if err != nil {
		return Snapshot{}, err
	}

	var snap Snapshot
	if err := json.Unmarshal(payload, &snap); err != nil {
		return Snapshot{}, fmt.Errorf("entitlement: payload for %s: %w", tenantID, err)
	}
	snap.TenantID = tenantID
	snap.Version = version
	snap.KeyID = keyID
	snap.Hash = hex.EncodeToString(hash)
	snap.CreatedAt = snap.CreatedAt.UTC()
	return snap, nil
}

// Publish assigns the next version, writes the signed snapshot and upserts the limit rows
// in one transaction under a per-tenant advisory lock.
func (s *PostgresStore) Publish(ctx context.Context, tenantID string, snap Snapshot, signature []byte) (Snapshot, error) {
	if s == nil || s.db == nil {
		return Snapshot{}, fmt.Errorf("%w: store is closed", ErrInvalid)
	}
	if len(signature) == 0 {
		return Snapshot{}, fmt.Errorf("%w: snapshot must be signed", ErrSigningNotConfigured)
	}
	hashBytes, err := hex.DecodeString(snap.Hash)
	if err != nil {
		return Snapshot{}, fmt.Errorf("%w: policy hash: %v", ErrInvalid, err)
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Snapshot{}, err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtextextended('entitlements:' || $1::text, 0::bigint))`,
		tenantID); err != nil {
		return Snapshot{}, err
	}

	var version int64
	if err := tx.QueryRowContext(ctx,
		`SELECT COALESCE(MAX(version), 0) + 1 FROM platform.entitlement_snapshots WHERE tenant_id = $1::uuid`,
		tenantID).Scan(&version); err != nil {
		return Snapshot{}, err
	}
	snap.Version = version
	stored := snap
	stored.KeyID = snap.KeyID
	payload, err := json.Marshal(stored)
	if err != nil {
		return Snapshot{}, err
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO platform.entitlement_snapshots
			(tenant_id, version, policy_hash, payload_json, key_id, signature, created_at)
		VALUES ($1::uuid, $2, $3, $4::jsonb, $5, $6, $7)`,
		tenantID, version, hashBytes, string(payload), snap.KeyID, signature,
		snap.CreatedAt.UTC()); err != nil {
		if strings.Contains(err.Error(), "entitlement_snapshots_pkey") {
			return Snapshot{}, ErrSnapshotVersionConflict
		}
		return Snapshot{}, err
	}

	for _, row := range limitRows(snap) {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO platform.tenant_entitlements
				(tenant_id, entitlement_key, value_json, source_type, version, updated_at)
			VALUES ($1::uuid, $2, $3::jsonb, $4, 1, now())
			ON CONFLICT (tenant_id, entitlement_key) DO UPDATE SET
				value_json = EXCLUDED.value_json,
				source_type = EXCLUDED.source_type,
				version = platform.tenant_entitlements.version + 1,
				updated_at = now()`,
			tenantID, row.key, row.value, row.source); err != nil {
			return Snapshot{}, err
		}
	}

	if err := tx.Commit(); err != nil {
		return Snapshot{}, err
	}
	return snap, nil
}

// EnsureCapTx checks a cap inside the caller's transaction and holds the same advisory
// lock a publish takes, so a plan change cannot land between the check and the write.
// current is the count the caller read in that transaction.
func (s *PostgresStore) EnsureCapTx(ctx context.Context, tx *sql.Tx, tenantID string, cap Cap, current, adding int) error {
	if tx == nil {
		return fmt.Errorf("%w: a transaction is required", ErrInvalid)
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT pg_advisory_xact_lock(hashtextextended('entitlements:' || $1::text, 0::bigint))`,
		tenantID); err != nil {
		return err
	}

	var payload []byte
	err := tx.QueryRowContext(ctx, `
		SELECT payload_json FROM platform.entitlement_snapshots
		WHERE tenant_id = $1::uuid ORDER BY version DESC LIMIT 1`, tenantID).Scan(&payload)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNoSnapshot
	}
	if err != nil {
		return err
	}
	var snap Snapshot
	if err := json.Unmarshal(payload, &snap); err != nil {
		return fmt.Errorf("entitlement: payload for %s: %w", tenantID, err)
	}
	limit, ok := snap.Limits.For(cap)
	if !ok {
		return fmt.Errorf("%w: unknown cap %q", ErrInvalid, cap)
	}
	if current+adding > limit {
		return &CapError{Cap: cap, Limit: limit, Current: current, Adding: adding}
	}
	return nil
}

// EnsureCapTx uses the store's transactional check when it has one, otherwise falls
// back to the read-only check. Callers that write their row in the same transaction should
// prefer this method.
func (s *Service) EnsureCapTx(ctx context.Context, tx *sql.Tx, tenantID string, cap Cap, current, adding int) error {
	if pg, ok := s.Store.(*PostgresStore); ok {
		return pg.EnsureCapTx(ctx, tx, tenantID, cap, current, adding)
	}
	return s.EnsureCap(ctx, tenantID, cap, current, adding)
}

type limitRow struct {
	key    string
	value  string
	source string
}

func limitRows(snap Snapshot) []limitRow {
	source := "plan"
	switch snap.Source {
	case "trial_policy", "trial":
		source = "trial_policy"
	case "super_admin_override":
		source = "super_admin_override"
	}
	return []limitRow{
		{string(CapStudents), fmt.Sprintf(`{"limit": %d}`, snap.Limits.Students), source},
		{string(CapBranches), fmt.Sprintf(`{"limit": %d}`, snap.Limits.Branches), source},
		{string(CapDesktops), fmt.Sprintf(`{"limit": %d}`, snap.Limits.Desktops), source},
		{string(CapMobiles), fmt.Sprintf(`{"limit": %d}`, snap.Limits.Mobiles), source},
		{string(CapStorageGB), fmt.Sprintf(`{"limit": %d}`, snap.Limits.StorageGB), source},
	}
}
