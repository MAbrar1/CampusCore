package audit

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

const defaultChainID = "platform"

var ErrNegativeSeq = errors.New("audit: negative sequence returned by database")

// Store persists the audit hash chain.
type Store interface {
	Append(ctx context.Context, e Event) (Event, error)
	List(ctx context.Context, chainID string) ([]Event, error)
	Verify(ctx context.Context, chainID string) (int, error)
	Close() error
}

// PostgresStore implements Store against platform.audit_events.
type PostgresStore struct {
	db      *sql.DB
	chainID string
}

// NewPostgres opens a store and verifies database connectivity.
// connStr is a pgx connection string.
func NewPostgres(connStr, chainID string) (*PostgresStore, error) {
	if strings.TrimSpace(chainID) == "" {
		chainID = defaultChainID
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
		return nil, fmt.Errorf("audit: ping postgres: %w", err)
	}

	return &PostgresStore{db: db, chainID: chainID}, nil
}

func (s *PostgresStore) Close() error { return s.db.Close() }

func (s *PostgresStore) resolveChainID(chainID string) string {
	if strings.TrimSpace(chainID) == "" {
		return s.chainID
	}
	return chainID
}

// Append inserts one event; the database trigger seals seq/hash/created_at
// under an advisory lock so concurrent writers cannot fork the chain.
func (s *PostgresStore) Append(ctx context.Context, e Event) (Event, error) {
	if err := validateEventInput(e); err != nil {
		return Event{}, err
	}

	var before, after []byte
	var err error
	if e.BeforeHash != "" {
		before, err = hex.DecodeString(e.BeforeHash)
		if err != nil {
			return Event{}, fmt.Errorf("%w: before_hash: %v", ErrInvalidHash, err)
		}
	}
	if e.AfterHash != "" {
		after, err = hex.DecodeString(e.AfterHash)
		if err != nil {
			return Event{}, fmt.Errorf("%w: after_hash: %v", ErrInvalidHash, err)
		}
	}

	var tenant any
	if isUUID(e.Tenant) {
		tenant = e.Tenant
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Event{}, err
	}
	defer func() { _ = tx.Rollback() }()

	// actor_platform_user_id references platform_users. The actor arrives as the verified
	// token subject, so resolve it to that operator's row; a caller that already passes the
	// user id still matches. An unknown actor records NULL instead of failing the event.
	row := tx.QueryRowContext(ctx, `
		INSERT INTO platform.audit_events
		  (chain_id, actor_platform_user_id, tenant_id, action, target_type, target_id,
		   reason, request_id, before_hash, after_hash)
		VALUES ($1, COALESCE(
			(SELECT u.id FROM platform.platform_users u WHERE u.subject_id = $2),
			(SELECT u.id FROM platform.platform_users u WHERE u.id::text = $2)),
			$3,$4,$5,$6,$7,$8,$9,$10)
		RETURNING seq, previous_event_hash, event_hash, created_at`,
		s.resolveChainID(""), e.Actor, tenant, e.Action, e.TargetType, e.TargetID,
		nullStr(e.Reason), e.RequestID, nullableBytes(before), nullableBytes(after))

	var seq int64
	var prev, hash []byte
	var created time.Time
	if err := row.Scan(&seq, &prev, &hash, &created); err != nil {
		return Event{}, err
	}
	if seq < 0 {
		return Event{}, ErrNegativeSeq
	}
	if err := tx.Commit(); err != nil {
		return Event{}, err
	}

	e.Seq = uint64(seq)
	e.PrevHash = hex.EncodeToString(prev)
	e.Hash = hex.EncodeToString(hash)
	e.At = created.UTC()
	return e, nil
}

// List returns the chain ordered by seq.
func (s *PostgresStore) List(ctx context.Context, chainID string) ([]Event, error) {
	resolvedChain := s.resolveChainID(chainID)
	rows, err := s.db.QueryContext(ctx, `
		SELECT seq, coalesce(actor_platform_user_id::text,''), coalesce(tenant_id::text,''), action,
		       target_type, target_id, coalesce(reason,''), request_id,
		       coalesce(before_hash,'\\x'::bytea), coalesce(after_hash,'\\x'::bytea),
		       previous_event_hash, event_hash, created_at
		FROM platform.audit_events WHERE chain_id = $1 ORDER BY seq ASC`, resolvedChain)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []Event
	for rows.Next() {
		var seq int64
		var e Event
		var before, after, prev, hash []byte
		var created time.Time
		if err := rows.Scan(&seq, &e.Actor, &e.Tenant, &e.Action, &e.TargetType, &e.TargetID,
			&e.Reason, &e.RequestID, &before, &after, &prev, &hash, &created); err != nil {
			return nil, err
		}
		if seq < 0 {
			return nil, ErrNegativeSeq
		}
		e.Seq = uint64(seq)
		if len(before) > 0 {
			e.BeforeHash = hex.EncodeToString(before)
		}
		if len(after) > 0 {
			e.AfterHash = hex.EncodeToString(after)
		}
		e.PrevHash = hex.EncodeToString(prev)
		e.Hash = hex.EncodeToString(hash)
		e.At = created.UTC()
		out = append(out, e)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// Verify walks the chain and returns the index of the first broken event, or -1.
func (s *PostgresStore) Verify(ctx context.Context, chainID string) (int, error) {
	chain, err := s.List(ctx, chainID)
	if err != nil {
		return -1, err
	}
	return Verify(chain), nil
}

func nullStr(s string) any {
	if s == "" {
		return nil
	}
	return s
}

func nullableBytes(b []byte) any {
	if len(b) == 0 {
		return nil
	}
	return b
}

func isUUID(s string) bool {
	// Standard 8-4-4-4-12 UUID format (36 characters).
	if len(s) != 36 {
		return false
	}
	for i := 0; i < len(s); i++ {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if s[i] != '-' {
				return false
			}
			continue
		}
		c := s[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}
