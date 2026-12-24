package release

import (
	"context"
	"database/sql"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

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
		return nil, fmt.Errorf("release: ping postgres: %w", err)
	}
	return &PostgresStore{db: db}, nil
}

func (s *PostgresStore) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	return s.db.Close()
}

const releaseCols = `id::text, component, version, channel, artifact_sha256, signature, coalesce(min_supported_version,''), killed, published_at`

func scanRelease(row interface{ Scan(...any) error }) (Release, error) {
	var (
		r         Release
		comp      string
		chanl     string
		sha       []byte
		sig       []byte
		published time.Time
	)
	if err := row.Scan(&r.ID, &comp, &r.Version, &chanl, &sha, &sig, &r.MinSupportedVersion, &r.Killed, &published); err != nil {
		return Release{}, err
	}
	r.Component = Component(comp)
	r.Channel = Channel(chanl)
	r.ArtifactSHA256 = sha
	r.Signature = sig
	r.PublishedAt = published.UTC()
	return r, nil
}

func (s *PostgresStore) Publish(ctx context.Context, r Release) (Release, error) {
	if s == nil || s.db == nil {
		return Release{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `
		INSERT INTO platform.releases (component, version, channel, artifact_sha256, signature, min_supported_version, killed, published_at)
		VALUES ($1,$2,$3,$4,$5,NULLIF($6,''),$7,$8)
		RETURNING `+releaseCols,
		string(r.Component), r.Version, string(r.Channel), r.ArtifactSHA256, r.Signature,
		r.MinSupportedVersion, r.Killed, r.PublishedAt)
	out, err := scanRelease(row)
	if err != nil {
		if strings.Contains(err.Error(), "duplicate key") || strings.Contains(err.Error(), "unique") {
			return Release{}, ErrDuplicate
		}
		return Release{}, err
	}
	return out, nil
}

func (s *PostgresStore) Get(ctx context.Context, id string) (Release, error) {
	if s == nil || s.db == nil {
		return Release{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `SELECT `+releaseCols+` FROM platform.releases WHERE id = $1::uuid`, strings.TrimSpace(id))
	out, err := scanRelease(row)
	if err == sql.ErrNoRows {
		return Release{}, ErrNotFound
	}
	return out, err
}

func (s *PostgresStore) List(ctx context.Context, component Component, channel Channel) ([]Release, error) {
	if s == nil || s.db == nil {
		return nil, ErrNoStore
	}
	rows, err := s.db.QueryContext(ctx, `SELECT `+releaseCols+` FROM platform.releases WHERE component=$1 AND channel=$2 ORDER BY published_at DESC, id DESC`, string(component), string(channel))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Release{}
	for rows.Next() {
		r, err := scanRelease(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *PostgresStore) Kill(ctx context.Context, id string, now time.Time) (Release, error) {
	if s == nil || s.db == nil {
		return Release{}, ErrNoStore
	}
	row := s.db.QueryRowContext(ctx, `UPDATE platform.releases SET killed=true WHERE id=$1::uuid RETURNING `+releaseCols, strings.TrimSpace(id))
	out, err := scanRelease(row)
	if err == sql.ErrNoRows {
		return Release{}, ErrNotFound
	}
	return out, err
}

func (s *PostgresStore) SetRollout(ctx context.Context, releaseID, tenantID string, percent int) error {
	if s == nil || s.db == nil {
		return ErrNoStore
	}
	_, err := s.db.ExecContext(ctx, `
		INSERT INTO platform.rollout_assignments (release_id, tenant_id, rollout_percent)
		VALUES ($1::uuid,$2::uuid,$3)
		ON CONFLICT (release_id, tenant_id) DO UPDATE SET rollout_percent=EXCLUDED.rollout_percent`,
		strings.TrimSpace(releaseID), strings.TrimSpace(tenantID), percent)
	return err
}

func (s *PostgresStore) GetRollout(ctx context.Context, releaseID, tenantID string) (int, bool, error) {
	if s == nil || s.db == nil {
		return 0, false, ErrNoStore
	}
	var percent int
	err := s.db.QueryRowContext(ctx, `SELECT rollout_percent FROM platform.rollout_assignments WHERE release_id=$1::uuid AND tenant_id=$2::uuid`,
		strings.TrimSpace(releaseID), strings.TrimSpace(tenantID)).Scan(&percent)
	if err == sql.ErrNoRows {
		return 0, false, nil
	}
	if err != nil {
		return 0, false, err
	}
	return percent, true, nil
}
