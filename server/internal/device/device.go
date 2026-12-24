// Package device enrols devices into a tenant and branch and issues the signed offline
// lease they work under. Enrolment and revocation are platform operations; the lease
// itself is what the client presents offline, so it binds the device id, the entitlement
// version and hash, and the tenant revocation epoch.
package device

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"time"

	"campuscore/server/internal/entitlement"
	"campuscore/server/internal/lease"
	"campuscore/server/internal/trial"
)

type Kind string

const (
	KindWindowsDesktop Kind = "windows_desktop"
	KindAndroid        Kind = "android"
	KindIOS            Kind = "ios"
	KindEdgeNode       Kind = "edge_node"
	KindConsole        Kind = "super_admin_console"
)

func (k Kind) valid() bool {
	switch k {
	case KindWindowsDesktop, KindAndroid, KindIOS, KindEdgeNode, KindConsole:
		return true
	}
	return false
}

// requiresBranch reports whether a kind belongs to one school branch.
func (k Kind) requiresBranch() bool { return k != KindConsole }

type Status string

const (
	StatusPending Status = "pending"
	StatusActive  Status = "active"
	StatusRevoked Status = "revoked"
	StatusRetired Status = "retired"
)

var (
	ErrInvalid       = errors.New("device: invalid input")
	ErrNotFound      = errors.New("device: not found")
	ErrExists        = errors.New("device: public key already enrolled")
	ErrForbidden     = errors.New("device: forbidden")
	ErrRevoked       = errors.New("device: device is revoked")
	ErrNoEntitlement = errors.New("device: tenant has no entitlement snapshot")
	ErrNoSigningKey  = errors.New("device: lease signing key is not configured")
	ErrNoStore       = errors.New("device: store not configured")
)

// Device is one enrolled machine.
type Device struct {
	ID           string
	TenantID     string
	BranchID     string
	Kind         Kind
	PublicKey    []byte
	Fingerprint  string // hex sha256 of PublicKey, unique platform-wide
	Status       Status
	RegisteredAt time.Time
	LastSeenAt   time.Time
	RevokedAt    time.Time
}

// Principal is the verified caller. Only a platform operator may enrol, issue or revoke.
type Principal struct {
	Subject     string
	Permissions []string
	Platform    bool
}

// Store persists devices, the revocation epoch and issued leases.
type Store interface {
	Enrol(ctx context.Context, d Device) (Device, error)
	Get(ctx context.Context, tenantID, deviceID string) (Device, error)
	List(ctx context.Context, tenantID string) ([]Device, error)
	Revoke(ctx context.Context, tenantID, deviceID string, now time.Time) (Device, int64, error)
	Touch(ctx context.Context, tenantID, deviceID string, now time.Time) (Device, error)
	Epoch(ctx context.Context, tenantID string) (int64, error)
	SaveLease(ctx context.Context, rec LeaseRecord) error
}

// LeaseRecord is the server-side copy of an issued lease, used for audit and support.
type LeaseRecord struct {
	TenantID           string
	DeviceID           string
	IssuedAt           time.Time
	ExpiresAt          time.Time
	ServerTimeAnchor   time.Time
	EntitlementVersion int64
	RevocationEpoch    int64
	KeyID              string
	ClaimsHash         []byte
	Signature          []byte
}

// SnapshotSource supplies the entitlement in force.
type SnapshotSource interface {
	Get(ctx context.Context, tenantID string) (entitlement.Snapshot, error)
}

// TrialSource supplies the trial end, so a lease can carry the date the app enforces
// offline. A missing trial means a paid tenant.
type TrialSource interface {
	Get(ctx context.Context, tenantID string) (trial.Summary, error)
}

// Service enrols devices and issues leases.
type Service struct {
	Store           Store
	Entitlements    SnapshotSource
	Trials          TrialSource
	SigningKey      ed25519.PrivateKey
	KeyID           string
	Keyring         *lease.Keyring
	MaxOfflineHours int
	Now             func() time.Time
	Logger          interface {
		Warn(msg string, args ...any)
	}
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) maxOffline() int {
	if s.MaxOfflineHours > 0 {
		return s.MaxOfflineHours
	}
	return 72
}

func (s *Service) keyID() string {
	if id := strings.TrimSpace(s.KeyID); id != "" {
		return id
	}
	return "lease-1"
}

func (s *Service) requireStore() error {
	if s.Store == nil {
		return ErrNoStore
	}
	return nil
}

// Heartbeat is a device roll call: it records last-seen and returns the server's trusted
// time together with the gates the client compares itself against.
type Heartbeat struct {
	DeviceID           string
	TenantID           string
	ServerTime         time.Time
	RevocationEpoch    int64
	EntitlementVersion int64
	MaxOfflineHours    int
}

// Heartbeat records that the device is still installed and returns the current gates. A
// revoked device is refused, and the answer carries the server time so a client can spot
// a rolled-back clock before it trusts its own lease.
func (s *Service) Heartbeat(ctx context.Context, p Principal, tenantID, deviceID string) (Heartbeat, error) {
	if !p.Platform {
		return Heartbeat{}, ErrForbidden
	}
	if err := s.requireStore(); err != nil {
		return Heartbeat{}, err
	}
	tenantID = strings.TrimSpace(tenantID)
	deviceID = strings.TrimSpace(deviceID)
	d, err := s.Store.Get(ctx, tenantID, deviceID)
	if err != nil {
		return Heartbeat{}, err
	}
	if d.Status == StatusRevoked {
		return Heartbeat{}, ErrRevoked
	}
	now := s.now()
	touched, err := s.Store.Touch(ctx, tenantID, deviceID, now)
	if err != nil {
		return Heartbeat{}, err
	}
	epoch, err := s.Store.Epoch(ctx, tenantID)
	if err != nil {
		return Heartbeat{}, err
	}
	out := Heartbeat{
		DeviceID: touched.ID, TenantID: touched.TenantID, ServerTime: now,
		RevocationEpoch: epoch, MaxOfflineHours: s.maxOffline(),
	}
	if s.Entitlements != nil {
		if snapshot, serr := s.Entitlements.Get(ctx, tenantID); serr == nil {
			out.EntitlementVersion = snapshot.Version
		}
	}
	return out, nil
}

// EnrolInput is what the console submits for a device.
type EnrolInput struct {
	TenantID  string
	BranchID  string
	Kind      Kind
	PublicKey []byte
}

// Enrol registers a device. The fingerprint (sha256 of the public key) is unique, so the
// same key cannot be enrolled twice, and a school device must name a branch.
func (s *Service) Enrol(ctx context.Context, p Principal, in EnrolInput) (Device, error) {
	if !p.Platform {
		return Device{}, ErrForbidden
	}
	if err := s.requireStore(); err != nil {
		return Device{}, err
	}
	tenantID := strings.TrimSpace(in.TenantID)
	branchID := strings.TrimSpace(in.BranchID)
	if !isUUID(tenantID) {
		return Device{}, fmt.Errorf("%w: tenant id must be a uuid", ErrInvalid)
	}
	if !in.Kind.valid() {
		return Device{}, fmt.Errorf("%w: unknown device kind %q", ErrInvalid, in.Kind)
	}
	if in.Kind.requiresBranch() && !isUUID(branchID) {
		return Device{}, fmt.Errorf("%w: a %s device must be bound to a branch", ErrInvalid, in.Kind)
	}
	if in.Kind == KindConsole {
		branchID = ""
	}
	if len(in.PublicKey) != ed25519.PublicKeySize {
		return Device{}, fmt.Errorf("%w: an ed25519 public key is required", ErrInvalid)
	}
	sum := sha256.Sum256(in.PublicKey)
	fingerprint := hex.EncodeToString(sum[:])

	return s.Store.Enrol(ctx, Device{
		TenantID:     tenantID,
		BranchID:     branchID,
		Kind:         in.Kind,
		PublicKey:    append([]byte(nil), in.PublicKey...),
		Fingerprint:  fingerprint,
		Status:       StatusActive,
		RegisteredAt: s.now(),
	})
}

// IssueLease signs an offline lease for an active device of the tenant.
func (s *Service) IssueLease(ctx context.Context, p Principal, tenantID, deviceID string) (string, lease.Lease, error) {
	if !p.Platform {
		return "", lease.Lease{}, ErrForbidden
	}
	if err := s.requireStore(); err != nil {
		return "", lease.Lease{}, err
	}
	if s.Entitlements == nil {
		return "", lease.Lease{}, ErrNoEntitlement
	}
	if len(s.SigningKey) != ed25519.PrivateKeySize {
		return "", lease.Lease{}, ErrNoSigningKey
	}

	dev, err := s.Store.Get(ctx, tenantID, deviceID)
	if err != nil {
		return "", lease.Lease{}, err
	}
	if dev.Status == StatusRevoked || dev.Status == StatusRetired {
		return "", lease.Lease{}, ErrRevoked
	}
	if dev.Status != StatusActive {
		return "", lease.Lease{}, fmt.Errorf("%w: device is %s", ErrRevoked, dev.Status)
	}

	snap, err := s.Entitlements.Get(ctx, tenantID)
	if err != nil {
		if errors.Is(err, entitlement.ErrNoSnapshot) {
			return "", lease.Lease{}, ErrNoEntitlement
		}
		return "", lease.Lease{}, err
	}
	epoch, err := s.Store.Epoch(ctx, tenantID)
	if err != nil {
		return "", lease.Lease{}, err
	}

	now := s.now()
	hours := s.maxOffline()
	claims := lease.Lease{
		Tenant:             tenantID,
		Device:             dev.ID,
		IssuedAt:           now,
		ServerTime:         now,
		ExpiresAt:          now.Add(time.Duration(hours) * time.Hour),
		MaxOfflineHours:    hours,
		EntitlementVersion: snap.Version,
		RevocationEpoch:    epoch,
		PolicyHash:         snap.Hash,
		GraceDays:          0,
		Limits: lease.Limits{
			Students:  snap.Limits.Students,
			Branches:  snap.Limits.Branches,
			Desktops:  snap.Limits.Desktops,
			Mobiles:   snap.Limits.Mobiles,
			Messaging: snap.Features["messaging"],
			Watermark: snap.Features["watermark"],
		},
		Kid: s.keyID(),
	}
	if dev.BranchID != "" {
		claims.Branches = []string{dev.BranchID}
	}
	if s.Trials != nil {
		if sum, terr := s.Trials.Get(ctx, tenantID); terr == nil {
			end := sum.EndsAt
			if !end.IsZero() {
				claims.TrialEnd = &end
				claims.GraceDays = sum.GraceDays
			}
		}
	}

	token, err := lease.Sign(claims, s.SigningKey)
	if err != nil {
		return "", lease.Lease{}, err
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return "", lease.Lease{}, fmt.Errorf("%w: signed lease malformed", ErrInvalid)
	}
	claimsHash := sha256.Sum256([]byte(parts[1]))
	signature, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return "", lease.Lease{}, fmt.Errorf("%w: signature: %v", ErrInvalid, err)
	}
	if err := s.Store.SaveLease(ctx, LeaseRecord{
		TenantID: tenantID, DeviceID: dev.ID,
		IssuedAt: claims.IssuedAt, ExpiresAt: claims.ExpiresAt,
		ServerTimeAnchor:   claims.ServerTime,
		EntitlementVersion: claims.EntitlementVersion,
		RevocationEpoch:    claims.RevocationEpoch,
		KeyID:              claims.Kid,
		ClaimsHash:         claimsHash[:],
		Signature:          signature,
	}); err != nil {
		return "", lease.Lease{}, err
	}
	return token, claims, nil
}

// Revoke marks the device revoked and raises the tenant epoch in one transaction, so every
// lease issued before this call is rejected by the client.
func (s *Service) Revoke(ctx context.Context, p Principal, tenantID, deviceID string) (Device, int64, error) {
	if !p.Platform {
		return Device{}, 0, ErrForbidden
	}
	if err := s.requireStore(); err != nil {
		return Device{}, 0, err
	}
	return s.Store.Revoke(ctx, tenantID, deviceID, s.now())
}

func isUUID(value string) bool {
	if len(value) != 36 {
		return false
	}
	for i, r := range value {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if r != '-' {
				return false
			}
			continue
		}
		if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'f') || (r >= 'A' && r <= 'F')) {
			return false
		}
	}
	return true
}
