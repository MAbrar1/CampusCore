package tenant

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"

	"campuscore/server/internal/audit"
)

const (
	defaultPingTimeout = 5 * time.Second
	defaultStatus      = "provisioning"
)

// Principal is the minimal caller identity needed by this package.
type Principal struct {
	Subject  string
	Platform bool
}

var (
	ErrForbidden = errors.New("tenant: forbidden")
	ErrNotFound  = errors.New("tenant: not found")
	ErrInvalid   = errors.New("tenant: invalid input")
	ErrNoStore   = errors.New("tenant: store not configured")
)

// Tenant is one row in platform.tenants.
type Tenant struct {
	ID        string
	Code      string
	Status    string
	CreatedAt time.Time
	CreatedBy string
}

// Store persists tenants.
type Store interface {
	List(ctx context.Context) ([]Tenant, error)
	Get(ctx context.Context, id string) (Tenant, error)
	Create(ctx context.Context, t Tenant) (Tenant, error)
}

// Auditor records audit events (optional).
type Auditor interface {
	Append(ctx context.Context, e audit.Event) (audit.Event, error)
}

type PostgresStore struct {
	db *sql.DB
}

func NewPostgres(connStr string) (*PostgresStore, error) {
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

	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

func nullIfEmpty(v string) sql.NullString {
	trimmed := strings.TrimSpace(v)
	if trimmed == "" {
		return sql.NullString{}
	}
	return sql.NullString{String: trimmed, Valid: true}
}

func isUUID(s string) bool {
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

func (s *PostgresStore) List(ctx context.Context) ([]Tenant, error) {
	if s == nil || s.db == nil {
		return nil, ErrNoStore
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT id::text, tenant_code, status, created_at, created_by_platform_user_id::text
		FROM platform.tenants
		ORDER BY created_at DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []Tenant
	for rows.Next() {
		var t Tenant
		var createdBy sql.NullString
		if err := rows.Scan(&t.ID, &t.Code, &t.Status, &t.CreatedAt, &createdBy); err != nil {
			return nil, err
		}
		t.CreatedAt = t.CreatedAt.UTC()
		if createdBy.Valid {
			t.CreatedBy = createdBy.String
		}
		out = append(out, t)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *PostgresStore) Get(ctx context.Context, id string) (Tenant, error) {
	if s == nil || s.db == nil {
		return Tenant{}, ErrNoStore
	}
	trimmedID := strings.TrimSpace(id)
	if !isUUID(trimmedID) {
		return Tenant{}, fmt.Errorf("%w: invalid tenant id", ErrInvalid)
	}

	var t Tenant
	var createdBy sql.NullString
	err := s.db.QueryRowContext(ctx, `
		SELECT id::text, tenant_code, status, created_at, created_by_platform_user_id::text
		FROM platform.tenants
		WHERE id = $1::uuid`, trimmedID).
		Scan(&t.ID, &t.Code, &t.Status, &t.CreatedAt, &createdBy)
	if errors.Is(err, sql.ErrNoRows) {
		return Tenant{}, ErrNotFound
	}
	if err != nil {
		return Tenant{}, err
	}
	t.CreatedAt = t.CreatedAt.UTC()
	if createdBy.Valid {
		t.CreatedBy = createdBy.String
	}
	return t, nil
}

func (s *PostgresStore) Create(ctx context.Context, t Tenant) (Tenant, error) {
	if s == nil || s.db == nil {
		return Tenant{}, ErrNoStore
	}
	code := strings.TrimSpace(t.Code)
	if code == "" {
		return Tenant{}, fmt.Errorf("%w: tenant code is required", ErrInvalid)
	}

	status := strings.TrimSpace(t.Status)
	if status == "" {
		status = defaultStatus
	}

	// The verified token subject is resolved to the operator row the FK needs; an
	// unknown subject leaves the column NULL rather than failing the create.
	var created Tenant
	var createdByOut sql.NullString
	err := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.tenants (tenant_code, status, created_by_platform_user_id)
		VALUES ($1, $2, (SELECT id FROM platform.platform_users
			WHERE subject_id = $3 AND status = 'active'))
		RETURNING id::text, tenant_code, status, created_at, created_by_platform_user_id::text`,
		code, status, strings.TrimSpace(t.CreatedBy)).
		Scan(&created.ID, &created.Code, &created.Status, &created.CreatedAt, &createdByOut)
	if err != nil {
		return Tenant{}, err
	}
	created.CreatedAt = created.CreatedAt.UTC()
	if createdByOut.Valid {
		created.CreatedBy = createdByOut.String
	}
	return created, nil
}

// Service wraps store + policy + audit.
type Service struct {
	Store   Store
	Auditor Auditor
	Logger  *slog.Logger
	Now     func() time.Time
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) logger() *slog.Logger {
	if s.Logger != nil {
		return s.Logger
	}
	return slog.Default()
}

func (s *Service) List(ctx context.Context, p Principal) ([]Tenant, error) {
	if !p.Platform {
		return nil, ErrForbidden
	}
	if s.Store == nil {
		return nil, ErrNoStore
	}
	return s.Store.List(ctx)
}

func (s *Service) Get(ctx context.Context, p Principal, id string) (Tenant, error) {
	if !p.Platform {
		return Tenant{}, ErrForbidden
	}
	if s.Store == nil {
		return Tenant{}, ErrNoStore
	}
	return s.Store.Get(ctx, id)
}

func (s *Service) Create(ctx context.Context, p Principal, code, status string) (Tenant, error) {
	if !p.Platform {
		return Tenant{}, ErrForbidden
	}
	if s.Store == nil {
		return Tenant{}, ErrNoStore
	}
	trimmedCode := strings.TrimSpace(code)
	if trimmedCode == "" {
		return Tenant{}, fmt.Errorf("%w: tenant code is required", ErrInvalid)
	}

	created, err := s.Store.Create(ctx, Tenant{
		Code:      trimmedCode,
		Status:    strings.TrimSpace(status),
		CreatedBy: strings.TrimSpace(p.Subject),
	})
	if err != nil {
		return Tenant{}, err
	}

	if s.Auditor != nil {
		if _, aerr := s.Auditor.Append(ctx, audit.Event{
			Actor:      strings.TrimSpace(p.Subject),
			Tenant:     created.ID,
			Action:     "tenant.create",
			TargetType: "tenant",
			TargetID:   created.ID,
			Reason:     "console",
			RequestID:  fmt.Sprintf("tenant-create-%s", created.ID),
			At:         s.now(),
		}); aerr != nil {
			s.logger().Warn("tenant audit append failed",
				"tenant_id", created.ID,
				"error", aerr,
			)
		}
	}

	return created, nil
}
