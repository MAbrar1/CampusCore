// Package backup seals, verifies and restores per-tenant restore points.
//
// A restore point is an encrypted payload supplied by the platform storage
// layer plus a manifest of row counts. The manifest and payload are signed with
// HMAC-SHA256 under a backup key, so a modified count, tenant id, cursor or
// payload byte is refused before the database is touched. Restore compares the
// target counts with the manifest and fails on any difference.
package backup

import (
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// ArchiveFormat is the wire format of a per-tenant restore point.
const ArchiveFormat = "campuscore.backup.tenant.v1"

// MinimumKeyBytes is the shortest accepted HMAC key.
const MinimumKeyBytes = 32

var (
	// ErrTampered means the signature, checksum or structure did not verify.
	ErrTampered = errors.New("backup: restore point failed verification")
	// ErrTenantScope means the restore point belongs to another tenant.
	ErrTenantScope = errors.New("backup: restore point belongs to another tenant")
	// ErrRowCountMismatch means the restored data does not match the manifest.
	ErrRowCountMismatch = errors.New("backup: restored row counts differ from the manifest")
	// ErrInvalid means the caller supplied an unusable manifest or key.
	ErrInvalid = errors.New("backup: invalid restore point input")
)

// Manifest describes one restore point. It carries scope ids and counts only,
// never school data.
type Manifest struct {
	BackupID      string           `json:"backupId"`
	TenantID      string           `json:"tenantId"`
	BranchID      string           `json:"branchId,omitempty"`
	CreatedAt     time.Time        `json:"createdAt"`
	SchemaVersion int              `json:"schemaVersion"`
	Cursor        int64            `json:"cursor"`
	RowCounts     map[string]int64 `json:"rowCounts"`
	PayloadBytes  int              `json:"payloadBytes"`
	PayloadSHA256 string           `json:"payloadSha256"`
}

// Archive is the stored form: manifest, base64 payload and signature.
type Archive struct {
	Manifest  Manifest `json:"manifest"`
	Payload   string   `json:"payload"`
	Signature string   `json:"signature"`
}

// Target receives a verified restore point. Restore must be transactional: a
// failed or partial apply must leave the tenant unchanged.
type Target interface {
	RestoreTenant(tenantID string, payload []byte) error
	CountRows(tenantID string) (map[string]int64, error)
}

// RestoreResult is what a successful restore proved.
type RestoreResult struct {
	BackupID  string
	TenantID  string
	RowCounts map[string]int64
}

// Service signs and checks restore points.
type Service struct {
	key []byte
}

// NewService refuses a key shorter than MinimumKeyBytes.
func NewService(key []byte) (*Service, error) {
	if len(key) < MinimumKeyBytes {
		return nil, fmt.Errorf("%w: key must be at least %d bytes", ErrInvalid, MinimumKeyBytes)
	}
	return &Service{key: append([]byte(nil), key...)}, nil
}

// Seal writes the format, payload checksum and signature into the manifest.
func (s *Service) Seal(manifest Manifest, payload []byte) (Archive, error) {
	if manifest.BackupID == "" || manifest.TenantID == "" {
		return Archive{}, fmt.Errorf("%w: backup id and tenant id are required", ErrInvalid)
	}
	if manifest.SchemaVersion < 1 {
		return Archive{}, fmt.Errorf("%w: schema version must be >= 1", ErrInvalid)
	}
	if manifest.Cursor < 0 {
		return Archive{}, fmt.Errorf("%w: cursor must be >= 0", ErrInvalid)
	}
	if manifest.CreatedAt.IsZero() {
		manifest.CreatedAt = time.Now().UTC()
	} else {
		manifest.CreatedAt = manifest.CreatedAt.UTC()
	}
	if manifest.RowCounts == nil {
		manifest.RowCounts = map[string]int64{}
	}
	manifest.PayloadBytes = len(payload)
	manifest.PayloadSHA256 = sha256Hex(payload)

	archive := Archive{
		Manifest: manifest,
		Payload:  base64.StdEncoding.EncodeToString(payload),
	}
	signature, err := s.sign(archive.Manifest, payload)
	if err != nil {
		return Archive{}, err
	}
	archive.Signature = base64.StdEncoding.EncodeToString(signature)
	return archive, nil
}

// Verify checks the signature, payload checksum and tenant scope. It returns
// the authenticated manifest and the decoded payload.
func (s *Service) Verify(archive Archive, tenantID string) (Manifest, []byte, error) {
	if tenantID == "" {
		return Manifest{}, nil, fmt.Errorf("%w: tenant id is required", ErrInvalid)
	}
	if archive.Manifest.BackupID == "" || archive.Manifest.SchemaVersion < 1 {
		return Manifest{}, nil, ErrTampered
	}
	payload, err := base64.StdEncoding.DecodeString(archive.Payload)
	if err != nil {
		return Manifest{}, nil, ErrTampered
	}
	signature, err := base64.StdEncoding.DecodeString(archive.Signature)
	if err != nil {
		return Manifest{}, nil, ErrTampered
	}
	expected, err := s.sign(archive.Manifest, payload)
	if err != nil {
		return Manifest{}, nil, ErrTampered
	}
	if subtle.ConstantTimeCompare(expected, signature) != 1 {
		return Manifest{}, nil, ErrTampered
	}
	if len(payload) != archive.Manifest.PayloadBytes ||
		sha256Hex(payload) != archive.Manifest.PayloadSHA256 {
		return Manifest{}, nil, ErrTampered
	}
	if archive.Manifest.TenantID != tenantID {
		return Manifest{}, nil, ErrTenantScope
	}
	return archive.Manifest, payload, nil
}

// Restore verifies the archive, applies it to the target and proves that the
// tenant's row counts equal the manifest.
func (s *Service) Restore(archive Archive, tenantID string, target Target) (RestoreResult, error) {
	if target == nil {
		return RestoreResult{}, fmt.Errorf("%w: target is required", ErrInvalid)
	}
	manifest, payload, err := s.Verify(archive, tenantID)
	if err != nil {
		return RestoreResult{}, err
	}
	if err := target.RestoreTenant(tenantID, payload); err != nil {
		return RestoreResult{}, fmt.Errorf("backup: restore failed: %w", err)
	}
	counts, err := target.CountRows(tenantID)
	if err != nil {
		return RestoreResult{}, fmt.Errorf("backup: count after restore failed: %w", err)
	}
	for table, expected := range manifest.RowCounts {
		if counts[table] != expected {
			return RestoreResult{}, fmt.Errorf(
				"%w: table %s restored %d rows, the manifest says %d",
				ErrRowCountMismatch, table, counts[table], expected,
			)
		}
	}
	return RestoreResult{
		BackupID:  manifest.BackupID,
		TenantID:  manifest.TenantID,
		RowCounts: counts,
	}, nil
}

type signedManifest struct {
	Format    string           `json:"format"`
	Manifest  Manifest         `json:"manifest"`
	RowOrder  []string         `json:"rowOrder"`
	RowCounts map[string]int64 `json:"rowCounts"`
}

// sign covers the format, every manifest field and the payload bytes. Row count
// keys are written in sorted order so the bytes are stable.
func (s *Service) sign(manifest Manifest, payload []byte) ([]byte, error) {
	tables := make([]string, 0, len(manifest.RowCounts))
	for table := range manifest.RowCounts {
		tables = append(tables, table)
	}
	sortStrings(tables)
	header, err := json.Marshal(signedManifest{
		Format:    ArchiveFormat,
		Manifest:  manifest,
		RowOrder:  tables,
		RowCounts: manifest.RowCounts,
	})
	if err != nil {
		return nil, fmt.Errorf("backup: sign header: %w", err)
	}
	mac := hmac.New(sha256.New, s.key)
	mac.Write([]byte(ArchiveFormat))
	mac.Write([]byte{0})
	mac.Write(header)
	mac.Write([]byte{0})
	mac.Write(payload)
	return mac.Sum(nil), nil
}

func sha256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return fmt.Sprintf("%x", sum[:])
}

func sortStrings(values []string) {
	for i := 1; i < len(values); i++ {
		for j := i; j > 0 && values[j] < values[j-1]; j-- {
			values[j], values[j-1] = values[j-1], values[j]
		}
	}
}
