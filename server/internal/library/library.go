// Package library serves the library catalogue, QR circulation, overdue fines
// and visitor management (FAM-12: N-01, N-02). Money values are integer paisa.
// Loans, fines, reminders, visits and host notices form append-only lists in
// the branch document; book availability is derived from open loans.
package library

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
	ActionRead      = "library.read"
	ActionWrite     = "library.write"
	ActionVisitors  = "visitors.read"
	ActionVisitEdit = "visitors.write"

	VisitPreRegistered = "pre_registered"
	VisitCheckedIn     = "checked_in"
	VisitCheckedOut    = "checked_out"

	maxMoneyPaisa = 100_000_000_000_000
	maxCopies     = 10_000
)

var (
	ErrScope      = errors.New("library: tenant and branch are required")
	ErrStore      = errors.New("library: store is not configured")
	ErrInvalid    = errors.New("library: invalid request")
	ErrNotFound   = errors.New("library: not found")
	ErrConflict   = errors.New("library: state changed on another device")
	ErrOpConflict = errors.New("library: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "library rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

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

func newPassCode() string {
	bytes := make([]byte, 4)
	_, _ = rand.Read(bytes)
	return strings.ToUpper(hex.EncodeToString(bytes))
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validMoney(v int64) bool { return v >= 0 && v <= maxMoneyPaisa }

func validCopies(v int) bool { return v > 0 && v <= maxCopies }

func normalizeText(value string) string { return strings.ToLower(strings.TrimSpace(value)) }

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

type Book struct {
	ID           string `json:"id"`
	Title        string `json:"title"`
	Author       string `json:"author"`
	QRCode       string `json:"qrCode"`
	TotalCopies  int    `json:"totalCopies"`
	AvailableQty int    `json:"availableQty"`
}

type Loan struct {
	ID                string `json:"id"`
	BookID            string `json:"bookId"`
	StudentID         string `json:"studentId"`
	GuardianID        string `json:"guardianId"`
	IssuedAt          string `json:"issuedAt"`
	DueAt             string `json:"dueAt"`
	ReturnedAt        string `json:"returnedAt,omitempty"`
	OverdueRemindedAt string `json:"overdueRemindedAt,omitempty"`
}

type Fine struct {
	ID          string `json:"id"`
	LoanID      string `json:"loanId"`
	BookID      string `json:"bookId"`
	StudentID   string `json:"studentId"`
	AmountPaisa int64  `json:"amountPaisa"`
	Reason      string `json:"reason"`
	CreatedAt   string `json:"createdAt"`
}

type Reminder struct {
	ID         string `json:"id"`
	LoanID     string `json:"loanId"`
	StudentID  string `json:"studentId"`
	GuardianID string `json:"guardianId"`
	Message    string `json:"message"`
	CreatedAt  string `json:"createdAt"`
}

type Policy struct {
	LoanDays        int    `json:"loanDays"`
	GraceDays       int    `json:"graceDays"`
	FinePerDayPaisa int64  `json:"finePerDayPaisa"`
	MaxFinePaisa    int64  `json:"maxFinePaisa"`
	UpdatedAt       string `json:"updatedAt,omitempty"`
}

type Visit struct {
	ID                 string `json:"id"`
	PassCode           string `json:"passCode"`
	VisitorName        string `json:"visitorName"`
	VisitorContact     string `json:"visitorContact"`
	HostName           string `json:"hostName"`
	Purpose            string `json:"purpose"`
	StudentID          string `json:"studentId,omitempty"`
	GuardianID         string `json:"guardianId,omitempty"`
	GuardianAuthorized bool   `json:"guardianAuthorized"`
	IDChecked          bool   `json:"idChecked"`
	Status             string `json:"status"`
	CreatedAt          string `json:"createdAt"`
	CheckedInAt        string `json:"checkedInAt,omitempty"`
	CheckedOutAt       string `json:"checkedOutAt,omitempty"`
}

type HostNotice struct {
	ID        string `json:"id"`
	VisitID   string `json:"visitId"`
	HostName  string `json:"hostName"`
	Message   string `json:"message"`
	CreatedAt string `json:"createdAt"`
}

type BlocklistEntry struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Contact   string `json:"contact"`
	Reason    string `json:"reason"`
	CreatedAt string `json:"createdAt"`
}

type State struct {
	Version     int64                      `json:"-"`
	Books       []Book                     `json:"books"`
	Loans       []Loan                     `json:"loans"`
	Fines       []Fine                     `json:"fines"`
	Reminders   []Reminder                 `json:"reminders"`
	Policy      Policy                     `json:"policy"`
	Visits      []Visit                    `json:"visits"`
	HostNotices []HostNotice               `json:"hostNotices"`
	Blocklist   []BlocklistEntry           `json:"blocklist"`
	Audit       []AuditEvent               `json:"audit"`
	Operations  map[string]OperationRecord `json:"operations"`
}

func ensureState(state *State) {
	if state.Books == nil {
		state.Books = []Book{}
	}
	if state.Loans == nil {
		state.Loans = []Loan{}
	}
	if state.Fines == nil {
		state.Fines = []Fine{}
	}
	if state.Reminders == nil {
		state.Reminders = []Reminder{}
	}
	if state.Visits == nil {
		state.Visits = []Visit{}
	}
	if state.HostNotices == nil {
		state.HostNotices = []HostNotice{}
	}
	if state.Blocklist == nil {
		state.Blocklist = []BlocklistEntry{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
	if state.Policy.LoanDays == 0 {
		state.Policy = defaultPolicy()
	}
}

func defaultPolicy() Policy {
	return Policy{LoanDays: 14, GraceDays: 0, FinePerDayPaisa: 0, MaxFinePaisa: 0}
}

type Overview struct {
	Books       []Book           `json:"books"`
	Loans       []Loan           `json:"loans"`
	Fines       []Fine           `json:"fines"`
	Reminders   []Reminder       `json:"reminders"`
	Policy      Policy           `json:"policy"`
	Visits      []Visit          `json:"visits"`
	HostNotices []HostNotice     `json:"hostNotices"`
	Blocklist   []BlocklistEntry `json:"blocklist"`
	AuditCount  int              `json:"auditCount"`
}

type BookInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Title       string `json:"title"`
	Author      string `json:"author"`
	QRCode      string `json:"qrCode"`
	TotalCopies int    `json:"totalCopies"`
}

type PolicyInput struct {
	BranchID        string `json:"branchId"`
	OperationID     string `json:"operationId"`
	LoanDays        int    `json:"loanDays"`
	GraceDays       int    `json:"graceDays"`
	FinePerDayPaisa int64  `json:"finePerDayPaisa"`
	MaxFinePaisa    int64  `json:"maxFinePaisa"`
}

type IssueInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	BookID      string `json:"bookId,omitempty"`
	QRCode      string `json:"qrCode,omitempty"`
	StudentID   string `json:"studentId"`
	GuardianID  string `json:"guardianId"`
}

type ActionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}

type OverdueResult struct {
	Reminders int `json:"reminders"`
	Fines     int `json:"fines"`
}

type VisitorInput struct {
	BranchID           string `json:"branchId"`
	OperationID        string `json:"operationId"`
	VisitorName        string `json:"visitorName"`
	VisitorContact     string `json:"visitorContact,omitempty"`
	HostName           string `json:"hostName"`
	Purpose            string `json:"purpose"`
	StudentID          string `json:"studentId,omitempty"`
	GuardianID         string `json:"guardianId,omitempty"`
	GuardianAuthorized bool   `json:"guardianAuthorized"`
}

type CheckInInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	PassCode    string `json:"passCode"`
	IDChecked   bool   `json:"idChecked"`
}

type BlocklistInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Name        string `json:"name"`
	Contact     string `json:"contact,omitempty"`
	Reason      string `json:"reason"`
}
