// Package desktop_workspace implements SLC-002 desktop workspace slices:
// DW-04 resumable role-aware sign-in/download plans, and DW-14 verified
// encrypted workspace relocation reports. Prefetch budgeting and eviction
// (DW-05) are local device policy in the Flutter client; the server keeps the
// sign-in plan and append-only relocation evidence.
package desktop_workspace

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	// ActionRead reads a sign-in plan and relocation reports.
	ActionRead = "desktop.workspace.read"
	// ActionManage starts or advances sign-in and records relocations.
	ActionManage = "desktop.workspace.manage"

	StageTodayClasses = "today_classes"
	StagePeople       = "people"
	StageFees         = "fees"
	StageHistory      = "history"

	SignInActive    = "active"
	SignInCompleted = "completed"

	LocationSwitched   = "switched"
	LocationRolledBack = "rolled_back"
)

var (
	ErrNotFound = errors.New("desktop workspace: not found")
	ErrConflict = errors.New("desktop workspace: conflict")
	ErrInvalid  = errors.New("desktop workspace: invalid input")
)

var (
	devicePattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$`)
	hex64Pattern  = regexp.MustCompile(`^[0-9a-f]{64}$`)
)

// Stage is one ordered download/prefetch step in a new-PC sign-in plan.
type Stage struct {
	Key           string   `json:"key"`
	EntityTypes   []string `json:"entityTypes"`
	EstimatedByte int64    `json:"estimatedBytes"`
}

// SignInSession is the resumable sign-in/download state for one device.
type SignInSession struct {
	ID         string    `json:"id"`
	DeviceID   string    `json:"deviceId"`
	ActorID    string    `json:"actorId"`
	RoleKey    string    `json:"roleKey"`
	Stages     []Stage   `json:"stages"`
	StageIndex int       `json:"stageIndex"`
	BytesTotal int64     `json:"bytesTotal"`
	BytesDone  int64     `json:"bytesDone"`
	Cursor     int64     `json:"cursor"`
	Status     string    `json:"status"`
	Revision   int64     `json:"revision"`
	CreatedAt  time.Time `json:"createdAt"`
	UpdatedAt  time.Time `json:"updatedAt"`
}

// Counts are row counts used only for a planning size estimate. They are not
// a byte-accurate promise or a transfer size limit.
type Counts struct {
	Students       int64
	Guardians      int64
	LedgerEntries  int64
	SyncOperations int64
}

// ProgressInput advances a session. All values are monotonic.
type ProgressInput struct {
	StageIndex int
	BytesDone  int64
	Cursor     int64
	Status     string
	Revision   int64
}

// RelocationReport is append-only evidence written after a device moves its
// encrypted workspace. It deliberately carries no local filesystem path.
type RelocationReport struct {
	ID             string    `json:"id"`
	WorkspaceID    string    `json:"workspaceId"`
	DeviceID       string    `json:"deviceId"`
	OperationID    string    `json:"operationId"`
	ManifestSHA256 string    `json:"manifestSha256"`
	State          string    `json:"state"`
	Note           string    `json:"note"`
	ActorID        string    `json:"actorId"`
	CreatedAt      time.Time `json:"createdAt"`
}

// RelocationInput reports a verified switch or a rolled-back attempt.
type RelocationInput struct {
	OperationID    string
	WorkspaceID    string
	DeviceID       string
	ManifestSHA256 string
	State          string
	Note           string
}

// Store persists sessions and relocation reports.
type Store interface {
	DatasetCounts(ctx context.Context, tenantID, branchID string) (Counts, error)
	GetSignIn(ctx context.Context, tenantID, branchID, deviceID string) (SignInSession, bool, error)
	CreateSignIn(ctx context.Context, tenantID, branchID string, session SignInSession) (SignInSession, error)
	UpdateSignIn(ctx context.Context, tenantID, branchID string, session SignInSession, expectedRevision int64) (SignInSession, bool, error)
	RecordRelocation(ctx context.Context, tenantID, branchID string, report RelocationReport) (RelocationReport, bool, error)
	ListRelocations(ctx context.Context, tenantID, branchID string) ([]RelocationReport, error)
}

// Service applies sign-in and relocation rules.
type Service struct {
	Store Store
	Now   func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

// RoleKey maps verified roles to one of three prefetch priorities.
func RoleKey(roles []string) string {
	var finance, teacher bool
	for _, raw := range roles {
		switch strings.ToLower(strings.TrimSpace(raw)) {
		case "accountant", "fee_cashier":
			finance = true
		case "teacher":
			teacher = true
		}
	}
	if finance {
		return "finance"
	}
	if teacher {
		return "teacher"
	}
	return "general"
}

// PlanOrder is the fixed prefetch order for each role key. Every role still
// receives every stage; the role only moves likely-needed data earlier.
func PlanOrder(roleKey string) []string {
	switch roleKey {
	case "finance":
		return []string{StageFees, StagePeople, StageTodayClasses, StageHistory}
	case "teacher":
		return []string{StageTodayClasses, StagePeople, StageFees, StageHistory}
	default:
		return []string{StageTodayClasses, StagePeople, StageFees, StageHistory}
	}
}

// BuildStages returns the ordered stages with a documented planning estimate.
// The estimate uses small per-row planning constants until real byte sizes are
// reported by a device; the device shows it as an estimate, not as a limit.
func BuildStages(roleKey string, counts Counts) []Stage {
	if counts.Students < 0 {
		counts.Students = 0
	}
	if counts.Guardians < 0 {
		counts.Guardians = 0
	}
	if counts.LedgerEntries < 0 {
		counts.LedgerEntries = 0
	}
	if counts.SyncOperations < 0 {
		counts.SyncOperations = 0
	}
	var todayClasses, people, fees, history int64 = counts.Students * 256, counts.Students*900 + counts.Guardians*500, counts.LedgerEntries * 420, counts.SyncOperations * 180
	entities := map[string][]string{
		StageTodayClasses: {"timetable_slot", "attendance_session", "student"},
		StagePeople:       {"student", "guardian", "staff"},
		StageFees:         {"fee_voucher", "fee_ledger_entry", "payment"},
		StageHistory:      {"attachment", "consent_record", "audit_summary"},
	}
	bytesFor := map[string]int64{
		StageTodayClasses: todayClasses,
		StagePeople:       people,
		StageFees:         fees,
		StageHistory:      history,
	}
	order := PlanOrder(roleKey)
	stages := make([]Stage, 0, len(order))
	for _, key := range order {
		stages = append(stages, Stage{Key: key, EntityTypes: entities[key], EstimatedByte: bytesFor[key]})
	}
	return stages
}

func validDevice(deviceID string) bool {
	return devicePattern.MatchString(strings.TrimSpace(deviceID))
}

func cleanScope(tenantID, branchID, actorID string) (string, string, string, error) {
	tenant, branch, actor := strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(actorID)
	if tenant == "" || branch == "" || actor == "" {
		return "", "", "", fmt.Errorf("%w: tenant, branch and actor are required", ErrInvalid)
	}
	return tenant, branch, actor, nil
}

// newUUID returns an RFC 4122 version 4 UUID string for the memory store.
func newUUID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		// crypto/rand failure is unrecoverable for identifiers; fall back to a
		// timestamp-based value only to keep the service observable in tests.
		now := time.Now().UnixNano()
		for i := range b {
			b[i] = byte(now >> (8 * (i % 8)))
		}
	}
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

// StartSignIn creates or resumes a sign-in session for one device.
func (s *Service) StartSignIn(ctx context.Context, tenantID, branchID, actorID string, roles []string, deviceID string) (SignInSession, bool, error) {
	tenant, branch, actor, err := cleanScope(tenantID, branchID, actorID)
	if err != nil {
		return SignInSession{}, false, err
	}
	device := strings.TrimSpace(deviceID)
	if !validDevice(device) {
		return SignInSession{}, false, fmt.Errorf("%w: deviceId must be 1-128 letters, digits, dot, colon, underscore or hyphen", ErrInvalid)
	}
	if existing, found, err := s.Store.GetSignIn(ctx, tenant, branch, device); err != nil {
		return SignInSession{}, false, err
	} else if found {
		return existing, true, nil
	}
	counts, err := s.Store.DatasetCounts(ctx, tenant, branch)
	if err != nil {
		return SignInSession{}, false, err
	}
	roleKey := RoleKey(roles)
	stages := BuildStages(roleKey, counts)
	var total int64
	for _, stage := range stages {
		total += stage.EstimatedByte
	}
	now := s.now()
	session := SignInSession{
		ID: newUUID(), DeviceID: device, ActorID: actor, RoleKey: roleKey,
		Stages: stages, StageIndex: 0, BytesTotal: total, BytesDone: 0, Cursor: 0,
		Status: SignInActive, Revision: 1, CreatedAt: now, UpdatedAt: now,
	}
	saved, err := s.Store.CreateSignIn(ctx, tenant, branch, session)
	if errors.Is(err, ErrConflict) {
		// Another request created the same device session concurrently.
		if existing, found, gerr := s.Store.GetSignIn(ctx, tenant, branch, device); gerr == nil && found {
			return existing, true, nil
		}
	}
	if err != nil {
		return SignInSession{}, false, err
	}
	return saved, false, nil
}

// GetSignIn returns the current session for a device.
func (s *Service) GetSignIn(ctx context.Context, tenantID, branchID, deviceID string) (SignInSession, error) {
	tenant, branch, _, err := cleanScope(tenantID, branchID, "actor")
	if err != nil {
		return SignInSession{}, err
	}
	device := strings.TrimSpace(deviceID)
	if !validDevice(device) {
		return SignInSession{}, fmt.Errorf("%w: deviceId is invalid", ErrInvalid)
	}
	session, found, err := s.Store.GetSignIn(ctx, tenant, branch, device)
	if err != nil {
		return SignInSession{}, err
	}
	if !found {
		return SignInSession{}, ErrNotFound
	}
	return session, nil
}

// AdvanceSignIn moves progress forward. Repeating the current values is an
// idempotent replay, even when the caller's revision is stale.
func (s *Service) AdvanceSignIn(ctx context.Context, tenantID, branchID, actorID, deviceID string, in ProgressInput) (SignInSession, bool, error) {
	tenant, branch, _, err := cleanScope(tenantID, branchID, actorID)
	if err != nil {
		return SignInSession{}, false, err
	}
	device := strings.TrimSpace(deviceID)
	if !validDevice(device) {
		return SignInSession{}, false, fmt.Errorf("%w: deviceId is invalid", ErrInvalid)
	}
	existing, found, err := s.Store.GetSignIn(ctx, tenant, branch, device)
	if err != nil {
		return SignInSession{}, false, err
	}
	if !found {
		return SignInSession{}, false, ErrNotFound
	}
	status := strings.TrimSpace(in.Status)
	if status == "" {
		status = existing.Status
	}
	if status != SignInActive && status != SignInCompleted {
		return SignInSession{}, false, fmt.Errorf("%w: status must be active or completed", ErrInvalid)
	}
	if in.StageIndex < 0 || in.StageIndex > len(existing.Stages) {
		return SignInSession{}, false, fmt.Errorf("%w: stageIndex is out of range", ErrInvalid)
	}
	if in.BytesDone < 0 || in.BytesDone > existing.BytesTotal {
		return SignInSession{}, false, fmt.Errorf("%w: bytesDone is out of range", ErrInvalid)
	}
	if in.Cursor < 0 {
		return SignInSession{}, false, fmt.Errorf("%w: cursor cannot be negative", ErrInvalid)
	}
	if status == SignInCompleted {
		if in.StageIndex != len(existing.Stages) || in.BytesDone != existing.BytesTotal {
			return SignInSession{}, false, fmt.Errorf("%w: a completed session has every stage and byte accounted for", ErrInvalid)
		}
	}
	if in.StageIndex == existing.StageIndex && in.BytesDone == existing.BytesDone && in.Cursor == existing.Cursor && status == existing.Status {
		return existing, true, nil
	}
	if existing.Status == SignInCompleted {
		return SignInSession{}, false, fmt.Errorf("%w: completed session cannot change", ErrConflict)
	}
	if in.StageIndex < existing.StageIndex || in.BytesDone < existing.BytesDone || in.Cursor < existing.Cursor {
		return SignInSession{}, false, fmt.Errorf("%w: progress cannot move backward", ErrInvalid)
	}
	if in.Revision != existing.Revision {
		return SignInSession{}, false, ErrConflict
	}
	next := existing
	next.StageIndex = in.StageIndex
	next.BytesDone = in.BytesDone
	next.Cursor = in.Cursor
	next.Status = status
	next.UpdatedAt = s.now()
	saved, replayed, err := s.Store.UpdateSignIn(ctx, tenant, branch, next, existing.Revision)
	if err != nil {
		return SignInSession{}, false, err
	}
	return saved, replayed, nil
}

// RecordRelocation appends a relocation report. The same operation id with the
// same payload is an idempotent replay; a changed payload is a conflict.
func (s *Service) RecordRelocation(ctx context.Context, tenantID, branchID, actorID string, in RelocationInput) (RelocationReport, bool, error) {
	tenant, branch, actor, err := cleanScope(tenantID, branchID, actorID)
	if err != nil {
		return RelocationReport{}, false, err
	}
	op := strings.TrimSpace(in.OperationID)
	if op == "" || len(op) > 128 {
		return RelocationReport{}, false, fmt.Errorf("%w: operationId is required and limited to 128 characters", ErrInvalid)
	}
	workspaceID := strings.TrimSpace(in.WorkspaceID)
	if workspaceID == "" || len(workspaceID) > 128 || strings.ContainsAny(workspaceID, `/\`) {
		return RelocationReport{}, false, fmt.Errorf("%w: workspaceId is required and must not contain path separators", ErrInvalid)
	}
	device := strings.TrimSpace(in.DeviceID)
	if !validDevice(device) {
		return RelocationReport{}, false, fmt.Errorf("%w: deviceId is invalid", ErrInvalid)
	}
	manifest := strings.TrimSpace(strings.ToLower(in.ManifestSHA256))
	if !hex64Pattern.MatchString(manifest) {
		return RelocationReport{}, false, fmt.Errorf("%w: manifestSha256 must be 64 lowercase hex characters", ErrInvalid)
	}
	state := strings.TrimSpace(in.State)
	if state != LocationSwitched && state != LocationRolledBack {
		return RelocationReport{}, false, fmt.Errorf("%w: state must be switched or rolled_back", ErrInvalid)
	}
	note := strings.TrimSpace(in.Note)
	if len(note) > 500 {
		return RelocationReport{}, false, fmt.Errorf("%w: note is limited to 500 characters", ErrInvalid)
	}
	report := RelocationReport{
		ID: newUUID(), WorkspaceID: workspaceID, DeviceID: device, OperationID: op,
		ManifestSHA256: manifest, State: state, Note: note, ActorID: actor, CreatedAt: s.now(),
	}
	saved, replayed, err := s.Store.RecordRelocation(ctx, tenant, branch, report)
	if err != nil {
		return RelocationReport{}, false, err
	}
	return saved, replayed, nil
}

// ListRelocations returns the latest relocation reports for a branch.
func (s *Service) ListRelocations(ctx context.Context, tenantID, branchID string) ([]RelocationReport, error) {
	tenant, branch, _, err := cleanScope(tenantID, branchID, "actor")
	if err != nil {
		return nil, err
	}
	return s.Store.ListRelocations(ctx, tenant, branch)
}
