// Payment ledger foundation for MON-06.
//
// A collected payment reaches the server as a sync operation. Before this file
// the server recorded the operation but never wrote the money, so expected cash
// for a shift could not be computed from the ledger. PlanPayment turns one
// accepted operation into one append-only payment row, with its method, so the
// close can sum cash only.
package fees

import (
	"errors"
	"fmt"
	"strings"
	"time"

	"campuscore/server/internal/money"
)

// Stored payment methods. They match the device enum and are stable in the
// database; a new device name is mapped in paymentMethods, never stored raw.
const (
	MethodCash         = "cash"
	MethodBankTransfer = "bank_transfer"
	MethodJazzCash     = "jazz_cash"
	MethodEasyPaisa    = "easy_paisa"
	MethodCard         = "card"
)

var (
	// ErrPayment means the operation is not a usable payment.
	ErrPayment = errors.New("fees: invalid payment")
	// ErrPaymentMethod means the method is unknown, so expected cash cannot be
	// trusted.
	ErrPaymentMethod = errors.New("fees: unknown payment method")
	// ErrClosedDay means migration 007 refused a back-dated row.
	ErrClosedDay = errors.New("fees: the cash day is closed")
)

// paymentMethods maps the device spelling to the stored value. Lower case, no
// spaces or dashes, so "bankTransfer", "bank_transfer" and "Bank Transfer" all
// mean the same row.
var paymentMethods = map[string]string{
	"cash":         MethodCash,
	"banktransfer": MethodBankTransfer,
	"jazzcash":     MethodJazzCash,
	"easypaisa":    MethodEasyPaisa,
	"card":         MethodCard,
}

// CanonicalPaymentMethod returns the stored value for a device method name.
func CanonicalPaymentMethod(raw string) (string, error) {
	key := strings.ToLower(strings.TrimSpace(raw))
	key = strings.NewReplacer(" ", "", "-", "", "_", "").Replace(key)
	if method, ok := paymentMethods[key]; ok {
		return method, nil
	}
	return "", fmt.Errorf("%w: %q", ErrPaymentMethod, raw)
}

// PaymentInput is one accepted payment operation as the server received it.
type PaymentInput struct {
	TenantID    string
	BranchID    string
	StudentID   string
	OperationID string
	ActorID     string
	Currency    string
	Method      string
	AmountMinor int64
	// PostedAt is when the cashier took the money, not when the sync arrived.
	// The closed-day guard reads this date.
	PostedAt time.Time
}

// PaymentEntry is the ledger row to write. It is already checked.
type PaymentEntry struct {
	TenantID    string
	BranchID    string
	StudentID   string
	ActorID     string
	Currency    string
	Method      string
	AmountMinor int64
	PostedAt    time.Time
	Key         string
}

// PaymentKey is the ledger idempotency key of one synced payment. The operation
// id is unique, so a replay cannot write a second row even if the inbox is lost.
func PaymentKey(operationID string) string {
	return "sync-payment/" + strings.TrimSpace(operationID)
}

// PlanPayment checks one payment operation and returns the row to append.
//
// The future check keeps a device with a fast clock from posting money into a day
// that the school has not reached yet; a day already closed is refused by the
// database guard, not here.
func PlanPayment(in PaymentInput, now time.Time) (PaymentEntry, error) {
	tenant := strings.TrimSpace(in.TenantID)
	branch := strings.TrimSpace(in.BranchID)
	student := strings.TrimSpace(in.StudentID)
	operation := strings.TrimSpace(in.OperationID)
	actor := strings.TrimSpace(in.ActorID)
	if tenant == "" || branch == "" || student == "" || operation == "" || actor == "" {
		return PaymentEntry{}, fmt.Errorf("%w: tenant, branch, student, operation and actor are required", ErrPayment)
	}
	if in.AmountMinor <= 0 {
		return PaymentEntry{}, fmt.Errorf("%w: the amount must be positive", ErrPayment)
	}
	currency := strings.ToUpper(strings.TrimSpace(in.Currency))
	if !money.ValidCurrency(currency) {
		return PaymentEntry{}, fmt.Errorf("%w: currency %q", ErrPayment, in.Currency)
	}
	method, err := CanonicalPaymentMethod(in.Method)
	if err != nil {
		return PaymentEntry{}, err
	}
	posted := in.PostedAt.UTC()
	if posted.IsZero() {
		return PaymentEntry{}, fmt.Errorf("%w: the collection time is required", ErrPayment)
	}
	if !now.IsZero() && posted.After(now.UTC().Add(24*time.Hour)) {
		return PaymentEntry{}, fmt.Errorf("%w: the collection time is in the future", ErrPayment)
	}

	return PaymentEntry{
		TenantID:    tenant,
		BranchID:    branch,
		StudentID:   student,
		ActorID:     actor,
		Currency:    currency,
		Method:      method,
		AmountMinor: in.AmountMinor,
		PostedAt:    posted,
		Key:         PaymentKey(operation),
	}, nil
}
