// Package receiptblock issues and signs blocks of receipt numbers.
//
// A device prints receipts from a contiguous block that the server alone issues.
// The server signs the tenant, branch, device and range with HMAC-SHA256, so a
// device cannot extend its own block: the signature covers every field the number
// depends on. Blocks of one branch never overlap, because the database holds an
// exclusion constraint on the range.
//
// This package is pure policy plus a store. It does not print and it does not
// apply a receipt; it only hands out the numbers.
package receiptblock

import (
	"context"
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/sha256"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"

	"campuscore/server/internal/customisation_studio"
)

const (
	// KeyIDDefault names the signing key when the caller gives no id.
	KeyIDDefault = "receipt-block-v1"
	// DefaultSize is the block size when the request names none.
	DefaultSize = 1000
	// MaxSize caps one block, so a slip of the pen cannot reserve a million numbers.
	MaxSize = 100000

	signaturePrefix = "ccb1"
)

var (
	// ErrSigner means no signing key is configured. No unsigned block is issued.
	ErrSigner = errors.New("receiptblock: no signer configured")
	// ErrInput means the request is incomplete or out of range.
	ErrInput = errors.New("receiptblock: invalid request")
	// ErrDevice means the device is unknown, revoked or in another tenant.
	ErrDevice = errors.New("receiptblock: device is not active in this tenant")
	// ErrBranch means the branch does not belong to the tenant.
	ErrBranch = errors.New("receiptblock: branch is not in this tenant")
	// ErrOverlap means another issue took the same range first; the caller retries.
	ErrOverlap = errors.New("receiptblock: the number range was taken")
	// ErrBusy means repeated attempts kept losing the range race.
	ErrBusy = errors.New("receiptblock: the branch is busy; try again")
	// ErrStore means the store was not configured.
	ErrStore = errors.New("receiptblock: no store configured")
)

// Block is one signed range of receipt numbers.
type Block struct {
	ID        string
	TenantID  string
	BranchID  string
	DeviceID  string
	First     int64
	Last      int64
	KeyID     string
	Signature []byte
	IssuedAt  time.Time
	// NumberPattern is the saved T-19 receipt format applied to each number
	// when it is printed. It is not part of the signed number range.
	NumberPattern string
	// ReceiptHeader is the saved T-19 receipt header shown in the print preview
	// and on the printed receipt. It is not part of the signed number range.
	ReceiptHeader customisationstudio.ReceiptHeader
}

// Device is the part of an enrolled device this package needs.
type Device struct {
	ID       string
	TenantID string
	Status   string
}

// Store keeps blocks and knows which devices may receive one.
type Store interface {
	// FindDevice returns ErrDevice when the device is not enrolled in the tenant.
	FindDevice(ctx context.Context, tenantID, deviceID string) (Device, error)
	// NextFreeNumber is one above the highest last number in the branch.
	NextFreeNumber(ctx context.Context, tenantID, branchID string) (int64, error)
	// Save writes the block. It returns ErrOverlap when another block already
	// covers the range, and ErrBranch when the branch is not in the tenant.
	Save(ctx context.Context, block Block) (Block, error)
}

// Signer signs a block payload.
type Signer interface {
	KeyID() string
	Sign(payload []byte) []byte
}

// Algorithm names for a block signature. A device must be able to verify a
// block on its own, so ed25519 is the only algorithm it accepts: an HMAC key
// cannot be handed to a device without letting it forge blocks.
const (
	AlgorithmEd25519 = "ed25519"
	AlgorithmHMAC    = "hmac-sha256"
)

// AlgorithmSigner also names its algorithm, so a response can say how the block
// was signed.
type AlgorithmSigner interface {
	Signer
	Algorithm() string
}

// Algorithm reports how a signer signs, defaulting to HMAC when it does not say.
func Algorithm(s Signer) string {
	if named, ok := s.(AlgorithmSigner); ok {
		return named.Algorithm()
	}
	return AlgorithmHMAC
}

// Ed25519Signer signs a block with a private key the device never holds. The
// matching public key is published, so a device verifies the tenant, branch,
// device and range before it prints one number.
type Ed25519Signer struct {
	Kid string
	Key ed25519.PrivateKey
}

// NewEd25519Signer refuses an empty or wrongly sized key.
func NewEd25519Signer(kid string, key ed25519.PrivateKey) (*Ed25519Signer, error) {
	if len(key) != ed25519.PrivateKeySize {
		return nil, fmt.Errorf("receiptblock: ed25519 key must be %d bytes, got %d", ed25519.PrivateKeySize, len(key))
	}
	if strings.TrimSpace(kid) == "" {
		kid = KeyIDDefault
	}
	return &Ed25519Signer{Kid: strings.TrimSpace(kid), Key: key}, nil
}

func (e *Ed25519Signer) KeyID() string {
	if e == nil || strings.TrimSpace(e.Kid) == "" {
		return KeyIDDefault
	}
	return e.Kid
}

func (e *Ed25519Signer) Algorithm() string { return AlgorithmEd25519 }

func (e *Ed25519Signer) Sign(payload []byte) []byte {
	return ed25519.Sign(e.Key, payload)
}

// PublicKey is the base64-ready raw public key, or nil for an HMAC signer.
func (e *Ed25519Signer) PublicKey() []byte {
	if e == nil {
		return nil
	}
	return e.Key.Public().(ed25519.PublicKey)
}

// PublicKeyOf returns the published key for an asymmetric signer. An HMAC
// signer has no public half, so a caller cannot publish one.

// HMACSigner is an HMAC-SHA256 block signer.
type HMACSigner struct {
	Kid string
	Key []byte
}

// NewHMACSigner rejects an empty key: a block is never signed with nothing.
func NewHMACSigner(kid string, key []byte) (*HMACSigner, error) {
	if len(key) == 0 {
		return nil, errors.New("receiptblock: signing key is empty")
	}
	if strings.TrimSpace(kid) == "" {
		kid = KeyIDDefault
	}
	return &HMACSigner{Kid: strings.TrimSpace(kid), Key: key}, nil
}

func (h *HMACSigner) KeyID() string {
	if h == nil || strings.TrimSpace(h.Kid) == "" {
		return KeyIDDefault
	}
	return h.Kid
}

func (h *HMACSigner) Sign(payload []byte) []byte {
	mac := hmac.New(sha256.New, h.Key)
	mac.Write(payload)
	return mac.Sum(nil)
}

func (h *HMACSigner) Algorithm() string { return AlgorithmHMAC }

func PublicKeyOf(s Signer) []byte {
	if signer, ok := s.(*Ed25519Signer); ok {
		return signer.PublicKey()
	}
	return nil
}

// Payload is the exact byte string a block signature covers.
func Payload(tenantID, branchID, deviceID string, first, last int64, keyID string) []byte {
	return []byte(strings.Join([]string{
		signaturePrefix,
		strings.TrimSpace(tenantID),
		strings.TrimSpace(branchID),
		strings.TrimSpace(deviceID),
		strconv.FormatInt(first, 10),
		strconv.FormatInt(last, 10),
		strings.TrimSpace(keyID),
	}, "|"))
}

// Verify checks a block signature against a signer.
func Verify(block Block, signer Signer) bool {
	if signer == nil || len(block.Signature) == 0 {
		return false
	}
	want := signer.Sign(Payload(block.TenantID, block.BranchID, block.DeviceID, block.First, block.Last, block.KeyID))
	return hmac.Equal(block.Signature, want)
}

// NumberingReader reads the saved T-19 numbering format for a document kind.
type NumberingReader interface {
	NumberingFormat(ctx context.Context, tenantID, branchID, kind string) (customisationstudio.NumberingRule, error)
}

// SetupReader reads the saved T-19 numbering format and receipt header together.
type SetupReader interface {
	Config(ctx context.Context, tenantID, branchID string) (customisationstudio.Config, error)
}

// Service issues blocks. It is safe for concurrent use.
type Service struct {
	Store     Store
	Signer    Signer
	Numbering NumberingReader
	// Setup, when set, supplies both the saved receipt pattern and the receipt
	// header from one configuration read.
	Setup SetupReader
	Now   func() time.Time
}

// IssueInput is one request for a block.
type IssueInput struct {
	TenantID string
	BranchID string
	DeviceID string
	// Size is the number of receipts in the block. Zero means DefaultSize.
	Size int64
}

func (s *Service) checkActiveDevice(ctx context.Context, tenantID, deviceID string) error {
	if s == nil || s.Store == nil {
		return ErrStore
	}
	found, err := s.Store.FindDevice(ctx, tenantID, deviceID)
	if err != nil {
		return err
	}
	if found.ID != deviceID || found.TenantID != tenantID || found.Status != "active" {
		return ErrDevice
	}
	return nil
}

// DeviceStatus returns the active status of one enrolled device. A revoked,
// retired or foreign device is refused with ErrDevice, so a device can notice
// a platform revoke before it asks for more receipt numbers.
func (s *Service) DeviceStatus(ctx context.Context, tenantID, deviceID string) (string, error) {
	tenant := strings.TrimSpace(tenantID)
	device := strings.TrimSpace(deviceID)
	if tenant == "" || device == "" {
		return "", fmt.Errorf("%w: tenant and device are required", ErrInput)
	}
	if err := s.checkActiveDevice(ctx, tenant, device); err != nil {
		return "", err
	}
	return "active", nil
}

// Issue checks the device, finds the next free number and returns a signed block.
//
// A lost race against another issue is retried a few times; the database exclusion
// constraint is what makes the ranges disjoint, not this loop.
func (s *Service) Issue(ctx context.Context, in IssueInput) (Block, error) {
	if s == nil || s.Store == nil {
		return Block{}, ErrStore
	}
	if s.Signer == nil {
		return Block{}, ErrSigner
	}
	tenant := strings.TrimSpace(in.TenantID)
	branch := strings.TrimSpace(in.BranchID)
	deviceID := strings.TrimSpace(in.DeviceID)
	if tenant == "" || branch == "" || deviceID == "" {
		return Block{}, fmt.Errorf("%w: tenant, branch and device are required", ErrInput)
	}
	size := in.Size
	if size == 0 {
		size = DefaultSize
	}
	if size < 1 || size > MaxSize {
		return Block{}, fmt.Errorf("%w: size %d is outside 1..%d", ErrInput, size, MaxSize)
	}

	if err := s.checkActiveDevice(ctx, tenant, deviceID); err != nil {
		return Block{}, err
	}

	pattern := customisationstudio.DefaultNumberingPattern(customisationstudio.NumberingReceipt)
	header := customisationstudio.ReceiptHeader{}
	if s.Setup != nil {
		cfg, err := s.Setup.Config(ctx, tenant, branch)
		if err != nil {
			return Block{}, err
		}
		if saved := strings.TrimSpace(cfg.Numbering[customisationstudio.NumberingReceipt].Pattern); saved != "" {
			pattern = saved
		}
		header = cfg.ReceiptHeader
	} else if s.Numbering != nil {
		rule, err := s.Numbering.NumberingFormat(ctx, tenant, branch, customisationstudio.NumberingReceipt)
		if err != nil {
			return Block{}, err
		}
		if saved := strings.TrimSpace(rule.Pattern); saved != "" {
			pattern = saved
		}
	}
	now := time.Now
	if s.Now != nil {
		now = s.Now
	}
	keyID := s.Signer.KeyID()
	for attempt := 0; attempt < 3; attempt++ {
		first, err := s.Store.NextFreeNumber(ctx, tenant, branch)
		if err != nil {
			return Block{}, err
		}
		block := Block{
			TenantID:      tenant,
			BranchID:      branch,
			DeviceID:      deviceID,
			First:         first,
			Last:          first + size - 1,
			KeyID:         keyID,
			IssuedAt:      now().UTC(),
			NumberPattern: pattern,
			ReceiptHeader: header,
		}
		block.Signature = s.Signer.Sign(Payload(block.TenantID, block.BranchID, block.DeviceID, block.First, block.Last, block.KeyID))
		saved, err := s.Store.Save(ctx, block)
		if errors.Is(err, ErrOverlap) {
			continue
		}
		return saved, err
	}
	return Block{}, ErrBusy
}
