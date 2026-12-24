// Package safety serves the incident register, child-protection workflow,
// counsellor workspace and consent-based health room (FAM-13: N-03, N-04,
// N-05, N-06). These are restricted records: every section is gated by its own
// purpose-bound permission and every read is written to an access log.
// Records are append-only with an idempotent operation log.
package safety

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
	ActionIncidentsRead    = "safety.incidents.read"
	ActionIncidentsWrite   = "safety.incidents.write"
	ActionProtectionRead   = "safety.protection.read"
	ActionProtectionWrite  = "safety.protection.write"
	ActionCounsellingRead  = "safety.counselling.read"
	ActionCounsellingWrite = "safety.counselling.write"
	ActionHealthRead       = "safety.health.read"
	ActionHealthWrite      = "safety.health.write"

	IncidentStatusOpen     = "open"
	IncidentStatusFollowUp = "follow_up"
	IncidentStatusClosed   = "closed"

	CaseStatusOpen     = "open"
	CaseStatusReported = "reported"
	CaseStatusClosed   = "closed"
)

var (
	ErrScope      = errors.New("safety: tenant and branch are required")
	ErrStore      = errors.New("safety: store is not configured")
	ErrInvalid    = errors.New("safety: invalid request")
	ErrNotFound   = errors.New("safety: not found")
	ErrConflict   = errors.New("safety: state changed on another device")
	ErrOpConflict = errors.New("safety: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "safety rule refused the request"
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

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

type AuditEvent struct {
	ID     string    `json:"id"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Detail string    `json:"detail"`
	At     time.Time `json:"at"`
}

// AccessEvent records that a restricted section was read. It holds the actor
// id and section only, never case notes or health details.
type AccessEvent struct {
	ID      string    `json:"id"`
	Actor   string    `json:"actor"`
	Section string    `json:"section"`
	At      time.Time `json:"at"`
}

type IncidentFollowUp struct {
	ID           string `json:"id"`
	Note         string `json:"note"`
	Status       string `json:"status"`
	ParentNotice bool   `json:"parentNotice"`
	Message      string `json:"message,omitempty"`
	At           string `json:"at"`
	By           string `json:"by"`
}

type Incident struct {
	ID             string             `json:"id"`
	Kind           string             `json:"kind"`
	Severity       string             `json:"severity"`
	Title          string             `json:"title"`
	Description    string             `json:"description"`
	StudentID      string             `json:"studentId,omitempty"`
	Location       string             `json:"location,omitempty"`
	Status         string             `json:"status"`
	FollowUpDueAt  string             `json:"followUpDueAt,omitempty"`
	FollowUps      []IncidentFollowUp `json:"followUps"`
	ParentNotified bool               `json:"parentNotified"`
	CreatedBy      string             `json:"createdBy"`
	CreatedAt      string             `json:"createdAt"`
}

type EvidenceEntry struct {
	ID      string `json:"id"`
	CaseID  string `json:"caseId"`
	Title   string `json:"title"`
	Note    string `json:"note,omitempty"`
	AddedBy string `json:"addedBy"`
	AddedAt string `json:"addedAt"`
}

type ProtectionStep struct {
	ID   string `json:"id"`
	Kind string `json:"kind"`
	Note string `json:"note"`
	At   string `json:"at"`
	By   string `json:"by"`
}

type ProtectionCase struct {
	ID               string           `json:"id"`
	StudentID        string           `json:"studentId"`
	Concern          string           `json:"concern"`
	Severity         string           `json:"severity"`
	SafeguardingLead string           `json:"safeguardingLead"`
	Status           string           `json:"status"`
	Steps            []ProtectionStep `json:"steps"`
	Evidence         []EvidenceEntry  `json:"evidence"`
	CreatedBy        string           `json:"createdBy"`
	CreatedAt        string           `json:"createdAt"`
}

type CounsellingSession struct {
	ID         string `json:"id"`
	StudentID  string `json:"studentId"`
	SessionAt  string `json:"sessionAt"`
	Notes      string `json:"notes"`
	RiskLevel  string `json:"riskLevel"`
	Referral   string `json:"referral,omitempty"`
	Counsellor string `json:"counsellor"`
	CreatedAt  string `json:"createdAt"`
}

type ConsentEvent struct {
	ID         string `json:"id"`
	StudentID  string `json:"studentId"`
	GuardianID string `json:"guardianId"`
	Granted    bool   `json:"granted"`
	Note       string `json:"note,omitempty"`
	RecordedBy string `json:"recordedBy"`
	At         string `json:"at"`
}

type HealthVisit struct {
	ID               string `json:"id"`
	StudentID        string `json:"studentId"`
	Complaint        string `json:"complaint"`
	Care             string `json:"care"`
	GuardianNotified bool   `json:"guardianNotified"`
	RecordedBy       string `json:"recordedBy"`
	At               string `json:"at"`
}

type MedicationLog struct {
	ID               string `json:"id"`
	StudentID        string `json:"studentId"`
	Medicine         string `json:"medicine"`
	Dose             string `json:"dose"`
	GuardianNotified bool   `json:"guardianNotified"`
	RecordedBy       string `json:"recordedBy"`
	At               string `json:"at"`
}

type HealthReminder struct {
	ID        string `json:"id"`
	StudentID string `json:"studentId"`
	Kind      string `json:"kind"`
	Label     string `json:"label"`
	DueAt     string `json:"dueAt"`
	CreatedBy string `json:"createdBy"`
	CreatedAt string `json:"createdAt"`
}

type EmergencyCard struct {
	ID               string `json:"id"`
	StudentID        string `json:"studentId"`
	BloodGroup       string `json:"bloodGroup"`
	Allergies        string `json:"allergies,omitempty"`
	EmergencyContact string `json:"emergencyContact"`
	RecordedBy       string `json:"recordedBy"`
	CreatedAt        string `json:"createdAt"`
}

type OutbreakFlag struct {
	ID         string `json:"id"`
	Condition  string `json:"condition"`
	Cases      int    `json:"cases"`
	Note       string `json:"note,omitempty"`
	RecordedBy string `json:"recordedBy"`
	At         string `json:"at"`
}

type State struct {
	Version         int64                      `json:"-"`
	Incidents       []Incident                 `json:"incidents"`
	ProtectionCases []ProtectionCase           `json:"protectionCases"`
	Counselling     []CounsellingSession       `json:"counsellingSessions"`
	HealthConsents  []ConsentEvent             `json:"healthConsents"`
	HealthVisits    []HealthVisit              `json:"healthVisits"`
	Medications     []MedicationLog            `json:"healthMedications"`
	HealthReminders []HealthReminder           `json:"healthReminders"`
	HealthCards     []EmergencyCard            `json:"healthCards"`
	Outbreaks       []OutbreakFlag             `json:"outbreaks"`
	AccessLog       []AccessEvent              `json:"accessLog"`
	Audit           []AuditEvent               `json:"audit"`
	Operations      map[string]OperationRecord `json:"operations"`
}

func ensureState(state *State) {
	if state.Incidents == nil {
		state.Incidents = []Incident{}
	}
	for i := range state.Incidents {
		if state.Incidents[i].FollowUps == nil {
			state.Incidents[i].FollowUps = []IncidentFollowUp{}
		}
	}
	if state.ProtectionCases == nil {
		state.ProtectionCases = []ProtectionCase{}
	}
	for i := range state.ProtectionCases {
		if state.ProtectionCases[i].Steps == nil {
			state.ProtectionCases[i].Steps = []ProtectionStep{}
		}
		if state.ProtectionCases[i].Evidence == nil {
			state.ProtectionCases[i].Evidence = []EvidenceEntry{}
		}
	}
	if state.Counselling == nil {
		state.Counselling = []CounsellingSession{}
	}
	if state.HealthConsents == nil {
		state.HealthConsents = []ConsentEvent{}
	}
	if state.HealthVisits == nil {
		state.HealthVisits = []HealthVisit{}
	}
	if state.Medications == nil {
		state.Medications = []MedicationLog{}
	}
	if state.HealthReminders == nil {
		state.HealthReminders = []HealthReminder{}
	}
	if state.HealthCards == nil {
		state.HealthCards = []EmergencyCard{}
	}
	if state.Outbreaks == nil {
		state.Outbreaks = []OutbreakFlag{}
	}
	if state.AccessLog == nil {
		state.AccessLog = []AccessEvent{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

// Sections says which restricted sections an actor may read.
type Sections struct {
	Incidents   bool
	Protection  bool
	Counselling bool
	Health      bool
}

func (s Sections) any() bool { return s.Incidents || s.Protection || s.Counselling || s.Health }

type Overview struct {
	Incidents         []Incident           `json:"incidents"`
	ProtectionCases   []ProtectionCase     `json:"protectionCases"`
	Counselling       []CounsellingSession `json:"counsellingSessions"`
	HealthConsents    []ConsentEvent       `json:"healthConsents"`
	HealthVisits      []HealthVisit        `json:"healthVisits"`
	HealthMedications []MedicationLog      `json:"healthMedications"`
	HealthReminders   []HealthReminder     `json:"healthReminders"`
	HealthCards       []EmergencyCard      `json:"healthCards"`
	Outbreaks         []OutbreakFlag       `json:"outbreaks"`
	AccessCount       int                  `json:"accessCount"`
	AuditCount        int                  `json:"auditCount"`
}

type IncidentInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	Kind          string `json:"kind"`
	Severity      string `json:"severity"`
	Title         string `json:"title"`
	Description   string `json:"description"`
	StudentID     string `json:"studentId,omitempty"`
	Location      string `json:"location,omitempty"`
	FollowUpDueAt string `json:"followUpDueAt,omitempty"`
}

type FollowUpInput struct {
	BranchID     string `json:"branchId"`
	OperationID  string `json:"operationId"`
	Note         string `json:"note"`
	Status       string `json:"status,omitempty"`
	ParentNotice bool   `json:"parentNotice"`
}

type ProtectionInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	StudentID        string `json:"studentId"`
	Concern          string `json:"concern"`
	Severity         string `json:"severity"`
	SafeguardingLead string `json:"safeguardingLead"`
}

type ProtectionStepInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Kind        string `json:"kind"`
	Note        string `json:"note,omitempty"`
	Title       string `json:"title,omitempty"`
}

type CounsellingInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	SessionAt   string `json:"sessionAt"`
	Notes       string `json:"notes"`
	RiskLevel   string `json:"riskLevel"`
	Referral    string `json:"referral,omitempty"`
}

type ConsentInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	GuardianID  string `json:"guardianId"`
	Granted     bool   `json:"granted"`
	Note        string `json:"note,omitempty"`
}

type HealthVisitInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	StudentID        string `json:"studentId"`
	Complaint        string `json:"complaint"`
	Care             string `json:"care"`
	GuardianNotified bool   `json:"guardianNotified"`
}

type MedicationInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	StudentID        string `json:"studentId"`
	Medicine         string `json:"medicine"`
	Dose             string `json:"dose"`
	GuardianNotified bool   `json:"guardianNotified"`
}

type ReminderInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	Kind        string `json:"kind"`
	Label       string `json:"label"`
	DueAt       string `json:"dueAt"`
}

type EmergencyCardInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	StudentID        string `json:"studentId"`
	BloodGroup       string `json:"bloodGroup"`
	Allergies        string `json:"allergies,omitempty"`
	EmergencyContact string `json:"emergencyContact"`
}

type OutbreakInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Condition   string `json:"condition"`
	Cases       int    `json:"cases"`
	Note        string `json:"note,omitempty"`
}

func validIncidentKind(v string) bool {
	return v == "injury" || v == "discipline" || v == "other"
}

func validSeverity(v string) bool { return v == "low" || v == "medium" || v == "high" }

func validRisk(v string) bool { return v == "low" || v == "medium" || v == "high" }

func validIncidentStatus(v string) bool {
	return v == IncidentStatusOpen || v == IncidentStatusFollowUp || v == IncidentStatusClosed
}

func tooLong(value string, max int) bool { return len(value) > max }

func requireText(value string, max int, field string) (string, error) {
	v := strings.TrimSpace(value)
	if v == "" || tooLong(v, max) {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	return v, nil
}

func consentGiven(state State, studentID string) bool {
	granted := false
	for _, event := range state.HealthConsents {
		if event.StudentID == studentID {
			granted = event.Granted
		}
	}
	return granted
}
