// Package lifecycle implements FAM-18 (U-01, U-02, U-08): the person lifecycle
// state engine with legal transitions, effective dates, a configurable grace
// window and undo window; the graduation wizard with a dry run, clearance
// checks, a seven-day default undo, alumni invitations and identifier
// retirement; leaving and graduation certificates with a branch-unique serial,
// a verification QR token and duplicate approval with a watermark; alumni
// donation receipts posted to the general ledger and kept out of fee totals;
// and per-data-class retention rules with an owner-approved purge that needs a
// scheduled date, an export offer and a proof of purge.
package lifecycle

import (
	"context"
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
	ActionRead         = "lifecycle.read"
	ActionWrite        = "lifecycle.write"
	ActionPurgeApprove = "lifecycle.purge.approve"

	StateActive           = "active"
	StateGraduating       = "graduating"
	StatePassedOut        = "passed_out"
	StateGrace            = "grace"
	StateDeactivated      = "deactivated"
	StateArchived         = "archived"
	StateVerificationOnly = "verification_only"
	StateWithdrawn        = "withdrawn"
	StateTransferred      = "transferred"

	KindStudent = "student"
	KindStaff   = "staff"

	CertStatusValid   = "valid"
	CertStatusRevoked = "revoked"

	ClassCertificates       = "certificates"
	ClassGraduationPreviews = "graduation_previews"
	ClassAlumniRecords      = "alumni_records"

	PurgeScheduled = "scheduled"
	PurgeApproved  = "approved"
	PurgeExecuted  = "executed"

	DefaultGraceDays = 30
	DefaultUndoDays  = 7
	MaxReasonLength  = 500
	MaxReference     = 80
	MaxDonationMinor = 1_000_000_000_000
)

var (
	ErrScope      = errors.New("lifecycle: tenant and branch are required")
	ErrStore      = errors.New("lifecycle: store is not configured")
	ErrInvalid    = errors.New("lifecycle: invalid request")
	ErrNotFound   = errors.New("lifecycle: not found")
	ErrConflict   = errors.New("lifecycle: state changed on another device")
	ErrOpConflict = errors.New("lifecycle: operation id was used for another payload")
	ErrLedger     = errors.New("lifecycle: donation ledger is not configured")

	uuidPattern     = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	currencyPattern = regexp.MustCompile(`^[A-Z]{3}$`)

	legalTransitions = map[string][]string{
		StateActive:           {StateGraduating, StateGrace, StateDeactivated, StateWithdrawn, StateTransferred},
		StateGraduating:       {StatePassedOut, StateGrace, StateActive, StateWithdrawn},
		StatePassedOut:        {StateGrace, StateArchived, StateVerificationOnly},
		StateGrace:            {StateActive, StateArchived, StateWithdrawn},
		StateDeactivated:      {StateActive, StateArchived},
		StateWithdrawn:        {StateActive, StateArchived},
		StateTransferred:      {StateActive, StateArchived},
		StateVerificationOnly: {StateArchived},
		StateArchived:         {},
	}
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "lifecycle rule refused the request"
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

func newToken() string {
	bytes := make([]byte, 24)
	_, _ = rand.Read(bytes)
	return base64.RawURLEncoding.EncodeToString(bytes)
}

func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(strings.TrimSpace(token)))
	return hex.EncodeToString(sum[:])
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validDate(v string) bool {
	if len(v) != 10 {
		return false
	}
	_, err := time.Parse("2006-01-02", v)
	return err == nil
}

func validState(v string) bool {
	_, ok := legalTransitions[v]
	return ok
}

func canTransition(from, to string) bool {
	for _, allowed := range legalTransitions[from] {
		if allowed == to {
			return true
		}
	}
	return false
}

func validDataClass(v string) bool {
	switch v {
	case ClassCertificates, ClassGraduationPreviews, ClassAlumniRecords:
		return true
	}
	return false
}

func validCertificateType(v string) bool {
	switch v {
	case "leaving", "character", "graduation", "bonafide", "fee_clearance", "transfer":
		return true
	}
	return false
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

// Settings holds the configurable grace and undo windows in days.
type Settings struct {
	GraceDays int    `json:"graceDays"`
	UndoDays  int    `json:"undoDays"`
	UpdatedBy string `json:"updatedBy,omitempty"`
	UpdatedAt string `json:"updatedAt,omitempty"`
}

// Transition is one immutable lifecycle history entry. A correction appends a
// new entry; it never edits an earlier one.
type Transition struct {
	ID            string    `json:"id"`
	From          string    `json:"from"`
	To            string    `json:"to"`
	Reason        string    `json:"reason"`
	EffectiveDate string    `json:"effectiveDate"`
	Actor         string    `json:"actor"`
	At            time.Time `json:"at"`
	UndoUntil     string    `json:"undoUntil,omitempty"`
}

// Person is one lifecycle subject. PII is kept minimal: a branch reference and
// cohort only; no guardian or contact data is stored here.
type Person struct {
	ID                   string       `json:"id"`
	Kind                 string       `json:"kind"`
	Reference            string       `json:"reference"`
	Cohort               string       `json:"cohort,omitempty"`
	State                string       `json:"state"`
	EffectiveDate        string       `json:"effectiveDate"`
	GraceUntil           string       `json:"graceUntil,omitempty"`
	AccessBanned         bool         `json:"accessBanned"`
	IdentifierRetired    bool         `json:"identifierRetired"`
	ParentAccessEnded    bool         `json:"parentAccessEnded"`
	DuesOutstandingMinor int64        `json:"duesOutstandingMinor"`
	ClearanceHold        bool         `json:"clearanceHold"`
	Version              int          `json:"version"`
	StateChangedAt       time.Time    `json:"stateChangedAt"`
	CreatedAt            time.Time    `json:"createdAt"`
	CreatedBy            string       `json:"createdBy"`
	UpdatedAt            time.Time    `json:"updatedAt"`
	UpdatedBy            string       `json:"updatedBy"`
	History              []Transition `json:"history"`
}

// DryRunPerson is one clearance row of a graduation dry run.
type DryRunPerson struct {
	PersonID             string `json:"personId"`
	Reference            string `json:"reference"`
	DuesOutstandingMinor int64  `json:"duesOutstandingMinor"`
	ClearanceHold        bool   `json:"clearanceHold"`
	Ready                bool   `json:"ready"`
	Reason               string `json:"reason,omitempty"`
}

// DryRun is a saved graduation preview. A commit must reference the latest
// preview; if the eligible cohort or its clearance state changed, the dry run
// is stale and the commit is refused until a new preview is taken.
type DryRun struct {
	ID            string         `json:"id"`
	Cohort        string         `json:"cohort"`
	EffectiveDate string         `json:"effectiveDate"`
	People        []DryRunPerson `json:"people"`
	Ready         int            `json:"ready"`
	Blocked       int            `json:"blocked"`
	Hash          string         `json:"hash"`
	CreatedAt     time.Time      `json:"createdAt"`
	CreatedBy     string         `json:"createdBy"`
}

// GraduationRun is one committed cohort graduation with its undo window.
type GraduationRun struct {
	ID                 string    `json:"id"`
	Cohort             string    `json:"cohort"`
	EffectiveDate      string    `json:"effectiveDate"`
	DryRunID           string    `json:"dryRunId"`
	Reason             string    `json:"reason"`
	PersonIDs          []string  `json:"personIds"`
	ClearanceOverride  bool      `json:"clearanceOverride"`
	OverrideReason     string    `json:"overrideReason,omitempty"`
	OverrideApprovedBy string    `json:"overrideApprovedBy,omitempty"`
	UndoUntil          string    `json:"undoUntil"`
	Status             string    `json:"status"`
	CreatedAt          time.Time `json:"createdAt"`
	CreatedBy          string    `json:"createdBy"`
	UndoneAt           string    `json:"undoneAt,omitempty"`
	UndoneBy           string    `json:"undoneBy,omitempty"`
	UndoReason         string    `json:"undoReason,omitempty"`
}

// Certificate is a branch-register certificate. The verification token is
// stored only as a hash; revocation keeps the original record for audits.
type Certificate struct {
	ID              string    `json:"id"`
	Serial          string    `json:"serial"`
	PersonID        string    `json:"personId"`
	Type            string    `json:"type"`
	Status          string    `json:"status"`
	Reason          string    `json:"reason"`
	IssuedAt        time.Time `json:"issuedAt"`
	IssuedBy        string    `json:"issuedBy"`
	Duplicate       bool      `json:"duplicate"`
	Watermark       string    `json:"watermark,omitempty"`
	DuplicateBy     string    `json:"duplicateApprovedBy,omitempty"`
	DuplicateReason string    `json:"duplicateReason,omitempty"`
	VerifyTokenHash string    `json:"verifyTokenHash,omitempty"`
	RevokedAt       string    `json:"revokedAt,omitempty"`
	RevokedBy       string    `json:"revokedBy,omitempty"`
	RevokedReason   string    `json:"revokedReason,omitempty"`
}

// CertificateIssued is the one-time reply carrying the verification token and
// its QR payload. The plaintext token is never stored.
type CertificateIssued struct {
	CertificateView
	VerifyToken string `json:"verifyToken,omitempty"`
	QrPayload   string `json:"qrPayload,omitempty"`
	Replayed    bool   `json:"replayed,omitempty"`
}

type CertificateView struct {
	ID            string    `json:"id"`
	Serial        string    `json:"serial"`
	PersonID      string    `json:"personId"`
	Type          string    `json:"type"`
	Status        string    `json:"status"`
	Reason        string    `json:"reason"`
	IssuedAt      time.Time `json:"issuedAt"`
	IssuedBy      string    `json:"issuedBy"`
	Duplicate     bool      `json:"duplicate"`
	Watermark     string    `json:"watermark,omitempty"`
	RevokedAt     string    `json:"revokedAt,omitempty"`
	RevokedBy     string    `json:"revokedBy,omitempty"`
	RevokedReason string    `json:"revokedReason,omitempty"`
}

func certView(c Certificate) CertificateView {
	return CertificateView{
		ID: c.ID, Serial: c.Serial, PersonID: c.PersonID, Type: c.Type,
		Status: c.Status, Reason: c.Reason, IssuedAt: c.IssuedAt, IssuedBy: c.IssuedBy,
		Duplicate: c.Duplicate, Watermark: c.Watermark,
		RevokedAt: c.RevokedAt, RevokedBy: c.RevokedBy, RevokedReason: c.RevokedReason,
	}
}

// VerifyResult is the minimal public verification answer: signature/token
// validity, status, type, issue date and watermark. No person identity is
// returned.
type VerifyResult struct {
	Valid     bool   `json:"valid"`
	Serial    string `json:"serial,omitempty"`
	Type      string `json:"type,omitempty"`
	Status    string `json:"status"`
	IssuedAt  string `json:"issuedAt,omitempty"`
	Duplicate bool   `json:"duplicate,omitempty"`
	Watermark string `json:"watermark,omitempty"`
}

// Alumni is the invitation record created when a student graduates.
type Alumni struct {
	ID        string    `json:"id"`
	PersonID  string    `json:"personId"`
	Reference string    `json:"reference"`
	Cohort    string    `json:"cohort,omitempty"`
	Status    string    `json:"status"`
	CreatedAt time.Time `json:"createdAt"`
	CreatedBy string    `json:"createdBy"`
	RevokedAt string    `json:"revokedAt,omitempty"`
	RevokedBy string    `json:"revokedBy,omitempty"`
}

// Donation is one alumni donation receipt. The money was posted to the general
// ledger; it is never a fee ledger entry, so fee totals exclude it.
type Donation struct {
	ID                string    `json:"id"`
	ReceiptNo         string    `json:"receiptNo"`
	AlumniID          string    `json:"alumniId"`
	PersonID          string    `json:"personId"`
	AmountMinor       int64     `json:"amountMinor"`
	Currency          string    `json:"currency"`
	Reason            string    `json:"reason"`
	JournalID         string    `json:"journalId"`
	FeeTotalsExcluded bool      `json:"feeTotalsExcluded"`
	At                time.Time `json:"at"`
	By                string    `json:"by"`
}

// RetentionRule is the retention clock for one data class.
type RetentionRule struct {
	DataClass     string    `json:"dataClass"`
	RetentionDays int       `json:"retentionDays"`
	UpdatedAt     time.Time `json:"updatedAt"`
	UpdatedBy     string    `json:"updatedBy"`
}

// PurgeRequest schedules, approves and records the proof of one purge.
type PurgeRequest struct {
	ID            string    `json:"id"`
	DataClass     string    `json:"dataClass"`
	Reason        string    `json:"reason"`
	Status        string    `json:"status"`
	RequestedBy   string    `json:"requestedBy"`
	RequestedAt   time.Time `json:"requestedAt"`
	ScheduledFor  string    `json:"scheduledFor"`
	Cutoff        string    `json:"cutoff"`
	ExportOffered bool      `json:"exportOffered"`
	ExportRef     string    `json:"exportRef"`
	ApprovedBy    string    `json:"approvedBy,omitempty"`
	ApprovedAt    string    `json:"approvedAt,omitempty"`
	ApprovalNote  string    `json:"approvalNote,omitempty"`
	ExecutedAt    string    `json:"executedAt,omitempty"`
	PurgedCount   int       `json:"purgedCount"`
	ProofHash     string    `json:"proofHash,omitempty"`
}

type State struct {
	Version               int64                      `json:"-"`
	Settings              Settings                   `json:"settings"`
	NextCertificateSerial int64                      `json:"nextCertificateSerial"`
	NextDonationReceipt   int64                      `json:"nextDonationReceipt"`
	People                []Person                   `json:"people"`
	DryRuns               []DryRun                   `json:"dryRuns"`
	GraduationRuns        []GraduationRun            `json:"graduationRuns"`
	Certificates          []Certificate              `json:"certificates"`
	Alumni                []Alumni                   `json:"alumni"`
	Donations             []Donation                 `json:"donations"`
	Retention             []RetentionRule            `json:"retention"`
	Purges                []PurgeRequest             `json:"purges"`
	Audit                 []AuditEvent               `json:"audit"`
	Operations            map[string]OperationRecord `json:"operations"`
}

func ensureState(state *State) {
	if state.Settings.GraceDays <= 0 {
		state.Settings.GraceDays = DefaultGraceDays
	}
	if state.Settings.UndoDays <= 0 {
		state.Settings.UndoDays = DefaultUndoDays
	}
	if state.NextCertificateSerial <= 0 {
		state.NextCertificateSerial = 1
	}
	if state.NextDonationReceipt <= 0 {
		state.NextDonationReceipt = 1
	}
	if state.People == nil {
		state.People = []Person{}
	}
	for i := range state.People {
		if state.People[i].History == nil {
			state.People[i].History = []Transition{}
		}
	}
	if state.DryRuns == nil {
		state.DryRuns = []DryRun{}
	}
	for i := range state.DryRuns {
		if state.DryRuns[i].People == nil {
			state.DryRuns[i].People = []DryRunPerson{}
		}
	}
	if state.GraduationRuns == nil {
		state.GraduationRuns = []GraduationRun{}
	}
	for i := range state.GraduationRuns {
		if state.GraduationRuns[i].PersonIDs == nil {
			state.GraduationRuns[i].PersonIDs = []string{}
		}
	}
	if state.Certificates == nil {
		state.Certificates = []Certificate{}
	}
	if state.Alumni == nil {
		state.Alumni = []Alumni{}
	}
	if state.Donations == nil {
		state.Donations = []Donation{}
	}
	if state.Retention == nil {
		state.Retention = []RetentionRule{}
	}
	if state.Purges == nil {
		state.Purges = []PurgeRequest{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

// Overview is the staff management view of the branch lifecycle records.
type Overview struct {
	Settings              Settings          `json:"settings"`
	People                []Person          `json:"people"`
	GraduationRuns        []GraduationRun   `json:"graduationRuns"`
	Certificates          []CertificateView `json:"certificates"`
	Alumni                []Alumni          `json:"alumni"`
	Donations             []Donation        `json:"donations"`
	Retention             []RetentionRule   `json:"retention"`
	Purges                []PurgeRequest    `json:"purges"`
	CertificateSerialGaps []string          `json:"certificateSerialGaps"`
	CertificateDuplicates []string          `json:"certificateDuplicateSerials"`
	GeneratedAt           string            `json:"generatedAt"`
	AuditCount            int               `json:"auditCount"`
}

type RegisterPersonInput struct {
	BranchID             string `json:"branchId"`
	OperationID          string `json:"operationId"`
	Kind                 string `json:"kind"`
	Reference            string `json:"reference"`
	Cohort               string `json:"cohort,omitempty"`
	DuesOutstandingMinor int64  `json:"duesOutstandingMinor,omitempty"`
	ClearanceHold        bool   `json:"clearanceHold,omitempty"`
	EffectiveDate        string `json:"effectiveDate,omitempty"`
}

type TransitionInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	ToState       string `json:"toState"`
	EffectiveDate string `json:"effectiveDate,omitempty"`
	Reason        string `json:"reason"`
}

type UndoTransitionInput struct {
	BranchID     string `json:"branchId"`
	OperationID  string `json:"operationId"`
	TransitionID string `json:"transitionId"`
	Reason       string `json:"reason"`
}

type SettingsInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	GraceDays   int    `json:"graceDays"`
	UndoDays    int    `json:"undoDays"`
}

type GraduationPreviewInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId,omitempty"`
	Cohort        string `json:"cohort"`
	EffectiveDate string `json:"effectiveDate,omitempty"`
}

type GraduationCommitInput struct {
	BranchID           string `json:"branchId"`
	OperationID        string `json:"operationId"`
	DryRunID           string `json:"dryRunId"`
	Reason             string `json:"reason"`
	OverrideReason     string `json:"overrideReason,omitempty"`
	OverrideApprovedBy string `json:"overrideApprovedBy,omitempty"`
}

type GraduationUndoInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	RunID       string `json:"runId"`
	Reason      string `json:"reason"`
}

type CertificateInput struct {
	BranchID            string `json:"branchId"`
	OperationID         string `json:"operationId"`
	PersonID            string `json:"personId"`
	Type                string `json:"type"`
	Reason              string `json:"reason"`
	DuplicateApprovedBy string `json:"duplicateApprovedBy,omitempty"`
	DuplicateReason     string `json:"duplicateReason,omitempty"`
}

// CertificateRevokeInput revokes one certificate by branch register serial.
type CertificateRevokeInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Reason      string `json:"reason"`
}

type DonationInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	AlumniID    string `json:"alumniId"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	Reason      string `json:"reason"`
}

type RetentionInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	DataClass     string `json:"dataClass"`
	RetentionDays int    `json:"retentionDays"`
}

type PurgeScheduleInput struct {
	BranchID      string `json:"branchId"`
	OperationID   string `json:"operationId"`
	DataClass     string `json:"dataClass"`
	Reason        string `json:"reason"`
	ExportOffered bool   `json:"exportOffered"`
}

type PurgeApproveInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	PurgeID     string `json:"purgeId"`
	Reason      string `json:"reason,omitempty"`
}

type PurgeExecuteInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	PurgeID     string `json:"purgeId"`
}

// DonationPosting is the journal result returned by the donation ledger.
type DonationPosting struct {
	JournalID string `json:"journalId"`
}

// DonationLedger posts one balanced alumni-donation journal with an
// idempotent key. A retry returns the journal stored first.
type DonationLedger interface {
	PostDonation(ctx context.Context, tenantID, branchID, actorID, operationID string, amountMinor int64, currency, reason string) (DonationPosting, error)
}

func normalizeOptionalDate(value string, today string, field string) (string, error) {
	v := strings.TrimSpace(value)
	if v == "" {
		return today, nil
	}
	if !validDate(v) {
		return "", fmt.Errorf("%w: %s must be YYYY-MM-DD", ErrInvalid, field)
	}
	return v, nil
}

func addDays(t time.Time, days int) time.Time { return t.AddDate(0, 0, days) }

func dateOf(t time.Time) string { return t.Format("2006-01-02") }
