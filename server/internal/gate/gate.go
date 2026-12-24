// Package gate implements the DAY-07 gate scan and release rules (D-01).
//
// A scan verifies the ID credential offline with a bounded revocation cache and
// stores one append-only event with the device time and cache age. A stale
// cache never claims fresh verification: it carries a warning. Release checks
// the approved collector list; an unapproved collector is blocked and escalated.
package gate

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	"campuscore/server/internal/credential"
)

const (
	FreshnessFresh   = "verified_fresh"
	FreshnessStale   = "verified_stale"
	FreshnessRevoked = "revoked"

	DecisionReleased = "released"
	DecisionBlocked  = "blocked"

	ReasonUnapproved = "unapproved_collector"

	DirectionOut = "out"
	DirectionIn  = "in"

	MethodQR     = "qr"
	MethodRFID   = "rfid"
	MethodBio    = "biometric"
	MethodManual = "manual"
	StaleWarning = "Revocation cache is stale. Verify the collector manually before release."
	DefaultCache = 5 * time.Minute
	ActionGate   = "gate.scan"
)

var (
	ErrScope      = errors.New("gate: tenant, branch and operation are required")
	ErrStore      = errors.New("gate: store is not configured")
	ErrInvalid    = errors.New("gate: invalid request")
	ErrConflict   = errors.New("gate: operation id was used for another gate event")
	ErrNotFound   = errors.New("gate: not found")
	ErrCredential = errors.New("gate: credential is not valid")
	ErrRevoked    = errors.New("gate: credential is revoked")
	ErrNotReady   = errors.New("gate: credential keys are not configured")
)

// ScanEvent is one stored gate scan. DeviceTime is the time reported by the
// device; CacheAgeSeconds is the age of its revocation cache at the scan.
type ScanEvent struct {
	ID              string    `json:"id"`
	TenantID        string    `json:"tenantId"`
	BranchID        string    `json:"branchId"`
	CredentialRef   string    `json:"credentialRef"`
	StudentID       string    `json:"studentId"`
	Direction       string    `json:"direction"`
	Method          string    `json:"method"`
	GateDeviceID    string    `json:"gateDeviceId,omitempty"`
	DeviceTime      time.Time `json:"deviceTime"`
	CacheAgeSeconds int64     `json:"cacheAgeSeconds"`
	VerifiedFresh   bool      `json:"verifiedFresh"`
	Freshness       string    `json:"freshness"`
	Warning         string    `json:"warning,omitempty"`
	OperationID     string    `json:"operationId"`
	ReceivedAt      time.Time `json:"receivedAt"`
}

// Collector is one person on a student's authorised pickup list.
type Collector struct {
	ID           string `json:"id"`
	DisplayName  string `json:"displayName"`
	Relationship string `json:"relationship"`
	Approved     bool   `json:"approved"`
}

// CollectorList is the collector list for one student.
type CollectorList struct {
	StudentID  string      `json:"studentId"`
	Collectors []Collector `json:"collectors"`
}

// Pickup is one release decision. Unapproved collectors are blocked and
// escalated; a stale cache keeps its warning in the decision.
type Pickup struct {
	ID              string    `json:"id"`
	TenantID        string    `json:"tenantId"`
	BranchID        string    `json:"branchId"`
	OperationID     string    `json:"operationId"`
	ScanID          string    `json:"scanId"`
	StudentID       string    `json:"studentId"`
	CollectorID     string    `json:"collectorId"`
	CollectorName   string    `json:"collectorName,omitempty"`
	Status          string    `json:"status"`
	Reason          string    `json:"reason,omitempty"`
	Escalated       bool      `json:"escalated"`
	Freshness       string    `json:"freshness"`
	Warning         string    `json:"warning,omitempty"`
	DeviceTime      time.Time `json:"deviceTime"`
	CacheAgeSeconds int64     `json:"cacheAgeSeconds"`
	RecordedAt      time.Time `json:"recordedAt"`
}

// ScanInput is one offline credential scan.
type ScanInput struct {
	BranchID          string
	Token             string
	Direction         string
	Method            string
	GateDeviceID      string
	DeviceTime        time.Time
	CacheAge          time.Duration
	CachedRevocations map[string]bool
	OperationID       string
}

// PickupInput is one release request after a credential scan.
type PickupInput struct {
	BranchID          string
	Token             string
	CollectorID       string
	GateDeviceID      string
	DeviceTime        time.Time
	CacheAge          time.Duration
	CachedRevocations map[string]bool
	OperationID       string
}

// Store persists scans, pickup decisions and collector approvals. Scans,
// pickups and collector approval decisions are append-only; scans and pickups
// are idempotent on the tenant operation id.
type Store interface {
	SaveScan(ctx context.Context, tenantID string, event ScanEvent) (ScanEvent, bool, error)
	SavePickup(ctx context.Context, tenantID string, pickup Pickup) (Pickup, bool, error)
	SaveCollector(ctx context.Context, tenantID, branchID, studentID string, collector Collector) error
	ListCollectors(ctx context.Context, tenantID, branchID, studentID string) ([]Collector, error)
}

// Service applies gate scan and release rules over a Store and the credential
// verification keyring.
type Service struct {
	Store       Store
	Keys        *credential.Keyring
	Audience    string
	MaxCacheAge time.Duration
	Now         func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) maxCacheAge() time.Duration {
	if s != nil && s.MaxCacheAge > 0 {
		return s.MaxCacheAge
	}
	return DefaultCache
}

func validateScope(tenantID, branchID, operationID string) (string, string, string, error) {
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	operation := strings.TrimSpace(operationID)
	if tenant == "" || branch == "" || operation == "" {
		return "", "", "", ErrScope
	}
	return tenant, branch, operation, nil
}

// Scan verifies the token offline and stores one scan event. A cache older
// than MaxCacheAge marks the scan stale and adds a warning.
func (s *Service) Scan(ctx context.Context, tenantID string, in ScanInput) (ScanEvent, error) {
	if s == nil || s.Store == nil {
		return ScanEvent{}, ErrStore
	}
	if s.Keys == nil {
		return ScanEvent{}, ErrNotReady
	}
	tenant, branch, operation, err := validateScope(tenantID, in.BranchID, in.OperationID)
	if err != nil {
		return ScanEvent{}, err
	}
	token := strings.TrimSpace(in.Token)
	if token == "" {
		return ScanEvent{}, fmt.Errorf("%w: token is required", ErrInvalid)
	}
	if in.CacheAge < 0 {
		return ScanEvent{}, fmt.Errorf("%w: cache age must not be negative", ErrInvalid)
	}
	direction := strings.ToLower(strings.TrimSpace(in.Direction))
	if direction == "" {
		direction = DirectionOut
	}
	if direction != DirectionIn && direction != DirectionOut {
		return ScanEvent{}, fmt.Errorf("%w: unknown direction", ErrInvalid)
	}
	method := strings.ToLower(strings.TrimSpace(in.Method))
	if method == "" {
		method = MethodQR
	}
	switch method {
	case MethodQR, MethodRFID, MethodBio, MethodManual:
	default:
		return ScanEvent{}, fmt.Errorf("%w: unknown method", ErrInvalid)
	}
	deviceTime := in.DeviceTime.UTC()
	if deviceTime.IsZero() {
		deviceTime = s.now()
	}
	audience := strings.TrimSpace(s.Audience)
	if audience == "" {
		audience = "gate"
	}
	maxAge := s.maxCacheAge()
	cacheAgeSeconds := int64(in.CacheAge / time.Second)
	if in.CacheAge%time.Second != 0 {
		cacheAgeSeconds++
	}
	fresh := in.CacheAge <= maxAge
	revoked := make(map[string]bool, len(in.CachedRevocations))
	for ref, value := range in.CachedRevocations {
		if value {
			revoked[strings.TrimSpace(ref)] = true
		}
	}
	rc := &credential.RevocationCache{
		Revoked:   revoked,
		FetchedAt: deviceTime.Add(-in.CacheAge),
		MaxAge:    maxAge,
	}
	claims, err := credential.Open(token, s.Keys, tenant, audience, deviceTime, rc)
	if err != nil && !errors.Is(err, credential.ErrFreshnessUnknown) && !errors.Is(err, credential.ErrRevoked) {
		return ScanEvent{}, fmt.Errorf("%w: %v", ErrCredential, err)
	}
	if claims.Branch != "" && claims.Branch != branch {
		return ScanEvent{}, fmt.Errorf("%w: credential belongs to another branch", ErrCredential)
	}
	studentID := strings.TrimSpace(claims.StudentID)
	if claims.SubjectKind != "student" || studentID == "" {
		return ScanEvent{}, fmt.Errorf("%w: credential has no student subject reference", ErrCredential)
	}
	event := ScanEvent{
		TenantID: tenant, BranchID: branch, CredentialRef: claims.CredRef,
		StudentID: studentID, Direction: direction, Method: method,
		GateDeviceID: strings.TrimSpace(in.GateDeviceID),
		DeviceTime:   deviceTime, CacheAgeSeconds: cacheAgeSeconds,
		VerifiedFresh: fresh, Freshness: FreshnessFresh,
		OperationID: operation, ReceivedAt: s.now(),
	}
	if !fresh {
		event.Freshness = FreshnessStale
		event.Warning = StaleWarning
	}
	if errors.Is(err, credential.ErrRevoked) {
		event.VerifiedFresh = false
		event.Freshness = FreshnessRevoked
		event.Warning = ""
		saved, _, saveErr := s.Store.SaveScan(ctx, tenant, event)
		if saveErr != nil {
			return ScanEvent{}, saveErr
		}
		return saved, ErrRevoked
	}
	saved, _, err := s.Store.SaveScan(ctx, tenant, event)
	if err != nil {
		return ScanEvent{}, err
	}
	return saved, nil
}

// Pickup scans the credential and checks the approved collector list. An
// unapproved collector blocks release and records an escalation.
func (s *Service) Pickup(ctx context.Context, tenantID string, in PickupInput) (Pickup, error) {
	if s == nil || s.Store == nil {
		return Pickup{}, ErrStore
	}
	tenant, branch, operation, err := validateScope(tenantID, in.BranchID, in.OperationID)
	if err != nil {
		return Pickup{}, err
	}
	collectorID := strings.TrimSpace(in.CollectorID)
	if collectorID == "" {
		return Pickup{}, fmt.Errorf("%w: collectorId is required", ErrInvalid)
	}
	scan, err := s.Scan(ctx, tenant, ScanInput{
		BranchID: branch, Token: in.Token, Direction: DirectionOut, Method: MethodQR,
		GateDeviceID: in.GateDeviceID, DeviceTime: in.DeviceTime, CacheAge: in.CacheAge,
		CachedRevocations: in.CachedRevocations, OperationID: operation,
	})
	if err != nil {
		return Pickup{}, err
	}
	collectors, err := s.Store.ListCollectors(ctx, tenant, branch, scan.StudentID)
	if err != nil {
		return Pickup{}, err
	}
	var matched *Collector
	for i := range collectors {
		if strings.TrimSpace(collectors[i].ID) == collectorID {
			matched = &collectors[i]
			break
		}
	}
	pickup := Pickup{
		TenantID: tenant, BranchID: branch, OperationID: operation,
		ScanID: scan.ID, StudentID: scan.StudentID, CollectorID: collectorID,
		Status: DecisionBlocked, Reason: ReasonUnapproved, Escalated: true,
		Freshness: scan.Freshness, Warning: scan.Warning,
		DeviceTime: scan.DeviceTime, CacheAgeSeconds: scan.CacheAgeSeconds,
		RecordedAt: s.now(),
	}
	if matched != nil && matched.Approved {
		pickup.CollectorName = matched.DisplayName
		pickup.Status = DecisionReleased
		pickup.Reason = ""
		pickup.Escalated = false
	}
	saved, _, err := s.Store.SavePickup(ctx, tenant, pickup)
	if err != nil {
		return Pickup{}, err
	}
	return saved, nil
}

// Collectors returns the collector list for one student.
func (s *Service) Collectors(ctx context.Context, tenantID, branchID, studentID string) (CollectorList, error) {
	if s == nil || s.Store == nil {
		return CollectorList{}, ErrStore
	}
	tenant, branch, _, err := validateScope(tenantID, branchID, studentID)
	if err != nil {
		return CollectorList{}, err
	}
	student := strings.TrimSpace(studentID)
	items, err := s.Store.ListCollectors(ctx, tenant, branch, student)
	if err != nil {
		return CollectorList{}, err
	}
	if items == nil {
		items = []Collector{}
	}
	return CollectorList{StudentID: student, Collectors: items}, nil
}

func newID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("gate-%d", time.Now().UnixNano())
	}
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

// MemoryStore is an in-memory gate store for tests and previews.
type MemoryStore struct {
	mu         sync.Mutex
	scans      map[string]ScanEvent
	pickups    map[string]Pickup
	collectors map[string][]Collector
}

// NewMemoryStore creates an empty store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		scans:      make(map[string]ScanEvent),
		pickups:    make(map[string]Pickup),
		collectors: make(map[string][]Collector),
	}
}

func operationKey(tenantID, operationID string) string {
	return strings.TrimSpace(tenantID) + "|" + strings.TrimSpace(operationID)
}

func collectorKey(tenantID, branchID, studentID string) string {
	return strings.TrimSpace(tenantID) + "|" + strings.TrimSpace(branchID) + "|" + strings.TrimSpace(studentID)
}

// SetCollectors seeds the collector list for one student.
func (m *MemoryStore) SetCollectors(tenantID, branchID, studentID string, collectors []Collector) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.collectors[collectorKey(tenantID, branchID, studentID)] = append([]Collector(nil), collectors...)
}

func (m *MemoryStore) SaveCollector(_ context.Context, tenantID, branchID, studentID string, collector Collector) error {
	if strings.TrimSpace(collector.ID) == "" || strings.TrimSpace(collector.DisplayName) == "" {
		return fmt.Errorf("%w: collector id and name are required", ErrInvalid)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.collectors == nil {
		m.collectors = make(map[string][]Collector)
	}
	key := collectorKey(tenantID, branchID, studentID)
	// Append only: an earlier approval decision remains in the history. The
	// current list is derived from the latest decision for each collector.
	m.collectors[key] = append(m.collectors[key], collector)
	return nil
}

// CollectorHistory returns every stored collector decision, oldest first. It is
// exposed for tests and audit screens; ListCollectors returns only the latest
// decision per collector.
func (m *MemoryStore) CollectorHistory(tenantID, branchID, studentID string) []Collector {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]Collector(nil), m.collectors[collectorKey(tenantID, branchID, studentID)]...)
}

func (m *MemoryStore) ListCollectors(_ context.Context, tenantID, branchID, studentID string) ([]Collector, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	history := m.collectors[collectorKey(tenantID, branchID, studentID)]
	latest := make([]Collector, 0, len(history))
	index := make(map[string]int, len(history))
	for _, collector := range history {
		if pos, ok := index[collector.ID]; ok {
			latest[pos] = collector
			continue
		}
		index[collector.ID] = len(latest)
		latest = append(latest, collector)
	}
	return latest, nil
}

func (m *MemoryStore) SaveScan(_ context.Context, tenantID string, event ScanEvent) (ScanEvent, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := operationKey(tenantID, event.OperationID)
	if existing, ok := m.scans[key]; ok {
		if existing.BranchID != event.BranchID || existing.CredentialRef != event.CredentialRef ||
			existing.StudentID != event.StudentID || existing.Direction != event.Direction || existing.Method != event.Method {
			return ScanEvent{}, false, ErrConflict
		}
		return existing, false, nil
	}
	event.ID = newID()
	event.TenantID = tenantID
	m.scans[key] = event
	return event, true, nil
}

func (m *MemoryStore) SavePickup(_ context.Context, tenantID string, pickup Pickup) (Pickup, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := operationKey(tenantID, pickup.OperationID)
	if existing, ok := m.pickups[key]; ok {
		if existing.BranchID != pickup.BranchID || existing.CollectorID != pickup.CollectorID ||
			existing.StudentID != pickup.StudentID || existing.ScanID != pickup.ScanID {
			return Pickup{}, false, ErrConflict
		}
		return existing, false, nil
	}
	pickup.ID = newID()
	pickup.TenantID = tenantID
	m.pickups[key] = pickup
	return pickup, true, nil
}

// ScanCount returns the number of stored scans for tests.
func (m *MemoryStore) ScanCount() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.scans)
}

// PickupCount returns the number of stored pickup decisions for tests.
func (m *MemoryStore) PickupCount() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.pickups)
}
