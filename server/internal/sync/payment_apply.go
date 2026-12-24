package syncapi

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"campuscore/server/internal/fees"
)

// PaymentLedger applies an accepted fee payment to school.fee_ledger_entries.
//
// It runs inside the same transaction as the inbox row, so a payment is either
// stored once and posted once, or not at all. An operation that is not a payment
// (a voucher charge, a reversal) is left to its own handler.
type PaymentLedger struct {
	// Now is injectable for tests. Nil means the wall clock.
	Now func() time.Time
}

type paymentPayload struct {
	StudentID        string `json:"studentId"`
	AmountMinor      int64  `json:"amountMinor"`
	Currency         string `json:"currency"`
	Method           string `json:"method"`
	CollectedAt      string `json:"collectedAt"`
	ReceiptReference string `json:"reference"`
}

// Apply posts one payment row. A row already present under the same key is left
// alone, so a replay cannot double the money.
func (p PaymentLedger) Apply(ctx context.Context, tx *sql.Tx, tenantID string, r Record) error {
	if r.EntityType != "finance_ledger" || (r.OperationType != "append" && r.OperationType != "create") {
		return nil
	}
	if len(r.PayloadJSON) == 0 {
		return nil
	}
	var payload paymentPayload
	if err := json.Unmarshal(r.PayloadJSON, &payload); err != nil {
		return nil // not a payload this applier understands
	}
	// A reversal has a receipt reference and no method, and is posted by the
	// reversal route. Only a collection has both a method and a positive amount.
	if strings.TrimSpace(payload.Method) == "" || payload.AmountMinor <= 0 {
		return nil
	}
	collected, err := time.Parse(time.RFC3339, strings.TrimSpace(payload.CollectedAt))
	if err != nil {
		return fmt.Errorf("%w: collectedAt %q", fees.ErrPayment, payload.CollectedAt)
	}
	now := time.Now
	if p.Now != nil {
		now = p.Now
	}
	entry, err := fees.PlanPayment(fees.PaymentInput{
		TenantID:    tenantID,
		BranchID:    r.BranchID,
		StudentID:   payload.StudentID,
		OperationID: r.OperationID,
		ActorID:     r.ActorID,
		Currency:    payload.Currency,
		Method:      payload.Method,
		AmountMinor: payload.AmountMinor,
		PostedAt:    collected,
	}, now())
	if err != nil {
		return err
	}

	// The inbox transaction carries tenant scope only. The ledger's branch policy
	// needs the branch of this row, so set it before the insert.
	if _, err := tx.ExecContext(ctx,
		`SELECT set_config('app.branch_ids', $1, true), set_config('app.tenant_admin', 'false', true)`,
		entry.BranchID); err != nil {
		return err
	}

	// The cash day that is open for the payment's business date becomes the
	// shift link. A payment taken before the day opens stays unlinked, and the
	// close reports it instead of guessing. The business date follows the
	// branch's timezone, the same rule as the closed-day guard: 00:30 in Karachi
	// is 19:30 UTC the day before and belongs to the Karachi day.
	_, err = tx.ExecContext(ctx, `
		INSERT INTO school.fee_ledger_entries
		  (tenant_id, branch_id, student_id, entry_type, amount_minor, currency,
		   reference, idempotency_key, actor_user_id, payment_method, posted_at, cash_day_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, 'payment', $4, $5, $6, $7, $8::uuid, $9, $10,
		  (SELECT d.id FROM school.cash_days d
		    WHERE d.tenant_id = $1::uuid AND d.branch_id = $2::uuid AND d.state = 'open'
		      AND d.business_date = ($10::timestamptz AT TIME ZONE coalesce(
		        (SELECT b.timezone_id FROM school.branches b
		          WHERE b.tenant_id = $1::uuid AND b.id = $2::uuid), 'UTC'))::date
		    ORDER BY d.opened_at DESC LIMIT 1))
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING`,
		entry.TenantID, entry.BranchID, entry.StudentID, entry.AmountMinor,
		entry.Currency, entry.Key, entry.Key, entry.ActorID, entry.Method, entry.PostedAt)
	if err != nil {
		return mapPaymentSQLError(err)
	}
	return nil
}

// sqlStater reports the SQLSTATE the driver received, so a closed day is
// recognised by code and not by message text or locale.
type sqlStater interface {
	SQLState() string
}

func mapPaymentSQLError(err error) error {
	var state sqlStater
	if errors.As(err, &state) && state.SQLState() == "CC001" {
		return fmt.Errorf("%w: %v", fees.ErrClosedDay, err)
	}
	return err
}
