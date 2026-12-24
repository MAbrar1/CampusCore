package credential

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"
)

// State is the credential lifecycle state.
type State string

const (
	StateDraft     State = "draft"
	StateIssued    State = "issued"
	StateActive    State = "active"
	StateSuspended State = "suspended"
	StateRevoked   State = "revoked"
	StateExpired   State = "expired"
	StateReplaced  State = "replaced"
)

var (
	ErrNotFound = errors.New("credential: credential not found")
	ErrInvalid  = errors.New("credential: invalid credential request")
	ErrConflict = errors.New("credential: credential state conflict")
	ErrNotReady = errors.New("credential: credential service is not configured")
)

// Credential is one versioned credential record. The opaque credential reference
// is what the QR token carries; it is never a student or staff database id.
type Credential struct {
	ID          string    `json:"id"`
	TenantID    string    `json:"tenantId"`
	BranchID    string    `json:"branchId"`
	CredRef     string    `json:"credentialRef"`
	SubjectKind string    `json:"subjectKind"`
	SubjectID   string    `json:"subjectId"`
	Audience    string    `json:"audience"`
	Version     int       `json:"version"`
	State       State     `json:"state"`
	IssuedAt    time.Time `json:"issuedAt"`
	ExpiresAt   time.Time `json:"expiresAt"`
	KeyID       string    `json:"keyId"`
	ReplacedBy  string    `json:"replacedBy,omitempty"`
	UpdatedAt   time.Time `json:"updatedAt"`
}

// Event is one append-only credential lifecycle entry.
type Event struct {
	ID         string    `json:"id"`
	CredRef    string    `json:"credentialRef"`
	FromState  State     `json:"fromState,omitempty"`
	ToState    State     `json:"toState"`
	Version    int       `json:"version"`
	Actor      string    `json:"actor,omitempty"`
	Reason     string    `json:"reason,omitempty"`
	RecordedAt time.Time `json:"recordedAt"`
}

// RevocationList is the versioned set of references that an offline verifier
// must refuse after it refreshes its cache.
type RevocationList struct {
	TenantID    string    `json:"tenantId"`
	BranchID    string    `json:"branchId,omitempty"`
	Version     int64     `json:"version"`
	UpdatedAt   time.Time `json:"updatedAt"`
	RevokedRefs []string  `json:"revokedRefs"`
}

// Store persists credential state and append-only lifecycle history.
type Store interface {
	Create(ctx context.Context, tenantID string, cred Credential, event Event) error
	Get(ctx context.Context, tenantID, credRef string) (Credential, error)
	Update(ctx context.Context, tenantID, credRef string, expect State, to State, actor, reason string, at time.Time) (Credential, error)
	Reissue(ctx context.Context, tenantID, oldRef string, next Credential, actor, reason string, at time.Time) error
	History(ctx context.Context, tenantID, credRef string) ([]Event, error)
	RevocationList(ctx context.Context, tenantID, branchID string, sinceVersion int64) (RevocationList, error)
}

// CanTransition reports whether the credential state machine allows from -> to.
func CanTransition(from, to State) bool {
	switch from {
	case StateDraft:
		return to == StateIssued || to == StateRevoked
	case StateIssued:
		return to == StateActive || to == StateSuspended || to == StateRevoked ||
			to == StateExpired || to == StateReplaced
	case StateActive:
		return to == StateSuspended || to == StateRevoked || to == StateExpired || to == StateReplaced
	case StateSuspended:
		return to == StateActive || to == StateRevoked || to == StateExpired || to == StateReplaced
	case StateExpired:
		return to == StateReplaced
	default:
		return false
	}
}

func needsRevocation(state State) bool {
	return state == StateSuspended || state == StateRevoked || state == StateExpired || state == StateReplaced
}

type revocationEntry struct {
	branchID string
	ref      string
	at       time.Time
}

// MemoryStore is a thread-safe in-memory credential store for tests and local
// previews. Lifecycle history is append-only; current state and revocation sets
// are derived from the latest decision.
type MemoryStore struct {
	mu                sync.Mutex
	credentials       map[string]map[string]Credential
	events            map[string]map[string][]Event
	revoked           map[string]map[string]revocationEntry
	revocationVersion map[string]int64
	revocationUpdated map[string]time.Time
}

// NewMemoryStore creates an empty credential store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		credentials:       make(map[string]map[string]Credential),
		events:            make(map[string]map[string][]Event),
		revoked:           make(map[string]map[string]revocationEntry),
		revocationVersion: make(map[string]int64),
		revocationUpdated: make(map[string]time.Time),
	}
}

func newOpaqueID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("cred-%d", time.Now().UnixNano())
	}
	return hex.EncodeToString(b[:])
}

func (m *MemoryStore) ensureTenant(tenantID string) {
	if m.credentials[tenantID] == nil {
		m.credentials[tenantID] = make(map[string]Credential)
	}
	if m.events[tenantID] == nil {
		m.events[tenantID] = make(map[string][]Event)
	}
	if m.revoked[tenantID] == nil {
		m.revoked[tenantID] = make(map[string]revocationEntry)
	}
}

func (m *MemoryStore) bumpRevocation(tenantID string, branchID, ref string, invalid bool, at time.Time) {
	if branchID != "" && ref != "" {
		if invalid {
			m.revoked[tenantID][ref] = revocationEntry{branchID: branchID, ref: ref, at: at}
		} else {
			delete(m.revoked[tenantID], ref)
		}
	}
	m.revocationVersion[tenantID]++
	m.revocationUpdated[tenantID] = at
}

func (m *MemoryStore) Create(_ context.Context, tenantID string, cred Credential, event Event) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.credentials == nil {
		m.credentials = make(map[string]map[string]Credential)
	}
	if m.events == nil {
		m.events = make(map[string]map[string][]Event)
	}
	if m.revoked == nil {
		m.revoked = make(map[string]map[string]revocationEntry)
	}
	m.ensureTenant(tenantID)
	if _, exists := m.credentials[tenantID][cred.CredRef]; exists {
		return ErrConflict
	}
	cred.TenantID = tenantID
	m.credentials[tenantID][cred.CredRef] = cred
	m.events[tenantID][cred.CredRef] = append(m.events[tenantID][cred.CredRef], event)
	if needsRevocation(cred.State) {
		m.bumpRevocation(tenantID, cred.BranchID, cred.CredRef, true, cred.UpdatedAt)
	}
	return nil
}

func (m *MemoryStore) Get(_ context.Context, tenantID, credRef string) (Credential, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	cred, ok := m.credentials[tenantID][credRef]
	if !ok {
		return Credential{}, ErrNotFound
	}
	return cred, nil
}

func (m *MemoryStore) Update(_ context.Context, tenantID, credRef string, expect State, to State, actor, reason string, at time.Time) (Credential, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.ensureTenant(tenantID)
	cred, ok := m.credentials[tenantID][credRef]
	if !ok {
		return Credential{}, ErrNotFound
	}
	if expect != "" && cred.State != expect {
		return Credential{}, ErrConflict
	}
	if !CanTransition(cred.State, to) {
		return Credential{}, ErrConflict
	}
	from := cred.State
	cred.State = to
	cred.UpdatedAt = at
	m.credentials[tenantID][credRef] = cred
	m.events[tenantID][credRef] = append(m.events[tenantID][credRef], Event{
		ID: newOpaqueID(), CredRef: credRef, FromState: from, ToState: to,
		Version: cred.Version, Actor: actor, Reason: reason, RecordedAt: at,
	})
	if needsRevocation(from) != needsRevocation(to) || needsRevocation(to) {
		m.bumpRevocation(tenantID, cred.BranchID, credRef, needsRevocation(to), at)
	}
	return cred, nil
}

func (m *MemoryStore) Reissue(_ context.Context, tenantID, oldRef string, next Credential, actor, reason string, at time.Time) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.ensureTenant(tenantID)
	old, ok := m.credentials[tenantID][oldRef]
	if !ok {
		return ErrNotFound
	}
	if old.State == StateRevoked || old.State == StateReplaced {
		return ErrConflict
	}
	if _, exists := m.credentials[tenantID][next.CredRef]; exists {
		return ErrConflict
	}
	from := old.State
	old.State = StateReplaced
	old.ReplacedBy = next.CredRef
	old.UpdatedAt = at
	m.credentials[tenantID][oldRef] = old
	m.events[tenantID][oldRef] = append(m.events[tenantID][oldRef], Event{
		ID: newOpaqueID(), CredRef: oldRef, FromState: from, ToState: StateReplaced,
		Version: old.Version, Actor: actor, Reason: reason, RecordedAt: at,
	})
	m.bumpRevocation(tenantID, old.BranchID, oldRef, true, at)
	next.TenantID = tenantID
	m.credentials[tenantID][next.CredRef] = next
	m.events[tenantID][next.CredRef] = append(m.events[tenantID][next.CredRef], Event{
		ID: newOpaqueID(), CredRef: next.CredRef, ToState: next.State,
		Version: next.Version, Actor: actor, Reason: reason, RecordedAt: at,
	})
	if needsRevocation(next.State) {
		m.bumpRevocation(tenantID, next.BranchID, next.CredRef, true, at)
	}
	return nil
}

func (m *MemoryStore) History(_ context.Context, tenantID, credRef string) ([]Event, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.credentials[tenantID][credRef]; !ok {
		return nil, ErrNotFound
	}
	return append([]Event(nil), m.events[tenantID][credRef]...), nil
}

func (m *MemoryStore) RevocationList(_ context.Context, tenantID, branchID string, sinceVersion int64) (RevocationList, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	_ = sinceVersion
	list := RevocationList{
		TenantID: tenantID, BranchID: strings.TrimSpace(branchID),
		Version:     m.revocationVersion[tenantID],
		UpdatedAt:   m.revocationUpdated[tenantID],
		RevokedRefs: make([]string, 0),
	}
	branch := strings.TrimSpace(branchID)
	for ref, entry := range m.revoked[tenantID] {
		if branch != "" && entry.branchID != branch {
			continue
		}
		list.RevokedRefs = append(list.RevokedRefs, ref)
	}
	sort.Strings(list.RevokedRefs)
	return list, nil
}

var _ Store = (*MemoryStore)(nil)
