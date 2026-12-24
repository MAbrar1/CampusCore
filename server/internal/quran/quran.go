// Package quran serves the Quran and Hifz progress family (FAM-06): Nazra and
// Hifz progress (F-01), Qari assignment and workload (F-02), the parent
// progress view (F-03) and the Murajaat revision scheduler (F-05).
package quran

import (
	"crypto/rand"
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

	TrackNazra = "nazra"
	TrackHifz  = "hifz"

	KindSabaq  = "sabaq"
	KindSabqi  = "sabqi"
	KindManzil = "manzil"

	VisibilityOff      = "off"
	VisibilitySummary  = "summary"
	VisibilityDetailed = "detailed"

	ResultStrong = "strong"
	ResultWeak   = "weak"

	StatusScheduled = "scheduled"
	StatusMastered  = "mastered"
)

var (
	ErrScope      = errors.New("quran: tenant and branch are required")
	ErrStore      = errors.New("quran: store is not configured")
	ErrInvalid    = errors.New("quran: invalid request")
	ErrNotFound   = errors.New("quran: not found")
	ErrConflict   = errors.New("quran: state changed on another device")
	ErrOpConflict = errors.New("quran: operation id was used for another payload")

	ErrParentSession = errors.New("quran: parent session is missing, expired or invalid")
	ErrParentScope   = errors.New("quran: child is outside the guardian scope")
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "quran rule refused the request"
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

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	return hex.EncodeToString(sha256Sum(raw))
}

func validDate(value string) bool {
	if len(value) != 10 {
		return false
	}
	_, err := time.Parse(dateLayout, value)
	return err == nil
}

func dateOf(t time.Time) string { return t.UTC().Format(dateLayout) }

func addDays(date string, days int) string {
	t, err := time.Parse(dateLayout, date)
	if err != nil {
		return date
	}
	return t.AddDate(0, 0, days).Format(dateLayout)
}

func daysBetween(from, to string) int {
	a, errA := time.Parse(dateLayout, from)
	b, errB := time.Parse(dateLayout, to)
	if errA != nil || errB != nil {
		return 0
	}
	return int(b.Sub(a).Hours() / 24)
}

// LogEntry is one daily sabaq, sabqi or manzil record.
type LogEntry struct {
	ID            string    `json:"id"`
	OperationID   string    `json:"operationId"`
	StudentID     string    `json:"studentId"`
	Track         string    `json:"track"`
	Kind          string    `json:"kind"`
	Portion       string    `json:"portion"`
	Para          int       `json:"para"`
	Ruku          int       `json:"ruku"`
	ArabicText    string    `json:"arabicText"`
	TajweedRemark string    `json:"tajweedRemark,omitempty"`
	QariID        string    `json:"qariId"`
	EntryDate     string    `json:"entryDate"`
	RecordedBy    string    `json:"recordedBy"`
	RecordedAt    time.Time `json:"recordedAt"`
}

// Assignment is one append-only student to Qari assignment record.
type Assignment struct {
	ID         string    `json:"id"`
	StudentID  string    `json:"studentId"`
	QariID     string    `json:"qariId"`
	Track      string    `json:"track"`
	FromDate   string    `json:"fromDate"`
	ToDate     string    `json:"toDate,omitempty"`
	Active     bool      `json:"active"`
	Reason     string    `json:"reason,omitempty"`
	AssignedBy string    `json:"assignedBy"`
	AssignedAt time.Time `json:"assignedAt"`
}

// QariLoad is one Qari's active student count.
type QariLoad struct {
	QariID         string `json:"qariId"`
	ActiveStudents int    `json:"activeStudents"`
}

// RevisionItem is one Murajaat revision cycle for a memorised portion.
type RevisionItem struct {
	ID             string     `json:"id"`
	StudentID      string     `json:"studentId"`
	QariID         string     `json:"qariId"`
	Portion        string     `json:"portion"`
	ArabicText     string     `json:"arabicText"`
	CycleDays      int        `json:"cycleDays"`
	DueDate        string     `json:"dueDate"`
	Strength       int        `json:"strength"`
	WeakCount      int        `json:"weakCount"`
	Status         string     `json:"status"`
	CreatedBy      string     `json:"createdBy"`
	CreatedAt      time.Time  `json:"createdAt"`
	UpdatedAt      time.Time  `json:"updatedAt"`
	LastReviewedAt *time.Time `json:"lastReviewedAt,omitempty"`
}

// ParentPolicy is the school-approved level of detail parents may see.
type ParentPolicy struct {
	Visibility  string `json:"visibility"`
	ShowRemarks bool   `json:"showRemarks"`
}

func defaultParentPolicy() ParentPolicy {
	return ParentPolicy{Visibility: VisibilitySummary, ShowRemarks: true}
}

// OperationRecord makes offline retries idempotent per operation id.
type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

// AuditEvent is one append-only state change record.
type AuditEvent struct {
	Action string    `json:"action"`
	Actor  string    `json:"actor"`
	At     time.Time `json:"at"`
	Reason string    `json:"reason,omitempty"`
	Detail string    `json:"detail,omitempty"`
}

// State is the branch-scoped Quran document.
type State struct {
	Version      int64                      `json:"-"`
	Logs         []LogEntry                 `json:"logs"`
	Assignments  []Assignment               `json:"assignments"`
	Revisions    []RevisionItem             `json:"revisions"`
	ParentPolicy ParentPolicy               `json:"parentPolicy"`
	Operations   map[string]OperationRecord `json:"operations"`
	Audit        []AuditEvent               `json:"audit"`
}

func ensureState(state *State) {
	if state == nil {
		return
	}
	if state.Logs == nil {
		state.Logs = []LogEntry{}
	}
	if state.Assignments == nil {
		state.Assignments = []Assignment{}
	}
	if state.Revisions == nil {
		state.Revisions = []RevisionItem{}
	}
	if state.ParentPolicy.Visibility == "" {
		state.ParentPolicy = defaultParentPolicy()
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

// PortionProgress is the latest state of one logged portion.
type PortionProgress struct {
	Portion       string `json:"portion"`
	Para          int    `json:"para"`
	Ruku          int    `json:"ruku"`
	LastKind      string `json:"lastKind"`
	LastDate      string `json:"lastDate"`
	HasSabaq      bool   `json:"hasSabaq"`
	NeedsSabqi    bool   `json:"needsSabqi"`
	NeedsManzil   bool   `json:"needsManzil"`
	ArabicText    string `json:"arabicText,omitempty"`
	TajweedRemark string `json:"tajweedRemark,omitempty"`
}

// Progress is the per-student progress view.
type Progress struct {
	StudentID    string            `json:"studentId"`
	Track        string            `json:"track"`
	SabaqCount   int               `json:"sabaqCount"`
	SabqiCount   int               `json:"sabqiCount"`
	ManzilCount  int               `json:"manzilCount"`
	RevisionDebt int               `json:"revisionDebt"`
	RevisionDue  int               `json:"revisionDue"`
	StreakDays   int               `json:"streakDays"`
	ProgressPct  int               `json:"progressPercent"`
	WeakPassages []string          `json:"weakPassages"`
	LatestRemark string            `json:"latestRemark,omitempty"`
	Portions     []PortionProgress `json:"portions"`
}

// ParentView is the parent-visible summary, trimmed to the school policy.
type ParentView struct {
	StudentID       string         `json:"studentId"`
	Visibility      string         `json:"visibility"`
	Visible         bool           `json:"visible"`
	Track           string         `json:"track,omitempty"`
	ProgressPercent int            `json:"progressPercent"`
	StreakDays      int            `json:"streakDays,omitempty"`
	SabaqCount      int            `json:"sabaqCount,omitempty"`
	SabqiCount      int            `json:"sabqiCount,omitempty"`
	ManzilCount     int            `json:"manzilCount,omitempty"`
	RevisionDebt    int            `json:"revisionDebt,omitempty"`
	Remark          string         `json:"remark,omitempty"`
	Logs            []LogEntry     `json:"logs,omitempty"`
	Revisions       []RevisionItem `json:"revisions,omitempty"`
}

// Overview is the branch read view.
type Overview struct {
	Logs         []LogEntry     `json:"logs"`
	Assignments  []Assignment   `json:"assignments"`
	Workloads    []QariLoad     `json:"workloads"`
	Revisions    []RevisionItem `json:"revisions"`
	ParentPolicy ParentPolicy   `json:"parentPolicy"`
	AuditCount   int            `json:"auditCount"`
}

// Inputs decoded by the HTTP handlers.
type LogInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	StudentID     string `json:"studentId"`
	Track         string `json:"track"`
	Kind          string `json:"kind"`
	Portion       string `json:"portion"`
	Para          int    `json:"para"`
	Ruku          int    `json:"ruku"`
	ArabicText    string `json:"arabicText"`
	TajweedRemark string `json:"tajweedRemark,omitempty"`
	QariID        string `json:"qariId,omitempty"`
	EntryDate     string `json:"entryDate,omitempty"`
}

type AssignInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	QariID      string `json:"qariId,omitempty"`
	Track       string `json:"track,omitempty"`
	Reason      string `json:"reason,omitempty"`
}

type AssignmentResult struct {
	Assignment Assignment `json:"assignment"`
	Workloads  []QariLoad `json:"workloads"`
}

type RevisionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	Portion     string `json:"portion"`
	ArabicText  string `json:"arabicText"`
	StartDate   string `json:"startDate,omitempty"`
	CycleDays   int    `json:"cycleDays"`
}

type ReviewInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Result      string `json:"result"`
	Reason      string `json:"reason,omitempty"`
}

type ParentPolicyInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Visibility  string `json:"visibility"`
	ShowRemarks bool   `json:"showRemarks"`
}

func sortedCopy(items []string) []string {
	out := append([]string{}, items...)
	sort.Strings(out)
	return out
}
