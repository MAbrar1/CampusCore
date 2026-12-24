// Cash close and handover store (MON-06).
//
// The slip is one row per cash day and the receipt is one row per slip; the
// tenant schema already enforces both, the arithmetic and the two-person rule.
// This file reads the cash day, sums the cash the ledger links to it, and writes
// the two rows idempotently. It never changes a ledger row.
package fees

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"time"
)

// CashDay is the shift a close belongs to.
type CashDay struct {
	ID                string
	CounterCode       string
	CollectorID       string
	BusinessDate      time.Time
	Currency          string
	OpeningFloatMinor int64
	State             string
	OpenedAt          time.Time
}

// CashTotal is the cash the ledger links to one cash day, and the cash for the
// same business date that no day owns. The second figure must be zero before a
// close, or the slip would ignore money.
type CashTotal struct {
	LinkedMinor   int64
	UnlinkedCount int
	UnlinkedMinor int64
}

// StoredHandover is a close slip as the database holds it.
type StoredHandover struct {
	ID                string
	SlipNo            string
	CashDayID         string
	BranchID          string
	BusinessDate      time.Time
	CounterCode       string
	Currency          string
	OpeningFloatMinor int64
	CashReceivedMinor int64
	ExpensesMinor     int64
	TotalMinor        int64
	ClosedBy          string
	ClosedAt          time.Time
	// VerificationCode is the printed code. It is returned only when the slip is
	// created, because the database stores only its hash.
	VerificationCode string
	Created          bool
}

// StoredReceipt is one receiver's count of a slip. ApproverID names the real
// tenant user who proved the second principal, not only the token subject.
type StoredReceipt struct {
	ID            string
	HandoverID    string
	ReceivedBy    string
	ApproverID    string
	Currency      string
	CountedMinor  int64
	ExpectedMinor int64
	VarianceMinor int64
	Outcome       string
	Reason        string
	ReceivedAt    time.Time
	Created       bool
}

// ExpenseCategory is one active drawer expense category of a branch. A nil cap
// means no per-entry limit.
type ExpenseCategory struct {
	ID               string
	Name             string
	NameUR           string
	PerEntryCapMinor *int64
	RequiresPhoto    bool
}

// ExpenseInput is one expense the cashier records against the open day.
type ExpenseInput struct {
	CategoryID  string
	AmountMinor int64
	Note        string
	PhotoFileID string
}

// StoredExpense is one drawer expense and the decision on it, when one exists.
type StoredExpense struct {
	ID             string
	CashDayID      string
	CounterCode    string
	BusinessDate   string
	CategoryID     string
	CategoryLabel  string
	AmountMinor    int64
	Currency       string
	Note           string
	NeedsApproval  bool
	PhotoFileID    string
	EnteredBy      string
	EnteredAt      time.Time
	Decision       string
	DecisionReason string
	DecidedBy      string
}

// CashApprover is one active user of the branch who may be named as the second
// person on a reopen. The picker shows the name; the id goes into the audit row.
type CashApprover struct {
	ID          string
	DisplayName string
}

// CashDayHistory is one closed or disputed day for the auditor's read. The two
// agent fields are empty when no receipt exists yet.
type CashDayHistory struct {
	CashDayID     string
	CounterCode   string
	BusinessDate  string
	Currency      string
	State         string
	SlipNo        string
	ClosedBy      string
	ClosedAt      time.Time
	TotalMinor    int64
	CountedMinor  int64
	VarianceMinor int64
	Outcome       string
	Reason        string
	ApproverID    string
	// ApproverName is the display name of the receipt's approver. An auditor
	// reads a name, not a user id.
	ApproverName string
}

// ExpenseTotals is what a close may subtract: approved expenses, and the count
// of expenses that still wait for a decision.
type ExpenseTotals struct {
	ApprovedMinor int64
	PendingCount  int
}

// CloseStore is the part of the database a cash close needs.
type CloseStore interface {
	// OpenCashDay opens a counter for a date. A retry by the same cashier returns
	// the stored day; another cashier's day is refused.
	OpenCashDay(ctx context.Context, tenantID, branchID, actorID string, plan OpenDayPlan) (CashDay, bool, error)
	FindCashDay(ctx context.Context, tenantID, branchID, counterCode string, businessDate time.Time) (CashDay, error)
	// FindCashDayByID reads one day for the cashier's own close screen.
	FindCashDayByID(ctx context.Context, tenantID, branchID, cashDayID string) (CashDay, error)
	CashTotal(ctx context.Context, tenantID, branchID, cashDayID string, businessDate time.Time) (CashTotal, error)
	// BranchTimezone reads the branch's IANA timezone. Business dates follow it,
	// not UTC, so an evening payment lands on the right shift day.
	BranchTimezone(ctx context.Context, tenantID, branchID string) (string, error)
	// FindHandover reads one slip in the branch.
	FindHandover(ctx context.Context, tenantID, branchID, handoverID string) (StoredHandover, error)
	// HandoverCodeMatches compares a printed verification code with the stored
	// hash. It never returns the code.
	HandoverCodeMatches(ctx context.Context, tenantID, branchID, slipNo, code string) (bool, error)
	// ReopenCashDay returns a closed or disputed day to open and appends a
	// tenant audit event with the reason. The key makes a retry idempotent.
	ReopenCashDay(ctx context.Context, tenantID, branchID, actorID, cashDayID, reason, idempotencyKey, approvedBy string) (CashDay, error)
	// ListPendingHandovers lists the slips of the branch that no receiver has
	// counted yet. It needs the receiver's permissions because the receipt table's
	// policy decides which receipts are visible.
	ListPendingHandovers(ctx context.Context, tenantID, branchID string, permissions []string) ([]StoredHandover, error)
	// FindHandoverByKey returns the slip a retried close already stored.
	FindHandoverByKey(ctx context.Context, tenantID, branchID, idempotencyKey string) (StoredHandover, error)
	InsertHandover(ctx context.Context, tenantID, branchID, actorID, idempotencyKey string, plan SlipPlan, cashDayID string) (StoredHandover, error)
	// InsertHandoverReceipt writes the count. Permissions are the verified token's
	// permissions: the receipt table needs cash.receive, and the database repeats
	// that check rather than trusting the route. The actor is recorded as the
	// approver, and the database proves it is an active user and not the closer.
	InsertHandoverReceipt(ctx context.Context, tenantID, branchID, actorID, idempotencyKey, handoverID string, permissions []string, plan ReceiptPlan) (StoredReceipt, error)

	// ExpenseCategories lists the active drawer expense categories of a branch.
	ExpenseCategories(ctx context.Context, tenantID, branchID string) ([]ExpenseCategory, error)
	// InsertExpense records one expense on an open day. The category cap and the
	// photo rule are enforced by the database trigger.
	InsertExpense(ctx context.Context, tenantID, branchID, actorID, cashDayID, idempotencyKey string, in ExpenseInput) (StoredExpense, error)
	// DecideExpense records a second person's approval or rejection.
	DecideExpense(ctx context.Context, tenantID, branchID, actorID, expenseID, decision, reason string) (StoredExpense, error)
	// ListExpenses reads the expenses of one cash day.
	ListExpenses(ctx context.Context, tenantID, branchID, cashDayID string) ([]StoredExpense, error)
	// CloseableExpenses sums the expenses a close may subtract and counts the
	// expenses that still wait for a decision.
	CloseableExpenses(ctx context.Context, tenantID, branchID, cashDayID string) (ExpenseTotals, error)
	// ListPendingExpenses lists the above-cap expenses of the whole branch that
	// still wait for a second person's decision.
	ListPendingExpenses(ctx context.Context, tenantID, branchID string) ([]StoredExpense, error)
	// InsertExpensePhoto stores the evidence photo and returns its file id. The
	// idempotency key is shared with the expense, so a retry returns the stored
	// id instead of a second row.
	InsertExpensePhoto(ctx context.Context, tenantID, branchID, actorID, contentType string, bytes []byte, idempotencyKey string) (string, error)
	// ExpensePhoto reads one stored photo of the branch. It never returns bytes
	// from another branch or tenant.
	ExpensePhoto(ctx context.Context, tenantID, branchID, photoID string) (string, []byte, error)
	// ListApprovers lists the active users of the branch who can be the second
	// person on a reopen or an expense approval.
	ListApprovers(ctx context.Context, tenantID, branchID string) ([]CashApprover, error)
	// CashDayHistory reads the closed and disputed days of a branch, with the
	// slip, the counted variance and the receipt approver. It is read-only.
	CashDayHistory(ctx context.Context, tenantID, branchID string, permissions []string) ([]CashDayHistory, error)
}

// OpenCashDay inserts the day row once per counter and date. The unique key is
// the tenant schema's; a conflict is either the same cashier retrying or another
// cashier's day, and the two are told apart by the stored row.
func (s *PostgresStore) OpenCashDay(
	ctx context.Context, tenantID, branchID, actorID string, plan OpenDayPlan,
) (CashDay, bool, error) {
	if s == nil || s.db == nil {
		return CashDay{}, false, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	if tenant == "" || branch == "" || actor == "" {
		return CashDay{}, false, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return CashDay{}, false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return CashDay{}, false, err
	}

	day, err := scanCashDay(tx.QueryRowContext(ctx, `
		INSERT INTO school.cash_days
		  (tenant_id, branch_id, counter_code, collector_user_id, business_date,
		   opening_float_minor, currency, state)
		VALUES ($1::uuid, $2::uuid, $3, $4::uuid, $5::date, $6, $7, 'open')
		ON CONFLICT (tenant_id, branch_id, counter_code, business_date) DO NOTHING
		RETURNING id::text, counter_code, collector_user_id::text, business_date,
		          currency, opening_float_minor, state, opened_at`,
		tenant, branch, plan.CounterCode, actor, plan.BusinessDate,
		plan.OpeningFloatMinor, plan.Currency))
	if errors.Is(err, sql.ErrNoRows) {
		stored, readErr := scanCashDay(tx.QueryRowContext(ctx, `
			SELECT id::text, counter_code, collector_user_id::text, business_date,
			       currency, opening_float_minor, state, opened_at
			FROM school.cash_days
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
			  AND counter_code = $3 AND business_date = $4::date`,
			tenant, branch, plan.CounterCode, plan.BusinessDate))
		if readErr != nil {
			return CashDay{}, false, readErr
		}
		if stored.CollectorID != actor || stored.OpeningFloatMinor != plan.OpeningFloatMinor {
			return CashDay{}, false, fmt.Errorf("%w: counter %s on %s", ErrDayOwned,
				plan.CounterCode, plan.BusinessDate)
		}
		return stored, false, tx.Commit()
	}
	if err != nil {
		return CashDay{}, false, mapFeeSQLError(err)
	}
	return day, true, tx.Commit()
}

func scanCashDay(row *sql.Row) (CashDay, error) {
	var day CashDay
	var currency string
	if err := row.Scan(&day.ID, &day.CounterCode, &day.CollectorID, &day.BusinessDate,
		&currency, &day.OpeningFloatMinor, &day.State, &day.OpenedAt); err != nil {
		return CashDay{}, err
	}
	day.Currency = strings.TrimSpace(currency)
	day.BusinessDate = day.BusinessDate.UTC()
	day.OpenedAt = day.OpenedAt.UTC()
	return day, nil
}

// BranchTimezone reads the branch's IANA timezone. A missing row falls back to
// UTC so a store test that seeds no branch still gets a defined date rule.
func (s *PostgresStore) BranchTimezone(ctx context.Context, tenantID, branchID string) (string, error) {
	if s == nil || s.db == nil {
		return "", ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return "", ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return "", err
	}
	zone, err := branchTimezoneInTx(ctx, tx, tenant, branch)
	if err != nil {
		return "", err
	}
	return zone, tx.Commit()
}

func branchTimezoneInTx(ctx context.Context, tx *sql.Tx, tenant, branch string) (string, error) {
	var zone string
	err := tx.QueryRowContext(ctx, `
		SELECT timezone_id FROM school.branches
		WHERE tenant_id = $1::uuid AND id = $2::uuid`, tenant, branch).Scan(&zone)
	if errors.Is(err, sql.ErrNoRows) {
		return "UTC", nil
	}
	if err != nil {
		return "", mapFeeSQLError(err)
	}
	if zone = strings.TrimSpace(zone); zone == "" {
		return "UTC", nil
	}
	return zone, nil
}

// FindCashDay reads the day for one counter and business date.
func (s *PostgresStore) FindCashDay(
	ctx context.Context, tenantID, branchID, counterCode string, businessDate time.Time,
) (CashDay, error) {
	if s == nil || s.db == nil {
		return CashDay{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	counter := strings.TrimSpace(counterCode)
	if tenant == "" || branch == "" || counter == "" || businessDate.IsZero() {
		return CashDay{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return CashDay{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return CashDay{}, err
	}

	day, err := scanCashDay(tx.QueryRowContext(ctx, `
		SELECT id::text, counter_code, collector_user_id::text, business_date,
		       currency, opening_float_minor, state, opened_at
		FROM school.cash_days
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND counter_code = $3 AND business_date = $4::date`,
		tenant, branch, counter, dateOnly(businessDate).Format(time.DateOnly)))
	if errors.Is(err, sql.ErrNoRows) {
		return CashDay{}, fmt.Errorf("%w: counter %s on %s", ErrNoCashDay, counter,
			dateOnly(businessDate).Format(time.DateOnly))
	}
	if err != nil {
		return CashDay{}, mapFeeSQLError(err)
	}
	return day, tx.Commit()
}

// FindCashDayByID reads one day in the branch.
func (s *PostgresStore) FindCashDayByID(
	ctx context.Context, tenantID, branchID, cashDayID string,
) (CashDay, error) {
	if s == nil || s.db == nil {
		return CashDay{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	id := strings.TrimSpace(cashDayID)
	if tenant == "" || branch == "" || id == "" {
		return CashDay{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return CashDay{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return CashDay{}, err
	}

	day, err := scanCashDay(tx.QueryRowContext(ctx, `
		SELECT id::text, counter_code, collector_user_id::text, business_date,
		       currency, opening_float_minor, state, opened_at
		FROM school.cash_days
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenant, branch, id))
	if errors.Is(err, sql.ErrNoRows) {
		return CashDay{}, fmt.Errorf("%w: %s", ErrNoCashDay, id)
	}
	if err != nil {
		return CashDay{}, mapFeeSQLError(err)
	}
	return day, tx.Commit()
}

// ListPendingHandovers reads the slips that wait for a second person. The
// receipt policy needs cash.receive, so the transaction carries the token's
// permissions; without them every slip would look unreceived.
func (s *PostgresStore) ListPendingHandovers(
	ctx context.Context, tenantID, branchID string, permissions []string,
) ([]StoredHandover, error) {
	if s == nil || s.db == nil {
		return nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT set_config('app.permissions', $1, true)`, strings.Join(trimAll(permissions), ",")); err != nil {
		return nil, err
	}

	rows, err := tx.QueryContext(ctx, handoverSelect+`
		NOT EXISTS (
		  SELECT 1 FROM school.cash_handover_receipts rc
		  WHERE rc.tenant_id = h.tenant_id AND rc.handover_id = h.id
		)
		AND NOT EXISTS (
		  SELECT 1 FROM school.tenant_audit_events a
		  WHERE a.tenant_id = h.tenant_id AND a.action = 'cash.reopen'
		    AND a.target_type = 'cash_day' AND a.target_id = h.cash_day_id::text
		    AND a.created_at > h.closed_at
		)
		ORDER BY h.closed_at, h.slip_no`, tenant, branch)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}
	defer rows.Close()

	out := make([]StoredHandover, 0, 8)
	for rows.Next() {
		var h StoredHandover
		var currency string
		if err := rows.Scan(
			&h.ID, &h.SlipNo, &h.CashDayID, &h.BranchID, &currency,
			&h.ClosedBy, &h.ClosedAt, &h.OpeningFloatMinor, &h.CashReceivedMinor,
			&h.ExpensesMinor, &h.TotalMinor, &h.BusinessDate, &h.CounterCode); err != nil {
			return nil, mapFeeSQLError(err)
		}
		h.Currency = strings.TrimSpace(currency)
		h.ClosedAt = h.ClosedAt.UTC()
		h.BusinessDate = h.BusinessDate.UTC()
		out = append(out, h)
	}
	if err := rows.Err(); err != nil {
		return nil, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// CashTotal sums the cash payments linked to one day and counts the cash for the
// same business date that no day owns. Done in one statement so a payment cannot
// slip between the two figures.
func (s *PostgresStore) CashTotal(
	ctx context.Context, tenantID, branchID, cashDayID string, businessDate time.Time,
) (CashTotal, error) {
	if s == nil || s.db == nil {
		return CashTotal{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	day := strings.TrimSpace(cashDayID)
	if tenant == "" || branch == "" || day == "" || businessDate.IsZero() {
		return CashTotal{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return CashTotal{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return CashTotal{}, err
	}

	zone, err := branchTimezoneInTx(ctx, tx, tenant, branch)
	if err != nil {
		return CashTotal{}, err
	}
	var out CashTotal
	err = tx.QueryRowContext(ctx, `
		SELECT
		  coalesce(sum(amount_minor) FILTER (WHERE cash_day_id = $4::uuid), 0),
		  count(*) FILTER (WHERE cash_day_id IS NULL),
		  coalesce(sum(amount_minor) FILTER (WHERE cash_day_id IS NULL), 0)
		FROM school.fee_ledger_entries
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid
		  AND entry_type = 'payment' AND payment_method = 'cash'
		  AND (posted_at AT TIME ZONE $5)::date = $3::date`,
		tenant, branch, dateOnly(businessDate).Format(time.DateOnly), day, zone).Scan(
		&out.LinkedMinor, &out.UnlinkedCount, &out.UnlinkedMinor)
	if err != nil {
		return CashTotal{}, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// FindHandover reads one slip in the branch.
func (s *PostgresStore) FindHandover(
	ctx context.Context, tenantID, branchID, handoverID string,
) (StoredHandover, error) {
	if s == nil || s.db == nil {
		return StoredHandover{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	id := strings.TrimSpace(handoverID)
	if tenant == "" || branch == "" || id == "" {
		return StoredHandover{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredHandover{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredHandover{}, err
	}
	out, err := readHandover(ctx, tx, tenant, branch, "h.id = $3::uuid", id)
	if err != nil {
		return StoredHandover{}, err
	}
	return out, tx.Commit()
}

// HandoverCodeMatches answers whether the printed code belongs to the slip. The
// comparison happens in the database against the stored SHA-256 hash, so the code
// is never returned and a leaked table does not reveal it.
func (s *PostgresStore) HandoverCodeMatches(
	ctx context.Context, tenantID, branchID, slipNo, code string,
) (bool, error) {
	if s == nil || s.db == nil {
		return false, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	slip := strings.TrimSpace(slipNo)
	value := strings.ToUpper(strings.TrimSpace(code))
	if tenant == "" || branch == "" || slip == "" || value == "" {
		return false, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return false, err
	}
	var matches bool
	err = tx.QueryRowContext(ctx, `
		SELECT EXISTS (
		  SELECT 1 FROM school.cash_handovers h
		  WHERE h.tenant_id = $1::uuid AND h.branch_id = $2::uuid AND h.slip_no = $3
		    AND h.verification_code_hash = digest(convert_to($4, 'UTF8'), 'sha256'))`,
		tenant, branch, slip, value).Scan(&matches)
	if err != nil {
		return false, mapFeeSQLError(err)
	}
	return matches, tx.Commit()
}

// ReopenCashDay returns a closed or disputed day to open. The reason and the
// actor go into the tenant audit chain, which is append-only; a key already used
// returns the day without a second event. A received day is refused: its money
// was counted and accepted, so a reopen cannot silently undo the count.
func (s *PostgresStore) ReopenCashDay(
	ctx context.Context, tenantID, branchID, actorID, cashDayID, reason, idempotencyKey, approvedBy string,
) (CashDay, error) {
	if s == nil || s.db == nil {
		return CashDay{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	reason = strings.TrimSpace(reason)
	id := strings.TrimSpace(cashDayID)
	key := strings.TrimSpace(idempotencyKey)
	if tenant == "" || branch == "" || actor == "" || id == "" || key == "" {
		return CashDay{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return CashDay{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return CashDay{}, err
	}

	// The same key is a retry, not a second reopen.
	var replay int
	if err := tx.QueryRowContext(ctx, `
		SELECT count(*) FROM school.tenant_audit_events
		WHERE tenant_id = $1::uuid AND action = 'cash.reopen'
		  AND target_type = 'cash_day' AND target_id = $2 AND request_id = $3`,
		tenant, id, key).Scan(&replay); err != nil {
		return CashDay{}, mapFeeSQLError(err)
	}
	if replay > 0 {
		day, err := scanCashDay(tx.QueryRowContext(ctx, `
			SELECT id::text, counter_code, collector_user_id::text, business_date,
			       currency, opening_float_minor, state, opened_at
			FROM school.cash_days
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
			tenant, branch, id))
		if err != nil {
			return CashDay{}, mapFeeSQLError(err)
		}
		return day, tx.Commit()
	}

	var state string
	err = tx.QueryRowContext(ctx, `
		SELECT state FROM school.cash_days
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		FOR UPDATE`, tenant, branch, id).Scan(&state)
	if errors.Is(err, sql.ErrNoRows) {
		return CashDay{}, ErrNoCashDay
	}
	if err != nil {
		return CashDay{}, mapFeeSQLError(err)
	}
	if state != "closed" && state != "disputed" {
		return CashDay{}, fmt.Errorf("%w: state %s", ErrNotReopenable, state)
	}

	var approver any
	if value := strings.TrimSpace(approvedBy); value != "" {
		approver = value
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.tenant_audit_events
		  (tenant_id, branch_id, actor_user_id, approved_by_user_id, action, target_type, target_id, reason, request_id)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, 'cash.reopen', 'cash_day', $5, $6, $7)`,
		tenant, branch, actor, approver, id, reason, key); err != nil {
		return CashDay{}, mapFeeSQLError(err)
	}

	day, err := scanCashDay(tx.QueryRowContext(ctx, `
		UPDATE school.cash_days SET state = 'open'
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		RETURNING id::text, counter_code, collector_user_id::text, business_date,
		          currency, opening_float_minor, state, opened_at`, tenant, branch, id))
	if err != nil {
		return CashDay{}, mapFeeSQLError(err)
	}
	return day, tx.Commit()
}

// FindHandoverByKey reads the slip one close key already stored, so a retry after
// the day closed still answers with the same slip instead of an error.
func (s *PostgresStore) FindHandoverByKey(
	ctx context.Context, tenantID, branchID, idempotencyKey string,
) (StoredHandover, error) {
	if s == nil || s.db == nil {
		return StoredHandover{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	key := strings.TrimSpace(idempotencyKey)
	if tenant == "" || branch == "" || key == "" {
		return StoredHandover{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredHandover{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredHandover{}, err
	}
	out, err := readHandover(ctx, tx, tenant, branch, "h.idempotency_key = $3", key)
	if err != nil {
		return StoredHandover{}, err
	}
	out.Created = false
	return out, tx.Commit()
}

const handoverSelect = `
	SELECT h.id::text, h.slip_no, h.cash_day_id::text, h.branch_id::text, h.currency,
	       h.closed_by::text, h.closed_at, h.opening_float_minor, h.cash_received_minor,
	       h.expenses_minor, h.total_minor, d.business_date, d.counter_code
	FROM school.cash_handovers h
	JOIN school.cash_days d
	  ON d.tenant_id = h.tenant_id AND d.branch_id = h.branch_id AND d.id = h.cash_day_id
	WHERE h.tenant_id = $1::uuid AND h.branch_id = $2::uuid AND `

func readHandover(ctx context.Context, tx *sql.Tx, tenant, branch, where string, arg any) (StoredHandover, error) {
	var out StoredHandover
	var currency string
	err := tx.QueryRowContext(ctx, handoverSelect+where, tenant, branch, arg).Scan(
		&out.ID, &out.SlipNo, &out.CashDayID, &out.BranchID, &currency,
		&out.ClosedBy, &out.ClosedAt, &out.OpeningFloatMinor, &out.CashReceivedMinor,
		&out.ExpensesMinor, &out.TotalMinor, &out.BusinessDate, &out.CounterCode)
	if errors.Is(err, sql.ErrNoRows) {
		return StoredHandover{}, ErrHandoverAbsent
	}
	if err != nil {
		return StoredHandover{}, mapFeeSQLError(err)
	}
	out.Currency = strings.TrimSpace(currency)
	out.ClosedAt = out.ClosedAt.UTC()
	out.BusinessDate = out.BusinessDate.UTC()
	return out, nil
}

// InsertHandover appends one slip and closes its day. A retry with the same key
// returns the stored slip; a second key for the same day is refused.
func (s *PostgresStore) InsertHandover(
	ctx context.Context, tenantID, branchID, actorID, idempotencyKey string,
	plan SlipPlan, cashDayID string,
) (StoredHandover, error) {
	if s == nil || s.db == nil {
		return StoredHandover{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	key := strings.TrimSpace(idempotencyKey)
	day := strings.TrimSpace(cashDayID)
	if tenant == "" || branch == "" || actor == "" || key == "" || day == "" {
		return StoredHandover{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredHandover{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredHandover{}, err
	}

	// Lock the day so two closes cannot both see it open.
	var state string
	err = tx.QueryRowContext(ctx, `
		SELECT state FROM school.cash_days
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		FOR UPDATE`, tenant, branch, day).Scan(&state)
	if errors.Is(err, sql.ErrNoRows) {
		return StoredHandover{}, ErrNoCashDay
	}
	if err != nil {
		return StoredHandover{}, mapFeeSQLError(err)
	}
	if state != "open" {
		return StoredHandover{}, ErrDayNotOpen
	}

	code, err := verificationCode()
	if err != nil {
		return StoredHandover{}, err
	}
	hash := sha256.Sum256([]byte(code))
	slipNo, err := slipNumber(plan)
	if err != nil {
		return StoredHandover{}, err
	}

	var out StoredHandover
	var currency string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.cash_handovers
		  (tenant_id, branch_id, cash_day_id, slip_no, opening_float_minor,
		   cash_received_minor, expenses_minor, total_minor, currency, closed_by,
		   verification_code_hash, idempotency_key)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5, $6, $7, $8, $9, $10::uuid, $11, $12)
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
		RETURNING id::text, slip_no, cash_day_id::text, branch_id::text, currency,
		          closed_by::text, closed_at`,
		tenant, branch, day, slipNo, plan.OpeningFloatMinor, plan.CashReceivedMinor,
		plan.ExpensesMinor, plan.TotalMinor, plan.Currency, actor, hash[:], key).Scan(
		&out.ID, &out.SlipNo, &out.CashDayID, &out.BranchID, &currency,
		&out.ClosedBy, &out.ClosedAt)
	if errors.Is(err, sql.ErrNoRows) {
		// The key already has a slip; return it when it is this day's slip.
		stored, readErr := readHandover(ctx, tx, tenant, branch, "h.idempotency_key = $3", key)
		if readErr != nil {
			return StoredHandover{}, readErr
		}
		if stored.CashDayID != day || stored.TotalMinor != plan.TotalMinor {
			return StoredHandover{}, fmt.Errorf("%w: %s", ErrCloseConflict, key)
		}
		stored.Created = false
		stored.BusinessDate = plan.BusinessDate2Time()
		stored.CounterCode = plan.CounterCode
		return stored, tx.Commit()
	}
	if err != nil {
		// 23505 is a key conflict; P0001 is the handover trigger refusing because
		// the day is no longer open (a concurrent close or a reopen won the race).
		if state := sqlStateOf(err); state == "23505" || state == "P0001" {
			return StoredHandover{}, ErrAlreadyClosed
		}
		return StoredHandover{}, mapFeeSQLError(err)
	}
	out.Currency = strings.TrimSpace(currency)
	out.BusinessDate = plan.BusinessDate2Time()
	out.CounterCode = plan.CounterCode
	out.OpeningFloatMinor = plan.OpeningFloatMinor
	out.CashReceivedMinor = plan.CashReceivedMinor
	out.ExpensesMinor = plan.ExpensesMinor
	out.TotalMinor = plan.TotalMinor
	out.ClosedAt = out.ClosedAt.UTC()
	out.VerificationCode = code
	out.Created = true
	return out, tx.Commit()
}

// InsertHandoverReceipt appends one receiver's count. The database recomputes the
// variance and the day state, and refuses the closer as the receiver.
func (s *PostgresStore) InsertHandoverReceipt(
	ctx context.Context, tenantID, branchID, actorID, idempotencyKey, handoverID string,
	permissions []string, plan ReceiptPlan,
) (StoredReceipt, error) {
	if s == nil || s.db == nil {
		return StoredReceipt{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	key := strings.TrimSpace(idempotencyKey)
	handover := strings.TrimSpace(handoverID)
	if tenant == "" || branch == "" || actor == "" || key == "" || handover == "" {
		return StoredReceipt{}, ErrScope
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredReceipt{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredReceipt{}, err
	}
	// The receipt table has a restrictive cash.receive policy. The claim comes from
	// the verified token, which the route already checked.
	if _, err := tx.ExecContext(ctx,
		`SELECT set_config('app.permissions', $1, true)`, strings.Join(trimAll(permissions), ",")); err != nil {
		return StoredReceipt{}, err
	}

	var out StoredReceipt
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.cash_handover_receipts
		  (tenant_id, branch_id, handover_id, received_by, approver_user_id,
		   counted_minor, expected_minor, outcome, reason, idempotency_key)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $4::uuid, $5, $6, $7, $8, $9)
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
		RETURNING id::text, received_at`,
		tenant, branch, handover, actor, plan.CountedMinor, plan.ExpectedMinor,
		plan.Outcome, nullText(plan.Reason), key).Scan(&out.ID, &out.ReceivedAt)
	if errors.Is(err, sql.ErrNoRows) {
		err = tx.QueryRowContext(ctx, `
			SELECT id::text, handover_id::text, received_by::text, approver_user_id::text,
			       counted_minor, expected_minor, variance_minor, outcome,
			       coalesce(reason, ''), received_at
			FROM school.cash_handover_receipts
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND idempotency_key = $3`,
			tenant, branch, key).Scan(
			&out.ID, &out.HandoverID, &out.ReceivedBy, &out.ApproverID, &out.CountedMinor,
			&out.ExpectedMinor, &out.VarianceMinor, &out.Outcome, &out.Reason, &out.ReceivedAt)
		if errors.Is(err, sql.ErrNoRows) {
			return StoredReceipt{}, ErrAlreadyHanded
		}
		if err != nil {
			return StoredReceipt{}, mapFeeSQLError(err)
		}
		if out.HandoverID != handover {
			return StoredReceipt{}, ErrAlreadyHanded
		}
		out.Created = false
		out.Currency = plan.Currency
		out.ReceivedAt = out.ReceivedAt.UTC()
		return out, tx.Commit()
	}
	if err != nil {
		// A unique conflict means this slip (or this key) already has a receipt.
		// A check violation or the trigger's refusal is a different thing: the
		// receipt itself broke a rule, so do not call it "already received".
		switch sqlStateOf(err) {
		case "23505":
			return StoredReceipt{}, ErrAlreadyHanded
		case "23514", "P0001":
			return StoredReceipt{}, fmt.Errorf("%w: %v", ErrReceiptInvalid, err)
		}
		return StoredReceipt{}, mapFeeSQLError(err)
	}
	out.HandoverID = handover
	out.ReceivedBy = actor
	out.ApproverID = actor
	out.Currency = plan.Currency
	out.CountedMinor = plan.CountedMinor
	out.ExpectedMinor = plan.ExpectedMinor
	out.VarianceMinor = plan.CountedMinor - plan.ExpectedMinor
	out.Outcome = plan.Outcome
	out.Reason = plan.Reason
	out.ReceivedAt = out.ReceivedAt.UTC()
	out.Created = true
	return out, tx.Commit()
}

// ---------------------------------------------------------------- drawer expenses

const expenseSelect = `
	SELECT e.id::text, e.cash_day_id::text, cd.counter_code, cd.business_date::text,
	       coalesce(e.category_id::text, ''),
	       e.category_label, e.amount_minor, e.currency, coalesce(e.note, ''),
	       e.needs_approval, coalesce(e.photo_file_id::text, ''), e.entered_by::text,
	       e.entered_at, coalesce(d.decision, ''), coalesce(d.reason, ''),
	       coalesce(d.decided_by::text, '')
	FROM school.cash_expenses e
	JOIN school.cash_days cd
	  ON cd.tenant_id = e.tenant_id AND cd.id = e.cash_day_id
	LEFT JOIN school.cash_expense_decisions d
	  ON d.tenant_id = e.tenant_id AND d.expense_id = e.id
	WHERE e.tenant_id = $1::uuid AND e.branch_id = $2::uuid AND `

func scanExpense(row *sql.Row) (StoredExpense, error) {
	var out StoredExpense
	var currency string
	if err := row.Scan(&out.ID, &out.CashDayID, &out.CounterCode, &out.BusinessDate,
		&out.CategoryID, &out.CategoryLabel,
		&out.AmountMinor, &currency, &out.Note, &out.NeedsApproval, &out.PhotoFileID,
		&out.EnteredBy, &out.EnteredAt, &out.Decision, &out.DecisionReason,
		&out.DecidedBy); err != nil {
		return StoredExpense{}, err
	}
	out.Currency = strings.TrimSpace(currency)
	out.EnteredAt = out.EnteredAt.UTC()
	return out, nil
}

func readExpense(ctx context.Context, tx *sql.Tx, tenant, branch, where string, arg any) (StoredExpense, error) {
	out, err := scanExpense(tx.QueryRowContext(ctx, expenseSelect+where, tenant, branch, arg))
	if errors.Is(err, sql.ErrNoRows) {
		return StoredExpense{}, ErrExpenseAbsent
	}
	if err != nil {
		return StoredExpense{}, mapFeeSQLError(err)
	}
	return out, nil
}

// ExpenseCategories lists the active categories a cashier may spend against.
func (s *PostgresStore) ExpenseCategories(
	ctx context.Context, tenantID, branchID string,
) ([]ExpenseCategory, error) {
	if s == nil || s.db == nil {
		return nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT id::text, name, coalesce(name_ur, ''), per_entry_cap_minor, requires_photo
		FROM school.expense_categories
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND active
		ORDER BY name`, tenant, branch)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}
	defer rows.Close()
	out := make([]ExpenseCategory, 0, 8)
	for rows.Next() {
		var c ExpenseCategory
		var cap sql.NullInt64
		if err := rows.Scan(&c.ID, &c.Name, &c.NameUR, &cap, &c.RequiresPhoto); err != nil {
			return nil, mapFeeSQLError(err)
		}
		if cap.Valid {
			value := cap.Int64
			c.PerEntryCapMinor = &value
		}
		out = append(out, c)
	}
	if err := rows.Err(); err != nil {
		return nil, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// InsertExpense records one expense against an open day. The database trigger
// reads the cap and the photo rule; a client cannot lower them.
func (s *PostgresStore) InsertExpense(
	ctx context.Context, tenantID, branchID, actorID, cashDayID, idempotencyKey string, in ExpenseInput,
) (StoredExpense, error) {
	if s == nil || s.db == nil {
		return StoredExpense{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	day := strings.TrimSpace(cashDayID)
	key := strings.TrimSpace(idempotencyKey)
	if tenant == "" || branch == "" || actor == "" || day == "" || key == "" {
		return StoredExpense{}, ErrScope
	}
	if in.AmountMinor <= 0 {
		return StoredExpense{}, ErrExpenseAmount
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredExpense{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredExpense{}, err
	}

	var state, currency string
	err = tx.QueryRowContext(ctx, `
		SELECT state, currency FROM school.cash_days
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid
		FOR UPDATE`, tenant, branch, day).Scan(&state, &currency)
	if errors.Is(err, sql.ErrNoRows) {
		return StoredExpense{}, ErrNoCashDay
	}
	if err != nil {
		return StoredExpense{}, mapFeeSQLError(err)
	}
	if state != "open" {
		return StoredExpense{}, ErrDayNotOpen
	}

	label := "Other"
	var category any
	if id := strings.TrimSpace(in.CategoryID); id != "" {
		var active bool
		var photo bool
		var name string
		err = tx.QueryRowContext(ctx, `
			SELECT name, active, requires_photo FROM school.expense_categories
			WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
			tenant, branch, id).Scan(&name, &active, &photo)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && !active) {
			return StoredExpense{}, ErrExpenseCategory
		}
		if err != nil {
			return StoredExpense{}, mapFeeSQLError(err)
		}
		if photo && strings.TrimSpace(in.PhotoFileID) == "" {
			return StoredExpense{}, ErrExpensePhoto
		}
		label = name
		category = id
	}
	// A photo id must name stored evidence in this branch, so a made-up id
	// cannot satisfy the photo rule.
	if photoID := strings.TrimSpace(in.PhotoFileID); photoID != "" {
		var exists bool
		if err := tx.QueryRowContext(ctx, `
			SELECT EXISTS (
			  SELECT 1 FROM school.cash_expense_photos
			  WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid)`,
			tenant, branch, photoID).Scan(&exists); err != nil {
			return StoredExpense{}, mapFeeSQLError(err)
		}
		if !exists {
			return StoredExpense{}, ErrExpensePhoto
		}
	}

	var photo any
	if id := strings.TrimSpace(in.PhotoFileID); id != "" {
		photo = id
	}
	var id string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.cash_expenses
		  (tenant_id, branch_id, cash_day_id, category_id, category_label, amount_minor,
		   currency, note, photo_file_id, entered_by, idempotency_key)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5, $6, $7, $8, $9::uuid, $10::uuid, $11)
		ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
		RETURNING id::text`,
		tenant, branch, day, category, label, in.AmountMinor, strings.TrimSpace(currency),
		nullText(in.Note), photo, actor, key).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		// The same key is a retry; return the stored expense.
		existing, readErr := readExpense(ctx, tx, tenant, branch, "e.idempotency_key = $3", key)
		if readErr != nil {
			return StoredExpense{}, readErr
		}
		return existing, tx.Commit()
	}
	if err != nil {
		return StoredExpense{}, mapExpenseSQLError(err)
	}
	out, err := readExpense(ctx, tx, tenant, branch, "e.id = $3::uuid", id)
	if err != nil {
		return StoredExpense{}, err
	}
	return out, tx.Commit()
}

// DecideExpense records a second person's decision on an above-cap expense. A
// retry with the same decision returns the stored row; a different decision is
// refused because the decision table is append-only.
func (s *PostgresStore) DecideExpense(
	ctx context.Context, tenantID, branchID, actorID, expenseID, decision, reason string,
) (StoredExpense, error) {
	if s == nil || s.db == nil {
		return StoredExpense{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	id := strings.TrimSpace(expenseID)
	value := strings.ToLower(strings.TrimSpace(decision))
	if tenant == "" || branch == "" || actor == "" || id == "" {
		return StoredExpense{}, ErrScope
	}
	if value != "approved" && value != "rejected" {
		return StoredExpense{}, fmt.Errorf("%w: %q", ErrExpenseDecided, decision)
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return StoredExpense{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return StoredExpense{}, err
	}

	// No row lock: `cash_expenses` is append-only and has no UPDATE grant, so
	// `FOR UPDATE` needs a privilege the runtime role must not hold. The unique
	// (tenant_id, expense_id) key decides a race between two decisions.
	var enteredBy string
	if err := tx.QueryRowContext(ctx, `
		SELECT entered_by::text FROM school.cash_expenses
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenant, branch, id).Scan(&enteredBy); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return StoredExpense{}, ErrExpenseAbsent
		}
		return StoredExpense{}, mapFeeSQLError(err)
	}
	if enteredBy == actor {
		return StoredExpense{}, ErrExpenseSelfDecide
	}

	var inserted string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO school.cash_expense_decisions
		  (tenant_id, branch_id, expense_id, decision, decided_by, reason)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, $5::uuid, $6)
		ON CONFLICT (tenant_id, expense_id) DO NOTHING
		RETURNING id::text`,
		tenant, branch, id, value, actor, nullText(reason)).Scan(&inserted)
	if errors.Is(err, sql.ErrNoRows) {
		var stored string
		if err := tx.QueryRowContext(ctx, `
			SELECT decision FROM school.cash_expense_decisions
			WHERE tenant_id = $1::uuid AND expense_id = $2::uuid`,
			tenant, id).Scan(&stored); err != nil {
			return StoredExpense{}, mapFeeSQLError(err)
		}
		if stored != value {
			return StoredExpense{}, ErrExpenseDecided
		}
	} else if err != nil {
		return StoredExpense{}, mapExpenseSQLError(err)
	}

	out, err := readExpense(ctx, tx, tenant, branch, "e.id = $3::uuid", id)
	if err != nil {
		return StoredExpense{}, err
	}
	return out, tx.Commit()
}

// ListExpenses reads every expense of one cash day, oldest first.
func (s *PostgresStore) ListExpenses(
	ctx context.Context, tenantID, branchID, cashDayID string,
) ([]StoredExpense, error) {
	if s == nil || s.db == nil {
		return nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	day := strings.TrimSpace(cashDayID)
	if tenant == "" || branch == "" || day == "" {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, expenseSelect+"e.cash_day_id = $3::uuid ORDER BY e.entered_at, e.id",
		tenant, branch, day)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}
	defer rows.Close()
	out := make([]StoredExpense, 0, 8)
	for rows.Next() {
		var e StoredExpense
		var currency string
		if err := rows.Scan(&e.ID, &e.CashDayID, &e.CounterCode, &e.BusinessDate,
			&e.CategoryID, &e.CategoryLabel,
			&e.AmountMinor, &currency, &e.Note, &e.NeedsApproval, &e.PhotoFileID,
			&e.EnteredBy, &e.EnteredAt, &e.Decision, &e.DecisionReason, &e.DecidedBy); err != nil {
			return nil, mapFeeSQLError(err)
		}
		e.Currency = strings.TrimSpace(currency)
		e.EnteredAt = e.EnteredAt.UTC()
		out = append(out, e)
	}
	if err := rows.Err(); err != nil {
		return nil, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// CloseableExpenses is the amount a close may subtract. An expense above its cap
// counts only after an approval, and a pending one blocks the close.
func (s *PostgresStore) CloseableExpenses(
	ctx context.Context, tenantID, branchID, cashDayID string,
) (ExpenseTotals, error) {
	if s == nil || s.db == nil {
		return ExpenseTotals{}, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	day := strings.TrimSpace(cashDayID)
	if tenant == "" || branch == "" || day == "" {
		return ExpenseTotals{}, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ExpenseTotals{}, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return ExpenseTotals{}, err
	}
	var out ExpenseTotals
	err = tx.QueryRowContext(ctx, `
		SELECT
		  coalesce(sum(e.amount_minor) FILTER (
		    WHERE e.needs_approval = false OR d.decision = 'approved'), 0),
		  count(*) FILTER (WHERE e.needs_approval = true AND d.decision IS NULL)
		FROM school.cash_expenses e
		LEFT JOIN school.cash_expense_decisions d
		  ON d.tenant_id = e.tenant_id AND d.expense_id = e.id
		WHERE e.tenant_id = $1::uuid AND e.branch_id = $2::uuid AND e.cash_day_id = $3::uuid`,
		tenant, branch, day).Scan(&out.ApprovedMinor, &out.PendingCount)
	if err != nil {
		return ExpenseTotals{}, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// mapExpenseSQLError keeps an expense rule refusal readable to the route.
func mapExpenseSQLError(err error) error {
	if err == nil {
		return nil
	}
	message := err.Error()
	switch {
	case strings.Contains(message, "needs a photo"):
		return fmt.Errorf("%w: %v", ErrExpensePhoto, err)
	case strings.Contains(message, "cannot decide it"):
		return fmt.Errorf("%w: %v", ErrExpenseSelfDecide, err)
	case strings.Contains(message, "needs no decision"):
		return fmt.Errorf("%w: %v", ErrExpenseDecided, err)
	case strings.Contains(message, "rejection needs a reason"):
		return fmt.Errorf("%w: %v", ErrExpenseDecided, err)
	case strings.Contains(message, "category is not active"):
		return fmt.Errorf("%w: %v", ErrExpenseCategory, err)
	}
	return mapFeeSQLError(err)
}

// trimAll drops empty permission entries, so the comma list never starts or ends
// with an empty grant.
func trimAll(values []string) []string {
	out := make([]string, 0, len(values))
	for _, v := range values {
		if trimmed := strings.TrimSpace(v); trimmed != "" {
			out = append(out, trimmed)
		}
	}
	return out
}

// nullText turns an empty reason into SQL NULL, so the receipt check reads it as absent.
func nullText(value string) any {
	if strings.TrimSpace(value) == "" {
		return nil
	}
	return value
}

// BusinessDate2Time reads the stored date string back into a time.
func (p SlipPlan) BusinessDate2Time() time.Time {
	parsed, err := time.Parse(time.DateOnly, p.BusinessDate)
	if err != nil {
		return time.Time{}
	}
	return parsed.UTC()
}

// verificationCode returns a short, printed code. The database stores only its
// hash, so a leaked table does not reveal a slip's code.
func verificationCode() (string, error) {
	const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	raw := make([]byte, 8)
	if _, err := rand.Read(raw); err != nil {
		return "", fmt.Errorf("%w: verification code: %v", ErrClose, err)
	}
	out := make([]byte, len(raw))
	for i, b := range raw {
		out[i] = alphabet[int(b)%len(alphabet)]
	}
	return string(out), nil
}

// InsertExpensePhoto stores one evidence photo and returns its file id. The
// caller has already checked the type and the size; the table repeats both. A
// repeated idempotency key returns the stored id, so an offline retry never
// stores the same photo twice.
func (s *PostgresStore) InsertExpensePhoto(
	ctx context.Context, tenantID, branchID, actorID, contentType string, bytes []byte, idempotencyKey string,
) (string, error) {
	if s == nil || s.db == nil {
		return "", ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	key := strings.TrimSpace(idempotencyKey)
	if tenant == "" || branch == "" || actor == "" || len(bytes) == 0 {
		return "", ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return "", err
	}
	hash := sha256.Sum256(bytes)
	var id string
	if key == "" {
		err = tx.QueryRowContext(ctx, `
			INSERT INTO school.cash_expense_photos
			  (tenant_id, branch_id, content_type, byte_size, sha256, bytes, uploaded_by)
			VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7::uuid)
			RETURNING id::text`,
			tenant, branch, contentType, len(bytes), hash[:], bytes, actor).Scan(&id)
	} else {
		err = tx.QueryRowContext(ctx, `
			INSERT INTO school.cash_expense_photos
			  (tenant_id, branch_id, content_type, byte_size, sha256, bytes, uploaded_by, idempotency_key)
			VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7::uuid, $8)
			ON CONFLICT (tenant_id, idempotency_key) DO NOTHING
			RETURNING id::text`,
			tenant, branch, contentType, len(bytes), hash[:], bytes, actor, key).Scan(&id)
		if errors.Is(err, sql.ErrNoRows) {
			err = tx.QueryRowContext(ctx, `
				SELECT id::text FROM school.cash_expense_photos
				WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND idempotency_key = $3`,
				tenant, branch, key).Scan(&id)
		}
	}
	if err != nil {
		return "", mapExpenseSQLError(err)
	}
	return id, tx.Commit()
}

// ExpensePhoto reads one stored photo of the branch so an approver or an
// auditor can see the evidence. A missing row is ErrPhotoAbsent.
func (s *PostgresStore) ExpensePhoto(
	ctx context.Context, tenantID, branchID, photoID string,
) (string, []byte, error) {
	if s == nil || s.db == nil {
		return "", nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	id := strings.TrimSpace(photoID)
	if tenant == "" || branch == "" || id == "" {
		return "", nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return "", nil, err
	}
	var contentType string
	var bytes []byte
	err = tx.QueryRowContext(ctx, `
		SELECT content_type, bytes FROM school.cash_expense_photos
		WHERE tenant_id = $1::uuid AND branch_id = $2::uuid AND id = $3::uuid`,
		tenant, branch, id).Scan(&contentType, &bytes)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil, ErrPhotoAbsent
	}
	if err != nil {
		return "", nil, mapFeeSQLError(err)
	}
	return contentType, bytes, tx.Commit()
}

// ListApprovers lists the active users of the branch. A supplier is not a
// login user, so the second person always names a real tenant user. The audit
// and receipt triggers repeat the active check.
func (s *PostgresStore) ListApprovers(
	ctx context.Context, tenantID, branchID string,
) ([]CashApprover, error) {
	if s == nil || s.db == nil {
		return nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT u.id::text, u.display_name
		FROM school.tenant_users u
		JOIN school.user_branch_roles r
		  ON r.tenant_id = u.tenant_id AND r.user_id = u.id
		WHERE u.tenant_id = $1::uuid AND u.status = 'active'
		  AND r.branch_id = $2::uuid AND r.revoked_at IS NULL
		GROUP BY u.id, u.display_name
		ORDER BY u.display_name, u.id`, tenant, branch)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}
	defer rows.Close()
	out := make([]CashApprover, 0, 8)
	for rows.Next() {
		var a CashApprover
		if err := rows.Scan(&a.ID, &a.DisplayName); err != nil {
			return nil, mapFeeSQLError(err)
		}
		out = append(out, a)
	}
	if err := rows.Err(); err != nil {
		return nil, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// ListPendingExpenses reads the above-cap expenses of the whole branch that no
// second person has decided yet. The supervisor screen uses it so approval does
// not happen on the cashier's own close screen.
func (s *PostgresStore) ListPendingExpenses(
	ctx context.Context, tenantID, branchID string,
) ([]StoredExpense, error) {
	if s == nil || s.db == nil {
		return nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, expenseSelect+
		"e.needs_approval AND d.id IS NULL ORDER BY e.entered_at, e.id", tenant, branch)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}
	defer rows.Close()
	out := make([]StoredExpense, 0, 8)
	for rows.Next() {
		var e StoredExpense
		var currency string
		if err := rows.Scan(&e.ID, &e.CashDayID, &e.CounterCode, &e.BusinessDate,
			&e.CategoryID, &e.CategoryLabel, &e.AmountMinor, &currency, &e.Note,
			&e.NeedsApproval, &e.PhotoFileID, &e.EnteredBy, &e.EnteredAt,
			&e.Decision, &e.DecisionReason, &e.DecidedBy); err != nil {
			return nil, mapFeeSQLError(err)
		}
		e.Currency = strings.TrimSpace(currency)
		e.EnteredAt = e.EnteredAt.UTC()
		out = append(out, e)
	}
	if err := rows.Err(); err != nil {
		return nil, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// CashDayHistory reads the closed, received and disputed days of the branch with
// their slip, variance and receipt approver. It never writes.
func (s *PostgresStore) CashDayHistory(
	ctx context.Context, tenantID, branchID string, permissions []string,
) ([]CashDayHistory, error) {
	if s == nil || s.db == nil {
		return nil, ErrStoreClosed
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, ErrScope
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		return nil, err
	}
	if _, err := tx.ExecContext(ctx,
		`SELECT set_config('app.permissions', $1, true)`, strings.Join(trimAll(permissions), ",")); err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `
		SELECT d.id::text, d.counter_code, d.business_date::text, d.currency, d.state,
		       coalesce(h.slip_no, ''), coalesce(h.closed_by::text, ''),
		       coalesce(h.closed_at, d.opened_at),
		       coalesce(h.total_minor, 0),
		       coalesce(rc.counted_minor, 0), coalesce(rc.variance_minor, 0),
		       coalesce(rc.outcome, ''), coalesce(rc.reason, ''),
		       coalesce(rc.approver_user_id::text, ''),
		       coalesce(school.cash_approver_name(rc.tenant_id, rc.approver_user_id), '')
		FROM school.cash_days d
		LEFT JOIN school.cash_handovers h
		  ON h.tenant_id = d.tenant_id AND h.cash_day_id = d.id
		LEFT JOIN school.cash_handover_receipts rc
		  ON rc.tenant_id = h.tenant_id AND rc.handover_id = h.id
		WHERE d.tenant_id = $1::uuid AND d.branch_id = $2::uuid
		  AND d.state IN ('closed','received','disputed')
		ORDER BY d.business_date DESC, d.counter_code`, tenant, branch)
	if err != nil {
		return nil, mapFeeSQLError(err)
	}
	defer rows.Close()
	out := make([]CashDayHistory, 0, 16)
	for rows.Next() {
		var h CashDayHistory
		var currency string
		if err := rows.Scan(&h.CashDayID, &h.CounterCode, &h.BusinessDate, &currency,
			&h.State, &h.SlipNo, &h.ClosedBy, &h.ClosedAt, &h.TotalMinor,
			&h.CountedMinor, &h.VarianceMinor, &h.Outcome, &h.Reason, &h.ApproverID,
			&h.ApproverName); err != nil {
			return nil, mapFeeSQLError(err)
		}
		h.Currency = strings.TrimSpace(currency)
		h.ClosedAt = h.ClosedAt.UTC()
		out = append(out, h)
	}
	if err := rows.Err(); err != nil {
		return nil, mapFeeSQLError(err)
	}
	return out, tx.Commit()
}

// slipNumber is unique per tenant and readable on paper: date, counter, random.
func slipNumber(plan SlipPlan) (string, error) {
	raw := make([]byte, 4)
	if _, err := rand.Read(raw); err != nil {
		return "", fmt.Errorf("%w: slip number: %v", ErrClose, err)
	}
	counter := strings.NewReplacer(" ", "-", "/", "-").Replace(plan.CounterCode)
	if len(counter) > 12 {
		counter = counter[:12]
	}
	return fmt.Sprintf("HS-%s-%s-%s", strings.ReplaceAll(plan.BusinessDate, "-", ""),
		counter, hex.EncodeToString(raw)), nil
}
