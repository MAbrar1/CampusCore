// Cash-day closing and handover (MON-06, C-08, C-32).
//
// A close has two commands and two people. The cashier raises the slip from the
// opening float, the cash the shift took and its expenses. A second person counts
// the cash and accepts or disputes the slip. The rules here are pure: the database
// repeats the arithmetic and the two-person rule as constraints, so a caller
// cannot store a slip or a receipt that does not add up.
//
// Expected cash comes from the server ledger: the cash payments linked to this
// cash day. The caller never supplies that figure; a supplied one must match it.
package fees

import (
	"errors"
	"fmt"
	"strings"
	"time"

	"campuscore/server/internal/money"
)

var (
	ErrClose          = errors.New("fees: invalid cash close")
	ErrCloseAmount    = errors.New("fees: a close amount cannot be negative")
	ErrCloseTotal     = errors.New("fees: the slip total does not add up")
	ErrCloseVariance  = errors.New("fees: a cash variance needs a reason")
	ErrCloseOutcome   = errors.New("fees: the outcome does not match the counted amount")
	ErrClosePerson    = errors.New("fees: the receiver cannot be the cashier who closes")
	ErrCloseDate      = errors.New("fees: the business date is not today or earlier")
	ErrNoCashDay      = errors.New("fees: no cash day is open for that counter and date")
	ErrDayOwned       = errors.New("fees: another cashier owns the day for that counter and date")
	ErrNotCollector   = errors.New("fees: only the cashier who owns the day can close it")
	ErrReceiptInvalid = errors.New("fees: the receipt does not satisfy the cash rules")
	ErrDayNotOpen     = errors.New("fees: the cash day is not open")
	ErrUnlinkedCash   = errors.New("fees: some cash for that day is not linked to a cash day")
	ErrCashMismatch   = errors.New("fees: the cash total does not match the ledger")
	ErrCloseConflict  = errors.New("fees: the close key belongs to another slip")
	ErrAlreadyClosed  = errors.New("fees: this cash day already has a slip")
	ErrHandoverAbsent = errors.New("fees: the handover does not exist in this branch")
	ErrAlreadyHanded  = errors.New("fees: this slip is already received")
	ErrCloseStore     = errors.New("fees: cash store is not configured")
	ErrReopenReason   = errors.New("fees: a reopen needs a reason")
	ErrNotReopenable  = errors.New("fees: this cash day cannot be reopened")

	// Expenses and the verified second principal.
	ErrExpenseCategory   = errors.New("fees: the expense category is not active in this branch")
	ErrExpensePhoto      = errors.New("fees: this expense category needs a photo")
	ErrExpenseAmount     = errors.New("fees: an expense needs a positive amount")
	ErrExpensePending    = errors.New("fees: an expense still waits for approval")
	ErrExpenseDecided    = errors.New("fees: this expense already has another decision")
	ErrExpenseSelfDecide = errors.New("fees: the person who entered the expense cannot decide it")
	ErrExpenseAbsent     = errors.New("fees: the expense does not exist in this branch")
	ErrExpenseReason     = errors.New("fees: a rejected expense needs a reason")
	ErrReceiptCode       = errors.New("fees: the printed code does not match this slip")
	ErrDualControl       = errors.New("fees: a reopen needs a second, active approver")
	ErrPhotoAbsent       = errors.New("fees: the expense photo does not exist in this branch")
	ErrPhotoType         = errors.New("fees: an expense photo must be a JPEG, PNG or WebP image")
	ErrPhotoSize         = errors.New("fees: an expense photo must be 5 MB or smaller")
)

// Handover outcomes the tenant schema accepts.
const (
	OutcomeAccepted             = "accepted"
	OutcomeAcceptedWithVariance = "accepted_with_variance"
	OutcomeDisputed             = "disputed"
)

// OpenDayInput is one cashier opening a counter for a business date.
type OpenDayInput struct {
	BranchID    string
	CounterCode string
	// CollectorID is the cashier who will own the cash for the day.
	CollectorID string

	BusinessDate time.Time
	// Today is the device's date, injected so the rule is testable.
	Today    time.Time
	Currency string

	OpeningFloatMinor int64
}

// OpenDayPlan is the cash day row to write.
type OpenDayPlan struct {
	BranchID          string
	CounterCode       string
	CollectorID       string
	BusinessDate      string
	Currency          string
	OpeningFloatMinor int64
}

// PlanOpenDay checks a request to open a counter for a business date.
func PlanOpenDay(in OpenDayInput) (OpenDayPlan, error) {
	branch := strings.TrimSpace(in.BranchID)
	counter := strings.TrimSpace(in.CounterCode)
	collector := strings.TrimSpace(in.CollectorID)
	if branch == "" || counter == "" || collector == "" {
		return OpenDayPlan{}, fmt.Errorf("%w: branch, counter and cashier are required", ErrClose)
	}
	currency := strings.ToUpper(strings.TrimSpace(in.Currency))
	if !money.ValidCurrency(currency) {
		return OpenDayPlan{}, fmt.Errorf("%w: currency %q", ErrClose, in.Currency)
	}
	if in.BusinessDate.IsZero() {
		return OpenDayPlan{}, fmt.Errorf("%w: the business date is required", ErrCloseDate)
	}
	if in.Today.IsZero() {
		return OpenDayPlan{}, fmt.Errorf("%w: today is required", ErrCloseDate)
	}
	day := dateOnly(in.BusinessDate)
	// The clock is UTC and the device date is local. One day of slack keeps an
	// early-morning open in a timezone ahead of UTC from looking like the future.
	if day.After(dateOnly(in.Today).AddDate(0, 0, 1)) {
		return OpenDayPlan{}, ErrCloseDate
	}
	if in.OpeningFloatMinor < 0 {
		return OpenDayPlan{}, ErrCloseAmount
	}
	return OpenDayPlan{
		BranchID:          branch,
		CounterCode:       counter,
		CollectorID:       collector,
		BusinessDate:      day.Format(time.DateOnly),
		Currency:          currency,
		OpeningFloatMinor: in.OpeningFloatMinor,
	}, nil
}

// SlipInput is one close as the cashier raises it.
type SlipInput struct {
	BranchID    string
	CounterCode string
	// CollectorID is the cashier who owns the cash day.
	CollectorID string

	BusinessDate time.Time
	// Today is the device's date, injected so the rule is testable.
	Today    time.Time
	Currency string

	OpeningFloatMinor int64
	// CashReceivedMinor is the cash the ledger links to this day. The service
	// reads it from the store; it is not a client figure.
	CashReceivedMinor int64
	ExpensesMinor     int64
}

// SlipPlan is the handover row to write. Its arithmetic is already checked.
type SlipPlan struct {
	BranchID          string
	CounterCode       string
	CollectorID       string
	BusinessDate      string
	Currency          string
	OpeningFloatMinor int64
	CashReceivedMinor int64
	ExpensesMinor     int64
	// TotalMinor is what the cashier hands over: opening + cash in - expenses.
	TotalMinor int64
}

// PlanSlip checks the cashier's side of a close.
func PlanSlip(in SlipInput) (SlipPlan, error) {
	branch := strings.TrimSpace(in.BranchID)
	counter := strings.TrimSpace(in.CounterCode)
	collector := strings.TrimSpace(in.CollectorID)
	if branch == "" || counter == "" || collector == "" {
		return SlipPlan{}, fmt.Errorf("%w: branch, counter and cashier are required", ErrClose)
	}
	currency := strings.ToUpper(strings.TrimSpace(in.Currency))
	if !money.ValidCurrency(currency) {
		return SlipPlan{}, fmt.Errorf("%w: currency %q", ErrClose, in.Currency)
	}
	if in.BusinessDate.IsZero() {
		return SlipPlan{}, fmt.Errorf("%w: the business date is required", ErrCloseDate)
	}
	if in.Today.IsZero() {
		// Without today's date a future close looks valid.
		return SlipPlan{}, fmt.Errorf("%w: today is required", ErrCloseDate)
	}
	day := dateOnly(in.BusinessDate)
	// See PlanOpenDay: UTC and the device date can differ by one calendar day.
	if day.After(dateOnly(in.Today).AddDate(0, 0, 1)) {
		return SlipPlan{}, ErrCloseDate
	}
	if in.OpeningFloatMinor < 0 || in.CashReceivedMinor < 0 || in.ExpensesMinor < 0 {
		return SlipPlan{}, ErrCloseAmount
	}
	total := in.OpeningFloatMinor + in.CashReceivedMinor - in.ExpensesMinor
	if total < 0 {
		return SlipPlan{}, fmt.Errorf("%w: the total is below zero", ErrCloseTotal)
	}

	return SlipPlan{
		BranchID:          branch,
		CounterCode:       counter,
		CollectorID:       collector,
		BusinessDate:      day.Format(time.DateOnly),
		Currency:          currency,
		OpeningFloatMinor: in.OpeningFloatMinor,
		CashReceivedMinor: in.CashReceivedMinor,
		ExpensesMinor:     in.ExpensesMinor,
		TotalMinor:        total,
	}, nil
}

// ReceiptInput is the second person's count of a stored slip.
type ReceiptInput struct {
	// ClosedBy is the cashier who raised the slip.
	ClosedBy   string
	ReceivedBy string
	Currency   string

	ExpectedMinor int64
	CountedMinor  int64
	// VarianceReason explains any difference between counted and expected.
	VarianceReason string
	// Outcome lets the receiver mark a variance as disputed instead of accepted.
	// Empty means accepted, or accepted with a variance when the amounts differ.
	Outcome string
}

// ReceiptPlan is the handover receipt to write.
type ReceiptPlan struct {
	ClosedBy      string
	ReceivedBy    string
	Currency      string
	ExpectedMinor int64
	CountedMinor  int64
	VarianceMinor int64
	Outcome       string
	Reason        string
}

// PlanReceipt checks the receiver's side. A difference is a variance: it needs a
// reason, and the outcome must say so.
func PlanReceipt(in ReceiptInput) (ReceiptPlan, error) {
	closer := strings.TrimSpace(in.ClosedBy)
	receiver := strings.TrimSpace(in.ReceivedBy)
	if closer == "" || receiver == "" {
		return ReceiptPlan{}, fmt.Errorf("%w: closer and receiver are required", ErrClose)
	}
	if closer == receiver {
		return ReceiptPlan{}, ErrClosePerson
	}
	currency := strings.ToUpper(strings.TrimSpace(in.Currency))
	if !money.ValidCurrency(currency) {
		return ReceiptPlan{}, fmt.Errorf("%w: currency %q", ErrClose, in.Currency)
	}
	if in.ExpectedMinor < 0 || in.CountedMinor < 0 {
		return ReceiptPlan{}, ErrCloseAmount
	}
	variance := in.CountedMinor - in.ExpectedMinor
	reason := strings.TrimSpace(in.VarianceReason)

	outcome := strings.ToLower(strings.TrimSpace(in.Outcome))
	switch outcome {
	case "":
		if variance == 0 {
			outcome = OutcomeAccepted
		} else {
			outcome = OutcomeAcceptedWithVariance
		}
	case OutcomeAccepted:
		if variance != 0 {
			return ReceiptPlan{}, ErrCloseOutcome
		}
	case OutcomeAcceptedWithVariance, OutcomeDisputed:
		if variance == 0 {
			return ReceiptPlan{}, ErrCloseOutcome
		}
	default:
		return ReceiptPlan{}, fmt.Errorf("%w: outcome %q", ErrClose, in.Outcome)
	}
	if variance != 0 && reason == "" {
		return ReceiptPlan{}, ErrCloseVariance
	}

	return ReceiptPlan{
		ClosedBy:      closer,
		ReceivedBy:    receiver,
		Currency:      currency,
		ExpectedMinor: in.ExpectedMinor,
		CountedMinor:  in.CountedMinor,
		VarianceMinor: variance,
		Outcome:       outcome,
		Reason:        reason,
	}, nil
}
