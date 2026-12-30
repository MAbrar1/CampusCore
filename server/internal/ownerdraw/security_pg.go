package ownerdraw

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// RecoveryEnvelope is the owner-sealed copy of the vault key bundle. The
// server stores it as ciphertext only; rotating the recovery code replaces
// this row so the old code stops working.
type RecoveryEnvelope struct {
	Ciphertext []byte
	Nonce      []byte
	KeyVersion int
	UpdatedAt  string
}

// VaultDevice is one device registered to the owner's private vault. A wiped
// device keeps its row but can no longer fetch or append vault ciphertext.
type VaultDevice struct {
	DeviceID   string
	DeviceName string
	State      string
	CreatedAt  string
	LastSeenAt string
	WipedAt    string
}

// VaultSecurityStore persists recovery envelopes and device states. Every
// method is scoped by owner user id only.
type VaultSecurityStore interface {
	PutRecovery(ctx context.Context, owner string, env RecoveryEnvelope) error
	GetRecovery(ctx context.Context, owner string) (RecoveryEnvelope, bool, error)
	RegisterDevice(ctx context.Context, owner, deviceID, deviceName string) (VaultDevice, error)
	ListDevices(ctx context.Context, owner string) ([]VaultDevice, error)
	WipeDevice(ctx context.Context, owner, deviceID string, at time.Time) (VaultDevice, error)
	DeviceState(ctx context.Context, owner, deviceID string) (string, bool, error)
	Close() error
}

// MemorySecurityStore is the in-memory security store for tests.
type MemorySecurityStore struct {
	recovery map[string]RecoveryEnvelope
	devices  map[string]map[string]VaultDevice
}

func NewMemorySecurityStore() *MemorySecurityStore {
	return &MemorySecurityStore{
		recovery: map[string]RecoveryEnvelope{},
		devices:  map[string]map[string]VaultDevice{},
	}
}

func (m *MemorySecurityStore) PutRecovery(_ context.Context, owner string, env RecoveryEnvelope) error {
	if strings.TrimSpace(owner) == "" || len(env.Ciphertext) == 0 || len(env.Nonce) == 0 || env.KeyVersion <= 0 {
		return fmt.Errorf("%w: recovery envelope fields are required", ErrInvalid)
	}
	env.UpdatedAt = time.Now().UTC().Format(time.RFC3339)
	m.recovery[owner] = env
	return nil
}

func (m *MemorySecurityStore) GetRecovery(_ context.Context, owner string) (RecoveryEnvelope, bool, error) {
	env, ok := m.recovery[owner]
	return env, ok, nil
}

func (m *MemorySecurityStore) RegisterDevice(_ context.Context, owner, deviceID, deviceName string) (VaultDevice, error) {
	deviceID = strings.TrimSpace(deviceID)
	if strings.TrimSpace(owner) == "" || len(deviceID) < 8 || len(deviceID) > 200 || len(deviceName) > 200 {
		return VaultDevice{}, fmt.Errorf("%w: device id and name are required", ErrInvalid)
	}
	if m.devices[owner] == nil {
		m.devices[owner] = map[string]VaultDevice{}
	}
	now := time.Now().UTC().Format(time.RFC3339)
	if existing, ok := m.devices[owner][deviceID]; ok {
		existing.DeviceName = deviceName
		if existing.State == "active" {
			existing.LastSeenAt = now
		}
		m.devices[owner][deviceID] = existing
		return existing, nil
	}
	dev := VaultDevice{DeviceID: deviceID, DeviceName: deviceName, State: "active", CreatedAt: now, LastSeenAt: now}
	m.devices[owner][deviceID] = dev
	return dev, nil
}

func (m *MemorySecurityStore) ListDevices(_ context.Context, owner string) ([]VaultDevice, error) {
	out := []VaultDevice{}
	for _, d := range m.devices[owner] {
		out = append(out, d)
	}
	return out, nil
}

func (m *MemorySecurityStore) WipeDevice(_ context.Context, owner, deviceID string, at time.Time) (VaultDevice, error) {
	dev, ok := m.devices[owner][deviceID]
	if !ok {
		return VaultDevice{}, ErrNotFound
	}
	dev.State = "wiped"
	if dev.WipedAt == "" {
		dev.WipedAt = at.UTC().Format(time.RFC3339)
	}
	m.devices[owner][deviceID] = dev
	return dev, nil
}

func (m *MemorySecurityStore) DeviceState(_ context.Context, owner, deviceID string) (string, bool, error) {
	dev, ok := m.devices[owner][deviceID]
	if !ok {
		return "", false, nil
	}
	return dev.State, true, nil
}

func (m *MemorySecurityStore) Close() error { return nil }

// PostgresSecurityStore stores recovery envelopes and device states with
// owner-only RLS (app.user_id).
type PostgresSecurityStore struct {
	db *sql.DB
}

func NewSecurityPostgres(connStr string) (*PostgresSecurityStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrScope)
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
		return nil, fmt.Errorf("ownerdraw: ping postgres security: %w", err)
	}
	return &PostgresSecurityStore{db: db}, nil
}

func (s *PostgresSecurityStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func (s *PostgresSecurityStore) withOwner(ctx context.Context, owner string, fn func(*sql.Tx) error) error {
	if s == nil || s.db == nil {
		return ErrStore
	}
	owner = strings.TrimSpace(owner)
	if owner == "" {
		return fmt.Errorf("%w: owner is required", ErrInvalid)
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, "SELECT set_config('app.user_id', $1, true)", owner); err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *PostgresSecurityStore) PutRecovery(ctx context.Context, owner string, env RecoveryEnvelope) error {
	if len(env.Ciphertext) == 0 || len(env.Nonce) == 0 || env.KeyVersion <= 0 {
		return fmt.Errorf("%w: recovery envelope fields are required", ErrInvalid)
	}
	return s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx, `
			INSERT INTO private_vault.vault_recovery (owner_user_id, ciphertext, nonce, key_version, updated_at)
			VALUES ($1::uuid, $2, $3, $4, now())
			ON CONFLICT (owner_user_id) DO UPDATE
			SET ciphertext = EXCLUDED.ciphertext, nonce = EXCLUDED.nonce,
			    key_version = EXCLUDED.key_version, updated_at = now()`,
			owner, env.Ciphertext, env.Nonce, env.KeyVersion)
		if err != nil {
			if strings.Contains(strings.ToLower(err.Error()), "foreign key") {
				return ErrVaultHeaderMissing
			}
			return err
		}
		return nil
	})
}

func (s *PostgresSecurityStore) GetRecovery(ctx context.Context, owner string) (RecoveryEnvelope, bool, error) {
	var env RecoveryEnvelope
	found := false
	err := s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		var updated time.Time
		err := tx.QueryRowContext(ctx, `
			SELECT ciphertext, nonce, key_version, updated_at
			FROM private_vault.vault_recovery WHERE owner_user_id = $1::uuid`, owner).
			Scan(&env.Ciphertext, &env.Nonce, &env.KeyVersion, &updated)
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		env.UpdatedAt = updated.UTC().Format(time.RFC3339)
		found = true
		return nil
	})
	return env, found, err
}

func scanDevice(scan func(dest ...any) error) (VaultDevice, error) {
	var d VaultDevice
	var created, seen time.Time
	var wiped sql.NullTime
	if err := scan(&d.DeviceID, &d.DeviceName, &d.State, &created, &seen, &wiped); err != nil {
		return VaultDevice{}, err
	}
	d.CreatedAt = created.UTC().Format(time.RFC3339)
	d.LastSeenAt = seen.UTC().Format(time.RFC3339)
	if wiped.Valid {
		d.WipedAt = wiped.Time.UTC().Format(time.RFC3339)
	}
	return d, nil
}

func (s *PostgresSecurityStore) RegisterDevice(ctx context.Context, owner, deviceID, deviceName string) (VaultDevice, error) {
	deviceID = strings.TrimSpace(deviceID)
	deviceName = strings.TrimSpace(deviceName)
	if len(deviceID) < 8 || len(deviceID) > 200 || len(deviceName) > 200 {
		return VaultDevice{}, fmt.Errorf("%w: device id and name are required", ErrInvalid)
	}
	var dev VaultDevice
	err := s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		row := tx.QueryRowContext(ctx, `
			INSERT INTO private_vault.vault_devices (owner_user_id, device_id, device_name, state, last_seen_at)
			VALUES ($1::uuid, $2, $3, 'active', now())
			ON CONFLICT (owner_user_id, device_id) DO UPDATE
			SET device_name = EXCLUDED.device_name,
			    last_seen_at = CASE WHEN vault_devices.state = 'active' THEN now() ELSE vault_devices.last_seen_at END
			RETURNING device_id, device_name, state, created_at, last_seen_at, wiped_at`,
			owner, deviceID, deviceName)
		var err error
		dev, err = scanDevice(row.Scan)
		if err != nil {
			if strings.Contains(strings.ToLower(err.Error()), "foreign key") {
				return ErrVaultHeaderMissing
			}
			return err
		}
		return nil
	})
	return dev, err
}

func (s *PostgresSecurityStore) ListDevices(ctx context.Context, owner string) ([]VaultDevice, error) {
	out := []VaultDevice{}
	err := s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `
			SELECT device_id, device_name, state, created_at, last_seen_at, wiped_at
			FROM private_vault.vault_devices WHERE owner_user_id = $1::uuid
			ORDER BY last_seen_at DESC, device_id`, owner)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			d, err := scanDevice(rows.Scan)
			if err != nil {
				return err
			}
			out = append(out, d)
		}
		return rows.Err()
	})
	return out, err
}

func (s *PostgresSecurityStore) WipeDevice(ctx context.Context, owner, deviceID string, at time.Time) (VaultDevice, error) {
	var dev VaultDevice
	err := s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		row := tx.QueryRowContext(ctx, `
			UPDATE private_vault.vault_devices
			SET state = 'wiped', wiped_at = COALESCE(wiped_at, $3::timestamptz)
			WHERE owner_user_id = $1::uuid AND device_id = $2
			RETURNING device_id, device_name, state, created_at, last_seen_at, wiped_at`,
			owner, deviceID, at.UTC())
		var err error
		dev, err = scanDevice(row.Scan)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNotFound
		}
		return err
	})
	return dev, err
}

func (s *PostgresSecurityStore) DeviceState(ctx context.Context, owner, deviceID string) (string, bool, error) {
	state := ""
	found := false
	err := s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		err := tx.QueryRowContext(ctx, `
			SELECT state FROM private_vault.vault_devices
			WHERE owner_user_id = $1::uuid AND device_id = $2`, owner, deviceID).Scan(&state)
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		found = true
		return nil
	})
	return state, found, err
}
