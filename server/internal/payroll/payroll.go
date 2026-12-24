// Package payroll serves the payroll core family (FAM-09): salary register and
// payslips (K-01), payroll engine (K-02), approval and release controls (K-03)
// and statutory and tax helpers (K-04).
//
// Payroll runs are append-only. A run is never edited; it moves through draft,
// approved and released states with the preparer, approver and releaser
// recorded, and a correction is a separate off-cycle entry (K-13). Every money
// value is an integer number of minor units (paisa).
package payroll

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
	periodLayout = "2006-01"

	RunDraft    = "draft"
	RunApproved = "approved"
	RunRejected = "rejected"
	RunReleased = "released"
	RunPreview  = "preview"

	PayslipPending  = "pending"
	PayslipPaid     = "paid"
	PayslipHeld     = "held"
	PayslipDisputed = "disputed"

	// DefaultWorkingDays is used only when an input does not name working days.
	DefaultWorkingDays = 30

	// maxMoneyPaisa caps every single amount so day multiplication and tax
	// band multiplication stay inside int64. It is 1,000,000,000,000.00 PKR.
	maxMoneyPaisa int64 = 100_000_000_000_000
	minSecondFactorLen = 4
)

var (
	ErrScope      = errors.New("payroll: tenant and branch are required")
	ErrStore      = errors.New("payroll: store is not configured")
	ErrInvalid    = errors.New("payroll: invalid request")
	ErrNotFound   = errors.New("payroll: not found")
	ErrConflict   = errors.New("payroll: state changed on another device")
	ErrOpConflict = errors.New("payroll: operation id was used for another payload")

	periodPattern = regexp.MustCompile(`^\d{4}-(0[1-9]|1[0-2])$`)
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "payroll rule refused the request"
	}
	return e.Message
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

func validPeriod(value string) bool { return periodPattern.MatchString(value) }

func roundDiv(numerator, denominator int64) int64 {
	if denominator <= 0 {
		return 0
	}
	if numerator < 0 {
		return -roundDiv(-numerator, denominator)
	}
	return (numerator + denominator/2) / denominator
}

// PayComponent is one named allowance or deduction.
type PayComponent struct {
	Name        string `json:"name"`
	AmountPaisa int64  `json:"amountPaisa"`
}

// SalaryProfile is one effective-dated salary record. History is append-only:
// a new effective month adds a record and the latest record on or before the
// run period applies.
type SalaryProfile struct {
	ID               string         `json:"id"`
	StaffID          string         `json:"staffId"`
	EffectiveFrom    string         `json:"effectiveFrom"`
	BasicPaisa       int64          `json:"basicPaisa"`
	Allowances       []PayComponent `json:"allowances"`
	Deductions       []PayComponent `json:"deductions"`
	AdvancePaisa     int64          `json:"advancePaisa"`
	ArrearsPaisa     int64          `json:"arrearsPaisa"`
	VacationPayPaisa int64          `json:"vacationPayPaisa"`
	PaidDays         int            `json:"paidDays"`
	WorkingDays      int            `json:"workingDays"`
	CreatedBy        string         `json:"createdBy"`
	CreatedAt        time.Time      `json:"createdAt"`
}

// TaxSlab is one progressive tax band. A zero ToPaisa means no upper limit.
type TaxSlab struct {
	FromPaisa int64 `json:"fromPaisa"`
	ToPaisa   int64 `json:"toPaisa"`
	RateBps   int64 `json:"rateBps"`
}

// StatutoryRules is one effective-dated version of statutory and tax rules.
type StatutoryRules struct {
	Version            string    `json:"version"`
	EffectiveFrom      string    `json:"effectiveFrom"`
	EobiEmployeePaisa  int64     `json:"eobiEmployeePaisa"`
	EobiEmployerPaisa  int64     `json:"eobiEmployerPaisa"`
	SessiEmployeePaisa int64     `json:"sessiEmployeePaisa"`
	SessiEmployerPaisa int64     `json:"sessiEmployerPaisa"`
	TaxSlabs           []TaxSlab `json:"taxSlabs"`
	CreatedBy          string    `json:"createdBy"`
	CreatedAt          time.Time `json:"createdAt"`
}

// TaxLine explains one tax band for an advisory or a payslip.
type TaxLine struct {
	FromPaisa    int64  `json:"fromPaisa"`
	ToPaisa      int64  `json:"toPaisa"`
	RateBps      int64  `json:"rateBps"`
	TaxablePaisa int64  `json:"taxablePaisa"`
	TaxPaisa     int64  `json:"taxPaisa"`
	Explanation  string `json:"explanation"`
}

// Payslip is one employee line inside a payroll run.
type Payslip struct {
	StaffID              string         `json:"staffId"`
	Period               string         `json:"period"`
	BasicPaisa           int64          `json:"basicPaisa"`
	PaidDays             int            `json:"paidDays"`
	WorkingDays          int            `json:"workingDays"`
	Allowances           []PayComponent `json:"allowances"`
	Deductions           []PayComponent `json:"deductions"`
	AdvancePaisa         int64          `json:"advancePaisa"`
	ArrearsPaisa         int64          `json:"arrearsPaisa"`
	VacationPayPaisa     int64          `json:"vacationPayPaisa"`
	EobiEmployeePaisa    int64          `json:"eobiEmployeePaisa"`
	SessiEmployeePaisa   int64          `json:"sessiEmployeePaisa"`
	TaxPaisa             int64          `json:"taxPaisa"`
	GrossPaisa           int64          `json:"grossPaisa"`
	TotalDeductionsPaisa int64          `json:"totalDeductionsPaisa"`
	NetPaisa             int64          `json:"netPaisa"`
	EmployerEobiPaisa    int64          `json:"employerEobiPaisa"`
	EmployerSessiPaisa   int64          `json:"employerSessiPaisa"`
	Status               string         `json:"status"`
	Confirmed            bool           `json:"confirmed"`
	ConfirmedBy          string         `json:"confirmedBy,omitempty"`
	ConfirmedAt          *time.Time     `json:"confirmedAt,omitempty"`
	TaxLines             []TaxLine      `json:"taxLines"`
}

// PayrollRun is one immutable payroll run with its approval and release trail.
type PayrollRun struct {
	ID                 string     `json:"id"`
	Period             string     `json:"period"`
	Status             string     `json:"status"`
	Note               string     `json:"note,omitempty"`
	PreparedBy         string     `json:"preparedBy"`
	PreparedAt         time.Time  `json:"preparedAt"`
	ApprovedBy         string     `json:"approvedBy,omitempty"`
	ApprovedAt         *time.Time `json:"approvedAt,omitempty"`
	ReleasedBy         string     `json:"releasedBy,omitempty"`
	ReleasedAt         *time.Time `json:"releasedAt,omitempty"`
	CashPayout         bool       `json:"cashPayout"`
	PayoutAcknowledged bool       `json:"payoutAcknowledged"`
	RuleVersion        string     `json:"ruleVersion"`
	Lines              []Payslip  `json:"lines"`
	GrossTotal         int64      `json:"grossTotal"`
	DeductionsTotal    int64      `json:"deductionsTotal"`
	NetTotal           int64      `json:"netTotal"`
	EmployerCostTotal  int64      `json:"employerCostTotal"`
}

// PayslipAccess logs one watermarked payslip opening.
type PayslipAccess struct {
	ID        string    `json:"id"`
	RunID     string    `json:"runId"`
	StaffID   string    `json:"staffId"`
	Period    string    `json:"period"`
	ViewedBy  string    `json:"viewedBy"`
	ViewedAt  time.Time `json:"viewedAt"`
	Watermark string    `json:"watermark"`
}

// PayslipEvent is one append-only status or confirmation history record.
type PayslipEvent struct {
	ID     string    `json:"id"`
	RunID  string    `json:"runId"`
	StaffID string   `json:"staffId"`
	Action string    `json:"action"`
	Status string    `json:"status,omitempty"`
	Actor  string    `json:"actor"`
	Reason string    `json:"reason,omitempty"`
	At     time.Time `json:"at"`
}

// PayslipLine is one bilingual line in a rendered payslip document.
type PayslipLine struct {
	LabelEn     string `json:"labelEn"`
	LabelUr     string `json:"labelUr"`
	AmountPaisa int64  `json:"amountPaisa"`
	Kind        string `json:"kind"`
}

// PayslipDocument is a watermarked employee payslip in English or Urdu.
type PayslipDocument struct {
	Payslip   Payslip       `json:"payslip"`
	Language  string        `json:"language"`
	Watermark string        `json:"watermark"`
	AccessID  string        `json:"accessId"`
	OpenedAt  time.Time     `json:"openedAt"`
	Lines     []PayslipLine `json:"lines"`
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

// State is the branch-scoped payroll document.
type State struct {
	Version       int64                      `json:"-"`
	Profiles      []SalaryProfile            `json:"profiles"`
	Rules         []StatutoryRules           `json:"rules"`
	Runs          []PayrollRun               `json:"runs"`
	Accesses      []PayslipAccess            `json:"accesses"`
	Events        []PayslipEvent             `json:"events"`
	LockedPeriods []string                   `json:"lockedPeriods"`
	Operations    map[string]OperationRecord `json:"operations"`
	Audit         []AuditEvent               `json:"audit"`
}

func ensureState(state *State) {
	if state == nil {
		return
	}
	if state.Profiles == nil {
		state.Profiles = []SalaryProfile{}
	}
	if state.Rules == nil {
		state.Rules = []StatutoryRules{}
	}
	if state.Runs == nil {
		state.Runs = []PayrollRun{}
	}
	if state.Accesses == nil {
		state.Accesses = []PayslipAccess{}
	}
	if state.Events == nil {
		state.Events = []PayslipEvent{}
	}
	if state.LockedPeriods == nil {
		state.LockedPeriods = []string{}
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

// Overview is the branch payroll read view.
type Overview struct {
	Profiles      []SalaryProfile  `json:"profiles"`
	Rules         []StatutoryRules `json:"rules"`
	Runs          []PayrollRun     `json:"runs"`
	Accesses      []PayslipAccess  `json:"accesses"`
	Events        []PayslipEvent   `json:"events"`
	LockedPeriods []string         `json:"lockedPeriods"`
	AuditCount    int              `json:"auditCount"`
}

// Advisory is the tax and statutory explanation for a taxable amount.
type Advisory struct {
	Period             string    `json:"period"`
	RuleVersion        string    `json:"ruleVersion"`
	EffectiveFrom      string    `json:"effectiveFrom"`
	EobiEmployeePaisa  int64     `json:"eobiEmployeePaisa"`
	SessiEmployeePaisa int64     `json:"sessiEmployeePaisa"`
	TaxablePaisa       int64     `json:"taxablePaisa"`
	TaxPaisa           int64     `json:"taxPaisa"`
	TaxLines           []TaxLine `json:"taxLines"`
	Explanation        string    `json:"explanation"`
}

// Inputs decoded by the HTTP handlers.
type SalaryInput struct {
	BranchID         string         `json:"branchId"`
	OperationID      string         `json:"operationId"`
	StaffID          string         `json:"staffId"`
	EffectiveFrom    string         `json:"effectiveFrom"`
	BasicPaisa       int64          `json:"basicPaisa"`
	Allowances       []PayComponent `json:"allowances,omitempty"`
	Deductions       []PayComponent `json:"deductions,omitempty"`
	AdvancePaisa     int64          `json:"advancePaisa,omitempty"`
	ArrearsPaisa     int64          `json:"arrearsPaisa,omitempty"`
	VacationPayPaisa int64          `json:"vacationPayPaisa,omitempty"`
	PaidDays         int            `json:"paidDays"`
	WorkingDays      int            `json:"workingDays"`
}

type RulesInput struct {
	BranchID           string    `json:"branchId"`
	OperationID        string    `json:"operationId"`
	Version            string    `json:"version"`
	EffectiveFrom      string    `json:"effectiveFrom"`
	EobiEmployeePaisa  int64     `json:"eobiEmployeePaisa"`
	EobiEmployerPaisa  int64     `json:"eobiEmployerPaisa"`
	SessiEmployeePaisa int64     `json:"sessiEmployeePaisa"`
	SessiEmployerPaisa int64     `json:"sessiEmployerPaisa"`
	TaxSlabs           []TaxSlab `json:"taxSlabs"`
}

type RunInput struct {
	BranchID    string       `json:"branchId"`
	OperationID string       `json:"operationId"`
	Period      string       `json:"period"`
	DryRun      bool         `json:"dryRun,omitempty"`
	Note        string       `json:"note,omitempty"`
	WhatIf      *WhatIfInput `json:"whatIf,omitempty"`
}

type WhatIfInput struct {
	Increments []IncrementInput `json:"increments,omitempty"`
	Hires      []HireInput      `json:"hires,omitempty"`
	TaxSlabs   []TaxSlab        `json:"taxSlabs,omitempty"`
}

type IncrementInput struct {
	StaffID         string `json:"staffId"`
	DeltaBasicPaisa int64  `json:"deltaBasicPaisa"`
}

type HireInput struct {
	StaffID     string         `json:"staffId"`
	BasicPaisa  int64          `json:"basicPaisa"`
	PaidDays    int            `json:"paidDays"`
	WorkingDays int            `json:"workingDays"`
	Allowances  []PayComponent `json:"allowances,omitempty"`
	Deductions  []PayComponent `json:"deductions,omitempty"`
}

type ApprovalInput struct {
	BranchID     string `json:"branchId"`
	OperationID  string `json:"operationId"`
	Decision     string `json:"decision"`
	SecondFactor string `json:"secondFactor"`
	Reason       string `json:"reason,omitempty"`
}

type ReleaseInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	CashPayout  bool   `json:"cashPayout,omitempty"`
	PayoutAck   string `json:"payoutAck,omitempty"`
	Reason      string `json:"reason,omitempty"`
}

type PayslipStatusInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Status      string `json:"status"`
	Reason      string `json:"reason,omitempty"`
}

type PayslipConfirmInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Confirmed   bool   `json:"confirmed"`
}

type PayslipOpenInput struct {
	BranchID string `json:"branchId"`
	Language string `json:"language,omitempty"`
}

func validMoney(label string, value int64) error {
	if value < 0 || value > maxMoneyPaisa {
		return fmt.Errorf("%w: %s must be between 0 and %d paisa", ErrInvalid, label, maxMoneyPaisa)
	}
	return nil
}

func validComponents(label string, items []PayComponent) error {
	if len(items) > 50 {
		return fmt.Errorf("%w: %s can list at most 50 items", ErrInvalid, label)
	}
	for _, item := range items {
		if strings.TrimSpace(item.Name) == "" || len(item.Name) > 60 {
			return fmt.Errorf("%w: %s need a name of at most 60 characters", ErrInvalid, label)
		}
		if err := validMoney(label+" amount", item.AmountPaisa); err != nil {
			return err
		}
	}
	return nil
}

func validSlabs(slabs []TaxSlab) error {
	if len(slabs) > 20 {
		return fmt.Errorf("%w: tax rules can list at most 20 slabs", ErrInvalid)
	}
	for _, slab := range slabs {
		if err := validMoney("tax slab bound", slab.FromPaisa); err != nil {
			return err
		}
		if slab.ToPaisa != 0 {
			if err := validMoney("tax slab bound", slab.ToPaisa); err != nil {
				return err
			}
		}
		if slab.RateBps < 0 || slab.RateBps > 10000 {
			return fmt.Errorf("%w: tax slab rate must be from 0 to 10000 bps", ErrInvalid)
		}
		if slab.ToPaisa != 0 && slab.ToPaisa <= slab.FromPaisa {
			return fmt.Errorf("%w: tax slab upper bound must be above the lower bound", ErrInvalid)
		}
	}
	return nil
}
