// Package entitlement turns a plan into a versioned, signed snapshot of what a tenant may
// use and refuses writes that would cross a cap. The snapshot hash covers only the policy
// (plan, limits, features, permissions), so a new version with the same limits keeps the
// same hash; changing a limit changes it.
package entitlement

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Cap names the resource a limit applies to. Canonical names match platform.tenant_entitlements.
type Cap string

const (
	CapStudents  Cap = "students"
	CapBranches  Cap = "branches"
	CapDesktops  Cap = "desktops"
	CapMobiles   Cap = "mobiles"
	CapStorageGB Cap = "storage_gb"
)

var (
	ErrCap                     = errors.New("entitlement cap exceeded")
	ErrNoSnapshot              = errors.New("no entitlement snapshot for this tenant")
	ErrSigningNotConfigured    = errors.New("entitlement signing key is not configured")
	ErrInvalid                 = errors.New("invalid entitlement request")
	ErrSnapshotVersionConflict = errors.New("entitlement snapshot version conflict")
)

// Limits are absolute maxima. Zero means "not granted" — never unlimited.
type Limits struct {
	Students  int `json:"students"`
	Branches  int `json:"branches"`
	Desktops  int `json:"desktops"`
	Mobiles   int `json:"mobiles"`
	StorageGB int `json:"storage_gb"`
}

func (l Limits) For(cap Cap) (int, bool) {
	switch cap {
	case CapStudents:
		return l.Students, true
	case CapBranches:
		return l.Branches, true
	case CapDesktops:
		return l.Desktops, true
	case CapMobiles:
		return l.Mobiles, true
	case CapStorageGB:
		return l.StorageGB, true
	default:
		return 0, false
	}
}

// Validate rejects negative limits: a typo must not become an unlimited plan.
func (l Limits) Validate() error {
	for name, v := range map[string]int{
		"students": l.Students, "branches": l.Branches,
		"desktops": l.Desktops, "mobiles": l.Mobiles, "storage_gb": l.StorageGB,
	} {
		if v < 0 {
			return fmt.Errorf("%w: %s cannot be negative", ErrInvalid, name)
		}
	}
	return nil
}

// Plan is a named set of limits, features and permissions, e.g. "trial" or "standard".
type Plan struct {
	Code        string          `json:"code"`
	Limits      Limits          `json:"limits"`
	Features    map[string]bool `json:"features"`
	Permissions []string        `json:"permissions"`
}

func (p Plan) normalized() Plan {
	out := Plan{
		Code:        strings.TrimSpace(p.Code),
		Limits:      p.Limits,
		Features:    map[string]bool{},
		Permissions: []string{},
	}
	for key, on := range p.Features {
		k := strings.TrimSpace(key)
		if k != "" {
			out.Features[k] = on
		}
	}
	seen := map[string]struct{}{}
	for _, perm := range p.Permissions {
		pr := strings.TrimSpace(perm)
		if pr == "" {
			continue
		}
		if _, dup := seen[pr]; dup {
			continue
		}
		seen[pr] = struct{}{}
		out.Permissions = append(out.Permissions, pr)
	}
	return out
}

// Snapshot is the entitlement in force for a tenant at one version.
type Snapshot struct {
	TenantID    string          `json:"tenantId"`
	Version     int64           `json:"version"`
	PlanCode    string          `json:"planCode"`
	Limits      Limits          `json:"limits"`
	Features    map[string]bool `json:"features"`
	Permissions []string        `json:"permissions"`
	Source      string          `json:"source"`
	Hash        string          `json:"policyHash"`
	KeyID       string          `json:"keyId,omitempty"`
	CreatedAt   time.Time       `json:"createdAt"`
}

// HashOf returns the canonical hash of the policy part of a plan.
func HashOf(p Plan) string {
	n := p.normalized()
	raw, err := json.Marshal(struct {
		Code        string          `json:"code"`
		Limits      Limits          `json:"limits"`
		Features    map[string]bool `json:"features"`
		Permissions []string        `json:"permissions"`
	}{n.Code, n.Limits, n.Features, n.Permissions})
	if err != nil {
		// A Plan contains only strings, ints and bools; marshalling cannot fail.
		panic("entitlement: canonical policy marshal: " + err.Error())
	}
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// CapError names the cap that refused a write.
type CapError struct {
	Cap     Cap
	Limit   int
	Current int
	Adding  int
}

func (e *CapError) Error() string {
	return fmt.Sprintf("%s cap of %d reached (currently %d, +%d requested)", e.Cap, e.Limit, e.Current, e.Adding)
}

func (e *CapError) Is(target error) bool { return target == ErrCap }

// Change is one field that a new snapshot changes.
type Change struct {
	Field string `json:"field"`
	From  any    `json:"from"`
	To    any    `json:"to"`
}

// Simulation shows what publishing would change, without saving anything.
type Simulation struct {
	TenantID string    `json:"tenantId"`
	Current  *Snapshot `json:"current,omitempty"`
	Proposed Snapshot  `json:"proposed"`
	Changes  []Change  `json:"changes"`
	HashFrom string    `json:"hashFrom,omitempty"`
}

// Store persists snapshots and the per-key entitlement rows derived from them.
type Store interface {
	Latest(ctx context.Context, tenantID string) (Snapshot, error)
	// Publish writes the snapshot and its entitlement rows in one transaction, assigning
	// the next version itself so a concurrent publish cannot reuse a version.
	Publish(ctx context.Context, tenantID string, snap Snapshot, signature []byte) (Snapshot, error)
}

// Signer signs the snapshot payload. Leases verify with the platform's pinned key; the
// key id is stored with the snapshot so a rotation can be traced.
type Signer interface {
	Sign(payload []byte) (keyID string, signature []byte, err error)
}

// HMACSigner is the first platform signer: HMAC-SHA256 over the canonical payload.
type HMACSigner struct {
	Key   []byte
	KeyID string
}

func (s *HMACSigner) Sign(payload []byte) (string, []byte, error) {
	if len(s.Key) < 32 {
		return "", nil, fmt.Errorf("%w: signing key must be at least 32 bytes", ErrSigningNotConfigured)
	}
	mac := hmac.New(sha256.New, s.Key)
	mac.Write(payload)
	keyID := strings.TrimSpace(s.KeyID)
	if keyID == "" {
		sum := sha256.Sum256(s.Key)
		keyID = "hmac-sha256:" + hex.EncodeToString(sum[:4])
	}
	return keyID, mac.Sum(nil), nil
}

// Service publishes snapshots and checks caps.
type Service struct {
	Store  Store
	Signer Signer
	Now    func() time.Time
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) Get(ctx context.Context, tenantID string) (Snapshot, error) {
	if s.Store == nil {
		return Snapshot{}, fmt.Errorf("%w: no store", ErrInvalid)
	}
	snap, err := s.Store.Latest(ctx, strings.TrimSpace(tenantID))
	if errors.Is(err, ErrNoSnapshot) {
		return Snapshot{}, ErrNoSnapshot
	}
	return snap, err
}

// Simulate computes the next snapshot and the changes it would make, saving nothing.
func (s *Service) Simulate(ctx context.Context, tenantID string, plan Plan) (Simulation, error) {
	if err := plan.Limits.Validate(); err != nil {
		return Simulation{}, err
	}
	if strings.TrimSpace(plan.Code) == "" {
		return Simulation{}, fmt.Errorf("%w: plan code is required", ErrInvalid)
	}
	current, err := s.Get(ctx, tenantID)
	if err != nil && !errors.Is(err, ErrNoSnapshot) {
		return Simulation{}, err
	}
	proposed := buildSnapshot(strings.TrimSpace(tenantID), plan, current.Version+1, "simulation", s.now())
	sim := Simulation{TenantID: proposed.TenantID, Proposed: proposed}
	if err == nil {
		sim.Current = &current
		sim.HashFrom = current.Hash
		sim.Changes = diff(current, proposed)
	} else {
		sim.Changes = []Change{{Field: "version", From: 0, To: proposed.Version}}
	}
	return sim, nil
}

// Publish signs and stores a new snapshot and its entitlement rows.
func (s *Service) Publish(ctx context.Context, tenantID string, plan Plan, source string) (Snapshot, error) {
	if s.Signer == nil {
		return Snapshot{}, ErrSigningNotConfigured
	}
	if err := plan.Limits.Validate(); err != nil {
		return Snapshot{}, err
	}
	if strings.TrimSpace(plan.Code) == "" {
		return Snapshot{}, fmt.Errorf("%w: plan code is required", ErrInvalid)
	}
	current, err := s.Get(ctx, strings.TrimSpace(tenantID))
	if err != nil && !errors.Is(err, ErrNoSnapshot) {
		return Snapshot{}, err
	}
	src := strings.TrimSpace(source)
	if src == "" {
		src = "plan"
	}
	proposed := buildSnapshot(strings.TrimSpace(tenantID), plan, current.Version+1, src, s.now())

	// The signature covers the policy and the moment of issue, not the version: the store
	// assigns the version under its own lock and cannot change what was signed.
	payload, err := json.Marshal(struct {
		TenantID    string          `json:"tenantId"`
		PlanCode    string          `json:"planCode"`
		Limits      Limits          `json:"limits"`
		Features    map[string]bool `json:"features"`
		Permissions []string        `json:"permissions"`
		Source      string          `json:"source"`
		Hash        string          `json:"policyHash"`
		IssuedAt    time.Time       `json:"issuedAt"`
	}{
		TenantID: proposed.TenantID, PlanCode: proposed.PlanCode, Limits: proposed.Limits,
		Features: proposed.Features, Permissions: proposed.Permissions,
		Source: proposed.Source, Hash: proposed.Hash, IssuedAt: proposed.CreatedAt,
	})
	if err != nil {
		return Snapshot{}, err
	}
	keyID, signature, err := s.Signer.Sign(payload)
	if err != nil {
		return Snapshot{}, err
	}
	proposed.KeyID = keyID

	if s.Store == nil {
		return Snapshot{}, fmt.Errorf("%w: no store", ErrInvalid)
	}
	return s.Store.Publish(ctx, proposed.TenantID, proposed, signature)
}

// EnsureCap refuses a write that would take a tenant past a cap, naming the cap.
// current is the caller's count read inside the same transaction as its write.
func (s *Service) EnsureCap(ctx context.Context, tenantID string, cap Cap, current, adding int) error {
	snap, err := s.Get(ctx, tenantID)
	if err != nil {
		return err
	}
	limit, ok := snap.Limits.For(cap)
	if !ok {
		return fmt.Errorf("%w: unknown cap %q", ErrInvalid, cap)
	}
	// limit 0 means the plan grants none of this resource; it is a cap, not "unlimited".
	if current+adding > limit {
		return &CapError{Cap: cap, Limit: limit, Current: current, Adding: adding}
	}
	return nil
}

// TrialPolicy is the subset of a trial grant that becomes an entitlement snapshot. It is
// a plain struct so this package never imports the trial package (which would make the
// dependency circular if a trial grant ever publishes its own snapshot).
type TrialPolicy struct {
	MaxStudents  int
	MaxBranches  int
	MaxDesktops  int
	MaxMobiles   int
	StorageGB    int
	MessagingOn  bool
	LivePayments bool
	Watermark    bool
	CostCeiling  int // currency minor units, 0 = unset; not an entitlement cap
}

// PlanFromTrial turns a trial grant into the trial plan, so a trial and a paid plan are the
// same kind of versioned snapshot. Publish it with source "trial_policy".
func PlanFromTrial(code string, p TrialPolicy, permissions []string) Plan {
	return Plan{
		Code: code,
		Limits: Limits{
			Students: p.MaxStudents, Branches: p.MaxBranches, Desktops: p.MaxDesktops,
			Mobiles: p.MaxMobiles, StorageGB: p.StorageGB,
		},
		Features: map[string]bool{
			"messaging":     p.MessagingOn,
			"live_payments": p.LivePayments,
			"watermark":     p.Watermark,
		},
		Permissions: permissions,
	}
}

func buildSnapshot(tenantID string, plan Plan, version int64, source string, now time.Time) Snapshot {
	n := plan.normalized()
	return Snapshot{
		TenantID:    tenantID,
		Version:     version,
		PlanCode:    n.Code,
		Limits:      n.Limits,
		Features:    n.Features,
		Permissions: n.Permissions,
		Source:      source,
		Hash:        HashOf(n),
		CreatedAt:   now.UTC(),
	}
}

func diff(before, after Snapshot) []Change {
	out := []Change{}
	add := func(field string, from, to any) {
		out = append(out, Change{Field: field, From: from, To: to})
	}
	if before.PlanCode != after.PlanCode {
		add("planCode", before.PlanCode, after.PlanCode)
	}
	for name, pair := range map[string][2]int{
		"limits.students":   {before.Limits.Students, after.Limits.Students},
		"limits.branches":   {before.Limits.Branches, after.Limits.Branches},
		"limits.desktops":   {before.Limits.Desktops, after.Limits.Desktops},
		"limits.mobiles":    {before.Limits.Mobiles, after.Limits.Mobiles},
		"limits.storage_gb": {before.Limits.StorageGB, after.Limits.StorageGB},
	} {
		if pair[0] != pair[1] {
			add(name, pair[0], pair[1])
		}
	}
	if before.Hash != after.Hash {
		add("hash", before.Hash, after.Hash)
	}
	return out
}
