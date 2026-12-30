// Package ownerdraw implements the only bridge between school money and the
// owner's private vault (FAM-24: PF-07), plus the authenticated ciphertext-only
// routes for the private vault. The school side sees only the draw amount,
// direction, purpose, approver and an opaque vault reference. It never sees
// the vault ciphertext or any private finance detail.
package ownerdraw

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"campuscore/server/internal/vault"
)

const (
	ActionRead = "owner_draw.read"
	ActionPost = "owner_draw.post"

	DirectionDraw         = "draw"
	DirectionLoanToSchool = "loan_to_school"
	DirectionRepayment    = "repayment"

	StatusPending  = "pending"
	StatusApproved = "approved"
	StatusRejected = "rejected"
)

var (
	ErrStore              = errors.New("ownerdraw: store is not configured")
	ErrScope              = errors.New("ownerdraw: tenant and branch are required")
	ErrInvalid            = errors.New("ownerdraw: invalid input")
	ErrNotFound           = errors.New("ownerdraw: not found")
	ErrConflict           = errors.New("ownerdraw: record changed; reload and retry")
	ErrOpConflict         = errors.New("ownerdraw: operation id was already used with different data")
	ErrVaultHeaderMissing = errors.New("ownerdraw: create the vault header first")
)

// RuleError is a stable rule refusal that maps to HTTP 409.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string { return e.Message }

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

// Caller is the verified user making the request. Permissions come from the
// token; Admin means the tenant owner wildcard.
type Caller struct {
	ID          string
	Permissions map[string]bool
	Branches    map[string]bool
	Admin       bool
}

func (c Caller) has(code string) bool {
	return c.Admin || c.Permissions["*"] || c.Permissions[code]
}

func (c Caller) branchAllowed(branch string) bool {
	if c.Admin || len(c.Branches) == 0 {
		return true
	}
	return c.Branches[branch] || c.Branches["*"]
}

// Operation is one idempotent command outcome.
type Operation struct {
	ID     string
	Kind   string
	Hash   string
	Result json.RawMessage
}

// LedgerLine is one line of the school journal that a draw posts.
type LedgerLine struct {
	AccountCode string
	DebitMinor  int64
	CreditMinor int64
}

// Journal is the balanced school ledger entry for an approved bridge.
type Journal struct {
	IdempotencyKey string
	Currency       string
	Memo           string
	Lines          []LedgerLine
}

// Request is a pending or decided owner-draw request. It holds no private
// vault payload; VaultRef is an opaque UUID that links the two sides.
type Request struct {
	ID          string `json:"id"`
	BranchID    string `json:"branchId"`
	RequestedBy string `json:"requestedBy"`
	OwnerUserID string `json:"ownerUserId"`
	Direction   string `json:"direction"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	Purpose     string `json:"purpose"`
	VaultRef    string `json:"vaultRef"`
	Status      string `json:"status"`
	ApprovedBy  string `json:"approvedBy,omitempty"`
	DecidedAt   string `json:"decidedAt,omitempty"`
	CreatedAt   string `json:"createdAt"`
}

// Draw is a posted owner draw. The school side exposes these fields only.
type Draw struct {
	ID          string `json:"id"`
	BranchID    string `json:"branchId"`
	OwnerUserID string `json:"ownerUserId"`
	Direction   string `json:"direction"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	Purpose     string `json:"purpose"`
	ApprovedBy  string `json:"approvedBy"`
	VaultRef    string `json:"vaultRef"`
	JournalID   string `json:"journalId"`
	PostedAt    string `json:"postedAt"`
}

// CreateInput starts a request. The vault record is sealed on the owner's
// device and posted to the private vault before the school request is saved.
type CreateInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Direction   string `json:"direction"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	Purpose     string `json:"purpose"`
	VaultRef    string `json:"vaultRef"`
	Ciphertext  []byte `json:"-"`
	Nonce       []byte `json:"-"`
	KeyVersion  int    `json:"keyVersion"`
}

// CreateRequestJSON is the HTTP body; byte fields arrive as base64 strings.
type CreateRequestJSON struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	Direction     string `json:"direction"`
	AmountMinor   int64  `json:"amountMinor"`
	Currency      string `json:"currency"`
	Purpose       string `json:"purpose"`
	VaultRef      string `json:"vaultRef"`
	CiphertextB64 string `json:"ciphertext"`
	NonceB64      string `json:"nonce"`
	KeyVersion    int    `json:"keyVersion"`
}

// DecisionInput approves or rejects a request by a second person.
type DecisionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}

// CreateResult returns the saved request.
type CreateResult struct {
	Request Request `json:"request"`
}

// DecisionResult returns the decided request and, after approval, the draw.
type DecisionResult struct {
	Request Request `json:"request"`
	Draw    *Draw   `json:"draw,omitempty"`
}

// Store persists requests, draws, operations and the school ledger entry.
type Store interface {
	GetRequest(ctx context.Context, tenant, branch, id string) (Request, error)
	SaveRequest(ctx context.Context, tenant, branch string, req Request, op Operation) (Request, error)
	Approve(ctx context.Context, tenant, branch string, req Request, approver string, journal Journal, at time.Time, op Operation) (Draw, Request, error)
	Reject(ctx context.Context, tenant, branch string, req Request, actor string, at time.Time, op Operation) (Request, error)
	ListRequests(ctx context.Context, tenant, branch string) ([]Request, error)
	ListDraws(ctx context.Context, tenant, branch string) ([]Draw, error)
	GetOperation(ctx context.Context, tenant, branch, operationID string) (Operation, bool, error)
}

// Service runs the owner-draw flow. A draw always needs a second approver.
type Service struct {
	Store Store
	Vault vault.Store
	Now   func() time.Time
	NewID func() string
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) newID() string {
	if s.NewID != nil {
		return s.NewID()
	}
	return newUUID()
}

func newUUID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("00000000-0000-4000-8000-%012d", time.Now().UnixNano()%1e12)
	}
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

func isUUID(value string) bool {
	v := strings.TrimSpace(value)
	if len(v) != 36 {
		return false
	}
	for i, c := range v {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if c != '-' {
				return false
			}
			continue
		}
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}

func validCurrency(code string) bool {
	if len(code) != 3 {
		return false
	}
	for i := 0; i < 3; i++ {
		if code[i] < 'A' || code[i] > 'Z' {
			return false
		}
	}
	return true
}

func vaultRecordType(direction string) string {
	switch direction {
	case DirectionDraw, DirectionRepayment:
		return "income"
	case DirectionLoanToSchool:
		return "loan"
	default:
		return ""
	}
}

// JournalFor returns the one balanced school journal that matches direction.
// Draw: debit owner drawings (equity), credit cash (asset).
// Loan to school: debit cash, credit owner loan (liability).
// Repayment: debit owner loan, credit cash.
func JournalFor(requestID, direction, currency, purpose string, amountMinor int64) (Journal, error) {
	if amountMinor <= 0 || !validCurrency(currency) {
		return Journal{}, fmt.Errorf("%w: amount and currency are required", ErrInvalid)
	}
	lines := []LedgerLine{}
	switch direction {
	case DirectionDraw:
		lines = []LedgerLine{
			{AccountCode: "OWNER_DRAW", DebitMinor: amountMinor},
			{AccountCode: "CASH", CreditMinor: amountMinor},
		}
	case DirectionLoanToSchool:
		lines = []LedgerLine{
			{AccountCode: "CASH", DebitMinor: amountMinor},
			{AccountCode: "OWNER_LOAN", CreditMinor: amountMinor},
		}
	case DirectionRepayment:
		lines = []LedgerLine{
			{AccountCode: "OWNER_LOAN", DebitMinor: amountMinor},
			{AccountCode: "CASH", CreditMinor: amountMinor},
		}
	default:
		return Journal{}, fmt.Errorf("%w: direction must be draw, loan_to_school or repayment", ErrInvalid)
	}
	return Journal{
		IdempotencyKey: "owner-draw:" + requestID,
		Currency:       currency,
		Memo:           "Owner draw (" + direction + "): " + purpose,
		Lines:          lines,
	}, nil
}

func hashJSON(v any) string {
	raw, _ := json.Marshal(v)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func resultJSON(v any) json.RawMessage {
	raw, _ := json.Marshal(v)
	return raw
}

func parseRequest(raw json.RawMessage) (DecisionResult, error) {
	var out DecisionResult
	if err := json.Unmarshal(raw, &out); err != nil {
		return DecisionResult{}, err
	}
	return out, nil
}

// CreateRequest validates the request, seals nothing itself (the client posts
// the ciphertext) and appends the owner's vault record before saving the
// school-visible request.
func (s *Service) CreateRequest(ctx context.Context, tenant, branch string, caller Caller, in CreateInput) (Request, error) {
	if s == nil || s.Store == nil {
		return Request{}, ErrStore
	}
	if strings.TrimSpace(tenant) == "" || strings.TrimSpace(branch) == "" || branch != strings.TrimSpace(in.BranchID) {
		return Request{}, ErrScope
	}
	if !caller.has(ActionPost) {
		return Request{}, rule("permission_denied", "You do not have permission to request an owner draw.")
	}
	if !caller.branchAllowed(branch) {
		return Request{}, rule("branch_scope", "The token is not valid for this branch.")
	}
	if !isUUID(caller.ID) {
		return Request{}, fmt.Errorf("%w: caller id must be a UUID", ErrInvalid)
	}
	op := strings.TrimSpace(in.OperationID)
	if op == "" || len(op) > 200 {
		return Request{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	direction := strings.TrimSpace(in.Direction)
	if direction != DirectionDraw && direction != DirectionLoanToSchool && direction != DirectionRepayment {
		return Request{}, fmt.Errorf("%w: direction must be draw, loan_to_school or repayment", ErrInvalid)
	}
	currency := strings.ToUpper(strings.TrimSpace(in.Currency))
	if !validCurrency(currency) {
		return Request{}, fmt.Errorf("%w: currency must be a 3-letter code", ErrInvalid)
	}
	purpose := strings.TrimSpace(in.Purpose)
	if purpose == "" || len(purpose) > 500 {
		return Request{}, fmt.Errorf("%w: purpose is required", ErrInvalid)
	}
	vaultRef := strings.TrimSpace(in.VaultRef)
	if !isUUID(vaultRef) {
		return Request{}, fmt.Errorf("%w: vaultRef must be a UUID", ErrInvalid)
	}
	if len(in.Ciphertext) == 0 || len(in.Nonce) == 0 || in.KeyVersion <= 0 {
		return Request{}, fmt.Errorf("%w: the sealed vault record is required", ErrInvalid)
	}
	if s.Vault == nil {
		return Request{}, rule("vault_unavailable", "The private vault is not configured on this server.")
	}
	hash := hashJSON(struct {
		Kind, Direction, Currency, Purpose, VaultRef string
		AmountMinor                                  int64
		KeyVersion                                   int
		Cipher                                       string
	}{"ownerdraw.create", direction, currency, purpose, vaultRef, in.AmountMinor, in.KeyVersion, hex.EncodeToString(in.Ciphertext)})
	if existing, ok, err := s.Store.GetOperation(ctx, tenant, branch, op); err != nil {
		return Request{}, err
	} else if ok {
		if existing.Kind != "ownerdraw.create" || existing.Hash != hash {
			return Request{}, ErrOpConflict
		}
		out, err := parseRequest(existing.Result)
		if err != nil {
			return Request{}, err
		}
		return out.Request, nil
	}
	if in.AmountMinor <= 0 {
		return Request{}, fmt.Errorf("%w: amountMinor must be positive", ErrInvalid)
	}

	// The owner's vault entry is appended first. It stays in private_vault and
	// is linked only by the opaque vaultRef UUID.
	if err := s.Vault.Append(ctx, caller.ID, vault.Record{
		RecordType:        vaultRecordType(direction),
		Ciphertext:        in.Ciphertext,
		Nonce:             in.Nonce,
		KeyVersion:        in.KeyVersion,
		DeviceOperationID: vaultRef,
	}); err != nil {
		if strings.Contains(strings.ToLower(err.Error()), "foreign key") || strings.Contains(strings.ToLower(err.Error()), "owner_user_id") && strings.Contains(strings.ToLower(err.Error()), "null") {
			return Request{}, ErrVaultHeaderMissing
		}
		if errors.Is(err, vault.ErrInvalidInput) {
			return Request{}, fmt.Errorf("%w: %v", ErrInvalid, err)
		}
		return Request{}, err
	}

	now := s.now()
	req := Request{
		ID:          s.newID(),
		BranchID:    branch,
		RequestedBy: caller.ID,
		OwnerUserID: caller.ID,
		Direction:   direction,
		AmountMinor: in.AmountMinor,
		Currency:    currency,
		Purpose:     purpose,
		VaultRef:    vaultRef,
		Status:      StatusPending,
		CreatedAt:   now.Format(time.RFC3339),
	}
	record := Operation{ID: op, Kind: "ownerdraw.create", Hash: hash}
	saved, err := s.Store.SaveRequest(ctx, tenant, branch, req, record)
	if err != nil {
		return Request{}, err
	}
	return saved, nil
}

// Approve posts the school journal and the owner_draws row after a second
// person (not the owner) approves the pending request.
func (s *Service) Approve(ctx context.Context, tenant, branch, requestID string, caller Caller, in DecisionInput) (DecisionResult, error) {
	if s == nil || s.Store == nil {
		return DecisionResult{}, ErrStore
	}
	if strings.TrimSpace(tenant) == "" || strings.TrimSpace(branch) == "" || branch != strings.TrimSpace(in.BranchID) {
		return DecisionResult{}, ErrScope
	}
	if !caller.has(ActionPost) {
		return DecisionResult{}, rule("permission_denied", "You do not have permission to approve an owner draw.")
	}
	if !caller.branchAllowed(branch) {
		return DecisionResult{}, rule("branch_scope", "The token is not valid for this branch.")
	}
	if !isUUID(caller.ID) {
		return DecisionResult{}, fmt.Errorf("%w: caller id must be a UUID", ErrInvalid)
	}
	op := strings.TrimSpace(in.OperationID)
	if op == "" || len(op) > 200 {
		return DecisionResult{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	hash := hashJSON(struct{ Kind, RequestID string }{"ownerdraw.approve", requestID})
	if existing, ok, err := s.Store.GetOperation(ctx, tenant, branch, op); err != nil {
		return DecisionResult{}, err
	} else if ok {
		if existing.Kind != "ownerdraw.approve" || existing.Hash != hash {
			return DecisionResult{}, ErrOpConflict
		}
		return parseRequest(existing.Result)
	}
	req, err := s.Store.GetRequest(ctx, tenant, branch, requestID)
	if err != nil {
		return DecisionResult{}, err
	}
	if req.Status != StatusPending {
		return DecisionResult{}, rule("request_already_decided", "This owner draw request was already decided.")
	}
	if req.OwnerUserID == caller.ID {
		return DecisionResult{}, rule("second_approver_required", "A second person, not the owner, must approve an owner draw.")
	}
	journal, err := JournalFor(req.ID, req.Direction, req.Currency, req.Purpose, req.AmountMinor)
	if err != nil {
		return DecisionResult{}, err
	}
	now := s.now()
	record := Operation{ID: op, Kind: "ownerdraw.approve", Hash: hash}
	draw, decided, err := s.Store.Approve(ctx, tenant, branch, req, caller.ID, journal, now, record)
	if err != nil {
		return DecisionResult{}, err
	}
	return DecisionResult{Request: decided, Draw: &draw}, nil
}

// Reject closes a pending request with no school journal and no side effects.
func (s *Service) Reject(ctx context.Context, tenant, branch, requestID string, caller Caller, in DecisionInput) (DecisionResult, error) {
	if s == nil || s.Store == nil {
		return DecisionResult{}, ErrStore
	}
	if strings.TrimSpace(tenant) == "" || strings.TrimSpace(branch) == "" || branch != strings.TrimSpace(in.BranchID) {
		return DecisionResult{}, ErrScope
	}
	if !caller.has(ActionPost) {
		return DecisionResult{}, rule("permission_denied", "You do not have permission to reject an owner draw.")
	}
	if !caller.branchAllowed(branch) {
		return DecisionResult{}, rule("branch_scope", "The token is not valid for this branch.")
	}
	if !isUUID(caller.ID) {
		return DecisionResult{}, fmt.Errorf("%w: caller id must be a UUID", ErrInvalid)
	}
	op := strings.TrimSpace(in.OperationID)
	if op == "" || len(op) > 200 {
		return DecisionResult{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	hash := hashJSON(struct{ Kind, RequestID string }{"ownerdraw.reject", requestID})
	if existing, ok, err := s.Store.GetOperation(ctx, tenant, branch, op); err != nil {
		return DecisionResult{}, err
	} else if ok {
		if existing.Kind != "ownerdraw.reject" || existing.Hash != hash {
			return DecisionResult{}, ErrOpConflict
		}
		return parseRequest(existing.Result)
	}
	req, err := s.Store.GetRequest(ctx, tenant, branch, requestID)
	if err != nil {
		return DecisionResult{}, err
	}
	if req.Status != StatusPending {
		return DecisionResult{}, rule("request_already_decided", "This owner draw request was already decided.")
	}
	if req.OwnerUserID == caller.ID {
		return DecisionResult{}, rule("second_approver_required", "A second person, not the owner, must decide an owner draw.")
	}
	now := s.now()
	record := Operation{ID: op, Kind: "ownerdraw.reject", Hash: hash}
	decided, err := s.Store.Reject(ctx, tenant, branch, req, caller.ID, now, record)
	if err != nil {
		return DecisionResult{}, err
	}
	return DecisionResult{Request: decided}, nil
}

// List returns posted draws visible to the caller (school side only).
func (s *Service) List(ctx context.Context, tenant, branch string, caller Caller) ([]Draw, error) {
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	if strings.TrimSpace(tenant) == "" || strings.TrimSpace(branch) == "" {
		return nil, ErrScope
	}
	if !caller.has(ActionRead) {
		return nil, rule("permission_denied", "You do not have permission to read owner draws.")
	}
	if !caller.branchAllowed(branch) {
		return nil, rule("branch_scope", "The token is not valid for this branch.")
	}
	return s.Store.ListDraws(ctx, tenant, branch)
}

// Requests lists pending and decided requests (school side only).
func (s *Service) Requests(ctx context.Context, tenant, branch string, caller Caller) ([]Request, error) {
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	if strings.TrimSpace(tenant) == "" || strings.TrimSpace(branch) == "" {
		return nil, ErrScope
	}
	if !caller.has(ActionRead) {
		return nil, rule("permission_denied", "You do not have permission to read owner draw requests.")
	}
	if !caller.branchAllowed(branch) {
		return nil, rule("branch_scope", "The token is not valid for this branch.")
	}
	return s.Store.ListRequests(ctx, tenant, branch)
}
