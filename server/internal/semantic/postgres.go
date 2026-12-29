package semantic

import (
	"context"
	"database/sql"
	"fmt"
	"strings"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// Postgres runs validated semantic queries in a read-only transaction with the
// tenant and branch context set, so row-level security applies as for the
// person asking.
type Postgres struct {
	db *sql.DB
}

// NewPostgres opens the database and checks connectivity.
func NewPostgres(connStr string) (*Postgres, error) {
	if strings.TrimSpace(connStr) == "" {
		return nil, fmt.Errorf("%w: empty connection string", ErrNoDatabase)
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
		return nil, fmt.Errorf("semantic: ping postgres: %w", err)
	}
	return &Postgres{db: db}, nil
}

// Close releases the connections.
func (p *Postgres) Close() error {
	if p == nil || p.db == nil {
		return nil
	}
	return p.db.Close()
}

// Query runs one validated SELECT. The transaction is read-only, and the
// context functions come from the server scope, never from the plan.
func (p *Postgres) Query(ctx context.Context, scope Scope, query string, args ...any) ([]string, [][]any, error) {
	if p == nil || p.db == nil {
		return nil, nil, ErrNoDatabase
	}
	if !isUUID(scope.TenantID) {
		return nil, nil, fmt.Errorf("%w: tenant", ErrInvalidScope)
	}
	admin := "false"
	if scope.TenantAdmin {
		admin = "true"
	}
	tx, err := p.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, `
		SELECT set_config('app.tenant_id', $1, true),
		       set_config('app.branch_ids', $2, true),
		       set_config('app.tenant_admin', $3, true)`,
		strings.TrimSpace(scope.TenantID), strings.Join(scope.Branches, ","), admin); err != nil {
		return nil, nil, err
	}
	rows, err := tx.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, nil, err
	}
	columns, err := rows.Columns()
	if err != nil {
		_ = rows.Close()
		return nil, nil, err
	}
	out := make([][]any, 0)
	for rows.Next() {
		values := make([]any, len(columns))
		pointers := make([]any, len(columns))
		for i := range values {
			pointers[i] = &values[i]
		}
		if err := rows.Scan(pointers...); err != nil {
			_ = rows.Close()
			return nil, nil, err
		}
		for i, value := range values {
			if raw, ok := value.([]byte); ok {
				values[i] = string(raw)
			}
		}
		out = append(out, values)
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return nil, nil, err
	}
	if err := rows.Close(); err != nil {
		return nil, nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, nil, err
	}
	return columns, out, nil
}

var _ Executor = (*Postgres)(nil)
