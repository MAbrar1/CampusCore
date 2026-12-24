// Package edge implements the branch Edge Node: it accepts device pushes durably,
// forwards them unchanged to the cloud and signs its own receipts.
//
// The Edge never invents authority. It does not apply operations, does not change a
// payload or an identifier, and does not issue a receipt that claims cloud acceptance.
// A cloud disposition replaces the edge receipt only after the cloud answered.
package edge

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"time"

	"campuscore/server/internal/sync"
)

const (
	edgeReceiptPrefix = "edge1"
	storedDisposition = "stored_edge"
	relayBatch        = 50
)

// Mode is the degraded-mode ladder, most authoritative first.
type Mode string

const (
	ModeCloud Mode = "cloud"
	ModeEdge  Mode = "edge"
	ModePeer  Mode = "peer"
	ModeLocal Mode = "local"
)

// Ladder picks the best reachable path. Local only is always available: a device without
// any network keeps working against its own outbox.
func Ladder(cloudReachable, edgeAvailable, peerAvailable bool) Mode {
	switch {
	case cloudReachable:
		return ModeCloud
	case edgeAvailable:
		return ModeEdge
	case peerAvailable:
		return ModePeer
	default:
		return ModeLocal
	}
}

// CloudResult is one outcome the cloud returned for a forwarded operation.
type CloudResult struct {
	OperationID string
	Disposition string
	Receipt     string
}

// Forwarder sends operations to the cloud. Implementations must send them unchanged.
type Forwarder interface {
	Push(ctx context.Context, tenantID, deviceID string, ops []Operation) ([]CloudResult, error)
}

type Result struct {
	OperationID string `json:"operationId"`
	Disposition string `json:"disposition"`
	Receipt     string `json:"receipt,omitempty"`
}

type Status struct {
	NodeID         string `json:"nodeId,omitempty"`
	Mode           Mode   `json:"mode"`
	Pending        int    `json:"pending"`
	CloudReachable bool   `json:"cloudReachable"`
	EdgeAvailable  bool   `json:"edgeAvailable"`
	PeerAvailable  bool   `json:"peerAvailable"`
}

type Service struct {
	Store     *Store
	Signer    syncapi.ReceiptSigner
	Forwarder Forwarder
	NodeID    string
	Logger    *slog.Logger

	mu             sync.Mutex
	cloudReachable bool
	lastRelayAt    time.Time
}

func NewService(store *Store, signer syncapi.ReceiptSigner, forwarder Forwarder, nodeID string, logger *slog.Logger) (*Service, error) {
	if store == nil {
		return nil, errors.New("edge: a store is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Service{
		Store:     store,
		Signer:    signer,
		Forwarder: forwarder,
		NodeID:    strings.TrimSpace(nodeID),
		Logger:    logger,
	}, nil
}

// Push stores the batch durably and answers each operation with an edge receipt. It does
// not wait for the cloud: the relay loop sends when the WAN is up.
func (s *Service) Push(_ context.Context, tenantID, deviceID string, ops []Operation) ([]Result, error) {
	if s.Signer == nil {
		return nil, errors.New("edge: receipt signing is not configured")
	}
	if strings.TrimSpace(tenantID) == "" || strings.TrimSpace(deviceID) == "" {
		return nil, errors.New("edge: tenant and device are required")
	}
	if len(ops) == 0 {
		return nil, errors.New("edge: the batch is empty")
	}
	for _, op := range ops {
		if strings.TrimSpace(op.OperationID) == "" {
			return nil, fmt.Errorf("edge: operation id is required")
		}
		if len(op.Payload) > 0 && !json.Valid(op.Payload) {
			return nil, fmt.Errorf("edge: operation %s has invalid payload JSON", op.OperationID)
		}
	}

	records, err := s.Store.Accept(tenantID, deviceID, ops)
	if err != nil {
		return nil, err
	}
	results := make([]Result, 0, len(records))
	for _, record := range records {
		if record.Forwarded {
			results = append(results, Result{
				OperationID: record.Operation.OperationID,
				Disposition: record.CloudDisposition,
				Receipt:     record.CloudReceipt,
			})
			continue
		}
		results = append(results, Result{
			OperationID: record.Operation.OperationID,
			Disposition: storedDisposition,
			Receipt:     s.receipt(tenantID, record.Operation),
		})
	}
	return results, nil
}

// Relay forwards pending operations in tenant/device batches. A batch that fails stays
// pending; the next call retries it with the same operation ids, so the cloud dedupes.
func (s *Service) Relay(ctx context.Context) (int, error) {
	if s.Forwarder == nil {
		return 0, errors.New("edge: cloud forwarding is not configured")
	}
	pending := s.Store.Pending(relayBatch)
	if len(pending) == 0 {
		s.setCloudReachable(true)
		return 0, nil
	}

	type key struct{ tenant, device string }
	batches := map[key][]*Record{}
	order := make([]key, 0, len(pending))
	for _, record := range pending {
		k := key{record.TenantID, record.DeviceID}
		if _, ok := batches[k]; !ok {
			order = append(order, k)
		}
		batches[k] = append(batches[k], record)
	}

	forwarded := 0
	for _, k := range order {
		records := batches[k]
		ops := make([]Operation, 0, len(records))
		for _, record := range records {
			ops = append(ops, record.Operation)
		}
		results, err := s.Forwarder.Push(ctx, k.tenant, k.device, ops)
		if err != nil {
			s.setCloudReachable(false)
			return forwarded, fmt.Errorf("edge: relay failed: %w", err)
		}
		s.setCloudReachable(true)
		byID := map[string]CloudResult{}
		for _, result := range results {
			byID[result.OperationID] = result
		}
		for _, record := range records {
			result, ok := byID[record.Operation.OperationID]
			if !ok || result.Disposition == "" {
				continue
			}
			if err := s.Store.MarkForwarded(result.OperationID, result.Disposition, result.Receipt); err != nil {
				return forwarded, err
			}
			forwarded++
		}
	}
	return forwarded, nil
}

// RunRelay retries on a fixed interval until ctx ends.
func (s *Service) RunRelay(ctx context.Context, interval time.Duration) {
	if interval <= 0 {
		interval = 30 * time.Second
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if _, err := s.Relay(ctx); err != nil {
				s.Logger.Warn("edge relay failed", "error", err)
			}
		}
	}
}

func (s *Service) Status() Status {
	s.mu.Lock()
	cloudReachable := s.cloudReachable
	s.mu.Unlock()
	return Status{
		NodeID:         s.NodeID,
		Mode:           Ladder(cloudReachable, true, false),
		Pending:        s.Store.PendingCount(),
		CloudReachable: cloudReachable,
		EdgeAvailable:  true,
		PeerAvailable:  false,
	}
}

func (s *Service) setCloudReachable(reachable bool) {
	s.mu.Lock()
	s.cloudReachable = reachable
	s.lastRelayAt = time.Now().UTC()
	s.mu.Unlock()
}

// receipt is deterministic for one stored operation, so a device that retries receives
// the same receipt. It signs an edge receipt, never a cloud claim.
func (s *Service) receipt(tenantID string, op Operation) string {
	claims, err := json.Marshal(map[string]any{
		"tenantId":    tenantID,
		"operationId": op.OperationID,
		"disposition": storedDisposition,
		"payloadHash": op.PayloadHash,
		"nodeId":      s.NodeID,
	})
	if err != nil {
		return ""
	}
	signature := s.Signer.Sign(claims)
	return strings.Join([]string{
		edgeReceiptPrefix,
		s.Signer.KeyID(),
		base64.RawURLEncoding.EncodeToString(claims),
		base64.RawURLEncoding.EncodeToString(signature),
	}, ".")
}

// VerifyReceipt checks an edge receipt with the same signer. It is used by tests and by
// the diagnostics screen.
func (s *Service) VerifyReceipt(receipt string) (map[string]any, bool) {
	parts := strings.Split(receipt, ".")
	if len(parts) != 4 || parts[0] != edgeReceiptPrefix {
		return nil, false
	}
	claims, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return nil, false
	}
	signature, err := base64.RawURLEncoding.DecodeString(parts[3])
	if err != nil {
		return nil, false
	}
	expected := s.Signer.Sign(claims)
	if subtle.ConstantTimeCompare(expected, signature) != 1 {
		return nil, false
	}
	var decoded map[string]any
	if err := json.Unmarshal(claims, &decoded); err != nil {
		return nil, false
	}
	return decoded, true
}

// PayloadDigest is a helper for tests and diagnostics.
func PayloadDigest(payload []byte) string {
	sum := sha256.Sum256(payload)
	return hex.EncodeToString(sum[:])
}
