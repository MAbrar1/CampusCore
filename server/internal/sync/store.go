package syncapi

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	stdsync "sync"
	"time"

	"campuscore/server/internal/syncproc"
)

// Dispositions returned by POST /v1/sync/push. They are uppercase on the wire, as
// contracts/openapi.yaml defines, and distinct from the lowercase core vocabulary.
const (
	DispositionAccepted      = "ACCEPTED"
	DispositionDuplicate     = "DUPLICATE"
	DispositionRejected      = "REJECTED"
	DispositionConflict      = "CONFLICT"
	DispositionNeedsApproval = "NEEDS_APPROVAL"
	DispositionRetry         = "RETRY"
)

var (
	// ErrNoStore means the store was not configured.
	ErrNoStore = errors.New("sync: no store configured")
	// ErrDuplicateOperation means a commit tried to write the same operation twice.
	ErrDuplicateOperation = errors.New("sync: operation already in the inbox")
)

// Record is one durable inbox row: the acknowledged outcome of one operation.
//
// A record is written only after the operation was processed, and it is never
// updated. A replay is answered from it, so the business effect is applied once.
type Record struct {
	OperationID    string
	BranchID       string
	DeviceID       string
	DeviceSequence int64
	ActorID        string
	EntityType     string
	EntityID       string
	OperationType  string
	PayloadJSON    []byte
	PayloadSHA256  [32]byte
	Disposition    string
	ErrorCode      string
	Revision       int64
	CommitIndex    int64
}

// Change is one accepted operation as the pull stream returns it.
type Change struct {
	OperationID   string
	BranchID      string
	EntityType    string
	EntityID      string
	OperationType string
	Payload       map[string]any
	Revision      int64
	CommitIndex   int64
}

// PayloadHex is the lowercase hex form of the verified payload hash.
func (r Record) PayloadHex() string {
	return hex.EncodeToString(r.PayloadSHA256[:])
}

// Store persists the inbox and gives back the state a processor needs to resume.
type Store interface {
	// Recall returns the rows already stored for these operation ids, keyed by id.
	// Unknown ids are absent, not an error.
	Recall(ctx context.Context, tenantID string, operationIDs []string) (map[string]Record, error)
	// State returns the durable sequence, version and commit counters of a tenant.
	State(ctx context.Context, tenantID string) (syncproc.State, error)
	// Commit writes all records in one transaction. Either every row lands or none.
	Commit(ctx context.Context, tenantID string, records []Record) error
	// DeviceActive reports whether the device is enrolled and not revoked for the tenant.
	DeviceActive(ctx context.Context, tenantID, deviceID string) (bool, error)
	// PullChanges returns accepted changes after a commit index, in commit order.
	// An empty branches slice means every branch of the tenant.
	PullChanges(ctx context.Context, tenantID string, branches []string, after int64, limit int) ([]Change, error)
	// MaxCommit is the tenant's current commit high-water mark.
	MaxCommit(ctx context.Context, tenantID string) (int64, error)
	// ProjectionStudents returns active students after a (updated_at, id) cursor.
	// An empty branchID means every branch of the tenant.
	ProjectionStudents(ctx context.Context, tenantID, branchID string, after time.Time, afterID string, limit int) ([]ProjectedStudent, error)
}

// MemoryStore is the test and single-process store. It has the same rules as the
// PostgreSQL store: an operation id is written once, and only accepted operations
// advance the device sequence, entity revision and commit index.
type MemoryStore struct {
	// Students is the projection a test can seed. Money is not projected here.
	Students  []ProjectedStudent
	mu        stdsync.Mutex
	records   map[string]Record // tenant\x00operation
	sequences map[string]int64  // tenant\x00device
	versions  map[string]int64  // tenant\x00type\x00id
	commit    int64
	devices   map[string]struct{} // tenant\x00device
	anyDevice bool
}

// NewMemoryStore returns a store that accepts the listed tenant/device pairs. With no
// devices it accepts any device, which keeps unit tests about sync policy short.
func NewMemoryStore(tenantDevices ...string) *MemoryStore {
	m := &MemoryStore{
		records:   make(map[string]Record),
		sequences: make(map[string]int64),
		versions:  make(map[string]int64),
		devices:   make(map[string]struct{}, len(tenantDevices)),
		anyDevice: len(tenantDevices) == 0,
	}
	for _, pair := range tenantDevices {
		m.devices[pair] = struct{}{}
	}
	return m
}

func memoryKey(parts ...string) string { return strings.Join(parts, "\x00") }

// Records returns a copy of the stored rows, for assertions in tests.
func (m *MemoryStore) Records() []Record {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Record, 0, len(m.records))
	for _, r := range m.records {
		out = append(out, r)
	}
	return out
}

func (m *MemoryStore) Recall(_ context.Context, tenantID string, ids []string) (map[string]Record, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make(map[string]Record, len(ids))
	for _, id := range ids {
		if row, ok := m.records[memoryKey(tenantID, id)]; ok {
			out[id] = row
		}
	}
	return out, nil
}

func (m *MemoryStore) State(_ context.Context, tenantID string) (syncproc.State, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	state := syncproc.State{
		LastSequence: make(map[string]int64),
		Versions:     make(map[string]int64),
		CommitIndex:  m.commit,
	}
	for key, seq := range m.sequences {
		parts := strings.Split(key, "\x00")
		if len(parts) == 2 && parts[0] == tenantID {
			state.LastSequence[syncproc.Key(tenantID, parts[1])] = seq
		}
	}
	for key, version := range m.versions {
		parts := strings.Split(key, "\x00")
		if len(parts) == 3 && parts[0] == tenantID {
			state.Versions[syncproc.Key(tenantID, parts[1], parts[2])] = version
		}
	}
	return state, nil
}

func (m *MemoryStore) Commit(_ context.Context, tenantID string, records []Record) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, r := range records {
		key := memoryKey(tenantID, r.OperationID)
		if _, exists := m.records[key]; exists {
			return fmt.Errorf("%w: %s", ErrDuplicateOperation, r.OperationID)
		}
	}
	for _, r := range records {
		m.records[memoryKey(tenantID, r.OperationID)] = r
		if r.Disposition != DispositionAccepted {
			continue
		}
		seqKey := memoryKey(tenantID, r.DeviceID)
		if r.DeviceSequence > m.sequences[seqKey] {
			m.sequences[seqKey] = r.DeviceSequence
		}
		versionKey := memoryKey(tenantID, r.EntityType, r.EntityID)
		if r.Revision > m.versions[versionKey] {
			m.versions[versionKey] = r.Revision
		}
		if r.CommitIndex > m.commit {
			m.commit = r.CommitIndex
		}
	}
	return nil
}

func (m *MemoryStore) PullChanges(_ context.Context, tenantID string, branches []string, after int64, limit int) ([]Change, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	allowed := make(map[string]struct{}, len(branches))
	for _, branch := range branches {
		allowed[branch] = struct{}{}
	}
	rows := make([]Record, 0, len(m.records))
	for key, row := range m.records {
		if !strings.HasPrefix(key, tenantID+"\x00") || row.Disposition != DispositionAccepted || row.CommitIndex <= after {
			continue
		}
		if len(allowed) > 0 {
			if _, ok := allowed[row.BranchID]; !ok {
				continue
			}
		}
		rows = append(rows, row)
	}
	sortRecords(rows)
	if len(rows) > limit {
		rows = rows[:limit]
	}
	changes := make([]Change, 0, len(rows))
	for _, row := range rows {
		var payload map[string]any
		if len(row.PayloadJSON) > 0 {
			_ = json.Unmarshal(row.PayloadJSON, &payload)
		}
		if payload == nil {
			payload = map[string]any{}
		}
		changes = append(changes, Change{
			OperationID: row.OperationID, BranchID: row.BranchID, EntityType: row.EntityType,
			EntityID: row.EntityID, OperationType: row.OperationType, Payload: payload,
			Revision: row.Revision, CommitIndex: row.CommitIndex,
		})
	}
	return changes, nil
}

func (m *MemoryStore) MaxCommit(_ context.Context, _ string) (int64, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.commit, nil
}

// ProjectionStudents filters the seeded students by branch and cursor. The real
// store reads school.students; this one only exists so route tests stay short.
func (m *MemoryStore) ProjectionStudents(_ context.Context, _ string, branchID string, after time.Time, afterID string, limit int) ([]ProjectedStudent, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	rows := make([]ProjectedStudent, 0, len(m.Students))
	for _, row := range m.Students {
		if branchID != "" && row.BranchID != branchID {
			continue
		}
		if !after.IsZero() {
			if row.UpdatedAt.Before(after) {
				continue
			}
			if row.UpdatedAt.Equal(after) && row.ID <= afterID {
				continue
			}
		}
		rows = append(rows, row)
	}
	sort.Slice(rows, func(i, j int) bool {
		if rows[i].UpdatedAt.Equal(rows[j].UpdatedAt) {
			return rows[i].ID < rows[j].ID
		}
		return rows[i].UpdatedAt.Before(rows[j].UpdatedAt)
	})
	if len(rows) > limit {
		rows = rows[:limit]
	}
	return rows, nil
}

func sortRecords(rows []Record) {
	sort.Slice(rows, func(i, j int) bool {
		if rows[i].CommitIndex == rows[j].CommitIndex {
			return rows[i].OperationID < rows[j].OperationID
		}
		return rows[i].CommitIndex < rows[j].CommitIndex
	})
}

func (m *MemoryStore) DeviceActive(_ context.Context, tenantID, deviceID string) (bool, error) {
	if m.anyDevice {
		return true, nil
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	_, ok := m.devices[memoryKey(tenantID, deviceID)]
	return ok, nil
}
