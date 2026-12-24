// Package syncapi implements POST /v1/sync/push: at-least-once transport over the
// syncproc core, with a durable inbox row and a signed receipt per operation.
//
// The endpoint does not apply domain effects yet. It validates the envelope, enforces
// tenant, branch, device and actor scope, decides the conflict outcome with the same
// policy the server applies to synced data, and records the accepted operation once.
// Domain handlers will apply the accepted payload in the same transaction when their
// feature lands; the inbox row is what makes the retry safe.
package syncapi

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"

	"campuscore/server/internal/fees"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/syncproc"
)

const (
	defaultMaxBatch  = 100
	maxBodyBytes     = 1 << 20
	supportedSchema  = 1
	receiptPrefix    = "ccr1"
	receiptKeyEnv    = "CAMPUSCORE_RECEIPT_SIGNING_KEY"
	receiptKeyIDEnv  = "CAMPUSCORE_RECEIPT_KEY_ID"
	receiptKeyIDName = "receipt-v1"
)

// ReceiptSigner signs the acknowledgement of one operation.
type ReceiptSigner interface {
	KeyID() string
	Sign(payload []byte) []byte
}

// HMACSigner is an HMAC-SHA256 receipt signer.
type HMACSigner struct {
	Kid string
	Key []byte
}

func NewHMACSigner(kid string, key []byte) (*HMACSigner, error) {
	if len(key) == 0 {
		return nil, errors.New("sync: receipt signing key is empty")
	}
	if strings.TrimSpace(kid) == "" {
		kid = receiptKeyIDName
	}
	return &HMACSigner{Kid: strings.TrimSpace(kid), Key: key}, nil
}

func (h *HMACSigner) KeyID() string {
	if h == nil || strings.TrimSpace(h.Kid) == "" {
		return receiptKeyIDName
	}
	return h.Kid
}

func (h *HMACSigner) Sign(payload []byte) []byte {
	mac := hmac.New(sha256.New, h.Key)
	mac.Write(payload)
	return mac.Sum(nil)
}

// PushRequest is the body of POST /v1/sync/push.
type PushRequest struct {
	TenantID   string          `json:"tenantId"`
	DeviceID   string          `json:"deviceId"`
	Operations []PushOperation `json:"operations"`
}

// PushOperation is one local operation. DeviceSequence is optional in the first
// contract revision; when present it is checked for gaps against the stored state.
type PushOperation struct {
	OperationID    string         `json:"operationId"`
	BranchID       string         `json:"branchId"`
	ActorID        string         `json:"actorId"`
	EntityType     string         `json:"entityType"`
	EntityID       string         `json:"entityId"`
	OperationType  string         `json:"operationType"`
	BaseRevision   int64          `json:"baseRevision"`
	SchemaVersion  int            `json:"schemaVersion"`
	DeviceSequence int64          `json:"deviceSequence"`
	PayloadHash    string         `json:"payloadHash"`
	Payload        map[string]any `json:"payload"`
}

// Result is one entry of the response.
type Result struct {
	OperationID string `json:"operationId"`
	Disposition string `json:"disposition"`
	CommitIndex int64  `json:"commitIndex,omitempty"`
	Revision    int64  `json:"revision"`
	ErrorCode   string `json:"errorCode,omitempty"`
	Receipt     string `json:"receipt,omitempty"`
}

// Service holds the push rules and the store. It is safe for concurrent use.
type Service struct {
	Store    Store
	Signer   ReceiptSigner
	MaxBatch int
	Logger   *slog.Logger
}

// Server mounts the route.
type Server struct {
	svc *Service
	log *slog.Logger
}

func NewServer(store Store, signer ReceiptSigner, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, errors.New("sync: a store is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	svc := &Service{Store: store, Signer: signer, MaxBatch: defaultMaxBatch, Logger: logger}
	return &Server{svc: svc, log: logger}, nil
}

func (s *Server) Service() *Service { return s.svc }

func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/sync/push", s.push)
	mux.HandleFunc("POST /v1/sync/pull", s.pull)
	mux.HandleFunc("GET /v1/sync/projection/students", s.projectionStudents)
}

func (s *Server) push(w http.ResponseWriter, r *http.Request) {
	if s.svc.Signer == nil {
		writeProblem(w, http.StatusServiceUnavailable, "receipt_signing_not_configured",
			"Receipt signing is not configured on this server.")
		return
	}
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return
	}
	if p.Platform {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A platform principal cannot push tenant operations.")
		return
	}

	var req PushRequest
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return
	}

	req.TenantID = strings.TrimSpace(req.TenantID)
	req.DeviceID = strings.TrimSpace(req.DeviceID)
	if !isUUID(req.TenantID) || !isUUID(req.DeviceID) {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "tenantId and deviceId must be UUIDs.")
		return
	}
	if p.TenantID != req.TenantID {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "The token is not valid for this tenant.")
		return
	}
	if len(req.Operations) == 0 || len(req.Operations) > s.svc.MaxBatch {
		writeProblem(w, http.StatusBadRequest, "invalid_batch",
			fmt.Sprintf("operations must contain between 1 and %d entries.", s.svc.MaxBatch))
		return
	}
	active, err := s.svc.Store.DeviceActive(r.Context(), req.TenantID, req.DeviceID)
	if err != nil {
		s.log.Error("sync device lookup failed", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
		return
	}
	if !active {
		writeProblem(w, http.StatusForbidden, "device_denied",
			"The device is not enrolled and active for this tenant.")
		return
	}

	results, err := s.svc.Push(r.Context(), p, req)
	if err != nil {
		if errors.Is(err, fees.ErrClosedDay) {
			// The whole batch rolled back, so nothing is half-posted. The device can
			// show this and correct the record instead of retrying blindly.
			writeProblem(w, http.StatusConflict, "closed_day",
				"The cash day for that payment is closed. Correct it with a reversal, or reopen the day.")
			return
		}
		s.log.Error("sync push failed", "tenant", req.TenantID, "device", req.DeviceID, "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"results": results})
}

// Push validates the batch, answers known operations from the inbox and processes the
// rest with the conflict policy. One store commit writes every new durable outcome.
func (s *Service) Push(ctx context.Context, p *httpx.Principal, req PushRequest) ([]Result, error) {
	if s.Signer == nil {
		return nil, errors.New("sync: receipt signer is not configured")
	}
	known, err := s.Store.Recall(ctx, req.TenantID, operationIDs(req.Operations))
	if err != nil {
		return nil, err
	}

	needsState := false
	for _, op := range req.Operations {
		if _, ok := known[op.OperationID]; !ok {
			needsState = true
			break
		}
	}

	var processor *syncproc.Processor
	if needsState {
		state, err := s.Store.State(ctx, req.TenantID)
		if err != nil {
			return nil, err
		}
		processor = syncproc.NewFromState(state)
	}

	results := make([]Result, 0, len(req.Operations))
	pending := make([]Record, 0, len(req.Operations))

	for _, op := range req.Operations {
		op.OperationID = strings.TrimSpace(op.OperationID)
		op.BranchID = strings.TrimSpace(op.BranchID)
		op.ActorID = strings.TrimSpace(op.ActorID)
		op.EntityType = strings.TrimSpace(op.EntityType)
		op.EntityID = strings.TrimSpace(op.EntityID)
		op.OperationType = strings.TrimSpace(strings.ToLower(op.OperationType))
		op.PayloadHash = strings.ToLower(strings.TrimSpace(op.PayloadHash))

		if row, ok := known[op.OperationID]; ok {
			result := Result{
				OperationID: op.OperationID,
				Revision:    row.Revision,
				CommitIndex: row.CommitIndex,
			}
			if row.PayloadHex() != op.PayloadHash {
				result.Disposition = DispositionRejected
				result.ErrorCode = "payload_mismatch"
			} else {
				result.Disposition = DispositionDuplicate
				result.ErrorCode = row.ErrorCode
			}
			result.Receipt = s.receipt(req.TenantID, result, row.PayloadHex())
			results = append(results, result)
			continue
		}

		hashed := payloadHash(op.Payload)
		problem := validateOperation(p, op, hashed)
		if problem != "" {
			result := Result{
				OperationID: op.OperationID,
				Disposition: DispositionRejected,
				ErrorCode:   problem,
			}
			result.Receipt = s.receipt(req.TenantID, result, hashedHex(hashed))
			results = append(results, result)
			// A permanent rejection is durable, so a retry cannot flip it to accepted.
			pending = append(pending, recordFor(req, op, hashed, result, 0))
			continue
		}

		outcome := processor.Process([]syncproc.Operation{{
			ID:             op.OperationID,
			IdempotencyKey: op.OperationID,
			Tenant:         req.TenantID,
			Branch:         op.BranchID,
			Device:         req.DeviceID,
			Actor:          p.Subject,
			EntityType:     op.EntityType,
			EntityID:       op.EntityID,
			Action:         op.OperationType,
			BaseVersion:    op.BaseRevision,
			DeviceSeq:      op.DeviceSequence,
			PayloadHash:    hashedHex(hashed),
		}})[0]

		result := Result{
			OperationID: op.OperationID,
			Revision:    outcome.Version,
			CommitIndex: outcome.CommitIndex,
		}
		switch outcome.Disposition {
		case syncproc.Accepted:
			result.Disposition = DispositionAccepted
		case syncproc.Duplicate:
			result.Disposition = DispositionDuplicate
		case syncproc.Rejected:
			result.Disposition = DispositionRejected
		case syncproc.Conflict:
			result.Disposition = DispositionConflict
		case syncproc.NeedsApproval:
			result.Disposition = DispositionNeedsApproval
		default:
			result.Disposition = DispositionRetry
			result.CommitIndex = 0
		}
		result.ErrorCode = outcome.ErrCode

		if result.Disposition != DispositionRetry {
			sequence := op.DeviceSequence
			if result.Disposition != DispositionAccepted {
				// A refused operation must not reserve a sequence number; the client
				// will send the corrected operation with the same device sequence.
				sequence = 0
			}
			pending = append(pending, recordFor(req, op, hashed, result, sequence))
		}
		if result.Disposition != DispositionRetry {
			result.Receipt = s.receipt(req.TenantID, result, hashedHex(hashed))
		}
		results = append(results, result)
	}

	if len(pending) > 0 {
		if err := s.Store.Commit(ctx, req.TenantID, pending); err != nil {
			return nil, err
		}
	}
	if s.Logger != nil {
		s.Logger.Info("sync push", "tenant", req.TenantID, "device", req.DeviceID,
			"operations", len(req.Operations), "stored", len(pending))
	}
	return results, nil
}

func recordFor(req PushRequest, op PushOperation, hashed [32]byte, result Result, sequence int64) Record {
	payload := op.Payload
	if payload == nil {
		payload = map[string]any{}
	}
	payloadJSON, err := json.Marshal(payload)
	if err != nil {
		payloadJSON = []byte("{}")
	}
	return Record{
		OperationID:    op.OperationID,
		BranchID:       op.BranchID,
		DeviceID:       req.DeviceID,
		DeviceSequence: sequence,
		ActorID:        op.ActorID,
		EntityType:     op.EntityType,
		EntityID:       op.EntityID,
		OperationType:  op.OperationType,
		PayloadJSON:    payloadJSON,
		PayloadSHA256:  hashed,
		Disposition:    result.Disposition,
		ErrorCode:      result.ErrorCode,
		Revision:       result.Revision,
		CommitIndex:    result.CommitIndex,
	}
}

// validateOperation returns a stable error code, or "" when the envelope is valid.
func validateOperation(p *httpx.Principal, op PushOperation, hashed [32]byte) string {
	switch {
	case !isUUID(op.OperationID), !isUUID(op.BranchID), !isUUID(op.ActorID):
		return "invalid_operation"
	case op.EntityType == "", op.EntityID == "":
		return "invalid_operation"
	case op.OperationType != "create" && op.OperationType != "update" &&
		op.OperationType != "append" && op.OperationType != "tombstone":
		return "invalid_operation"
	case isAppendOnly(op.EntityType) && op.OperationType == "update":
		return "append_only_update"
	case op.SchemaVersion != supportedSchema:
		return "unsupported_schema_version"
	case op.BaseRevision < 0, op.DeviceSequence < 0:
		return "invalid_operation"
	case len(op.PayloadHash) != 64:
		return "invalid_payload_hash"
	case op.PayloadHash != hashedHex(hashed):
		return "payload_mismatch"
	case op.ActorID != p.Subject:
		return "actor_mismatch"
	case !branchAllowed(p, op.BranchID):
		return "branch_scope"
	}
	return ""
}

// branchAllowed applies the verified token's branch list. A token without a branch
// list is tenant-wide; a list is authoritative and a mismatch is refused.
func branchAllowed(p *httpx.Principal, branchID string) bool {
	if p.Admin || len(p.Branches) == 0 {
		return true
	}
	for _, branch := range p.Branches {
		if strings.EqualFold(strings.TrimSpace(branch), "*") || branch == branchID {
			return true
		}
	}
	return false
}

// isAppendOnly mirrors the server conflict policy. An append-only entity records a
// new event; editing an old one is refused even before the processor sees it.
func isAppendOnly(entityType string) bool {
	class, known := syncproc.Policy[entityType]
	return known && class == syncproc.AppendOnly
}

func payloadHash(payload map[string]any) [32]byte {
	if payload == nil {
		payload = map[string]any{}
	}
	// encoding/json sorts map keys, so the bytes do not depend on insertion order.
	bytes, err := json.Marshal(payload)
	if err != nil {
		// Values decoded from JSON are always encodable; this keeps the hash stable
		// even if a future caller passes something else.
		bytes = []byte("{}")
	}
	return sha256.Sum256(bytes)
}

func hashedHex(sum [32]byte) string { return hex.EncodeToString(sum[:]) }

func operationIDs(ops []PushOperation) []string {
	ids := make([]string, 0, len(ops))
	for _, op := range ops {
		id := strings.TrimSpace(op.OperationID)
		if id != "" {
			ids = append(ids, id)
		}
	}
	return ids
}

type receiptClaims struct {
	TenantID    string `json:"tenantId"`
	OperationID string `json:"operationId"`
	Disposition string `json:"disposition"`
	Revision    int64  `json:"revision"`
	CommitIndex int64  `json:"commitIndex"`
	PayloadHash string `json:"payloadHash"`
}

// receipt is deterministic: the same stored row always yields the same receipt, so a
// replay returns exactly what the first response returned.
func (s *Service) receipt(tenantID string, result Result, hash string) string {
	claims, err := json.Marshal(receiptClaims{
		TenantID:    tenantID,
		OperationID: result.OperationID,
		Disposition: result.Disposition,
		Revision:    result.Revision,
		CommitIndex: result.CommitIndex,
		PayloadHash: hash,
	})
	if err != nil {
		return ""
	}
	signature := s.Signer.Sign(claims)
	return strings.Join([]string{
		receiptPrefix,
		s.Signer.KeyID(),
		base64.RawURLEncoding.EncodeToString(claims),
		base64.RawURLEncoding.EncodeToString(signature),
	}, ".")
}

func isUUID(value string) bool {
	if len(value) != 36 {
		return false
	}
	for i := 0; i < len(value); i++ {
		c := value[i]
		switch i {
		case 8, 13, 18, 23:
			if c != '-' {
				return false
			}
		default:
			isHex := (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
			if !isHex {
				return false
			}
		}
	}
	return true
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	})
}
