package support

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

// PostgresStore persists grants in platform.support_sessions. Operator identity is
// resolved from platform.platform_users, so a grant can only name a real, active operator.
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
		return nil, fmt.Errorf("support: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

const sessionColumns = `s.id::text, s.tenant_id::text, coalesce(u.subject_id, ''),
	s.granted_by_admin_subject, s.scope_json, s.reason, s.granted_at, s.expires_at, s.revoked_at`

func scanSession(row interface{ Scan(...any) error }) (Session, error) {
	var (
		out     Session
		scope   []byte
		revoked sql.NullTime
	)
	if err := row.Scan(&out.ID, &out.TenantID, &out.OperatorSubject, &out.GrantedBySubject,
		&scope, &out.Reason, &out.GrantedAt, &out.ExpiresAt, &revoked); err != nil {
		return Session{}, err
	}
	if err := json.Unmarshal(scope, &out.Scope); err != nil {
		return Session{}, fmt.Errorf("support: scope json: %w", err)
	}
	out.GrantedAt = out.GrantedAt.UTC()
	out.ExpiresAt = out.ExpiresAt.UTC()
	if revoked.Valid {
		at := revoked.Time.UTC()
		out.RevokedAt = &at
	}
	return out, nil
}

func (s *PostgresStore) IsTenantAdmin(ctx context.Context, tenantID, subject string) (bool, error) {
	if s == nil || s.db == nil {
		return false, ErrInvalid
	}
	var exists bool
	err := s.db.QueryRowContext(ctx, `
		SELECT EXISTS (
			SELECT 1 FROM platform.tenant_admins
			WHERE tenant_id = $1::uuid AND principal_subject_id = $2
			  AND status = 'active' AND ended_at IS NULL
		)`, strings.TrimSpace(tenantID), strings.TrimSpace(subject)).Scan(&exists)
	return exists, err
}

func (s *PostgresStore) Create(ctx context.Context, in Session) (Session, error) {
	if s == nil || s.db == nil {
		return Session{}, ErrInvalid
	}
	scope, err := json.Marshal(in.Scope)
	if err != nil {
		return Session{}, err
	}
	row := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.support_sessions
			(tenant_id, operator_id, granted_by_admin_subject, scope_json, reason, granted_at, expires_at)
		SELECT $1::uuid, u.id, $2, $3::jsonb, $4, $5, $6
		FROM platform.platform_users u
		WHERE u.subject_id = $7 AND u.status = 'active'
		RETURNING id::text, tenant_id::text,
			(SELECT subject_id FROM platform.platform_users WHERE id = operator_id),
			granted_by_admin_subject, scope_json, reason, granted_at, expires_at, revoked_at`,
		in.TenantID, in.GrantedBySubject, string(scope), in.Reason, in.GrantedAt, in.ExpiresAt,
		strings.TrimSpace(in.OperatorSubject))
	created, err := scanSession(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Session{}, ErrUnknownOperator
	}
	return created, err
}

func (s *PostgresStore) Get(ctx context.Context, tenantID, id string) (Session, error) {
	if s == nil || s.db == nil {
		return Session{}, ErrInvalid
	}
	row := s.db.QueryRowContext(ctx, `
		SELECT `+sessionColumns+`
		FROM platform.support_sessions s
		JOIN platform.platform_users u ON u.id = s.operator_id
		WHERE s.tenant_id = $1::uuid AND s.id = $2::uuid`,
		strings.TrimSpace(tenantID), strings.TrimSpace(id))
	out, err := scanSession(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Session{}, ErrNotFound
	}
	return out, err
}

func (s *PostgresStore) List(ctx context.Context, tenantID string) ([]Session, error) {
	if s == nil || s.db == nil {
		return nil, ErrInvalid
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+sessionColumns+`
		FROM platform.support_sessions s
		JOIN platform.platform_users u ON u.id = s.operator_id
		WHERE s.tenant_id = $1::uuid
		ORDER BY s.granted_at DESC, s.id DESC`, strings.TrimSpace(tenantID))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Session{}
	for rows.Next() {
		session, err := scanSession(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, session)
	}
	return out, rows.Err()
}

func (s *PostgresStore) Revoke(ctx context.Context, tenantID, id string, now time.Time) (Session, error) {
	if s == nil || s.db == nil {
		return Session{}, ErrInvalid
	}
	row := s.db.QueryRowContext(ctx, `
		WITH updated AS (
			UPDATE platform.support_sessions
			SET revoked_at = COALESCE(revoked_at, $3)
			WHERE tenant_id = $1::uuid AND id = $2::uuid
			RETURNING *
		)
		SELECT `+sessionColumns+`
		FROM updated s
		JOIN platform.platform_users u ON u.id = s.operator_id`,
		strings.TrimSpace(tenantID), strings.TrimSpace(id), now.UTC())
	out, err := scanSession(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Session{}, ErrNotFound
	}
	return out, err
}

func (s *PostgresStore) Active(ctx context.Context, operatorSubject, tenantID string, now time.Time) (Session, error) {
	if s == nil || s.db == nil {
		return Session{}, ErrInvalid
	}
	row := s.db.QueryRowContext(ctx, `
		SELECT `+sessionColumns+`
		FROM platform.support_sessions s
		JOIN platform.platform_users u ON u.id = s.operator_id
		WHERE s.tenant_id = $1::uuid AND u.subject_id = $2
		  AND s.revoked_at IS NULL AND s.expires_at > $3
		ORDER BY s.granted_at DESC, s.id DESC
		LIMIT 1`,
		strings.TrimSpace(tenantID), strings.TrimSpace(operatorSubject), now.UTC())
	out, err := scanSession(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Session{}, ErrNoGrant
	}
	return out, err
}
