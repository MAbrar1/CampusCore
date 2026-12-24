package tenant

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

const inviteColumns = `id::text, tenant_id::text, email_normalized, role_code, token_hash,
	created_by_platform_user_id::text, created_at, expires_at, revoked_at, accepted_at,
	coalesce(accepted_by_subject,'')`

// PostgresInviteStore persists invites in platform.tenant_admin_invites (migration
// platform/002). Redemption is a single transaction: the invite row is locked, marked
// accepted and the Tenant Admin row inserted, so a replay finds it already consumed.
type PostgresInviteStore struct {
	db *sql.DB
}

func NewPostgresInviteStore(connStr string) (*PostgresInviteStore, error) {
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

	pingCtx, cancel := context.WithTimeout(context.Background(), defaultPingTimeout)
	defer cancel()
	if err := db.PingContext(pingCtx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("tenant: ping postgres: %w", err)
	}
	return &PostgresInviteStore{db: db}, nil
}

func (s *PostgresInviteStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanInvite(row rowScanner) (Invite, error) {
	var inv Invite
	var revokedAt, acceptedAt sql.NullTime
	if err := row.Scan(&inv.ID, &inv.TenantID, &inv.Email, &inv.RoleCode, &inv.TokenHash,
		&inv.CreatedBy, &inv.CreatedAt, &inv.ExpiresAt, &revokedAt, &acceptedAt,
		&inv.AcceptedBy); err != nil {
		return Invite{}, err
	}
	inv.CreatedAt = inv.CreatedAt.UTC()
	inv.ExpiresAt = inv.ExpiresAt.UTC()
	if revokedAt.Valid {
		inv.RevokedAt = revokedAt.Time.UTC()
	}
	if acceptedAt.Valid {
		inv.AcceptedAt = acceptedAt.Time.UTC()
	}
	return inv, nil
}

func isConstraint(err error, name string) bool {
	return err != nil && strings.Contains(err.Error(), name)
}

func (s *PostgresInviteStore) Create(ctx context.Context, inv Invite) (Invite, error) {
	if s == nil || s.db == nil {
		return Invite{}, ErrNoStore
	}
	// created_by_platform_user_id references platform.platform_users, so the verified
	// token subject is resolved to that operator's row inside the same statement.
	row := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.tenant_admin_invites
		  (tenant_id, email_normalized, role_code, token_hash, created_by_platform_user_id,
		   created_at, expires_at)
		SELECT $1::uuid, $2, $3, $4, u.id, $6, $7
		FROM platform.platform_users u
		WHERE u.subject_id = $5 AND u.status = 'active'
		RETURNING `+inviteColumns,
		inv.TenantID, inv.Email, inv.RoleCode, inv.TokenHash, inv.CreatedBy,
		inv.CreatedAt, inv.ExpiresAt)

	created, err := scanInvite(row)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return Invite{}, fmt.Errorf("%w: inviting actor is not an active platform operator", ErrForbidden)
		}
		if isConstraint(err, "tenant_admin_invites_one_pending_uq") ||
			isConstraint(err, "tenant_admin_invites_token_hash_key") {
			return Invite{}, ErrInviteExists
		}
		return Invite{}, err
	}
	return created, nil
}

func (s *PostgresInviteStore) ByTokenHash(ctx context.Context, hash []byte) (Invite, error) {
	if s == nil || s.db == nil {
		return Invite{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		SELECT `+inviteColumns+` FROM platform.tenant_admin_invites WHERE token_hash = $1`, hash)
	inv, err := scanInvite(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Invite{}, ErrInviteNotFound
	}
	return inv, err
}

func (s *PostgresInviteStore) ListByTenant(ctx context.Context, tenantID string) ([]Invite, error) {
	if s == nil || s.db == nil {
		return nil, ErrNoStore
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT `+inviteColumns+` FROM platform.tenant_admin_invites
		WHERE tenant_id = $1::uuid ORDER BY created_at DESC, id DESC`, tenantID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []Invite
	for rows.Next() {
		inv, err := scanInvite(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, inv)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresInviteStore) Revoke(ctx context.Context, tenantID, inviteID string, now time.Time) (Invite, error) {
	if s == nil || s.db == nil {
		return Invite{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		UPDATE platform.tenant_admin_invites SET revoked_at = $3
		WHERE tenant_id = $1::uuid AND id = $2::uuid
		  AND revoked_at IS NULL AND accepted_at IS NULL
		RETURNING `+inviteColumns, tenantID, inviteID, now)

	revoked, err := scanInvite(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Invite{}, s.revokeBlockedReason(ctx, tenantID, inviteID, now)
	}
	if err != nil {
		return Invite{}, err
	}
	return revoked, nil
}

// revokeBlockedReason explains why the guarded UPDATE matched nothing.
func (s *PostgresInviteStore) revokeBlockedReason(ctx context.Context, tenantID, inviteID string, now time.Time) error {
	row := s.db.QueryRowContext(ctx, `
		SELECT `+inviteColumns+` FROM platform.tenant_admin_invites
		WHERE tenant_id = $1::uuid AND id = $2::uuid`, tenantID, inviteID)
	inv, err := scanInvite(row)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrInviteNotFound
	}
	if err != nil {
		return err
	}
	if err := inv.Usable(now); err != nil {
		return err
	}
	return fmt.Errorf("%w: invite could not be revoked", ErrInvalid)
}

func (s *PostgresInviteStore) Accept(ctx context.Context, tokenHash []byte, subject string, now time.Time) (Invite, error) {
	if s == nil || s.db == nil {
		return Invite{}, ErrNoStore
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Invite{}, err
	}
	defer func() { _ = tx.Rollback() }()

	row := tx.QueryRowContext(ctx, `
		SELECT `+inviteColumns+` FROM platform.tenant_admin_invites
		WHERE token_hash = $1 FOR UPDATE`, tokenHash)
	inv, err := scanInvite(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Invite{}, ErrInviteNotFound
	}
	if err != nil {
		return Invite{}, err
	}
	if err := inv.Usable(now); err != nil {
		return Invite{}, err
	}

	if _, err := tx.ExecContext(ctx, `
		UPDATE platform.tenant_admin_invites
		SET accepted_at = $2, accepted_by_subject = $3
		WHERE id = $1::uuid`, inv.ID, now, subject); err != nil {
		return Invite{}, err
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO platform.tenant_admins
		  (tenant_id, principal_subject_id, status, created_by_platform_user_id, created_at)
		VALUES ($1::uuid, $2, 'active', $3::uuid, $4)`,
		inv.TenantID, subject, inv.CreatedBy, now); err != nil {
		if isConstraint(err, "tenant_admins_one_current_uq") {
			// Rollback leaves the invite redeemable: the console must transfer or end the
			// current admin first, never silently replace it.
			return Invite{}, ErrAdminAlreadyExists
		}
		return Invite{}, err
	}

	if err := tx.Commit(); err != nil {
		return Invite{}, err
	}
	inv.AcceptedAt = now.UTC()
	inv.AcceptedBy = subject
	return inv, nil
}
