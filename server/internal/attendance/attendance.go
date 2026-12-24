// Attendance register (DAY-03, D-01 and D-02).
//
// Attendance is an append-only event stream. A mark never overwrites an earlier
// mark: a correction or a second teacher's submission adds a new event with a
// new operation id. The register is derived from the events; the latest
// authorised event wins and every earlier event stays in the history.
//
// Absence alerts are claimed once per student per day. A retry of the same
// operation returns the original event and sends no second alert.
package attendance

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	StatusPresent   = "present"
	StatusAbsent    = "absent"
	StatusLate      = "late"
	StatusExcused   = "excused"
	StatusLeftEarly = "left_early"

	SourceManual          = "manual"
	SourceQR              = "qr"
	SourceBiometricImport = "biometric_import"
	SourceGuardianRequest = "guardian_request"
	SourceSystem          = "system"

	StateOpen = "open"
)

var (
	// ErrScope means the tenant, branch or session scope is missing or invalid.
	ErrScope = errors.New("attendance: scope is required")
	// ErrStore means no attendance store is configured.
	ErrStore = errors.New("attendance: store is not configured")
	// ErrInvalid means a field in the mark is missing or malformed.
	ErrInvalid = errors.New("attendance: invalid mark")
	// ErrConflict means an operation id was reused with different data.
	ErrConflict = errors.New("attendance: operation id already used for another mark")
	// ErrNotFound means no such session or event exists in the branch.
	ErrNotFound = errors.New("attendance: not found")
)

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

// Session is one class roll call for one date and session code (for example
// "morning").
type Session struct {
	ID           string `json:"id"`
	TenantID     string `json:"tenantId"`
	BranchID     string `json:"branchId"`
	ClassGroupID string `json:"classGroupId"`
	SessionDate  string `json:"sessionDate"`
	SessionCode  string `json:"sessionCode"`
	State        string `json:"state"`
	CreatedBy    string `json:"createdBy"`
}

// Event is one immutable attendance mark. The natural idempotency key is
// (tenant, OperationID); a retry with the same key returns the stored event.
type Event struct {
	ID          string    `json:"id"`
	TenantID    string    `json:"tenantId"`
	BranchID    string    `json:"branchId"`
	SessionID   string    `json:"sessionId"`
	StudentID   string    `json:"studentId"`
	Status      string    `json:"status"`
	ActorUserID string    `json:"actorUserId"`
	Reason      string    `json:"reason,omitempty"`
	Source      string    `json:"source"`
	EventAt     time.Time `json:"eventAt"`
	OperationID string    `json:"operationId"`
}

// MarkInput is a request to record one attendance mark.
type MarkInput struct {
	BranchID     string
	ClassGroupID string
	SessionDate  string
	SessionCode  string
	StudentID    string
	Status       string
	ActorUserID  string
	Reason       string
	Source       string
	EventAt      time.Time
	OperationID  string
}

// MarkResult reports the stored event, whether it was new, and whether an
// absence alert was claimed by this call.
type MarkResult struct {
	Event     Event   `json:"event"`
	Session   Session `json:"session"`
	Created   bool    `json:"created"`
	AlertSent bool    `json:"alertSent"`
}

// RegisterRow is one student's derived result for a session. History is newest
// first, so History[0] is the winning authorised event.
type RegisterRow struct {
	StudentID   string    `json:"studentId"`
	Status      string    `json:"status"`
	EventID     string    `json:"eventId"`
	ActorUserID string    `json:"actorUserId"`
	EventAt     time.Time `json:"eventAt"`
	OperationID string    `json:"operationId"`
	History     []Event   `json:"history"`
}

// Register is the derived view for one session.
type Register struct {
	SessionID string        `json:"sessionId"`
	Rows      []RegisterRow `json:"rows"`
}

// RosterStudent is one enrolled learner on a class roster for a date.
type RosterStudent struct {
	StudentID       string `json:"studentId"`
	AdmissionNumber string `json:"admissionNumber"`
	LegalName       string `json:"legalName"`
	CallName        string `json:"callName"`
	RollNumber      string `json:"rollNumber"`
}

// Roster is the active class list for one class group and date.
type Roster struct {
	ClassGroupID string          `json:"classGroupId"`
	SessionDate  string          `json:"sessionDate"`
	Items        []RosterStudent `json:"items"`
}

// Store persists sessions, events, class rosters and absence alert claims.
// Implementations must keep events append-only and make InsertEvent idempotent
// on the tenant and operation id.
type Store interface {
	UpsertSession(ctx context.Context, tenantID string, session Session) (Session, error)
	InsertEvent(ctx context.Context, tenantID string, event Event) (Event, bool, error)
	ListEvents(ctx context.Context, tenantID, branchID, sessionID string) ([]Event, error)
	ListRoster(ctx context.Context, tenantID, branchID, classGroupID, date string) ([]RosterStudent, error)
	ClaimAbsenceAlert(ctx context.Context, tenantID, branchID, studentID, date string) (bool, error)
}

// Service applies the attendance rules over a Store.
type Service struct {
	Store Store
	Now   func() time.Time
}

// Mark records one attendance event and claims the absence alert once for an
// absent student on that date. A repeated operation id returns the stored event
// and never sends a second alert.
func (s *Service) Mark(ctx context.Context, tenantID string, in MarkInput) (MarkResult, error) {
	if s == nil || s.Store == nil {
		return MarkResult{}, ErrStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(in.BranchID)
	classGroup := strings.TrimSpace(in.ClassGroupID)
	student := strings.TrimSpace(in.StudentID)
	actor := strings.TrimSpace(in.ActorUserID)
	operation := strings.TrimSpace(in.OperationID)
	date := strings.TrimSpace(in.SessionDate)
	code := strings.TrimSpace(in.SessionCode)
	status := strings.ToLower(strings.TrimSpace(in.Status))
	source := strings.ToLower(strings.TrimSpace(in.Source))
	if source == "" {
		source = SourceManual
	}
	if err := validateScope(tenant, branch); err != nil {
		return MarkResult{}, err
	}
	fields := []struct {
		name  string
		value string
	}{
		{"classGroupId", classGroup}, {"studentId", student},
		{"actorUserId", actor}, {"operationId", operation},
	}
	for _, field := range fields {
		if !isUUID(field.value) {
			return MarkResult{}, fmt.Errorf("%w: %s must be a UUID", ErrInvalid, field.name)
		}
	}
	if _, err := time.Parse("2006-01-02", date); err != nil {
		return MarkResult{}, fmt.Errorf("%w: sessionDate must be YYYY-MM-DD", ErrInvalid)
	}
	if code == "" || len(code) > 32 {
		return MarkResult{}, fmt.Errorf("%w: sessionCode is required and must be 32 characters or fewer", ErrInvalid)
	}
	if !validStatus(status) {
		return MarkResult{}, fmt.Errorf("%w: unknown status %q", ErrInvalid, status)
	}
	if !validSource(source) {
		return MarkResult{}, fmt.Errorf("%w: unknown source %q", ErrInvalid, source)
	}
	eventAt := in.EventAt.UTC()
	if eventAt.IsZero() {
		eventAt = s.now().UTC()
	}
	reason := strings.TrimSpace(in.Reason)
	if len(reason) > 500 {
		return MarkResult{}, fmt.Errorf("%w: reason must be 500 characters or fewer", ErrInvalid)
	}

	session, err := s.Store.UpsertSession(ctx, tenant, Session{
		TenantID: tenant, BranchID: branch, ClassGroupID: classGroup,
		SessionDate: date, SessionCode: code, State: StateOpen, CreatedBy: actor,
	})
	if err != nil {
		return MarkResult{}, err
	}
	event := Event{
		TenantID: tenant, BranchID: branch, SessionID: session.ID,
		StudentID: student, Status: status, ActorUserID: actor,
		Reason: reason, Source: source, EventAt: eventAt, OperationID: operation,
	}
	stored, created, err := s.Store.InsertEvent(ctx, tenant, event)
	if err != nil {
		return MarkResult{}, err
	}
	result := MarkResult{Event: stored, Session: session, Created: created}
	if stored.Status == StatusAbsent {
		// Claim on every absent mark, not only a new event: a retry after a failed
		// claim heals the alert, and a day already claimed returns false.
		claimed, claimErr := s.Store.ClaimAbsenceAlert(ctx, tenant, branch, stored.StudentID, session.SessionDate)
		if claimErr != nil {
			return result, claimErr
		}
		result.AlertSent = claimed
	}
	return result, nil
}

// Register derives the current status for each student in a session from the
// event stream. The latest event by EventAt wins, with OperationID as a stable
// tie-breaker; every event stays in History.
func (s *Service) Register(ctx context.Context, tenantID, branchID, sessionID string) (Register, error) {
	if s == nil || s.Store == nil {
		return Register{}, ErrStore
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	id := strings.TrimSpace(sessionID)
	if err := validateScope(tenant, branch); err != nil {
		return Register{}, err
	}
	if !isUUID(id) {
		return Register{}, fmt.Errorf("%w: sessionId must be a UUID", ErrInvalid)
	}
	events, err := s.Store.ListEvents(ctx, tenant, branch, id)
	if err != nil {
		return Register{}, err
	}
	byStudent := make(map[string][]Event)
	for _, event := range events {
		byStudent[event.StudentID] = append(byStudent[event.StudentID], event)
	}
	students := make([]string, 0, len(byStudent))
	for student := range byStudent {
		students = append(students, student)
	}
	sort.Strings(students)
	rows := make([]RegisterRow, 0, len(students))
	for _, student := range students {
		history := byStudent[student]
		sort.SliceStable(history, func(i, j int) bool {
			if !history[i].EventAt.Equal(history[j].EventAt) {
				return history[i].EventAt.After(history[j].EventAt)
			}
			return history[i].OperationID > history[j].OperationID
		})
		latest := history[0]
		rows = append(rows, RegisterRow{
			StudentID: student, Status: latest.Status, EventID: latest.ID,
			ActorUserID: latest.ActorUserID, EventAt: latest.EventAt,
			OperationID: latest.OperationID, History: history,
		})
	}
	return Register{SessionID: id, Rows: rows}, nil
}

// Roster returns the active enrolled students for one class group on a date.
func (s *Service) Roster(ctx context.Context, tenantID, branchID, classGroupID, date string) (Roster, error) {
	if s == nil || s.Store == nil {
		return Roster{}, ErrStore
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	classGroup := strings.TrimSpace(classGroupID)
	day := strings.TrimSpace(date)
	if err := validateScope(tenant, branch); err != nil {
		return Roster{}, err
	}
	if !isUUID(classGroup) {
		return Roster{}, fmt.Errorf("%w: classGroupId must be a UUID", ErrInvalid)
	}
	if _, err := time.Parse("2006-01-02", day); err != nil {
		return Roster{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	items, err := s.Store.ListRoster(ctx, tenant, branch, classGroup, day)
	if err != nil {
		return Roster{}, err
	}
	if items == nil {
		items = []RosterStudent{}
	}
	return Roster{ClassGroupID: classGroup, SessionDate: day, Items: items}, nil
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func validStatus(status string) bool {
	switch status {
	case StatusPresent, StatusAbsent, StatusLate, StatusExcused, StatusLeftEarly:
		return true
	}
	return false
}

func validSource(source string) bool {
	switch source {
	case SourceManual, SourceQR, SourceBiometricImport, SourceGuardianRequest, SourceSystem:
		return true
	}
	return false
}

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func validateScope(tenant, branch string) error {
	if tenant == "" || branch == "" {
		return ErrScope
	}
	if !isUUID(tenant) || !isUUID(branch) {
		return fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return nil
}

func newUUID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("%d", time.Now().UnixNano())
	}
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}

// MemoryStore is an append-only in-memory store for tests and previews.
type MemoryStore struct {
	mu       sync.Mutex
	sessions map[string]Session
	byOp     map[string]Event
	bySess   map[string][]Event
	alerts   map[string]struct{}
	rosters  map[string][]RosterStudent
}

// NewMemoryStore creates an empty store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		sessions: make(map[string]Session),
		byOp:     make(map[string]Event),
		bySess:   make(map[string][]Event),
		alerts:   make(map[string]struct{}),
		rosters:  make(map[string][]RosterStudent),
	}
}

func sessionKey(tenant string, s Session) string {
	return strings.Join([]string{tenant, s.BranchID, s.ClassGroupID, s.SessionDate, s.SessionCode}, "|")
}

func eventKey(tenant, operationID string) string { return tenant + "|" + operationID }

func (m *MemoryStore) UpsertSession(_ context.Context, tenantID string, session Session) (Session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := sessionKey(tenantID, session)
	if existing, ok := m.sessions[key]; ok {
		// A repeated roll call reuses the session without resetting its state.
		return existing, nil
	}
	session.ID = newUUID()
	session.TenantID = tenantID
	session.State = StateOpen
	m.sessions[key] = session
	return session, nil
}

func (m *MemoryStore) InsertEvent(_ context.Context, tenantID string, event Event) (Event, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := eventKey(tenantID, event.OperationID)
	if existing, ok := m.byOp[key]; ok {
		if existing.SessionID != event.SessionID || existing.StudentID != event.StudentID ||
			existing.Status != event.Status || existing.ActorUserID != event.ActorUserID {
			return Event{}, false, ErrConflict
		}
		return existing, false, nil
	}
	event.ID = newUUID()
	event.TenantID = tenantID
	m.byOp[key] = event
	sessKey := tenantID + "|" + event.SessionID
	m.bySess[sessKey] = append(m.bySess[sessKey], event)
	return event, true, nil
}

func (m *MemoryStore) ListEvents(_ context.Context, tenantID, branchID, sessionID string) ([]Event, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	source := m.bySess[tenantID+"|"+sessionID]
	out := make([]Event, 0, len(source))
	for _, event := range source {
		if event.TenantID == tenantID && event.BranchID == branchID {
			out = append(out, event)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].EventAt.Equal(out[j].EventAt) {
			return out[i].EventAt.Before(out[j].EventAt)
		}
		return out[i].OperationID < out[j].OperationID
	})
	return out, nil
}

func (m *MemoryStore) ClaimAbsenceAlert(_ context.Context, tenantID, branchID, studentID, date string) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := strings.Join([]string{tenantID, branchID, studentID, date}, "|")
	if _, ok := m.alerts[key]; ok {
		return false, nil
	}
	m.alerts[key] = struct{}{}
	return true, nil
}

func rosterKey(tenant, branch, classGroup, date string) string {
	return strings.Join([]string{tenant, branch, classGroup, date}, "|")
}

// SetRoster seeds a class roster for previews and tests.
func (m *MemoryStore) SetRoster(tenantID, branchID, classGroupID, date string, students []RosterStudent) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.rosters[rosterKey(tenantID, branchID, classGroupID, date)] = append([]RosterStudent(nil), students...)
}

func (m *MemoryStore) ListRoster(_ context.Context, tenantID, branchID, classGroupID, date string) ([]RosterStudent, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := append([]RosterStudent(nil), m.rosters[rosterKey(tenantID, branchID, classGroupID, date)]...)
	return out, nil
}

// EventCount returns the number of stored events for one session, for tests.
func (m *MemoryStore) EventCount(tenantID, sessionID string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.bySess[tenantID+"|"+sessionID])
}
