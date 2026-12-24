// Package lease issues and checks the signed offline lease that every client carries.
// The lease binds one device of one tenant to entitlements, a trial end and an offline
// budget, so the app can enforce limits with no network.
// Format: CL2.<payload b64url>.<ed25519 sig b64url>; the signature covers "CL2.<payload>".
package lease

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"slices"
	"strings"
	"time"
)

const (
	prefix      = "CL2"
	maxTokenLen = 16 << 10
	// ClockTolerance is how far the local clock may fall behind what the app has already
	// observed before the app is treated as clock-tampered.
	ClockTolerance = 5 * time.Minute
)

type Lease struct {
	Tenant             string     `json:"t"`
	Device             string     `json:"d"`
	Branches           []string   `json:"br,omitempty"` // branch scope; empty means no branch is allowed
	IssuedAt           time.Time  `json:"iat"`
	ServerTime         time.Time  `json:"st"`  // server clock when issued: the time anchor
	ExpiresAt          time.Time  `json:"exp"` // hard end of offline operation
	MaxOfflineHours    int        `json:"moh"` // offline budget counted from ServerTime
	EntitlementVersion int64      `json:"ev"`
	RevocationEpoch    int64      `json:"re"`
	PolicyHash         string     `json:"ph"`
	TrialEnd           *time.Time `json:"te,omitempty"` // nil for paid tenants
	GraceDays          int        `json:"gd,omitempty"`
	Limits             Limits     `json:"lim"`
	Kid                string     `json:"kid"`
}

type Limits struct {
	Students  int  `json:"stu"`
	Branches  int  `json:"br"`
	Desktops  int  `json:"dk"`
	Mobiles   int  `json:"mb"`
	Messaging bool `json:"msg"`
	Watermark bool `json:"wm"`
}

// AllowsBranch reports whether the lease scope includes the branch.
func (l Lease) AllowsBranch(id string) bool {
	return slices.Contains(l.Branches, id)
}

type Mode string

const (
	ReadWrite Mode = "read_write"
	ReadOnly  Mode = "read_only"
	Locked    Mode = "locked" // export only, money screens read-only
)

// Expect is what the local device knows about itself independent of the token.
type Expect struct {
	Tenant             string
	Device             string
	MinRevocationEpoch int64 // highest epoch the device has ever seen from the server
}

type Decision struct {
	Mode   Mode
	Reason string
	Lease  Lease // zero unless the token verified
}

// Reasons are stable strings the UI and tests can match on.
const (
	ReasonOK             = "ok"
	ReasonInvalid        = "invalid lease"
	ReasonTenant         = "tenant mismatch"
	ReasonDevice         = "device mismatch"
	ReasonRevoked        = "revocation epoch behind"
	ReasonClock          = "clock moved backwards"
	ReasonExpired        = "lease expired"
	ReasonOfflineAge     = "max offline age exceeded"
	ReasonTrialEnded     = "trial ended"
	ReasonTrialGrace     = "trial grace period"
	ReasonKeyExpired     = "signing key expired"
	ReasonUnknownKeyID   = "unknown signing key"
	ReasonStructureCheck = "lease fields invalid"
)

var (
	ErrFormat     = errors.New("lease: bad format")
	ErrSignature  = errors.New("lease: bad signature")
	ErrUnknownKid = errors.New("lease: unknown key id")
	ErrKeyExpired = errors.New("lease: signing key expired")
	ErrInvalid    = errors.New("lease: invalid fields")
)

var b64 = base64.RawURLEncoding

// Validate checks structural invariants that every issued lease must satisfy.
func (l Lease) Validate() error {
	switch {
	case strings.TrimSpace(l.Tenant) == "" || strings.TrimSpace(l.Device) == "" || strings.TrimSpace(l.Kid) == "":
		return fmt.Errorf("%w: tenant, device and kid are required", ErrInvalid)
	case l.MaxOfflineHours <= 0:
		return fmt.Errorf("%w: max offline hours must be positive", ErrInvalid)
	case l.ServerTime.IsZero() || l.IssuedAt.IsZero() || !l.ExpiresAt.After(l.ServerTime):
		return fmt.Errorf("%w: bad timestamps", ErrInvalid)
	case l.GraceDays < 0 || l.GraceDays > 7:
		return fmt.Errorf("%w: grace days must be 0..7", ErrInvalid)
	case l.TrialEnd != nil && l.TrialEnd.IsZero():
		return fmt.Errorf("%w: zero trial end", ErrInvalid)
	case l.RevocationEpoch < 0 || l.EntitlementVersion < 0:
		return fmt.Errorf("%w: negative version", ErrInvalid)
	}
	return nil
}

// Sign validates and signs a lease. The signing key must be the one registered under l.Kid.
func Sign(l Lease, priv ed25519.PrivateKey) (string, error) {
	if len(priv) != ed25519.PrivateKeySize {
		return "", ErrSignature
	}
	if err := l.Validate(); err != nil {
		return "", err
	}
	cp := l
	cp.Branches = slices.Clone(l.Branches)
	if l.TrialEnd != nil {
		t := *l.TrialEnd
		cp.TrialEnd = &t
	}
	p, err := json.Marshal(cp)
	if err != nil {
		return "", err
	}
	pl := b64.EncodeToString(p)
	sig := ed25519.Sign(priv, []byte(prefix+"."+pl))
	return prefix + "." + pl + "." + b64.EncodeToString(sig), nil
}

// parse verifies format, key id and signature, and returns the lease.
func parse(token string, kr *Keyring, now time.Time) (Lease, error) {
	var l Lease
	if len(token) == 0 || len(token) > maxTokenLen {
		return l, ErrFormat
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 || parts[0] != prefix || parts[1] == "" || parts[2] == "" {
		return l, ErrFormat
	}
	raw, err := b64.DecodeString(parts[1])
	if err != nil {
		return l, ErrFormat
	}
	sig, err := b64.DecodeString(parts[2])
	if err != nil || len(sig) != ed25519.SignatureSize {
		return l, ErrFormat
	}

	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&l); err != nil {
		return Lease{}, ErrFormat
	}
	var trailing any
	if err := dec.Decode(&trailing); err != io.EOF {
		return Lease{}, ErrFormat
	}

	// The kid is read before verification only to choose a key; it is signed, so a swapped
	// kid fails verification below.
	pub, err := kr.lookup(l.Kid, now)
	if err != nil {
		return Lease{}, err
	}
	if !ed25519.Verify(pub, []byte(parts[0]+"."+parts[1]), sig) {
		return Lease{}, ErrSignature
	}
	if err := l.Validate(); err != nil {
		return Lease{}, err
	}
	l.Branches = slices.Clone(l.Branches)
	if l.TrialEnd != nil {
		t := *l.TrialEnd
		l.TrialEnd = &t
	}
	return l, nil
}

func invalid(err error) Decision {
	r := ReasonInvalid
	switch {
	case errors.Is(err, ErrUnknownKid):
		r = ReasonUnknownKeyID
	case errors.Is(err, ErrKeyExpired):
		r = ReasonKeyExpired
	case errors.Is(err, ErrInvalid):
		r = ReasonStructureCheck
	}
	return Decision{Mode: Locked, Reason: r}
}

// Check decides what the app may do now. lastSeen is the highest clock value the app has
// ever observed (persisted locally). Hard failures (signature, identity, revocation,
// expiry) lock; a clock that moved backwards degrades to read-only until the server is
// reached. Expiry is judged on the later of now and lastSeen so a rolled-back clock can
// never extend a lease.
func Check(token string, kr *Keyring, want Expect, now, lastSeen time.Time) (Decision, error) {
	l, err := parse(token, kr, now)
	if err != nil {
		return invalid(err), err
	}
	switch {
	case l.Tenant != want.Tenant:
		return Decision{Mode: Locked, Reason: ReasonTenant, Lease: l}, nil
	case l.Device != want.Device:
		return Decision{Mode: Locked, Reason: ReasonDevice, Lease: l}, nil
	case l.RevocationEpoch < want.MinRevocationEpoch:
		return Decision{Mode: Locked, Reason: ReasonRevoked, Lease: l}, nil
	}

	eff := now
	rolledBack := false
	if !lastSeen.IsZero() && now.Add(ClockTolerance).Before(lastSeen) {
		eff, rolledBack = laterOf(eff, lastSeen), true
	}
	if now.Add(ClockTolerance).Before(l.ServerTime) {
		eff, rolledBack = laterOf(eff, l.ServerTime), true
	}

	d := timeDecision(l, eff)
	if rolledBack && d.Mode == ReadWrite {
		d = Decision{Mode: ReadOnly, Reason: ReasonClock, Lease: l}
	}
	return d, nil
}

func laterOf(a, b time.Time) time.Time {
	if a.After(b) {
		return a
	}
	return b
}

func timeDecision(l Lease, eff time.Time) Decision {
	if !eff.Before(l.ExpiresAt) {
		return Decision{Mode: Locked, Reason: ReasonExpired, Lease: l}
	}
	if !eff.Before(l.ServerTime.Add(time.Duration(l.MaxOfflineHours) * time.Hour)) {
		return Decision{Mode: Locked, Reason: ReasonOfflineAge, Lease: l}
	}
	if l.TrialEnd != nil {
		graceEnd := l.TrialEnd.AddDate(0, 0, l.GraceDays)
		switch {
		case !eff.Before(graceEnd):
			return Decision{Mode: Locked, Reason: ReasonTrialEnded, Lease: l}
		case !eff.Before(*l.TrialEnd):
			return Decision{Mode: ReadOnly, Reason: ReasonTrialGrace, Lease: l}
		}
	}
	return Decision{Mode: ReadWrite, Reason: ReasonOK, Lease: l}
}
