package edge

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Operation is forwarded unchanged. The JSON tags match the cloud push contract, so the
// edge never rewrites an operation on its way through.
type Operation struct {
	OperationID    string          `json:"operationId"`
	BranchID       string          `json:"branchId"`
	ActorID        string          `json:"actorId"`
	EntityType     string          `json:"entityType"`
	EntityID       string          `json:"entityId"`
	OperationType  string          `json:"operationType"`
	BaseRevision   int64           `json:"baseRevision"`
	SchemaVersion  int             `json:"schemaVersion"`
	DeviceSequence int64           `json:"deviceSequence"`
	PayloadHash    string          `json:"payloadHash"`
	Payload        json.RawMessage `json:"payload"`
}

// Record is one durable edge acceptance. Cloud fields fill in after relay.
type Record struct {
	TenantID         string    `json:"tenantId"`
	DeviceID         string    `json:"deviceId"`
	Operation        Operation `json:"operation"`
	ReceivedAt       time.Time `json:"receivedAt"`
	Forwarded        bool      `json:"forwarded"`
	CloudDisposition string    `json:"cloudDisposition,omitempty"`
	CloudReceipt     string    `json:"cloudReceipt,omitempty"`
}

type journalLine struct {
	Kind   string  `json:"kind"`
	Record *Record `json:"record,omitempty"`
	Ack    *ack    `json:"ack,omitempty"`
}

type ack struct {
	OperationID      string `json:"operationId"`
	CloudDisposition string `json:"cloudDisposition"`
	CloudReceipt     string `json:"cloudReceipt"`
}

// Store is an append-only journal with an in-memory index. Every accepted operation is
// fsynced before Push answers, so a restart or power loss cannot lose an accepted
// operation. The journal is the source of truth; reopen replays it.
type Store struct {
	path string
	mu   sync.Mutex
	file *os.File

	records map[string]*Record
	order   []string
}

// OpenStore opens or creates the journal at path and replays it.
func OpenStore(path string) (*Store, error) {
	if strings.TrimSpace(path) == "" {
		return nil, errors.New("edge: store path is empty")
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o750); err != nil {
		return nil, fmt.Errorf("edge: create store directory: %w", err)
	}
	s := &Store{path: path, records: map[string]*Record{}}
	if err := s.replay(); err != nil {
		return nil, err
	}
	file, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return nil, fmt.Errorf("edge: open store: %w", err)
	}
	s.file = file
	return s, nil
}

// replay loads the journal. A torn final line (crash during append) is discarded; any
// other malformed line refuses the open, because silently skipping accepted work is worse
// than refusing to start.
func (s *Store) replay() error {
	file, err := os.Open(s.path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("edge: read store: %w", err)
	}
	defer file.Close()

	reader := bufio.NewReader(file)
	lineNo := 0
	for {
		line, readErr := reader.ReadBytes('\n')
		if len(strings.TrimSpace(string(line))) > 0 {
			lineNo++
			var parsed journalLine
			if err := json.Unmarshal(line, &parsed); err != nil {
				if errors.Is(readErr, io.EOF) {
					// Torn last write; it was never acknowledged.
					break
				}
				return fmt.Errorf("edge: journal line %d: %w", lineNo, err)
			}
			s.apply(parsed)
		}
		if readErr != nil {
			if errors.Is(readErr, io.EOF) {
				return nil
			}
			return fmt.Errorf("edge: read store: %w", readErr)
		}
	}
	return nil
}

func (s *Store) apply(line journalLine) {
	switch line.Kind {
	case "op":
		if line.Record == nil || line.Record.Operation.OperationID == "" {
			return
		}
		id := line.Record.Operation.OperationID
		if _, exists := s.records[id]; exists {
			return
		}
		copied := *line.Record
		s.records[id] = &copied
		s.order = append(s.order, id)
	case "ack":
		if line.Ack == nil {
			return
		}
		record, ok := s.records[line.Ack.OperationID]
		if !ok {
			return
		}
		record.Forwarded = true
		record.CloudDisposition = line.Ack.CloudDisposition
		record.CloudReceipt = line.Ack.CloudReceipt
	}
}

// Accept stores the operations once and returns the records in request order. A known
// operation is returned as stored; it is not appended twice.
func (s *Store) Accept(tenantID, deviceID string, ops []Operation) ([]*Record, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	now := time.Now().UTC()
	out := make([]*Record, 0, len(ops))
	for _, op := range ops {
		if existing, ok := s.records[op.OperationID]; ok {
			out = append(out, existing)
			continue
		}
		record := &Record{
			TenantID:   tenantID,
			DeviceID:   deviceID,
			Operation:  op,
			ReceivedAt: now,
		}
		if err := s.append(journalLine{Kind: "op", Record: record}); err != nil {
			return nil, err
		}
		s.records[op.OperationID] = record
		s.order = append(s.order, op.OperationID)
		out = append(out, record)
	}
	return out, nil
}

// Pending returns not-yet-forwarded records, oldest first.
func (s *Store) Pending(limit int) []*Record {
	s.mu.Lock()
	defer s.mu.Unlock()
	if limit <= 0 {
		limit = len(s.order)
	}
	out := make([]*Record, 0, limit)
	for _, id := range s.order {
		record := s.records[id]
		if record != nil && !record.Forwarded {
			out = append(out, record)
			if len(out) >= limit {
				break
			}
		}
	}
	return out
}

// MarkForwarded records the cloud outcome durably. A restart keeps the ack.
func (s *Store) MarkForwarded(operationID, disposition, receipt string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	record, ok := s.records[operationID]
	if !ok || record.Forwarded {
		return nil
	}
	line := journalLine{Kind: "ack", Ack: &ack{
		OperationID:      operationID,
		CloudDisposition: disposition,
		CloudReceipt:     receipt,
	}}
	if err := s.append(line); err != nil {
		return err
	}
	s.apply(line)
	return nil
}

func (s *Store) append(line journalLine) error {
	encoded, err := json.Marshal(line)
	if err != nil {
		return fmt.Errorf("edge: encode journal: %w", err)
	}
	encoded = append(encoded, '\n')
	if _, err := s.file.Write(encoded); err != nil {
		return fmt.Errorf("edge: write journal: %w", err)
	}
	if err := s.file.Sync(); err != nil {
		return fmt.Errorf("edge: sync journal: %w", err)
	}
	return nil
}

// PendingCount reports the number of unforwarded operations.
func (s *Store) PendingCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	count := 0
	for _, record := range s.records {
		if !record.Forwarded {
			count++
		}
	}
	return count
}

func (s *Store) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.file == nil {
		return nil
	}
	err := s.file.Close()
	s.file = nil
	return err
}
