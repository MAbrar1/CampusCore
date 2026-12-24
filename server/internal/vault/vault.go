package vault

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

const defaultPingTimeout = 5 * time.Second

var (
	ErrInvalidInput = errors.New("vault: invalid input")
	ErrStoreClosed  = errors.New("vault: store is not initialized")
)

// Record is one ciphertext row. The server never sees plaintext.
type Record struct {
	ID                string
	OwnerUserID       string
	RecordType        string
	Ciphertext        []byte
	Nonce             []byte
	KeyVersion        int
	DeviceOperationID string
	CreatedAt         time.Time
}

// Header is the per-owner vault header.
type Header struct {
	OwnerUserID     string
	KeyVersion      int
	WrappedKeyCheck []byte
	CreatedAt       time.Time
}

// Store persists ciphertext only.
type Store interface {
	UpsertHeader(ctx context.Context, ownerUserID string, keyVersion int, check []byte) error
	Append(ctx context.Context, ownerUserID string, r Record) error
	List(ctx context.Context, ownerUserID string) ([]Record, error)
	Close() error
}

type PostgresStore struct {
	db *sql.DB
}

func NewPostgres(connStr string) (*PostgresStore, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrInvalidInput)
	}
	db, err := sql.Open("pgx", connStr)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(8)
	db.SetMaxIdleConns(4)
	db.SetConnMaxLifetime(5 * time.Minute)

	pingCtx, cancel := context.WithTimeout(context.Background(), defaultPingTimeout)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("vault: ping postgres: %w", err)
	}

	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

// withOwner sets the RLS session variable for the transaction.
func (s *PostgresStore) withOwner(ctx context.Context, ownerUserID string, fn func(*sql.Tx) error) error {
	if s == nil || s.db == nil {
		return ErrStoreClosed
	}
	owner := strings.TrimSpace(ownerUserID)
	if owner == "" {
		return fmt.Errorf("%w: owner_user_id is required", ErrInvalidInput)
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

func (s *PostgresStore) UpsertHeader(ctx context.Context, ownerUserID string, keyVersion int, check []byte) error {
	if keyVersion <= 0 {
		return fmt.Errorf("%w: key_version must be positive", ErrInvalidInput)
	}
	if len(check) == 0 {
		return fmt.Errorf("%w: wrapped_key_check is required", ErrInvalidInput)
	}

	owner := strings.TrimSpace(ownerUserID)
	checkCopy := slices.Clone(check)

	return s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx, `
			INSERT INTO private_vault.vault_headers (owner_user_id, key_version, wrapped_key_check)
			VALUES ($1, $2, $3)
			ON CONFLICT (owner_user_id) DO UPDATE
			  SET key_version = EXCLUDED.key_version,
			      wrapped_key_check = EXCLUDED.wrapped_key_check`,
			owner, keyVersion, checkCopy)
		return err
	})
}

func (s *PostgresStore) Append(ctx context.Context, ownerUserID string, r Record) error {
	recType := strings.TrimSpace(r.RecordType)
	devOpID := strings.TrimSpace(r.DeviceOperationID)
	if recType == "" || len(r.Ciphertext) == 0 || len(r.Nonce) == 0 || devOpID == "" {
		return fmt.Errorf("%w: missing required fields", ErrInvalidInput)
	}
	if r.KeyVersion <= 0 {
		return fmt.Errorf("%w: key_version must be positive", ErrInvalidInput)
	}

	owner := strings.TrimSpace(ownerUserID)
	ctCopy := slices.Clone(r.Ciphertext)
	nonceCopy := slices.Clone(r.Nonce)

	return s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx, `
			INSERT INTO private_vault.vault_records
			  (owner_user_id, record_type, ciphertext, nonce, key_version, device_operation_id)
			VALUES ($1, $2, $3, $4, $5, $6)
			ON CONFLICT (owner_user_id, device_operation_id) DO NOTHING`,
			owner, recType, ctCopy, nonceCopy, r.KeyVersion, devOpID)
		return err
	})
}

func (s *PostgresStore) List(ctx context.Context, ownerUserID string) ([]Record, error) {
	owner := strings.TrimSpace(ownerUserID)
	var out []Record

	err := s.withOwner(ctx, owner, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `
			SELECT id, owner_user_id, record_type, ciphertext, nonce, key_version,
			       device_operation_id, created_at
			FROM private_vault.vault_records
			WHERE owner_user_id = $1
			ORDER BY created_at DESC, id DESC`, owner)
		if err != nil {
			return err
		}
		defer rows.Close()

		for rows.Next() {
			var r Record
			var created time.Time
			if err := rows.Scan(
				&r.ID,
				&r.OwnerUserID,
				&r.RecordType,
				&r.Ciphertext,
				&r.Nonce,
				&r.KeyVersion,
				&r.DeviceOperationID,
				&created,
			); err != nil {
				return err
			}
			r.Ciphertext = slices.Clone(r.Ciphertext)
			r.Nonce = slices.Clone(r.Nonce)
			r.CreatedAt = created.UTC()
			out = append(out, r)
		}
		return rows.Err()
	})
	return out, err
}
