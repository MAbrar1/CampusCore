package backup

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"sync"
	"testing"
	"time"
)

func testKey(t *testing.T) []byte {
	t.Helper()
	key := make([]byte, MinimumKeyBytes)
	if _, err := rand.Read(key); err != nil {
		t.Fatalf("random key: %v", err)
	}
	return key
}

func testManifest() Manifest {
	return Manifest{
		BackupID:      "bk-1",
		TenantID:      "tenant-1",
		BranchID:      "branch-1",
		CreatedAt:     time.Date(2026, 12, 12, 8, 0, 0, 0, time.UTC),
		SchemaVersion: 9,
		Cursor:        120,
		RowCounts: map[string]int64{
			"students": 42,
			"invoices": 7,
		},
	}
}

type memoryTarget struct {
	mu     sync.Mutex
	rows   map[string]map[string]int64
	tenant string
}

func newMemoryTarget() *memoryTarget {
	return &memoryTarget{rows: map[string]map[string]int64{}}
}

func (m *memoryTarget) RestoreTenant(tenantID string, payload []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.tenant = tenantID
	m.rows[tenantID] = map[string]int64{
		"students": int64(bytes.Count(payload, []byte("student"))),
		"invoices": int64(bytes.Count(payload, []byte("invoice"))),
	}
	return nil
}

func (m *memoryTarget) CountRows(tenantID string) (map[string]int64, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rows := m.rows[tenantID]
	out := map[string]int64{}
	for key, value := range rows {
		out[key] = value
	}
	return out, nil
}

func sealed(t *testing.T, service *Service) (Archive, []byte) {
	t.Helper()
	payload := []byte("student:1\nstudent:2\ninvoice:1\ninvoice:2\ninvoice:3\ninvoice:4\ninvoice:5\ninvoice:6\ninvoice:7\nstudent")
	manifest := testManifest()
	manifest.RowCounts["students"] = 3
	archive, err := service.Seal(manifest, payload)
	if err != nil {
		t.Fatalf("seal: %v", err)
	}
	return archive, payload
}

func TestRoundTripRestoresIdenticalRowCounts(t *testing.T) {
	service, err := NewService(testKey(t))
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	archive, _ := sealed(t, service)

	manifest, payload, err := service.Verify(archive, "tenant-1")
	if err != nil {
		t.Fatalf("verify: %v", err)
	}
	if manifest.BackupID != "bk-1" || manifest.Cursor != 120 || manifest.SchemaVersion != 9 {
		t.Fatalf("manifest lost fields: %+v", manifest)
	}
	if len(payload) == 0 {
		t.Fatal("payload is empty")
	}

	result, err := service.Restore(archive, "tenant-1", newMemoryTarget())
	if err != nil {
		t.Fatalf("restore: %v", err)
	}
	if result.RowCounts["students"] != 3 || result.RowCounts["invoices"] != 7 {
		t.Fatalf("row counts after restore: %+v", result.RowCounts)
	}
}

func TestTamperedPayloadIsRefused(t *testing.T) {
	service, err := NewService(testKey(t))
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	archive, _ := sealed(t, service)
	payload, _ := base64.StdEncoding.DecodeString(archive.Payload)
	payload[0] ^= 0xff
	archive.Payload = base64.StdEncoding.EncodeToString(payload)

	if _, _, err := service.Verify(archive, "tenant-1"); !errors.Is(err, ErrTampered) {
		t.Fatalf("want ErrTampered, got %v", err)
	}
	if _, err := service.Restore(archive, "tenant-1", newMemoryTarget()); !errors.Is(err, ErrTampered) {
		t.Fatalf("restore must refuse a tampered payload, got %v", err)
	}
}

func TestTamperedRowCountIsRefused(t *testing.T) {
	service, err := NewService(testKey(t))
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	archive, _ := sealed(t, service)
	archive.Manifest.RowCounts["students"] = 999

	if _, _, err := service.Verify(archive, "tenant-1"); !errors.Is(err, ErrTampered) {
		t.Fatalf("want ErrTampered, got %v", err)
	}
}

func TestTamperedSignatureIsRefused(t *testing.T) {
	service, err := NewService(testKey(t))
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	archive, _ := sealed(t, service)
	signature, _ := base64.StdEncoding.DecodeString(archive.Signature)
	signature[len(signature)-1] ^= 0x01
	archive.Signature = base64.StdEncoding.EncodeToString(signature)

	if _, _, err := service.Verify(archive, "tenant-1"); !errors.Is(err, ErrTampered) {
		t.Fatalf("want ErrTampered, got %v", err)
	}
}

func TestAnotherTenantCannotRestore(t *testing.T) {
	service, err := NewService(testKey(t))
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	archive, _ := sealed(t, service)
	if _, _, err := service.Verify(archive, "tenant-2"); !errors.Is(err, ErrTenantScope) {
		t.Fatalf("want ErrTenantScope, got %v", err)
	}
	if _, err := service.Restore(archive, "tenant-2", newMemoryTarget()); !errors.Is(err, ErrTenantScope) {
		t.Fatalf("restore must refuse another tenant, got %v", err)
	}
}

func TestRestoreRefusesMismatchedCounts(t *testing.T) {
	service, err := NewService(testKey(t))
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	archive, _ := sealed(t, service)
	// The target restores a different database shape than the manifest claims.
	target := &fixedTarget{rows: map[string]int64{"students": 1, "invoices": 7}}
	if _, err := service.Restore(archive, "tenant-1", target); !errors.Is(err, ErrRowCountMismatch) {
		t.Fatalf("want ErrRowCountMismatch, got %v", err)
	}
}

func TestShortKeyAndEmptyManifestAreRefused(t *testing.T) {
	if _, err := NewService([]byte("short")); !errors.Is(err, ErrInvalid) {
		t.Fatalf("short key must be refused, got %v", err)
	}
	service, err := NewService(testKey(t))
	if err != nil {
		t.Fatalf("service: %v", err)
	}
	if _, err := service.Seal(Manifest{TenantID: "tenant-1"}, nil); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing backup id must be refused, got %v", err)
	}
	if _, err := service.Seal(Manifest{BackupID: "bk-1", TenantID: "tenant-1", SchemaVersion: 0}, nil); !errors.Is(err, ErrInvalid) {
		t.Fatalf("bad schema version must be refused, got %v", err)
	}
}

type fixedTarget struct {
	rows map[string]int64
}

func (f *fixedTarget) RestoreTenant(string, []byte) error { return nil }
func (f *fixedTarget) CountRows(string) (map[string]int64, error) {
	return f.rows, nil
}
