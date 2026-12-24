// Cash close service (MON-06).
//
// The service joins the pure rules to the store. It reads the cash day and the
// cash the ledger links to it, so the expected total never comes from the device.
// A client figure that differs from the ledger is refused, not overwritten.
package fees

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
	_ "time/tzdata" // keep IANA zones available in a Windows build
)

// CloseService plans and stores a close.
type CloseService struct {
	Store CloseStore
	// Now is injectable for tests. Nil means the wall clock.
	Now func() time.Time
}

// CloseRequest is one cashier's close command.
type CloseRequest struct {
	CounterCode  string
	BusinessDate time.Time
	Currency     string

	OpeningFloatMinor int64
	// CashReceivedMinor is optional. When the device sends its own figure it must
	// equal the ledger's cash for the day; the ledger figure wins.
	CashReceivedMinor *int64
}

// ReopenRequest is one correction command for a closed cash day.
//
// A reopen is a high-risk action, so policy.Decide reports DualControl. The
// second person is named here; the route fills it from the request and the
// database repeats the rule on the audit event.
type ReopenRequest struct {
	Reason      string
	ApprovedBy  string
	DualControl bool
}

// ReceiveRequest is one receiver's count. VerificationCode is the printed code
// on the slip: it proves the receiver holds the paper, and the receipt records
// the receiver as the verified second principal.
type ReceiveRequest struct {
	CountedMinor     int64
	VarianceReason   string
	Outcome          string
	VerificationCode string
}

// validUUID keeps a non-UUID subject out of a uuid column, where the database
// would report it as a foreign-key problem.
func validUUID(value string) bool {
	if len(value) != 36 {
		return false
	}
	for i := 0; i < len(value); i++ {
		switch i {
		case 8, 13, 18, 23:
			if value[i] != '-' {
				return false
			}
		default:
			c := value[i]
			if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
				return false
			}
		}
	}
	return true
}

func (s *CloseService) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

// branchLocation turns a stored IANA zone into a location. An unknown zone falls
// back to UTC instead of inventing an offset.
func branchLocation(zone string) *time.Location {
	if loc, err := time.LoadLocation(strings.TrimSpace(zone)); err == nil {
		return loc
	}
	return time.UTC
}

// OpenDayRequest is one cashier's open command.
type OpenDayRequest struct {
	CounterCode       string
	BusinessDate      time.Time
	Currency          string
	OpeningFloatMinor int64
}

// Open opens a counter for a business date. A retry by the same cashier returns
// the stored day with created false.
func (s *CloseService) Open(
	ctx context.Context, tenantID, branchID, actorID string, in OpenDayRequest,
) (CashDay, bool, error) {
	if s == nil || s.Store == nil {
		return CashDay{}, false, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	if tenant == "" || branch == "" || actor == "" {
		return CashDay{}, false, fmt.Errorf("%w: tenant, branch and cashier are required", ErrClose)
	}
	if !validUUID(actor) {
		return CashDay{}, false, fmt.Errorf("%w: the cashier id must be a UUID", ErrClose)
	}
	zone, err := s.Store.BranchTimezone(ctx, tenant, branch)
	if err != nil {
		return CashDay{}, false, err
	}
	plan, err := PlanOpenDay(OpenDayInput{
		BranchID:          branch,
		CounterCode:       in.CounterCode,
		CollectorID:       actor,
		BusinessDate:      in.BusinessDate,
		Today:             s.now().In(branchLocation(zone)),
		Currency:          in.Currency,
		OpeningFloatMinor: in.OpeningFloatMinor,
	})
	if err != nil {
		return CashDay{}, false, err
	}
	return s.Store.OpenCashDay(ctx, tenant, branch, actor, plan)
}

// Day reads one cash day and the cash the ledger links to it. Only the cashier
// who owns the day may read it, so the close screen cannot show another
// counter's money.
func (s *CloseService) Day(
	ctx context.Context, tenantID, branchID, actorID, cashDayID string,
) (CashDay, CashTotal, error) {
	if s == nil || s.Store == nil {
		return CashDay{}, CashTotal{}, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	id := strings.TrimSpace(cashDayID)
	if tenant == "" || branch == "" || actor == "" || id == "" {
		return CashDay{}, CashTotal{}, fmt.Errorf("%w: tenant, branch, cashier and day are required", ErrClose)
	}
	if !validUUID(actor) {
		return CashDay{}, CashTotal{}, fmt.Errorf("%w: the cashier id must be a UUID", ErrClose)
	}
	day, err := s.Store.FindCashDayByID(ctx, tenant, branch, id)
	if err != nil {
		return CashDay{}, CashTotal{}, err
	}
	if day.CollectorID != actor {
		return CashDay{}, CashTotal{}, fmt.Errorf("%w: day owner %s", ErrNotCollector, day.CollectorID)
	}
	cash, err := s.Store.CashTotal(ctx, tenant, branch, day.ID, day.BusinessDate)
	if err != nil {
		return CashDay{}, CashTotal{}, err
	}
	return day, cash, nil
}

// PendingHandovers lists the slips that wait for the receiver's count.
func (s *CloseService) PendingHandovers(
	ctx context.Context, tenantID, branchID string, permissions []string,
) ([]StoredHandover, error) {
	if s == nil || s.Store == nil {
		return nil, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, fmt.Errorf("%w: tenant and branch are required", ErrClose)
	}
	return s.Store.ListPendingHandovers(ctx, tenant, branch, permissions)
}

// Close reads the day, checks the shift cash and stores the slip.
func (s *CloseService) Close(
	ctx context.Context, tenantID, branchID, actorID, idempotencyKey string, in CloseRequest,
) (StoredHandover, error) {
	if s == nil || s.Store == nil {
		return StoredHandover{}, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	key := strings.TrimSpace(idempotencyKey)
	counter := strings.TrimSpace(in.CounterCode)
	if tenant == "" || branch == "" || actor == "" || key == "" || counter == "" {
		return StoredHandover{}, fmt.Errorf("%w: tenant, branch, cashier, counter and key are required", ErrClose)
	}
	if in.BusinessDate.IsZero() {
		return StoredHandover{}, fmt.Errorf("%w: the business date is required", ErrCloseDate)
	}

	day, err := s.Store.FindCashDay(ctx, tenant, branch, counter, in.BusinessDate)
	if err != nil {
		return StoredHandover{}, err
	}
	if !validUUID(actor) {
		return StoredHandover{}, fmt.Errorf("%w: the cashier id must be a UUID", ErrClose)
	}
	if day.CollectorID != actor {
		return StoredHandover{}, fmt.Errorf("%w: day owner %s", ErrNotCollector, day.CollectorID)
	}
	if currency := strings.ToUpper(strings.TrimSpace(in.Currency)); currency != "" && currency != day.Currency {
		return StoredHandover{}, fmt.Errorf("%w: currency %s, the day is %s", ErrClose, currency, day.Currency)
	}
	if day.State != "open" {
		// A retry that arrives after the close committed must still see its own
		// slip, not "the day is closed".
		existing, findErr := s.Store.FindHandoverByKey(ctx, tenant, branch, key)
		if findErr == nil {
			if existing.CashDayID != day.ID {
				return StoredHandover{}, fmt.Errorf("%w: %s", ErrCloseConflict, key)
			}
			existing.Created = false
			existing.VerificationCode = ""
			return existing, nil
		}
		if !errors.Is(findErr, ErrHandoverAbsent) {
			return StoredHandover{}, findErr
		}
		return StoredHandover{}, fmt.Errorf("%w: state %s", ErrDayNotOpen, day.State)
	}
	cash, err := s.Store.CashTotal(ctx, tenant, branch, day.ID, in.BusinessDate)
	if err != nil {
		return StoredHandover{}, err
	}
	if cash.UnlinkedCount > 0 {
		return StoredHandover{}, fmt.Errorf("%w: %d payments, %d minor unlinked",
			ErrUnlinkedCash, cash.UnlinkedCount, cash.UnlinkedMinor)
	}
	if in.CashReceivedMinor != nil && *in.CashReceivedMinor != cash.LinkedMinor {
		return StoredHandover{}, fmt.Errorf("%w: client %d, ledger %d",
			ErrCashMismatch, *in.CashReceivedMinor, cash.LinkedMinor)
	}

	// Expenses come from the expense table, never from one number in the body.
	// A pending approval blocks the close so the figure cannot change later.
	expenses, err := s.Store.CloseableExpenses(ctx, tenant, branch, day.ID)
	if err != nil {
		return StoredHandover{}, err
	}
	if expenses.PendingCount > 0 {
		return StoredHandover{}, fmt.Errorf("%w: %d expense(s) wait for approval",
			ErrExpensePending, expenses.PendingCount)
	}

	zone, err := s.Store.BranchTimezone(ctx, tenant, branch)
	if err != nil {
		return StoredHandover{}, err
	}
	plan, err := PlanSlip(SlipInput{
		BranchID:          branch,
		CounterCode:       counter,
		CollectorID:       day.CollectorID,
		BusinessDate:      in.BusinessDate,
		Today:             s.now().In(branchLocation(zone)),
		Currency:          day.Currency,
		OpeningFloatMinor: in.OpeningFloatMinor,
		CashReceivedMinor: cash.LinkedMinor,
		ExpensesMinor:     expenses.ApprovedMinor,
	})
	if err != nil {
		return StoredHandover{}, err
	}
	return s.Store.InsertHandover(ctx, tenant, branch, actor, key, plan, day.ID)
}

// Reopen returns a closed day to open with a reason. The dedicated cash.reopen
// permission is checked by the route; the reason is required here because a
// correction without one cannot be reviewed.
func (s *CloseService) Reopen(
	ctx context.Context, tenantID, branchID, actorID, cashDayID, idempotencyKey string, in ReopenRequest,
) (CashDay, error) {
	if s == nil || s.Store == nil {
		return CashDay{}, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	id := strings.TrimSpace(cashDayID)
	key := strings.TrimSpace(idempotencyKey)
	reason := strings.TrimSpace(in.Reason)
	if tenant == "" || branch == "" || actor == "" || id == "" || key == "" {
		return CashDay{}, fmt.Errorf("%w: tenant, branch, actor, day and key are required", ErrClose)
	}
	if !validUUID(actor) {
		return CashDay{}, fmt.Errorf("%w: the actor id must be a UUID", ErrClose)
	}
	if len([]rune(reason)) < 4 {
		return CashDay{}, ErrReopenReason
	}
	approver := strings.TrimSpace(in.ApprovedBy)
	if in.DualControl {
		// The policy says a second person is required. The database repeats this
		// rule on the audit event, so a route bug cannot store a single-person
		// reopen.
		if !validUUID(approver) || approver == actor {
			return CashDay{}, ErrDualControl
		}
	}
	return s.Store.ReopenCashDay(ctx, tenant, branch, actor, id, reason, key, approver)
}

// VerifyCode answers yes or no for a printed handover code. It compares the code
// with the stored hash and never returns the code again.
func (s *CloseService) VerifyCode(
	ctx context.Context, tenantID, branchID, slipNo, code string,
) (bool, error) {
	if s == nil || s.Store == nil {
		return false, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	slip := strings.TrimSpace(slipNo)
	value := strings.TrimSpace(code)
	if tenant == "" || branch == "" {
		return false, fmt.Errorf("%w: tenant and branch are required", ErrClose)
	}
	if slip == "" || value == "" {
		return false, fmt.Errorf("%w: slip number and code are required", ErrClose)
	}
	return s.Store.HandoverCodeMatches(ctx, tenant, branch, slip, value)
}

// ExpensePhoto is one evidence image for a photo-required category.
type ExpensePhoto struct {
	ContentType string
	Bytes       []byte
}

// ExpenseRequest is one drawer expense the cashier records.
type ExpenseRequest struct {
	CategoryID  string
	AmountMinor int64
	Note        string
	PhotoFileID string
}

// Categories lists the active drawer expense categories of a branch.
func (s *CloseService) Categories(
	ctx context.Context, tenantID, branchID string,
) ([]ExpenseCategory, error) {
	if s == nil || s.Store == nil {
		return nil, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, fmt.Errorf("%w: tenant and branch are required", ErrClose)
	}
	return s.Store.ExpenseCategories(ctx, tenant, branch)
}

// Expenses reads the drawer expenses of one cash day.
func (s *CloseService) Expenses(
	ctx context.Context, tenantID, branchID, cashDayID string,
) ([]StoredExpense, error) {
	if s == nil || s.Store == nil {
		return nil, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	day := strings.TrimSpace(cashDayID)
	if tenant == "" || branch == "" || day == "" {
		return nil, fmt.Errorf("%w: tenant, branch and day are required", ErrClose)
	}
	return s.Store.ListExpenses(ctx, tenant, branch, day)
}

// AddExpense records one expense on an open day. The idempotency key makes a
// retry harmless; the store and the database enforce the category rules.
func (s *CloseService) AddExpense(
	ctx context.Context, tenantID, branchID, actorID, cashDayID, idempotencyKey string, in ExpenseRequest,
) (StoredExpense, error) {
	if s == nil || s.Store == nil {
		return StoredExpense{}, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	day := strings.TrimSpace(cashDayID)
	key := strings.TrimSpace(idempotencyKey)
	if tenant == "" || branch == "" || actor == "" || day == "" || key == "" {
		return StoredExpense{}, fmt.Errorf("%w: tenant, branch, actor, day and key are required", ErrClose)
	}
	if in.AmountMinor <= 0 {
		return StoredExpense{}, ErrExpenseAmount
	}
	return s.Store.InsertExpense(ctx, tenant, branch, actor, day, key, ExpenseInput{
		CategoryID:  in.CategoryID,
		AmountMinor: in.AmountMinor,
		Note:        in.Note,
		PhotoFileID: in.PhotoFileID,
	})
}

// UploadExpensePhoto stores one evidence photo and returns its file id. The
// server rule stays the authority: the database refuses an expense that names
// no stored photo when its category requires one.
func (s *CloseService) UploadExpensePhoto(
	ctx context.Context, tenantID, branchID, actorID string, in ExpensePhoto, idempotencyKey string,
) (string, error) {
	if s == nil || s.Store == nil {
		return "", ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	if tenant == "" || branch == "" || actor == "" {
		return "", fmt.Errorf("%w: tenant, branch and uploader are required", ErrClose)
	}
	if len(in.Bytes) == 0 || len(in.Bytes) > 5<<20 {
		return "", ErrPhotoSize
	}
	// Sniff the bytes, not the declared type: the stored evidence must be an
	// image whatever header the client sent. The database repeats the rule.
	contentType := http.DetectContentType(in.Bytes)
	switch contentType {
	case "image/jpeg", "image/png", "image/webp":
	default:
		return "", ErrPhotoType
	}
	return s.Store.InsertExpensePhoto(ctx, tenant, branch, actor, contentType, in.Bytes, idempotencyKey)
}

// ReadExpensePhoto reads one stored photo of the branch. The route checks that
// the caller may read expenses; the query scopes the row to tenant and branch.
func (s *CloseService) ReadExpensePhoto(
	ctx context.Context, tenantID, branchID, photoID string,
) (string, []byte, error) {
	if s == nil || s.Store == nil {
		return "", nil, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	id := strings.TrimSpace(photoID)
	if tenant == "" || branch == "" || id == "" {
		return "", nil, fmt.Errorf("%w: tenant, branch and photo are required", ErrClose)
	}
	return s.Store.ExpensePhoto(ctx, tenant, branch, id)
}

// Approvers lists the active users of the branch for the second-person picker.
// It does not replace the server and database checks; it only makes the choice
// easy to get right.
func (s *CloseService) Approvers(
	ctx context.Context, tenantID, branchID string,
) ([]CashApprover, error) {
	if s == nil || s.Store == nil {
		return nil, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, fmt.Errorf("%w: tenant and branch are required", ErrClose)
	}
	return s.Store.ListApprovers(ctx, tenant, branch)
}

// PendingExpenses lists the branch's above-cap expenses that still wait for a
// decision. It is the supervisor's list, not the cashier's own day.
func (s *CloseService) PendingExpenses(
	ctx context.Context, tenantID, branchID string,
) ([]StoredExpense, error) {
	if s == nil || s.Store == nil {
		return nil, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, fmt.Errorf("%w: tenant and branch are required", ErrClose)
	}
	return s.Store.ListPendingExpenses(ctx, tenant, branch)
}

// History reads the closed and disputed days for an auditor. It never writes.
func (s *CloseService) History(
	ctx context.Context, tenantID, branchID string, permissions []string,
) ([]CashDayHistory, error) {
	if s == nil || s.Store == nil {
		return nil, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	if tenant == "" || branch == "" {
		return nil, fmt.Errorf("%w: tenant and branch are required", ErrClose)
	}
	return s.Store.CashDayHistory(ctx, tenant, branch, permissions)
}

// DecideExpense stores a second person's approval or rejection of an expense.
func (s *CloseService) DecideExpense(
	ctx context.Context, tenantID, branchID, actorID, expenseID, decision, reason string,
) (StoredExpense, error) {
	if s == nil || s.Store == nil {
		return StoredExpense{}, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	id := strings.TrimSpace(expenseID)
	value := strings.ToLower(strings.TrimSpace(decision))
	note := strings.TrimSpace(reason)
	if tenant == "" || branch == "" || actor == "" || id == "" {
		return StoredExpense{}, fmt.Errorf("%w: tenant, branch, actor and expense are required", ErrClose)
	}
	if value != "approved" && value != "rejected" {
		return StoredExpense{}, fmt.Errorf("%w: %q", ErrExpenseDecided, decision)
	}
	if value == "rejected" && len([]rune(note)) < 4 {
		return StoredExpense{}, ErrExpenseReason
	}
	return s.Store.DecideExpense(ctx, tenant, branch, actor, id, value, note)
}

// Receive reads the stored slip and stores the receiver's count.
func (s *CloseService) Receive(
	ctx context.Context, tenantID, branchID, actorID, idempotencyKey, handoverID string,
	permissions []string, in ReceiveRequest,
) (StoredReceipt, error) {
	if s == nil || s.Store == nil {
		return StoredReceipt{}, ErrCloseStore
	}
	tenant := strings.TrimSpace(tenantID)
	branch := strings.TrimSpace(branchID)
	actor := strings.TrimSpace(actorID)
	key := strings.TrimSpace(idempotencyKey)
	id := strings.TrimSpace(handoverID)
	if tenant == "" || branch == "" || actor == "" || key == "" || id == "" {
		return StoredReceipt{}, fmt.Errorf("%w: tenant, branch, receiver, handover and key are required", ErrClose)
	}

	slip, err := s.Store.FindHandover(ctx, tenant, branch, id)
	if err != nil {
		return StoredReceipt{}, err
	}
	// The closer can never receive, whatever code they hold. Check it before the
	// printed code so the refusal names the real reason.
	if slip.ClosedBy == actor {
		return StoredReceipt{}, ErrClosePerson
	}
	// The printed code proves the receiver holds the slip. Without it the receipt
	// would name a token subject that nobody verified as the second person.
	code := strings.TrimSpace(in.VerificationCode)
	if code == "" {
		return StoredReceipt{}, ErrReceiptCode
	}
	matches, err := s.Store.HandoverCodeMatches(ctx, tenant, branch, slip.SlipNo, code)
	if err != nil {
		return StoredReceipt{}, err
	}
	if !matches {
		return StoredReceipt{}, ErrReceiptCode
	}
	plan, err := PlanReceipt(ReceiptInput{
		ClosedBy:       slip.ClosedBy,
		ReceivedBy:     actor,
		Currency:       slip.Currency,
		ExpectedMinor:  slip.TotalMinor,
		CountedMinor:   in.CountedMinor,
		VarianceReason: in.VarianceReason,
		Outcome:        in.Outcome,
	})
	if err != nil {
		return StoredReceipt{}, err
	}
	return s.Store.InsertHandoverReceipt(ctx, tenant, branch, actor, key, id, permissions, plan)
}
