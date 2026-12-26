// Package hostel implements FAM-21 (Y-01, Y-02, Y-03): room and bed
// allocation with wardens, capacity, transfers and history; night roll call
// and lights-out log with guardian alerts for absence; and leave-out and
// visitor passes with guardian approval, OTP check-in and auditable movements.
//
// The document is tenant and branch scoped in school.hostel_state (tenant
// migration 044) with RLS and an optimistic version. Money is not used here.
// Every state change appends an audit event and is idempotent by operation id.
package hostel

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
	ActionRead    = "hostel.read"
	ActionWrite   = "hostel.write"
	ActionApprove = "hostel.approve"

	ResidentActive     = "active"
	ResidentOnLeave    = "on_leave"
	ResidentCheckedOut = "checked_out"

	SessionEvening = "evening"
	SessionNight   = "night"

	RollPresent = "present"
	RollAbsent  = "absent"
	RollOnLeave = "on_leave"

	PassTypeLeave   = "leave"
	PassTypeVisitor = "visitor"

	LeavePendingGuardian = "pending_guardian"
	LeaveApproved        = "approved"
	LeaveCheckedOut      = "checked_out"
	LeaveReturned        = "returned"

	VisitorPending    = "pending"
	VisitorCheckedIn  = "checked_in"
	VisitorCheckedOut = "checked_out"

	MovementLeaveExit     = "leave_exit"
	MovementLeaveReturn   = "leave_return"
	MovementVisitorIn     = "visitor_in"
	MovementVisitorOut    = "visitor_out"
	MovementBedTransfer   = "bed_transfer"
	MovementBedAllocation = "bed_allocation"

	AlertQueued = "queued"
)

var (
	ErrScope      = errors.New("hostel: tenant and branch are required")
	ErrStore      = errors.New("hostel: store is not configured")
	ErrInvalid    = errors.New("hostel: invalid request")
	ErrNotFound   = errors.New("hostel: not found")
	ErrConflict   = errors.New("hostel: state changed on another device")
	ErrOpConflict = errors.New("hostel: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	timePattern = regexp.MustCompile(`^([01][0-9]|2[0-3]):[0-5][0-9]$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "hostel rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

// newCode returns a six-digit one-time code. Only its hash is stored.
func newCode() string {
	bytes := make([]byte, 4)
	_, _ = rand.Read(bytes)
	value := int(bytes[0])<<24 | int(bytes[1])<<16 | int(bytes[2])<<8 | int(bytes[3])
	if value < 0 {
		value = -value
	}
	return fmt.Sprintf("%06d", value%1000000)
}

func codeHash(code string) string {
	sum := sha256.Sum256([]byte(strings.TrimSpace(code)))
	return hex.EncodeToString(sum[:])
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
	_, err := time.Parse("2006-01-02", value)
	return err == nil
}

func validTime(value string) bool { return timePattern.MatchString(strings.TrimSpace(value)) }

func textOf(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

type RoomInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	RoomID      string `json:"roomId"`
	Name        string `json:"name"`
	Capacity    int    `json:"capacity"`
	Warden      string `json:"warden"`
	Wing        string `json:"wing"`
	Active      *bool  `json:"active"`
}

type ResidentInput struct {
	OperationID      string `json:"operationId"`
	BranchID         string `json:"branchId"`
	StudentID        string `json:"studentId"`
	StudentReference string `json:"studentReference"`
	RoomID           string `json:"roomId"`
	BedCode          string `json:"bedCode"`
	GuardianRef      string `json:"guardianRef"`
	Reason           string `json:"reason"`
}

type RollCallInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	RollDate    string `json:"rollDate"`
	Session     string `json:"session"`
	ResidentID  string `json:"residentId"`
	Status      string `json:"status"`
	Note        string `json:"note"`
	LightsOutAt string `json:"lightsOutAt"`
	Notes       string `json:"notes"`
}

type PassInput struct {
	OperationID      string `json:"operationId"`
	BranchID         string `json:"branchId"`
	Type             string `json:"type"`
	ResidentID       string `json:"residentId"`
	StudentReference string `json:"studentReference"`
	FromDate         string `json:"fromDate"`
	ToDate           string `json:"toDate"`
	Reason           string `json:"reason"`
	VisitorName      string `json:"visitorName"`
	VisitorContact   string `json:"visitorContact"`
	Purpose          string `json:"purpose"`
}

type PassActionInput struct {
	OperationID string `json:"operationId"`
	BranchID    string `json:"branchId"`
	Code        string `json:"code"`
}

type Room struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Capacity int    `json:"capacity"`
	Warden   string `json:"warden"`
	Wing     string `json:"wing"`
	Active   bool   `json:"active"`
}

type ResidentHistory struct {
	ID      string `json:"id"`
	Action  string `json:"action"`
	Actor   string `json:"actor"`
	RoomID  string `json:"roomId"`
	BedCode string `json:"bedCode"`
	Detail  string `json:"detail"`
	At      string `json:"at"`
}

type Resident struct {
	ID               string            `json:"id"`
	StudentID        string            `json:"studentId"`
	StudentReference string            `json:"studentReference"`
	RoomID           string            `json:"roomId"`
	BedCode          string            `json:"bedCode"`
	GuardianRef      string            `json:"guardianRef"`
	Status           string            `json:"status"`
	AllocatedAt      string            `json:"allocatedAt"`
	History          []ResidentHistory `json:"history"`
}

type RollCall struct {
	ID               string `json:"id"`
	RollDate         string `json:"rollDate"`
	Session          string `json:"session"`
	ResidentID       string `json:"residentId"`
	StudentReference string `json:"studentReference"`
	RoomID           string `json:"roomId"`
	BedCode          string `json:"bedCode"`
	Status           string `json:"status"`
	Note             string `json:"note"`
	LightsOutAt      string `json:"lightsOutAt"`
	Notes            string `json:"notes"`
	TakenBy          string `json:"takenBy"`
	TakenAt          string `json:"takenAt"`
}

type GuardianAlert struct {
	ID               string `json:"id"`
	RollCallID       string `json:"rollCallId"`
	ResidentID       string `json:"residentId"`
	StudentReference string `json:"studentReference"`
	GuardianRef      string `json:"guardianRef"`
	Message          string `json:"message"`
	Status           string `json:"status"`
	CreatedAt        string `json:"createdAt"`
}

type Pass struct {
	ID                 string `json:"id"`
	Type               string `json:"type"`
	ResidentID         string `json:"residentId"`
	StudentReference   string `json:"studentReference"`
	FromDate           string `json:"fromDate"`
	ToDate             string `json:"toDate"`
	Reason             string `json:"reason"`
	VisitorName        string `json:"visitorName"`
	VisitorContact     string `json:"visitorContact"`
	Purpose            string `json:"purpose"`
	Status             string `json:"status"`
	RequestedBy        string `json:"requestedBy"`
	RequestedAt        string `json:"requestedAt"`
	GuardianApproved   bool   `json:"guardianApproved"`
	GuardianApprovedBy string `json:"guardianApprovedBy"`
	GuardianApprovedAt string `json:"guardianApprovedAt"`
	CheckedInAt        string `json:"checkedInAt"`
	CheckedOutAt       string `json:"checkedOutAt"`
	ReturnedAt         string `json:"returnedAt"`
	LateReturn         bool   `json:"lateReturn"`
	CodeHash           string `json:"codeHash,omitempty"`
	Code               string `json:"code,omitempty"`
}

type Movement struct {
	ID               string `json:"id"`
	BranchID         string `json:"branchId"`
	Kind             string `json:"kind"`
	ResidentID       string `json:"residentId"`
	StudentReference string `json:"studentReference"`
	PassID           string `json:"passId"`
	RoomID           string `json:"roomId"`
	BedCode          string `json:"bedCode"`
	Detail           string `json:"detail"`
	Actor            string `json:"actor"`
	At               string `json:"at"`
}

type AuditEvent struct {
	ID       string `json:"id"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	BranchID string `json:"branchId"`
	TargetID string `json:"targetId"`
	Detail   string `json:"detail"`
	At       string `json:"at"`
}

type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	Actor    string `json:"actor,omitempty"`
	ResultID string `json:"resultId"`
}

type State struct {
	Version    int64                      `json:"version"`
	Rooms      []Room                     `json:"rooms"`
	Residents  []Resident                 `json:"residents"`
	RollCalls  []RollCall                 `json:"rollCalls"`
	Alerts     []GuardianAlert            `json:"alerts"`
	Passes     []Pass                     `json:"passes"`
	Movements  []Movement                 `json:"movements"`
	Audit      []AuditEvent               `json:"audit"`
	Operations map[string]OperationRecord `json:"operations"`
}

type Overview struct {
	GeneratedAt string          `json:"generatedAt"`
	Rooms       []Room          `json:"rooms"`
	Residents   []Resident      `json:"residents"`
	RollCalls   []RollCall      `json:"rollCalls"`
	Alerts      []GuardianAlert `json:"alerts"`
	Passes      []Pass          `json:"passes"`
	Movements   []Movement      `json:"movements"`
	AuditCount  int             `json:"auditCount"`
	Empty       bool            `json:"empty"`
}

func ensureState(state *State) {
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
	if state.Rooms == nil {
		state.Rooms = []Room{}
	}
	if state.Residents == nil {
		state.Residents = []Resident{}
	}
	if state.RollCalls == nil {
		state.RollCalls = []RollCall{}
	}
	if state.Alerts == nil {
		state.Alerts = []GuardianAlert{}
	}
	if state.Passes == nil {
		state.Passes = []Pass{}
	}
	if state.Movements == nil {
		state.Movements = []Movement{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	for i := range state.Residents {
		if state.Residents[i].History == nil {
			state.Residents[i].History = []ResidentHistory{}
		}
	}
}

// sanitizePass hides the stored code hash from API responses.
func sanitizePass(pass Pass) Pass {
	pass.CodeHash = ""
	return pass
}
