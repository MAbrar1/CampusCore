// Package staff serves the staff records and leave family (FAM-07): staff 360
// profiles (J-01), attendance and leave (J-02) and self-service requests (J-07).
package staff

import (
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
	"strings"
	"time"
)

const (
	dateLayout = "2006-01-02"

	EmploymentActive     = "active"
	EmploymentLeave      = "leave"
	EmploymentSuspended  = "suspended"
	EmploymentTerminated = "terminated"

	MethodQR       = "qr"
	MethodGeofence = "geofence"
	MethodManual   = "manual"

	AttendancePresent = "present"
	AttendanceAbsent  = "absent"
	AttendanceLate    = "late"

	LeaveCasual = "casual"
	LeaveSick   = "sick"
	LeaveEarned = "earned"
	LeaveUnpaid = "unpaid"

	DocCNIC          = "cnic"
	DocBank          = "bank"
	DocQualification = "qualification"
	DocContract      = "contract"

	RequestLeaveLetter = "leave_letter"
	RequestExperience  = "experience"
	RequestSalary      = "salary"

	StatusPending  = "pending"
	StatusApproved = "approved"
	StatusRejected = "rejected"
)

var (
	ErrScope       = errors.New("staff: tenant and branch are required")
	ErrStore       = errors.New("staff: store is not configured")
	ErrInvalid     = errors.New("staff: invalid request")
	ErrNotFound    = errors.New("staff: not found")
	ErrConflict    = errors.New("staff: state changed on another device")
	ErrOpConflict  = errors.New("staff: operation id was used for another payload")
	ErrVault       = errors.New("staff: vault key is invalid")
	ErrVaultCrypto = errors.New("staff: vault content cannot be decrypted")
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "staff rule refused the request"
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

func dateOf(t time.Time) string { return t.UTC().Format(dateLayout) }

func addDays(date string, days int) string {
	t, err := time.Parse(dateLayout, date)
	if err != nil {
		return date
	}
	return t.AddDate(0, 0, days).Format(dateLayout)
}

func daysInclusive(from, to string) int {
	a, errA := time.Parse(dateLayout, from)
	b, errB := time.Parse(dateLayout, to)
	if errA != nil || errB != nil || b.Before(a) {
		return 0
	}
	return int(b.Sub(a).Hours()/24) + 1
}

func datesBetween(from, to string) []string {
	out := []string{}
	days := daysInclusive(from, to)
	for i := 0; i < days; i++ {
		out = append(out, addDays(from, i))
	}
	return out
}

// NewVaultKey accepts an empty value (random per-process key), hex or base64
// encoded 32 bytes, or a raw 32-byte value.
func NewVaultKey(raw string) ([]byte, error) {
	value := strings.TrimSpace(raw)
	if value == "" {
		key := make([]byte, 32)
		if _, err := rand.Read(key); err != nil {
			return nil, ErrVault
		}
		return key, nil
	}
	if decoded, err := hex.DecodeString(value); err == nil && len(decoded) == 32 {
		return decoded, nil
	}
	if decoded, err := base64.StdEncoding.DecodeString(value); err == nil && len(decoded) == 32 {
		return decoded, nil
	}
	if len(value) == 32 {
		return []byte(value), nil
	}
	return nil, ErrVault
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

// Profile is a staff member's directory record. Sensitive documents are kept
// separately and need staff.write to read.
type Profile struct {
	ID               string    `json:"id"`
	EmployeeNumber   string    `json:"employeeNumber"`
	LegalName        string    `json:"legalName"`
	Department       string    `json:"department"`
	Designation      string    `json:"designation"`
	EmploymentStatus string    `json:"employmentStatus"`
	ContractEndDate  string    `json:"contractEndDate,omitempty"`
	Phone            string    `json:"phone,omitempty"`
	CreatedAt        time.Time `json:"createdAt"`
	UpdatedAt        time.Time `json:"updatedAt"`
}

// Document is encrypted staff document metadata. Ciphertext and nonce are
// stored in the state JSON but never sent to clients.
type Document struct {
	ID         string    `json:"id"`
	StaffID    string    `json:"staffId"`
	Kind       string    `json:"kind"`
	Label      string    `json:"label"`
	Ciphertext string    `json:"-"`
	Nonce      string    `json:"-"`
	UploadedBy string    `json:"uploadedBy"`
	UploadedAt time.Time `json:"uploadedAt"`
}

// StoredDocument is the persisted form of Document.
type StoredDocument struct {
	ID         string    `json:"id"`
	StaffID    string    `json:"staffId"`
	Kind       string    `json:"kind"`
	Label      string    `json:"label"`
	Ciphertext string    `json:"ciphertext"`
	Nonce      string    `json:"nonce"`
	UploadedBy string    `json:"uploadedBy"`
	UploadedAt time.Time `json:"uploadedAt"`
}

// AttendanceRecord is one staff check-in for a date.
type AttendanceRecord struct {
	ID         string    `json:"id"`
	StaffID    string    `json:"staffId"`
	Date       string    `json:"date"`
	Method     string    `json:"method"`
	Status     string    `json:"status"`
	Latitude   float64   `json:"latitude,omitempty"`
	Longitude  float64   `json:"longitude,omitempty"`
	RecordedBy string    `json:"recordedBy"`
	RecordedAt time.Time `json:"recordedAt"`
}

// LeaveRequest is one leave request with its approval trail.
type LeaveRequest struct {
	ID            string     `json:"id"`
	StaffID       string     `json:"staffId"`
	LeaveType     string     `json:"leaveType"`
	FromDate      string     `json:"fromDate"`
	ToDate        string     `json:"toDate"`
	Days          int        `json:"days"`
	Reason        string     `json:"reason"`
	Status        string     `json:"status"`
	CreatedBy     string     `json:"createdBy"`
	CreatedAt     time.Time  `json:"createdAt"`
	DecidedBy     string     `json:"decidedBy,omitempty"`
	DecidedReason string     `json:"decidedReason,omitempty"`
	DecidedAt     *time.Time `json:"decidedAt,omitempty"`
}

// LeaveBalance is one staff member's balance for one leave type.
type LeaveBalance struct {
	StaffID     string `json:"staffId"`
	LeaveType   string `json:"leaveType"`
	Entitlement int    `json:"entitlement"`
	Used        int    `json:"used"`
	Remaining   int    `json:"remaining"`
}

// Substitution is one cover entry created when leave is approved.
type Substitution struct {
	ID        string    `json:"id"`
	StaffID   string    `json:"staffId"`
	Date      string    `json:"date"`
	LeaveID   string    `json:"leaveId"`
	Note      string    `json:"note"`
	CreatedAt time.Time `json:"createdAt"`
}

// SelfServiceRequest is one staff letter or certificate request.
type SelfServiceRequest struct {
	ID            string     `json:"id"`
	StaffID       string     `json:"staffId"`
	Kind          string     `json:"kind"`
	Note          string     `json:"note"`
	Status        string     `json:"status"`
	Template      string     `json:"template,omitempty"`
	CreatedBy     string     `json:"createdBy"`
	CreatedAt     time.Time  `json:"createdAt"`
	DecidedBy     string     `json:"decidedBy,omitempty"`
	DecidedReason string     `json:"decidedReason,omitempty"`
	DecidedAt     *time.Time `json:"decidedAt,omitempty"`
}

// ContractAlert records that HR was alerted once for a contract expiry.
type ContractAlert struct {
	StaffID         string    `json:"staffId"`
	EmployeeNumber  string    `json:"employeeNumber"`
	LegalName       string    `json:"legalName"`
	ContractEndDate string    `json:"contractEndDate"`
	DaysLeft        int       `json:"daysLeft"`
	AlertedAt       time.Time `json:"alertedAt"`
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

// State is the branch-scoped staff document.
type State struct {
	Version        int64                      `json:"-"`
	Profiles       []Profile                  `json:"profiles"`
	Documents      []StoredDocument           `json:"documents"`
	Attendance     []AttendanceRecord         `json:"attendance"`
	Leaves         []LeaveRequest             `json:"leaves"`
	Substitutions  []Substitution             `json:"substitutions"`
	Requests       []SelfServiceRequest       `json:"requests"`
	ContractAlerts []ContractAlert            `json:"contractAlerts"`
	Operations     map[string]OperationRecord `json:"operations"`
	Audit          []AuditEvent               `json:"audit"`
}

func ensureState(state *State) {
	if state == nil {
		return
	}
	if state.Profiles == nil {
		state.Profiles = []Profile{}
	}
	if state.Documents == nil {
		state.Documents = []StoredDocument{}
	}
	if state.Attendance == nil {
		state.Attendance = []AttendanceRecord{}
	}
	if state.Leaves == nil {
		state.Leaves = []LeaveRequest{}
	}
	if state.Substitutions == nil {
		state.Substitutions = []Substitution{}
	}
	if state.Requests == nil {
		state.Requests = []SelfServiceRequest{}
	}
	if state.ContractAlerts == nil {
		state.ContractAlerts = []ContractAlert{}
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

// Overview is the branch staff read view. Documents are included only when
// the caller also holds staff.write.
type Overview struct {
	Profiles       []Profile            `json:"profiles"`
	Documents      []Document           `json:"documents,omitempty"`
	Attendance     []AttendanceRecord   `json:"attendance"`
	Leaves         []LeaveRequest       `json:"leaves"`
	Balances       []LeaveBalance       `json:"balances"`
	Requests       []SelfServiceRequest `json:"requests"`
	Substitutions  []Substitution       `json:"substitutions"`
	ContractAlerts []ContractAlert      `json:"contractAlerts"`
	AuditCount     int                  `json:"auditCount"`
}

// Inputs decoded by the HTTP handlers.
type ProfileInput struct {
	BranchID         string `json:"branchId"`
	OperationID      string `json:"operationId"`
	StaffID          string `json:"staffId,omitempty"`
	EmployeeNumber   string `json:"employeeNumber"`
	LegalName        string `json:"legalName"`
	Department       string `json:"department"`
	Designation      string `json:"designation"`
	EmploymentStatus string `json:"employmentStatus"`
	ContractEndDate  string `json:"contractEndDate,omitempty"`
	Phone            string `json:"phone,omitempty"`
}

type DocumentInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Kind        string `json:"kind"`
	Label       string `json:"label"`
	Plaintext   string `json:"plaintext"`
}

type AttendanceInput struct {
	BranchID    string  `json:"branchId"`
	OperationID string  `json:"operationId"`
	StaffID     string  `json:"staffId"`
	Date        string  `json:"date"`
	Method      string  `json:"method"`
	Status      string  `json:"status"`
	Latitude    float64 `json:"latitude,omitempty"`
	Longitude   float64 `json:"longitude,omitempty"`
}

type LeaveInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StaffID     string `json:"staffId"`
	LeaveType   string `json:"leaveType"`
	FromDate    string `json:"fromDate"`
	ToDate      string `json:"toDate"`
	Reason      string `json:"reason"`
}

type DecisionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Decision    string `json:"decision"`
	Reason      string `json:"reason,omitempty"`
}

type SelfServiceInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StaffID     string `json:"staffId"`
	Kind        string `json:"kind"`
	Note        string `json:"note,omitempty"`
}

type AlertRunInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	AsOfDate    string `json:"asOfDate,omitempty"`
}
