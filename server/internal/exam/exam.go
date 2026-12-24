// Package exam serves the exam operations and integrity family (FAM-05):
// seating and invigilation (E-10), grace and moderation policy (E-11),
// accommodations (E-14), rechecks and double-blind marking (E-15), session
// lockdown and controlled release (E-31), paper vault (X-05) and chain of
// custody evidence (X-06).
package exam

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"
)

const (
	dateLayout = "2006-01-02"
	timeLayout = "15:04"

	paperDraft    = "draft"
	paperApproved = "approved"
	paperFrozen   = "frozen"

	sessionDraft    = "draft"
	sessionReleased = "released"
	bundleSealed    = "sealed"
	bundleIssued    = "issued"
	bundleReturned  = "returned"
	bundleOpened    = "opened"

	genesisHash = "0000000000000000000000000000000000000000000000000000000000000000"
)

var (
	ErrScope       = errors.New("exam: tenant and branch are required")
	ErrStore       = errors.New("exam: store is not configured")
	ErrInvalid     = errors.New("exam: invalid request")
	ErrNotFound    = errors.New("exam: not found")
	ErrConflict    = errors.New("exam: state changed on another device")
	ErrOpConflict  = errors.New("exam: operation id was used for another payload")
	ErrVault       = errors.New("exam: paper vault is not configured")
	ErrVaultCrypto = errors.New("exam: paper content could not be opened")
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "exam rule refused the request"
	}
	return e.Message
}

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func validateScope(tenant, branch string) error {
	if !isUUID(tenant) || !isUUID(branch) {
		return fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return nil
}

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func randomKey() []byte {
	key := make([]byte, 32)
	_, _ = rand.Read(key)
	return key
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validDate(value string) bool {
	if len(value) != 10 {
		return false
	}
	_, err := time.Parse(dateLayout, value)
	return err == nil
}

func validTime(value string) bool {
	if len(value) != 5 {
		return false
	}
	_, err := time.Parse(timeLayout, value)
	return err == nil
}

func validStamp(value string) bool {
	if strings.TrimSpace(value) == "" {
		return true
	}
	_, err := time.Parse(time.RFC3339, value)
	return err == nil
}

func parseStamp(value string) (time.Time, error) {
	return time.Parse(time.RFC3339, value)
}

func encryptContent(key []byte, plaintext string) (ciphertext, nonce string, err error) {
	if len(key) != 32 {
		return "", "", ErrVault
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", "", ErrVault
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", "", ErrVault
	}
	nonceBytes := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonceBytes); err != nil {
		return "", "", ErrVault
	}
	sealed := gcm.Seal(nil, nonceBytes, []byte(plaintext), nil)
	return base64.StdEncoding.EncodeToString(sealed), base64.StdEncoding.EncodeToString(nonceBytes), nil
}

func decryptContent(key []byte, ciphertext, nonce string) (string, error) {
	if len(key) != 32 {
		return "", ErrVault
	}
	raw, err := base64.StdEncoding.DecodeString(ciphertext)
	if err != nil {
		return "", ErrVaultCrypto
	}
	nonceBytes, err := base64.StdEncoding.DecodeString(nonce)
	if err != nil {
		return "", ErrVaultCrypto
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", ErrVaultCrypto
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", ErrVaultCrypto
	}
	if len(nonceBytes) != gcm.NonceSize() {
		return "", ErrVaultCrypto
	}
	plain, err := gcm.Open(nil, nonceBytes, raw, nil)
	if err != nil {
		return "", ErrVaultCrypto
	}
	return string(plain), nil
}

// Evidence is one tamper-evident hash-chained transition.
type Evidence struct {
	Seq          uint64    `json:"seq"`
	Action       string    `json:"action"`
	TargetType   string    `json:"targetType"`
	TargetID     string    `json:"targetId"`
	Actor        string    `json:"actor"`
	Reason       string    `json:"reason,omitempty"`
	OperationID  string    `json:"operationId,omitempty"`
	SealHash     string    `json:"sealHash,omitempty"`
	Custodian    string    `json:"custodian,omitempty"`
	SnapshotHash string    `json:"snapshotHash,omitempty"`
	At           time.Time `json:"at"`
	PrevHash     string    `json:"prevHash"`
	Hash         string    `json:"hash"`
}

func evidenceHash(ev Evidence, prev string) string {
	ev.PrevHash = prev
	ev.Hash = ""
	return hashOf(ev)
}

func appendEvidence(state *State, ev Evidence) Evidence {
	prev := genesisHash
	seq := uint64(1)
	if n := len(state.Evidence); n > 0 {
		prev = state.Evidence[n-1].Hash
		seq = state.Evidence[n-1].Seq + 1
	}
	ev.Seq = seq
	ev.PrevHash = prev
	ev.Hash = evidenceHash(ev, prev)
	state.Evidence = append(state.Evidence, ev)
	return ev
}

// VerifyEvidence checks the hash chain across all transitions.
func VerifyEvidence(chain []Evidence) (bool, int) {
	prev := genesisHash
	for i, ev := range chain {
		if ev.Seq != uint64(i)+1 || ev.PrevHash != prev || ev.Hash != evidenceHash(ev, prev) {
			return false, i
		}
		prev = ev.Hash
	}
	return true, -1
}

// Paper holds the approved paper metadata and its encrypted vault payload.
// Ciphertext and Nonce are persisted in state but never returned by API views.
type Paper struct {
	ID          string     `json:"id"`
	Title       string     `json:"title"`
	ClassLabel  string     `json:"classLabel"`
	Subject     string     `json:"subject"`
	ExamDate    string     `json:"examDate"`
	StartTime   string     `json:"startTime"`
	EndTime     string     `json:"endTime"`
	MaxMarks    int        `json:"maxMarks"`
	UnlockFrom  string     `json:"unlockFrom,omitempty"`
	UnlockUntil string     `json:"unlockUntil,omitempty"`
	Status      string     `json:"status"`
	Version     int        `json:"version"`
	Ciphertext  string     `json:"ciphertext,omitempty"`
	Nonce       string     `json:"nonce,omitempty"`
	ApprovedBy  string     `json:"approvedBy,omitempty"`
	ApprovedAt  *time.Time `json:"approvedAt,omitempty"`
	UpdatedBy   string     `json:"updatedBy,omitempty"`
	UpdatedAt   time.Time  `json:"updatedAt"`
}

// PaperView is the safe paper representation without sealed content.
type PaperView struct {
	ID          string     `json:"id"`
	Title       string     `json:"title"`
	ClassLabel  string     `json:"classLabel"`
	Subject     string     `json:"subject"`
	ExamDate    string     `json:"examDate"`
	StartTime   string     `json:"startTime"`
	EndTime     string     `json:"endTime"`
	MaxMarks    int        `json:"maxMarks"`
	UnlockFrom  string     `json:"unlockFrom,omitempty"`
	UnlockUntil string     `json:"unlockUntil,omitempty"`
	Status      string     `json:"status"`
	Version     int        `json:"version"`
	HasContent  bool       `json:"hasContent"`
	ApprovedBy  string     `json:"approvedBy,omitempty"`
	ApprovedAt  *time.Time `json:"approvedAt,omitempty"`
	UpdatedBy   string     `json:"updatedBy,omitempty"`
	UpdatedAt   time.Time  `json:"updatedAt"`
}

func paperView(p Paper) PaperView {
	return PaperView{
		ID: p.ID, Title: p.Title, ClassLabel: p.ClassLabel, Subject: p.Subject,
		ExamDate: p.ExamDate, StartTime: p.StartTime, EndTime: p.EndTime,
		MaxMarks: p.MaxMarks, UnlockFrom: p.UnlockFrom, UnlockUntil: p.UnlockUntil,
		Status: p.Status, Version: p.Version, HasContent: p.Ciphertext != "",
		ApprovedBy: p.ApprovedBy, ApprovedAt: p.ApprovedAt, UpdatedBy: p.UpdatedBy, UpdatedAt: p.UpdatedAt,
	}
}

// StudentCandidate is the minimal student projection used for seating.
type StudentCandidate struct {
	ID           string
	DisplayName  string
	ClassLabel   string
	SectionLabel string
}

// StudentDirectory supplies active students for a branch.
type StudentDirectory interface {
	Students(ctx context.Context, tenantID, branchID string) ([]StudentCandidate, error)
}

// SeatAccommodations are the approved exam access needs shown on a seat.
type SeatAccommodations struct {
	ExtraTimeMinutes int    `json:"extraTimeMinutes,omitempty"`
	Scribe           bool   `json:"scribe"`
	Reader           bool   `json:"reader"`
	RoomNeeds        string `json:"roomNeeds,omitempty"`
}

// Seat is one assigned seat on a hall plan.
type Seat struct {
	Room           string             `json:"room"`
	SeatNumber     int                `json:"seatNumber"`
	StudentID      string             `json:"studentId"`
	DisplayName    string             `json:"displayName,omitempty"`
	ClassLabel     string             `json:"classLabel"`
	SectionLabel   string             `json:"sectionLabel,omitempty"`
	Accommodations SeatAccommodations `json:"accommodations"`
}

// Duty is one invigilator assignment for a room.
type Duty struct {
	PaperID       string `json:"paperId,omitempty"`
	Room          string `json:"room"`
	InvigilatorID string `json:"invigilatorId"`
}

// InvigilatorLoad is one invigilator's duty count.
type InvigilatorLoad struct {
	InvigilatorID string `json:"invigilatorId"`
	Duties        int    `json:"duties"`
}

// SeatingPlan is the hall plan, seat numbers and duty roster for one paper.
type SeatingPlan struct {
	ID           string            `json:"id"`
	PaperID      string            `json:"paperId"`
	Rooms        []string          `json:"rooms"`
	SeatsPerRoom int               `json:"seatsPerRoom"`
	Seats        []Seat            `json:"seats"`
	Roster       []Duty            `json:"roster"`
	Loads        []InvigilatorLoad `json:"loads"`
	GeneratedBy  string            `json:"generatedBy"`
	GeneratedAt  time.Time         `json:"generatedAt"`
}

// Accommodation is one versioned exam accommodation record.
type Accommodation struct {
	ID               string    `json:"id"`
	StudentID        string    `json:"studentId"`
	ExtraTimeMinutes int       `json:"extraTimeMinutes"`
	Scribe           bool      `json:"scribe"`
	Reader           bool      `json:"reader"`
	RoomNeeds        string    `json:"roomNeeds,omitempty"`
	Reason           string    `json:"reason"`
	Version          int       `json:"version"`
	UpdatedBy        string    `json:"updatedBy"`
	UpdatedAt        time.Time `json:"updatedAt"`
}

// AttendanceRecord is one appended exam attendance mark.
type AttendanceRecord struct {
	ID         string    `json:"id"`
	PaperID    string    `json:"paperId"`
	StudentID  string    `json:"studentId"`
	Status     string    `json:"status"`
	RecordedBy string    `json:"recordedBy"`
	RecordedAt time.Time `json:"recordedAt"`
}

// GracePolicy holds grace and moderation settings in marksX100 integers.
type GracePolicy struct {
	GlobalCapX100           int            `json:"globalCapX100"`
	ModerationDeltaX100     int            `json:"moderationDeltaX100"`
	SubjectCapsX100         map[string]int `json:"subjectCapsX100"`
	SubjectDeltasX100       map[string]int `json:"subjectDeltasX100"`
	DifferenceThresholdX100 int            `json:"differenceThresholdX100"`
	HideStudentNames        bool           `json:"hideStudentNames"`
}

func defaultPolicy() GracePolicy {
	return GracePolicy{
		SubjectCapsX100: map[string]int{}, SubjectDeltasX100: map[string]int{},
		DifferenceThresholdX100: 500,
	}
}

// MarkEntry is one raw mark input for policy preview/apply.
type MarkEntry struct {
	StudentID    string `json:"studentId"`
	Subject      string `json:"subject"`
	MarksX100    int    `json:"marksX100"`
	MaxMarksX100 int    `json:"maxMarksX100"`
}

// MarkAdjustment explains one before/after calculation.
type MarkAdjustment struct {
	StudentID      string `json:"studentId"`
	Subject        string `json:"subject"`
	BeforeX100     int    `json:"beforeX100"`
	GraceX100      int    `json:"graceX100"`
	ModerationX100 int    `json:"moderationX100"`
	AfterX100      int    `json:"afterX100"`
	MaxMarksX100   int    `json:"maxMarksX100"`
	Rule           string `json:"rule"`
}

// PolicyPreview is the before/after impact view.
type PolicyPreview struct {
	Entries         []MarkAdjustment `json:"entries"`
	TotalBeforeX100 int              `json:"totalBeforeX100"`
	TotalAfterX100  int              `json:"totalAfterX100"`
	AppliedCount    int              `json:"appliedCount"`
}

// PolicyApplication is one audited approval of policy changes.
type PolicyApplication struct {
	ID          string        `json:"id"`
	OperationID string        `json:"operationId"`
	Reason      string        `json:"reason"`
	Actor       string        `json:"actor"`
	At          time.Time     `json:"at"`
	Preview     PolicyPreview `json:"preview"`
}

// ModerationCase holds first and second marker results for one paper/student.
type ModerationCase struct {
	ID               string    `json:"id"`
	PaperID          string    `json:"paperId"`
	StudentID        string    `json:"studentId,omitempty"`
	CandidateCode    string    `json:"candidateCode"`
	FirstMarkerID    string    `json:"firstMarkerId"`
	FirstMarksX100   int       `json:"firstMarksX100"`
	SecondMarkerID   string    `json:"secondMarkerId,omitempty"`
	SecondMarksX100  int       `json:"secondMarksX100"`
	MaxMarksX100     int       `json:"maxMarksX100"`
	DifferenceX100   int       `json:"differenceX100"`
	ThresholdX100    int       `json:"thresholdX100"`
	Flagged          bool      `json:"flagged"`
	Status           string    `json:"status"`
	FinalMarksX100   int       `json:"finalMarksX100"`
	ResolutionReason string    `json:"resolutionReason,omitempty"`
	ResolvedBy       string    `json:"resolvedBy,omitempty"`
	HideNames        bool      `json:"hideNames"`
	CreatedAt        time.Time `json:"createdAt"`
	UpdatedAt        time.Time `json:"updatedAt"`
}

// Recheck is a parent recheck request and its decision.
type Recheck struct {
	ID                string     `json:"id"`
	StudentID         string     `json:"studentId"`
	PaperID           string     `json:"paperId"`
	Reason            string     `json:"reason"`
	FeeMinor          int64      `json:"feeMinor"`
	Status            string     `json:"status"`
	OriginalMarksX100 int        `json:"originalMarksX100"`
	RevisedMarksX100  int        `json:"revisedMarksX100"`
	DecisionReason    string     `json:"decisionReason,omitempty"`
	CreatedBy         string     `json:"createdBy"`
	DecidedBy         string     `json:"decidedBy,omitempty"`
	CreatedAt         time.Time  `json:"createdAt"`
	DecidedAt         *time.Time `json:"decidedAt,omitempty"`
}

// MarkChange is an append-only mark-change audit record.
type MarkChange struct {
	ID            string    `json:"id"`
	StudentID     string    `json:"studentId"`
	PaperID       string    `json:"paperId,omitempty"`
	BeforeX100    int       `json:"beforeX100"`
	AfterX100     int       `json:"afterX100"`
	Reason        string    `json:"reason"`
	Actor         string    `json:"actor"`
	At            time.Time `json:"at"`
	ReferenceKind string    `json:"referenceKind"`
	ReferenceID   string    `json:"referenceId"`
}

// Session freezes papers, seating, roster and device policy for controlled release.
type Session struct {
	ID             string     `json:"id"`
	Title          string     `json:"title"`
	PaperIDs       []string   `json:"paperIds"`
	DevicePolicy   string     `json:"devicePolicy"`
	ReleaseFrom    time.Time  `json:"releaseFrom"`
	ReleaseUntil   time.Time  `json:"releaseUntil"`
	Invigilators   []string   `json:"invigilators"`
	Roster         []Duty     `json:"roster"`
	SeatingPlanIDs []string   `json:"seatingPlanIds"`
	SnapshotHash   string     `json:"snapshotHash,omitempty"`
	Status         string     `json:"status"`
	CreatedBy      string     `json:"createdBy"`
	CreatedAt      time.Time  `json:"createdAt"`
	ReleasedBy     string     `json:"releasedBy,omitempty"`
	ReleasedAt     *time.Time `json:"releasedAt,omitempty"`
}

// SessionOpenResult returns released content only inside the release window.
type SessionOpenResult struct {
	Session      Session           `json:"session"`
	Papers       []PaperView       `json:"papers"`
	Seating      []SeatingPlan     `json:"seating"`
	Roster       []Duty            `json:"roster"`
	Loads        []InvigilatorLoad `json:"loads"`
	DevicePolicy string            `json:"devicePolicy"`
	OpenedAt     time.Time         `json:"openedAt"`
	ExpiresAt    time.Time         `json:"expiresAt"`
}

// VaultOpenResult is one watermarked paper copy opened in a release window.
type VaultOpenResult struct {
	PaperID      string    `json:"paperId"`
	PaperVersion int       `json:"paperVersion"`
	SessionID    string    `json:"sessionId"`
	Content      string    `json:"content"`
	CopyID       string    `json:"copyId"`
	Watermark    string    `json:"watermark"`
	OpenedAt     time.Time `json:"openedAt"`
	ExpiresAt    time.Time `json:"expiresAt"`
}

// CustodyBundle is an encrypted paper bundle with physical seals.
type CustodyBundle struct {
	ID           string     `json:"id"`
	PaperIDs     []string   `json:"paperIds"`
	SealIDs      []string   `json:"sealIds"`
	Custodian    string     `json:"custodian"`
	Status       string     `json:"status"`
	Held         bool       `json:"held"`
	CreatedBy    string     `json:"createdBy"`
	CreatedAt    time.Time  `json:"createdAt"`
	UpdatedAt    time.Time  `json:"updatedAt"`
	OpenedAt     *time.Time `json:"openedAt,omitempty"`
	EvidenceHash string     `json:"evidenceHash,omitempty"`
}

// CustodyHold records a missing, duplicate or mismatched seal hold.
type CustodyHold struct {
	ID        string    `json:"id"`
	BundleID  string    `json:"bundleId,omitempty"`
	SealID    string    `json:"sealId,omitempty"`
	Reason    string    `json:"reason"`
	CreatedAt time.Time `json:"createdAt"`
}

// AccessLog records every vault or session open attempt.
type AccessLog struct {
	ID          string    `json:"id"`
	Kind        string    `json:"kind"`
	TargetID    string    `json:"targetId"`
	Actor       string    `json:"actor"`
	Outcome     string    `json:"outcome"`
	Reason      string    `json:"reason,omitempty"`
	CopyID      string    `json:"copyId,omitempty"`
	OperationID string    `json:"operationId,omitempty"`
	At          time.Time `json:"at"`
}

// EvidenceLog is returned with its integrity verification result.
type EvidenceLog struct {
	Items    []Evidence `json:"items"`
	Valid    bool       `json:"valid"`
	BrokenAt int        `json:"brokenAt"`
}

// AuditEvent is one append-only state change record.
type AuditEvent struct {
	Action string    `json:"action"`
	Actor  string    `json:"actor"`
	At     time.Time `json:"at"`
	Reason string    `json:"reason,omitempty"`
	Detail string    `json:"detail,omitempty"`
}

// OperationRecord makes offline retries idempotent per operation id.
type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

// State is the branch-scoped exam document.
type State struct {
	Version            int64                      `json:"-"`
	Papers             []Paper                    `json:"papers"`
	Seating            []SeatingPlan              `json:"seating"`
	Accommodations     []Accommodation            `json:"accommodations"`
	Attendance         []AttendanceRecord         `json:"attendance"`
	Policy             GracePolicy                `json:"policy"`
	PolicyApplications []PolicyApplication        `json:"policyApplications"`
	ModerationCases    []ModerationCase           `json:"moderationCases"`
	Rechecks           []Recheck                  `json:"rechecks"`
	MarkChanges        []MarkChange               `json:"markChanges"`
	Sessions           []Session                  `json:"sessions"`
	Bundles            []CustodyBundle            `json:"bundles"`
	Holds              []CustodyHold              `json:"holds"`
	AccessLogs         []AccessLog                `json:"accessLogs"`
	Evidence           []Evidence                 `json:"evidence"`
	Operations         map[string]OperationRecord `json:"operations"`
	Audit              []AuditEvent               `json:"audit"`
}

func ensureState(state *State) {
	if state == nil {
		return
	}
	if state.Papers == nil {
		state.Papers = []Paper{}
	}
	if state.Seating == nil {
		state.Seating = []SeatingPlan{}
	}
	if state.Accommodations == nil {
		state.Accommodations = []Accommodation{}
	}
	if state.Attendance == nil {
		state.Attendance = []AttendanceRecord{}
	}
	if state.Policy.SubjectCapsX100 == nil {
		state.Policy.SubjectCapsX100 = map[string]int{}
	}
	if state.Policy.SubjectDeltasX100 == nil {
		state.Policy.SubjectDeltasX100 = map[string]int{}
	}
	if state.Policy.DifferenceThresholdX100 <= 0 {
		state.Policy.DifferenceThresholdX100 = 500
	}
	if state.PolicyApplications == nil {
		state.PolicyApplications = []PolicyApplication{}
	}
	if state.ModerationCases == nil {
		state.ModerationCases = []ModerationCase{}
	}
	if state.Rechecks == nil {
		state.Rechecks = []Recheck{}
	}
	if state.MarkChanges == nil {
		state.MarkChanges = []MarkChange{}
	}
	if state.Sessions == nil {
		state.Sessions = []Session{}
	}
	if state.Bundles == nil {
		state.Bundles = []CustodyBundle{}
	}
	if state.Holds == nil {
		state.Holds = []CustodyHold{}
	}
	if state.AccessLogs == nil {
		state.AccessLogs = []AccessLog{}
	}
	if state.Evidence == nil {
		state.Evidence = []Evidence{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
}

func cloneState(in State) State {
	raw, _ := json.Marshal(in)
	var out State
	_ = json.Unmarshal(raw, &out)
	out.Version = in.Version
	ensureState(&out)
	return out
}

// ExamOverview is the main read view.
type ExamOverview struct {
	Papers          []PaperView      `json:"papers"`
	Seating         []SeatingPlan    `json:"seating"`
	Policy          GracePolicy      `json:"policy"`
	ModerationCases []ModerationCase `json:"moderationCases"`
	Rechecks        []Recheck        `json:"rechecks"`
	MarkChanges     []MarkChange     `json:"markChanges"`
	Sessions        []Session        `json:"sessions"`
	Bundles         []CustodyBundle  `json:"bundles"`
	Holds           []CustodyHold    `json:"holds"`
	EvidenceCount   int              `json:"evidenceCount"`
	EvidenceValid   bool             `json:"evidenceValid"`
}

// Request inputs. Handler decodes directly into these structs.
type PaperInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	ID          string `json:"id,omitempty"`
	Title       string `json:"title"`
	ClassLabel  string `json:"classLabel"`
	Subject     string `json:"subject"`
	ExamDate    string `json:"examDate"`
	StartTime   string `json:"startTime"`
	EndTime     string `json:"endTime"`
	MaxMarks    int    `json:"maxMarks"`
	Content     string `json:"content,omitempty"`
	UnlockFrom  string `json:"unlockFrom,omitempty"`
	UnlockUntil string `json:"unlockUntil,omitempty"`
}
type PaperActionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Reason      string `json:"reason"`
}
type SeatingInput struct {
	BranchID     string   `json:"branchId"`
	OperationID  string   `json:"operationId"`
	Rooms        []string `json:"rooms"`
	SeatsPerRoom int      `json:"seatsPerRoom"`
	Invigilators []string `json:"invigilators"`
}
type AttendanceMarkInput struct {
	StudentID string `json:"studentId"`
	Status    string `json:"status"`
}
type AttendanceInput struct {
	BranchID    string                `json:"branchId"`
	OperationID string                `json:"operationId"`
	Records     []AttendanceMarkInput `json:"records"`
}
type AccommodationInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	StudentID        string `json:"studentId"`
	ExtraTimeMinutes int    `json:"extraTimeMinutes"`
	Scribe           bool   `json:"scribe"`
	Reader           bool   `json:"reader"`
	RoomNeeds        string `json:"roomNeeds,omitempty"`
	Reason           string `json:"reason"`
}
type PolicyInput struct {
	BranchID    string      `json:"branchId"`
	OperationID string      `json:"operationId"`
	Policy      GracePolicy `json:"policy"`
}
type PolicyPreviewInput struct {
	BranchID string      `json:"branchId"`
	Entries  []MarkEntry `json:"entries"`
}
type PolicyApplyInput struct {
	BranchID    string      `json:"branchId"`
	OperationID string      `json:"operationId"`
	Reason      string      `json:"reason"`
	Entries     []MarkEntry `json:"entries"`
}
type ModerationMarkInput struct {
	BranchID     string `json:"branchId"`
	OperationID  string `json:"operationId"`
	PaperID      string `json:"paperId"`
	StudentID    string `json:"studentId"`
	MarkerID     string `json:"markerId"`
	MarksX100    int    `json:"marksX100"`
	MaxMarksX100 int    `json:"maxMarksX100"`
	HideNames    bool   `json:"hideNames"`
}
type ResolveCaseInput struct {
	BranchID       string `json:"branchId"`
	OperationID    string `json:"operationId"`
	FinalMarksX100 int    `json:"finalMarksX100"`
	Reason         string `json:"reason"`
}
type RecheckInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	PaperID     string `json:"paperId"`
	Reason      string `json:"reason"`
	FeeMinor    int64  `json:"feeMinor"`
}
type RecheckDecisionInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	Decision         string `json:"decision"`
	RevisedMarksX100 int    `json:"revisedMarksX100"`
	Reason           string `json:"reason"`
}
type SessionInput struct {
	BranchID     string   `json:"branchId"`
	OperationID  string   `json:"operationId"`
	ID           string   `json:"id,omitempty"`
	Title        string   `json:"title"`
	PaperIDs     []string `json:"paperIds"`
	DevicePolicy string   `json:"devicePolicy"`
	ReleaseFrom  string   `json:"releaseFrom"`
	ReleaseUntil string   `json:"releaseUntil"`
	Invigilators []string `json:"invigilators"`
}
type SessionActionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Reason      string `json:"reason,omitempty"`
}
type VaultOpenInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	SessionID   string `json:"sessionId"`
	Reason      string `json:"reason,omitempty"`
}
type CustodyBundleInput struct {
	BranchID    string   `json:"branchId"`
	OperationID string   `json:"operationId"`
	PaperIDs    []string `json:"paperIds"`
	SealIDs     []string `json:"sealIds"`
	Custodian   string   `json:"custodian"`
	Reason      string   `json:"reason,omitempty"`
}
type CustodyTransitionInput struct {
	BranchID    string   `json:"branchId"`
	OperationID string   `json:"operationId"`
	Transition  string   `json:"transition"`
	SealIDs     []string `json:"sealIds"`
	Custodian   string   `json:"custodian,omitempty"`
	Reason      string   `json:"reason"`
}

func uniqueStrings(values []string) ([]string, error) {
	seen := map[string]bool{}
	out := []string{}
	for _, raw := range values {
		value := strings.TrimSpace(raw)
		if value == "" {
			return nil, fmt.Errorf("%w: blank value in list", ErrInvalid)
		}
		if seen[value] {
			return nil, fmt.Errorf("%w: duplicate value %q", ErrInvalid, value)
		}
		seen[value] = true
		out = append(out, value)
	}
	return out, nil
}

func containsString(items []string, want string) bool {
	for _, item := range items {
		if item == want {
			return true
		}
	}
	return false
}

func sortedCopy(items []string) []string {
	out := append([]string{}, items...)
	sort.Strings(out)
	return out
}
