// Package workload serves the staff workload, substitution and duty roster family
// (FAM-08: J-04 workload, J-05 substitution manager, J-08 duty roster).
package workload

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	dateLayout = "2006-01-02"

	// Policy limits for the workload view. A teacher above MaxPeriodsPerWeek is
	// warned, and FreePeriods is the remaining capacity below that limit.
	MaxPeriodsPerWeek = 24
	SlotsPerDay       = 8

	DayMon = "mon"
	DayTue = "tue"
	DayWed = "wed"
	DayThu = "thu"
	DayFri = "fri"
	DaySat = "sat"

	KindAssembly = "assembly"
	KindGate     = "gate"
	KindBreak    = "break"
	KindExam     = "exam"

	StatusPending   = "pending"
	StatusRequested = "requested"
	StatusAccepted  = "accepted"
	StatusDeclined  = "declined"
	StatusApproved  = "approved"
	StatusRejected  = "rejected"

	AlertSubstitution       = "substitution_request"
	AlertSubstitutionUpdate = "substitution_update"
	AlertSwap               = "swap_request"
)

var (
	ErrScope      = errors.New("workload: tenant and branch are required")
	ErrStore      = errors.New("workload: store is not configured")
	ErrInvalid    = errors.New("workload: invalid request")
	ErrNotFound   = errors.New("workload: not found")
	ErrConflict   = errors.New("workload: state changed on another device")
	ErrOpConflict = errors.New("workload: operation id was used for another payload")

	days = []string{DayMon, DayTue, DayWed, DayThu, DayFri, DaySat}
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "workload rule refused the request"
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

func validDay(value string) bool {
	for _, day := range days {
		if day == value {
			return true
		}
	}
	return false
}

func validDutyKind(value string) bool {
	switch value {
	case KindAssembly, KindGate, KindBreak, KindExam:
		return true
	default:
		return false
	}
}

// Slot is one timetable period for a teacher.
type Slot struct {
	ID        string    `json:"id"`
	StaffID   string    `json:"staffId"`
	Subject   string    `json:"subject"`
	Day       string    `json:"day"`
	Period    int       `json:"period"`
	CreatedAt time.Time `json:"createdAt"`
}

// Load is one teacher's weekly load against the policy limit.
type Load struct {
	StaffID        string   `json:"staffId"`
	Subjects       []string `json:"subjects"`
	PeriodsPerWeek int      `json:"periodsPerWeek"`
	MaxPeriods     int      `json:"maxPeriods"`
	FreePeriods    int      `json:"freePeriods"`
	Overloaded     bool     `json:"overloaded"`
}

// Substitution is one cover request with its suggested teacher.
type Substitution struct {
	ID               string     `json:"id"`
	AbsentStaffID    string     `json:"absentStaffId"`
	SuggestedStaffID string     `json:"suggestedStaffId"`
	Date             string     `json:"date"`
	Day              string     `json:"day"`
	Period           int        `json:"period"`
	Subject          string     `json:"subject"`
	Reason           string     `json:"reason,omitempty"`
	Status           string     `json:"status"`
	CreatedBy        string     `json:"createdBy"`
	CreatedAt        time.Time  `json:"createdAt"`
	DecidedBy        string     `json:"decidedBy,omitempty"`
	DecidedReason    string     `json:"decidedReason,omitempty"`
	DecidedAt        *time.Time `json:"decidedAt,omitempty"`
}

// Duty is one assembly, gate, break or exam duty assignment.
type Duty struct {
	ID        string    `json:"id"`
	StaffID   string    `json:"staffId"`
	Kind      string    `json:"kind"`
	Date      string    `json:"date"`
	Note      string    `json:"note,omitempty"`
	CreatedAt time.Time `json:"createdAt"`
}

// Swap is a request to exchange a duty assignment with another teacher.
type Swap struct {
	ID            string     `json:"id"`
	DutyID        string     `json:"dutyId"`
	FromStaffID   string     `json:"fromStaffId"`
	ToStaffID     string     `json:"toStaffId"`
	Reason        string     `json:"reason,omitempty"`
	Status        string     `json:"status"`
	CreatedBy     string     `json:"createdBy"`
	CreatedAt     time.Time  `json:"createdAt"`
	DecidedBy     string     `json:"decidedBy,omitempty"`
	DecidedReason string     `json:"decidedReason,omitempty"`
	DecidedAt     *time.Time `json:"decidedAt,omitempty"`
}

// Alert is an in-app notice for a teacher about a substitution or swap request.
type Alert struct {
	ID        string    `json:"id"`
	StaffID   string    `json:"staffId"`
	Kind      string    `json:"kind"`
	Message   string    `json:"message"`
	RefID     string    `json:"refId"`
	CreatedAt time.Time `json:"createdAt"`
}

// StaffCount is one row of the duty fairness view.
type StaffCount struct {
	StaffID string `json:"staffId"`
	Count   int    `json:"count"`
}

// Fairness shows how duties are spread across teachers.
type Fairness struct {
	DutyCounts []StaffCount `json:"dutyCounts"`
	Min        int          `json:"min"`
	Max        int          `json:"max"`
	Range      int          `json:"range"`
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

// State is the branch-scoped workload document.
type State struct {
	Version       int64                      `json:"-"`
	Slots         []Slot                     `json:"slots"`
	Substitutions []Substitution             `json:"substitutions"`
	Duties        []Duty                     `json:"duties"`
	Swaps         []Swap                     `json:"swaps"`
	Alerts        []Alert                    `json:"alerts"`
	Operations    map[string]OperationRecord `json:"operations"`
	Audit         []AuditEvent               `json:"audit"`
}

func ensureState(state *State) {
	if state == nil {
		return
	}
	if state.Slots == nil {
		state.Slots = []Slot{}
	}
	if state.Substitutions == nil {
		state.Substitutions = []Substitution{}
	}
	if state.Duties == nil {
		state.Duties = []Duty{}
	}
	if state.Swaps == nil {
		state.Swaps = []Swap{}
	}
	if state.Alerts == nil {
		state.Alerts = []Alert{}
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

// Overview is the branch workload read view.
type Overview struct {
	Slots         []Slot         `json:"slots"`
	Loads         []Load         `json:"loads"`
	Substitutions []Substitution `json:"substitutions"`
	Duties        []Duty         `json:"duties"`
	Swaps         []Swap         `json:"swaps"`
	Alerts        []Alert        `json:"alerts"`
	Fairness      Fairness       `json:"fairness"`
	AuditCount    int            `json:"auditCount"`
}

// Inputs decoded by the HTTP handlers.
type SlotInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StaffID     string `json:"staffId"`
	Subject     string `json:"subject"`
	Day         string `json:"day"`
	Period      int    `json:"period"`
}

type SubstitutionInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	AbsentStaffID string `json:"absentStaffId"`
	Date          string `json:"date"`
	Day           string `json:"day"`
	Period        int    `json:"period"`
	Subject       string `json:"subject"`
	Reason        string `json:"reason,omitempty"`
}

type DecisionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Decision    string `json:"decision"`
	Reason      string `json:"reason,omitempty"`
}

type DutyInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StaffID     string `json:"staffId"`
	Kind        string `json:"kind"`
	Date        string `json:"date"`
	Note        string `json:"note,omitempty"`
}

type SwapInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	DutyID      string `json:"dutyId"`
	ToStaffID   string `json:"toStaffId"`
	Reason      string `json:"reason,omitempty"`
}
