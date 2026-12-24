// Package testsupport provides the PostgreSQL fixtures shared by the integration tests.
// Everything here talks to a throw-away database created by scripts/integration.sh.
package testsupport

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"fmt"
	neturl "net/url"
	"os"
	"testing"
	"time"

	_ "github.com/jackc/pgx/stdlib"
)

// URL returns the database under test, or skips the test when none is configured.
func URL(t *testing.T) string {
	t.Helper()
	url := os.Getenv("CAMPUSCORE_TEST_DATABASE_URL")
	if url == "" {
		t.Skip("CAMPUSCORE_TEST_DATABASE_URL not set; run server/scripts/integration.sh")
	}
	return url
}

// RuntimeURL returns the database URL with the tenant runtime role applied to
// every session. A store opened with it runs under row-level security exactly
// like the API, instead of as the database owner. The login must be allowed to
// SET ROLE to cc_api_runtime; the integration database owner is.
func RuntimeURL(t *testing.T, rawURL string) string {
	t.Helper()
	parsed, err := neturl.Parse(rawURL)
	if err != nil {
		t.Fatalf("parse database url: %v", err)
	}
	query := parsed.Query()
	query.Set("options", "-c role=cc_api_runtime")
	parsed.RawQuery = query.Encode()
	return parsed.String()
}

// RuntimeOpen returns a connection as the tenant runtime role. Use it to prove
// what the API can see; seeding uses Open instead, which connects as the owner.
func RuntimeOpen(t *testing.T, rawURL string) *sql.DB {
	t.Helper()
	return Open(t, RuntimeURL(t, rawURL))
}

// Open returns a connection for seeding. The caller closes it.
func Open(t *testing.T, url string) *sql.DB {
	t.Helper()
	db, err := sql.Open("pgx", url)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if err := db.Ping(); err != nil {
		t.Fatalf("ping: %v", err)
	}
	return db
}

// UUID returns a random v4 UUID.
func UUID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

// SeedOperator inserts an active platform operator and returns its subject id.
func SeedOperator(t *testing.T, db *sql.DB) string {
	t.Helper()
	subject := UUID()
	if _, err := db.Exec(`
		INSERT INTO platform.platform_users
			(id, subject_id, email_normalized, display_name, status, mfa_level)
		VALUES ($1::uuid, $2, $3, 'Integration Operator', 'active', 'mfa')`,
		UUID(), subject, "operator-"+subject[:8]+"@example.invalid"); err != nil {
		t.Fatalf("seed operator: %v", err)
	}
	return subject
}

// SeedTenant inserts a tenant owned by the operator and returns the tenant id.
func SeedTenant(t *testing.T, db *sql.DB, createdBy string) string {
	t.Helper()
	var owner string
	if err := db.QueryRow(`SELECT id::text FROM platform.platform_users WHERE subject_id = $1`, createdBy).Scan(&owner); err != nil {
		t.Fatalf("operator id: %v", err)
	}
	id := UUID()
	code := "it-" + id[:8]
	if _, err := db.Exec(`
		INSERT INTO platform.tenants (id, tenant_code, status, created_by_platform_user_id)
		VALUES ($1::uuid, $2, 'trial', $3::uuid)`, id, code, owner); err != nil {
		t.Fatalf("seed tenant: %v", err)
	}
	return id
}

// SeedEntitlement writes one tenant entitlement row.
func SeedEntitlement(t *testing.T, db *sql.DB, tenantID, key, valueJSON string) {
	t.Helper()
	if _, err := db.Exec(`
		INSERT INTO platform.tenant_entitlements
			(tenant_id, entitlement_key, value_json, source_type)
		VALUES ($1::uuid, $2, $3::jsonb, 'plan')`, tenantID, key, valueJSON); err != nil {
		t.Fatalf("seed entitlement %s: %v", key, err)
	}
}

// Cleanup removes rows created by a test so a shared database stays usable.
func Cleanup(t *testing.T, db *sql.DB, tenantID string) {
	t.Helper()
	t.Cleanup(func() {
		_, _ = db.Exec(`DELETE FROM platform.trial_events WHERE trial_id IN (SELECT id FROM platform.trials WHERE tenant_id = $1::uuid)`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.trials WHERE tenant_id = $1::uuid`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.tenant_entitlements WHERE tenant_id = $1::uuid`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.branch_requests WHERE tenant_id = $1::uuid`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.tenant_branches WHERE tenant_id = $1::uuid`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.tenant_admin_invites WHERE tenant_id = $1::uuid`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.tenants WHERE id = $1::uuid`, tenantID)
		_, _ = db.Exec(`DELETE FROM platform.platform_users WHERE email_normalized LIKE 'operator-%@example.invalid'`)
	})
}

// Retry runs a check until it succeeds or the deadline passes, for assertions that only
// settle after a transaction commits.
func Retry(t *testing.T, timeout time.Duration, check func() error) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	var err error
	for time.Now().Before(deadline) {
		if err = check(); err == nil {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("condition not met: %v", err)
}

var _ = fmt.Sprintf
