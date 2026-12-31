package receiptblock

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/customisation_studio"
)

const maxBodyBytes = 8 << 10

// Server exposes POST /v1/sync/receipt-blocks.
type Server struct {
	svc *Service
	log *slog.Logger
}

// NewServer requires a service. A missing signer is not an error here: the route
// then answers 503 instead of issuing an unsigned block.
func NewServer(svc *Service, logger *slog.Logger) (*Server, error) {
	if svc == nil {
		return nil, errors.New("receiptblock: a service is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{svc: svc, log: logger}, nil
}

// Mount registers the routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/sync/receipt-blocks", s.issue)
	mux.HandleFunc("GET /v1/sync/receipt-blocks/public-key", s.publicKey)
	mux.HandleFunc("GET /v1/sync/device-status", s.deviceStatus)
}

type issueRequest struct {
	TenantID string `json:"tenantId"`
	BranchID string `json:"branchId"`
	DeviceID string `json:"deviceId"`
	Count    int64  `json:"count"`
}

type blockView struct {
	BlockID     string `json:"blockId"`
	TenantID    string `json:"tenantId"`
	BranchID    string `json:"branchId"`
	DeviceID    string `json:"deviceId"`
	FirstNumber int64  `json:"firstNumber"`
	LastNumber  int64  `json:"lastNumber"`
	// NumberPattern is the saved T-19 receipt format applied to each number.
	NumberPattern string `json:"numberPattern,omitempty"`
	// ReceiptHeader is the saved T-19 receipt header, when the branch set one.
	ReceiptHeader *receiptHeaderView `json:"receiptHeader,omitempty"`
	KeyID         string             `json:"keyId"`
	Algorithm     string             `json:"algorithm"`
	Signature     string             `json:"signature"`
	// PublicKey is present only for an ed25519 block, so the device can verify
	// the signature before it stores one number. An HMAC block has no public
	// half and is refused by a verifying device.
	PublicKey string `json:"publicKey,omitempty"`
	IssuedAt  string `json:"issuedAt"`
}

type receiptHeaderView struct {
	NameLatin string `json:"nameLatin"`
	NameUrdu  string `json:"nameUrdu"`
	Address   string `json:"address"`
	Footer    string `json:"footer"`
}

func (s *Server) view(b Block) blockView {
	signature := base64.StdEncoding.EncodeToString(b.Signature)
	pattern := strings.TrimSpace(b.NumberPattern)
	if pattern == "" {
		pattern = customisationstudio.DefaultNumberingPattern(customisationstudio.NumberingReceipt)
	}
	out := blockView{
		BlockID:       b.ID,
		TenantID:      b.TenantID,
		BranchID:      b.BranchID,
		DeviceID:      b.DeviceID,
		FirstNumber:   b.First,
		LastNumber:    b.Last,
		NumberPattern: pattern,
		KeyID:         b.KeyID,
		Algorithm:     Algorithm(s.svc.Signer),
		Signature:     signature,
		IssuedAt:      b.IssuedAt.UTC().Format(time.RFC3339),
	}
	if header := b.ReceiptHeader; header.NameLatin != "" || header.NameUrdu != "" || header.Address != "" || header.Footer != "" {
		out.ReceiptHeader = &receiptHeaderView{
			NameLatin: header.NameLatin, NameUrdu: header.NameUrdu,
			Address: header.Address, Footer: header.Footer,
		}
	}
	if key := PublicKeyOf(s.svc.Signer); len(key) > 0 {
		out.PublicKey = base64.StdEncoding.EncodeToString(key)
	}
	return out
}

// publicKey publishes the verification key. A route that returned a signing key
// would hand every caller the power to forge blocks, so an HMAC signer answers
// 503 instead.
func (s *Server) publicKey(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	if s.svc == nil || s.svc.Signer == nil {
		s.problem(w, http.StatusServiceUnavailable, "signing_key_missing",
			"this server has no receipt block signing key")
		return
	}
	key := PublicKeyOf(s.svc.Signer)
	if len(key) == 0 {
		s.problem(w, http.StatusServiceUnavailable, "public_key_unavailable",
			"this server signs blocks with a symmetric key, so it publishes no public key")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"keyId":     s.svc.Signer.KeyID(),
		"algorithm": Algorithm(s.svc.Signer),
		"publicKey": base64.StdEncoding.EncodeToString(key),
	})
}

func (s *Server) deviceStatus(w http.ResponseWriter, r *http.Request) {
	if s.svc == nil {
		s.problem(w, http.StatusServiceUnavailable, "store_missing", "this server cannot check devices.")
		return
	}
	status, err := s.svc.DeviceStatus(r.Context(), r.URL.Query().Get("tenantId"), r.URL.Query().Get("deviceId"))
	if err != nil {
		switch {
		case errors.Is(err, ErrInput):
			s.problem(w, http.StatusBadRequest, "invalid_request", "tenantId and deviceId are required.")
		case errors.Is(err, ErrDevice):
			s.problem(w, http.StatusForbidden, "device_not_active", "this device is not active in the tenant.")
		default:
			s.log.Error("device status check failed", "error", err)
			s.problem(w, http.StatusInternalServerError, "status_failed", "the device status was not read.")
		}
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	_ = json.NewEncoder(w).Encode(map[string]any{"status": status, "active": true})
}

func (s *Server) issue(w http.ResponseWriter, r *http.Request) {
	if s.svc == nil || s.svc.Signer == nil {
		s.problem(w, http.StatusServiceUnavailable, "signing_key_missing",
			"this server has no receipt block signing key, so no block can be issued")
		return
	}
	var body issueRequest
	decoder := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&body); err != nil {
		s.problem(w, http.StatusBadRequest, "invalid_body", "the request body is not the expected JSON.")
		return
	}
	block, err := s.svc.Issue(r.Context(), IssueInput{
		TenantID: body.TenantID,
		BranchID: body.BranchID,
		DeviceID: body.DeviceID,
		Size:     body.Count,
	})
	if err != nil {
		switch {
		case errors.Is(err, ErrInput):
			s.problem(w, http.StatusBadRequest, "invalid_request", "tenantId, branchId and deviceId are required, and count must be 1..100000.")
		case errors.Is(err, ErrDevice):
			s.problem(w, http.StatusForbidden, "device_not_active", "this device is not active in the tenant.")
		case errors.Is(err, ErrBranch):
			s.problem(w, http.StatusNotFound, "branch_not_found", "this branch is not in the tenant.")
		case errors.Is(err, ErrBusy):
			s.problem(w, http.StatusConflict, "branch_busy", "another block was issued at the same moment. Try again.")
		case errors.Is(err, ErrSigner):
			s.problem(w, http.StatusServiceUnavailable, "signing_key_missing", "this server cannot sign a block.")
		default:
			s.log.Error("receipt block issue failed", "error", err)
			s.problem(w, http.StatusInternalServerError, "issue_failed", "the block was not issued.")
		}
		return
	}
	s.log.Info("receipt block issued",
		"tenant", block.TenantID, "branch", block.BranchID, "device", block.DeviceID,
		"first", block.First, "last", block.Last)
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(s.view(block))
}

func (s *Server) problem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type":   fmt.Sprintf("https://campuscore.invalid/problems/%s", code),
		"title":  code,
		"code":   code,
		"status": status,
		"detail": detail,
	})
}
