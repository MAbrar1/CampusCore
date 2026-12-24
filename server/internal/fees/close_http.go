// HTTP routes for the cash close and handover (MON-06).
//
// The tenant comes from the verified principal and the branch from the token's
// list. The cash total comes from the ledger; a device figure is only compared.
// The verification code is returned once, when the slip is created, because the
// database keeps only its hash.
package fees

import (
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
)

// maxPhotoBytes limits one evidence photo. The database repeats the limit.
const maxPhotoBytes = 5 << 20

const (
	// ActionCashOpen opens a counter for a business date. The documented cash.close
	// permission covers opening, counting and closing the cashier's own day.
	ActionCashOpen = "cash.close"
	// ActionCashClose raises a handover slip for one cash day.
	ActionCashClose = "cash.close"
	// ActionCashReceive records the second person's count of a slip and checks a
	// printed verification code.
	ActionCashReceive = "cash.receive"
	// ActionCashReopen returns a closed day to open with a reason. It is a
	// separate, senior permission.
	ActionCashReopen = "cash.reopen"
	// ActionCashExpense records and reads drawer expenses for the cashier's day.
	ActionCashExpense = "cash.close"
	// ActionCashExpenseDecide approves or rejects an above-cap expense. It is a
	// second person's act, so it needs its own permission. The code matches
	// docs/architecture/ROLES_AND_PERMISSIONS.md and the role table in the
	// identity package; a different spelling would deny the documented holders.
	ActionCashExpenseDecide = "cash.approve_expense"
	// ActionCashHistory reads closed and disputed days with their variances and
	// receipt approvers. It is read-only and an auditor holds it.
	ActionCashHistory = "cash.history"
)

// CashServer mounts the cash-day routes.
type CashServer struct {
	Service *CloseService
	log     *slog.Logger
}

// NewCashServer needs a close store. The clock is the wall clock.
func NewCashServer(store CloseStore, logger *slog.Logger) (*CashServer, error) {
	if store == nil {
		return nil, ErrCloseStore
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &CashServer{Service: &CloseService{Store: store}, log: logger}, nil
}

// Mount registers the routes on the API mux.
func (s *CashServer) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/cash/days", s.open)
	mux.HandleFunc("GET /v1/cash/days/{cashDayId}", s.day)
	mux.HandleFunc("POST /v1/cash/days/{cashDayId}/reopen", s.reopen)
	mux.HandleFunc("GET /v1/cash/handovers", s.handovers)
	mux.HandleFunc("POST /v1/cash/handovers", s.close)
	mux.HandleFunc("POST /v1/cash/handovers/verify-code", s.verifyCode)
	mux.HandleFunc("POST /v1/cash/handovers/{handoverId}/receive", s.receive)
	mux.HandleFunc("GET /v1/cash/expense-categories", s.expenseCategories)
	mux.HandleFunc("GET /v1/cash/days/{cashDayId}/expenses", s.expenses)
	mux.HandleFunc("POST /v1/cash/days/{cashDayId}/expenses", s.addExpense)
	mux.HandleFunc("POST /v1/cash/expenses/{expenseId}/decision", s.decideExpense)
	mux.HandleFunc("GET /v1/cash/expenses/pending", s.pendingExpenses)
	mux.HandleFunc("POST /v1/cash/expense-photos", s.uploadExpensePhoto)
	mux.HandleFunc("GET /v1/cash/expense-photos/{photoId}", s.readExpensePhoto)
	mux.HandleFunc("GET /v1/cash/approvers", s.approvers)
	mux.HandleFunc("GET /v1/cash/days", s.history)
}

type openRequest struct {
	BranchID          string `json:"branchId"`
	CounterCode       string `json:"counterCode"`
	BusinessDate      string `json:"businessDate"`
	Currency          string `json:"currency"`
	OpeningFloatMinor int64  `json:"openingFloatMinor"`
}

type dayView struct {
	ID                string `json:"id"`
	BranchID          string `json:"branchId"`
	CounterCode       string `json:"counterCode"`
	BusinessDate      string `json:"businessDate"`
	Currency          string `json:"currency"`
	OpeningFloatMinor int64  `json:"openingFloatMinor"`
	State             string `json:"state"`
	CollectorID       string `json:"collectorId"`
	OpenedAt          string `json:"openedAt"`
	Replayed          bool   `json:"replayed"`
}

// dayCashView is the close screen's read: the day plus the cash the ledger
// links to it. The device never computes the expected figure itself.
type dayCashView struct {
	dayView
	LedgerCashMinor int64 `json:"ledgerCashMinor"`
	UnlinkedCount   int   `json:"unlinkedCount"`
	UnlinkedMinor   int64 `json:"unlinkedMinor"`
}

type handoverListView struct {
	Items []handoverView `json:"items"`
}

type closeRequest struct {
	BranchID       string `json:"branchId"`
	CounterCode    string `json:"counterCode"`
	BusinessDate   string `json:"businessDate"`
	Currency       string `json:"currency"`
	IdempotencyKey string `json:"idempotencyKey"`

	OpeningFloatMinor int64 `json:"openingFloatMinor"`
	// Expenses are read from the expense table, not from the body. A client
	// figure is not part of this request.
	CashReceivedMinor *int64 `json:"cashReceivedMinor"`
}

type reopenRequest struct {
	BranchID       string `json:"branchId"`
	IdempotencyKey string `json:"idempotencyKey"`
	Reason         string `json:"reason"`
	// ApprovedBy is the second person. The policy marks cash.reopen as a
	// high-risk action, so the route requires it.
	ApprovedBy string `json:"approvedBy"`
}

type verifyCodeRequest struct {
	BranchID string `json:"branchId"`
	SlipNo   string `json:"slipNo"`
	Code     string `json:"code"`
}

type verifyCodeView struct {
	Valid bool `json:"valid"`
}

type receiveRequest struct {
	BranchID         string `json:"branchId"`
	IdempotencyKey   string `json:"idempotencyKey"`
	CountedMinor     int64  `json:"countedMinor"`
	VarianceReason   string `json:"varianceReason"`
	Outcome          string `json:"outcome"`
	VerificationCode string `json:"verificationCode"`
}

type addExpenseRequest struct {
	BranchID       string `json:"branchId"`
	IdempotencyKey string `json:"idempotencyKey"`
	CategoryID     string `json:"categoryId"`
	AmountMinor    int64  `json:"amountMinor"`
	Note           string `json:"note"`
	PhotoFileID    string `json:"photoFileId"`
}

type expenseDecisionRequest struct {
	BranchID string `json:"branchId"`
	Decision string `json:"decision"`
	Reason   string `json:"reason"`
}

type expenseCategoryView struct {
	ID               string `json:"id"`
	Name             string `json:"name"`
	NameUR           string `json:"nameUr,omitempty"`
	PerEntryCapMinor *int64 `json:"perEntryCapMinor,omitempty"`
	RequiresPhoto    bool   `json:"requiresPhoto"`
}

type expenseView struct {
	ID             string `json:"id"`
	CashDayID      string `json:"cashDayId"`
	CounterCode    string `json:"counterCode,omitempty"`
	BusinessDate   string `json:"businessDate,omitempty"`
	CategoryID     string `json:"categoryId,omitempty"`
	CategoryLabel  string `json:"categoryLabel"`
	AmountMinor    int64  `json:"amountMinor"`
	Currency       string `json:"currency"`
	Note           string `json:"note,omitempty"`
	NeedsApproval  bool   `json:"needsApproval"`
	PhotoFileID    string `json:"photoFileId,omitempty"`
	EnteredBy      string `json:"enteredBy"`
	EnteredAt      string `json:"enteredAt"`
	Decision       string `json:"decision,omitempty"`
	DecisionReason string `json:"decisionReason,omitempty"`
	DecidedBy      string `json:"decidedBy,omitempty"`
}

// cashHistoryView is one closed or disputed day for the auditor's read.
type cashHistoryView struct {
	CashDayID     string `json:"cashDayId"`
	CounterCode   string `json:"counterCode"`
	BusinessDate  string `json:"businessDate"`
	Currency      string `json:"currency"`
	State         string `json:"state"`
	SlipNo        string `json:"slipNo,omitempty"`
	ClosedBy      string `json:"closedBy,omitempty"`
	ClosedAt      string `json:"closedAt,omitempty"`
	TotalMinor    int64  `json:"totalMinor"`
	CountedMinor  int64  `json:"countedMinor"`
	VarianceMinor int64  `json:"varianceMinor"`
	Outcome       string `json:"outcome,omitempty"`
	Reason        string `json:"reason,omitempty"`
	ApproverID    string `json:"approverId,omitempty"`
	ApproverName  string `json:"approverName,omitempty"`
}

type handoverView struct {
	ID                string `json:"id"`
	SlipNo            string `json:"slipNo"`
	CashDayID         string `json:"cashDayId"`
	BranchID          string `json:"branchId"`
	BusinessDate      string `json:"businessDate"`
	CounterCode       string `json:"counterCode"`
	Currency          string `json:"currency"`
	OpeningFloatMinor int64  `json:"openingFloatMinor"`
	CashReceivedMinor int64  `json:"cashReceivedMinor"`
	ExpensesMinor     int64  `json:"expensesMinor"`
	TotalMinor        int64  `json:"totalMinor"`
	ClosedBy          string `json:"closedBy"`
	ClosedAt          string `json:"closedAt"`
	VerificationCode  string `json:"verificationCode,omitempty"`
	Replayed          bool   `json:"replayed"`
}

type receiptView struct {
	ID            string `json:"id"`
	HandoverID    string `json:"handoverId"`
	ReceivedBy    string `json:"receivedBy"`
	ApproverID    string `json:"approverId"`
	Currency      string `json:"currency"`
	CountedMinor  int64  `json:"countedMinor"`
	ExpectedMinor int64  `json:"expectedMinor"`
	VarianceMinor int64  `json:"varianceMinor"`
	Outcome       string `json:"outcome"`
	Reason        string `json:"reason,omitempty"`
	ReceivedAt    string `json:"receivedAt"`
	Replayed      bool   `json:"replayed"`
}

func (s *CashServer) open(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashOpen)
	if !ok {
		return
	}
	var body openRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	date, err := time.Parse(time.DateOnly, strings.TrimSpace(body.BusinessDate))
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_business_date",
			"businessDate must be YYYY-MM-DD.")
		return
	}

	day, created, err := s.Service.Open(r.Context(), tenant, branch, subject(r), OpenDayRequest{
		CounterCode:       body.CounterCode,
		BusinessDate:      date,
		Currency:          body.Currency,
		OpeningFloatMinor: body.OpeningFloatMinor,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if !created {
		status = http.StatusOK
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, status, dayView{
		ID: day.ID, BranchID: branch, CounterCode: day.CounterCode,
		BusinessDate: day.BusinessDate.Format(time.DateOnly), Currency: day.Currency,
		OpeningFloatMinor: day.OpeningFloatMinor, State: day.State,
		CollectorID: day.CollectorID,
		OpenedAt:    day.OpenedAt.UTC().Format(time.RFC3339), Replayed: !created,
	})
}

func (s *CashServer) day(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashClose)
	if !ok {
		return
	}
	id := strings.TrimSpace(r.PathValue("cashDayId"))
	if id == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_day", "cashDayId is required.")
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	day, cash, err := s.Service.Day(r.Context(), tenant, branch, subject(r), id)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, dayCashView{
		dayView: dayView{
			ID: day.ID, BranchID: branch, CounterCode: day.CounterCode,
			BusinessDate: day.BusinessDate.Format(time.DateOnly), Currency: day.Currency,
			OpeningFloatMinor: day.OpeningFloatMinor, State: day.State,
			CollectorID: day.CollectorID,
			OpenedAt:    day.OpenedAt.UTC().Format(time.RFC3339),
		},
		LedgerCashMinor: cash.LinkedMinor,
		UnlinkedCount:   cash.UnlinkedCount,
		UnlinkedMinor:   cash.UnlinkedMinor,
	})
}

func (s *CashServer) reopen(w http.ResponseWriter, r *http.Request) {
	tenant, decision, ok := authorizeAction(w, r, ActionCashReopen)
	if !ok {
		return
	}
	var body reopenRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	id := strings.TrimSpace(r.PathValue("cashDayId"))
	if id == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_day", "cashDayId is required.")
		return
	}
	if strings.TrimSpace(body.IdempotencyKey) == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_key", "idempotencyKey is required.")
		return
	}
	dy, err := s.Service.Reopen(r.Context(), tenant, branch, subject(r), id,
		body.IdempotencyKey, ReopenRequest{
			Reason:      body.Reason,
			ApprovedBy:  body.ApprovedBy,
			DualControl: decision.DualControl,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, dayView{
		ID: dy.ID, BranchID: branch, CounterCode: dy.CounterCode,
		BusinessDate: dy.BusinessDate.Format(time.DateOnly), Currency: dy.Currency,
		OpeningFloatMinor: dy.OpeningFloatMinor, State: dy.State,
		CollectorID: dy.CollectorID,
		OpenedAt:    dy.OpenedAt.UTC().Format(time.RFC3339),
	})
}

// verifyCode answers yes or no for a printed code. It needs cash.receive: the
// second person verifies the slip, and the code is never returned again.
func (s *CashServer) verifyCode(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashReceive)
	if !ok {
		return
	}
	var body verifyCodeRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	valid, err := s.Service.VerifyCode(r.Context(), tenant, branch, body.SlipNo, body.Code)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, verifyCodeView{Valid: valid})
}

// handovers lists the slips that wait for a count. It needs cash.receive: the
// list exists for the second person, not for the cashier who raised the slip.
func (s *CashServer) handovers(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashReceive)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	slips, err := s.Service.PendingHandovers(r.Context(), tenant, branch, tokenPermissions(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	items := make([]handoverView, 0, len(slips))
	for _, slip := range slips {
		items = append(items, handoverViewOf(slip))
	}
	writeJSON(w, http.StatusOK, handoverListView{Items: items})
}

func (s *CashServer) close(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashClose)
	if !ok {
		return
	}
	var body closeRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	if strings.TrimSpace(body.IdempotencyKey) == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_key", "idempotencyKey is required.")
		return
	}
	date, err := time.Parse(time.DateOnly, strings.TrimSpace(body.BusinessDate))
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_business_date",
			"businessDate must be YYYY-MM-DD.")
		return
	}

	result, err := s.Service.Close(r.Context(), tenant, branch, subject(r), body.IdempotencyKey,
		CloseRequest{
			CounterCode:       body.CounterCode,
			BusinessDate:      date,
			Currency:          body.Currency,
			OpeningFloatMinor: body.OpeningFloatMinor,
			CashReceivedMinor: body.CashReceivedMinor,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if !result.Created {
		status = http.StatusOK
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, status, handoverViewOf(result))
}

func (s *CashServer) receive(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashReceive)
	if !ok {
		return
	}
	var body receiveRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	if strings.TrimSpace(body.IdempotencyKey) == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_key", "idempotencyKey is required.")
		return
	}
	handover := strings.TrimSpace(r.PathValue("handoverId"))
	if handover == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_handover", "handoverId is required.")
		return
	}

	result, err := s.Service.Receive(r.Context(), tenant, branch, subject(r), body.IdempotencyKey,
		handover, tokenPermissions(r), ReceiveRequest{
			CountedMinor:     body.CountedMinor,
			VarianceReason:   body.VarianceReason,
			Outcome:          body.Outcome,
			VerificationCode: body.VerificationCode,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if !result.Created {
		status = http.StatusOK
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, status, receiptViewOf(result))
}

// expenseCategories lists the active drawer expense categories of the branch.
func (s *CashServer) expenseCategories(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashExpense)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	categories, err := s.Service.Categories(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	items := make([]expenseCategoryView, 0, len(categories))
	for _, c := range categories {
		items = append(items, expenseCategoryView{
			ID: c.ID, Name: c.Name, NameUR: c.NameUR,
			PerEntryCapMinor: c.PerEntryCapMinor, RequiresPhoto: c.RequiresPhoto,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

// expenses lists the drawer expenses of one day. The cashier reads it for the
// open day; an auditor reads it from the history screen, so either permission is
// enough.
func (s *CashServer) expenses(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorizeAny(w, r, ActionCashExpense, ActionCashHistory)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	day := strings.TrimSpace(r.PathValue("cashDayId"))
	if day == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_day", "cashDayId is required.")
		return
	}
	items, err := s.Service.Expenses(r.Context(), tenant, branch, day)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]expenseView, 0, len(items))
	for _, e := range items {
		out = append(out, expenseViewOf(e))
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": out})
}

// addExpense records one drawer expense on an open day.
func (s *CashServer) addExpense(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashExpense)
	if !ok {
		return
	}
	var body addExpenseRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	day := strings.TrimSpace(r.PathValue("cashDayId"))
	if day == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_day", "cashDayId is required.")
		return
	}
	if strings.TrimSpace(body.IdempotencyKey) == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_key", "idempotencyKey is required.")
		return
	}
	expense, err := s.Service.AddExpense(r.Context(), tenant, branch, subject(r), day,
		body.IdempotencyKey, ExpenseRequest{
			CategoryID: body.CategoryID, AmountMinor: body.AmountMinor,
			Note: body.Note, PhotoFileID: body.PhotoFileID,
		})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, expenseViewOf(expense))
}

// decideExpense records the second person's approval or rejection.
func (s *CashServer) decideExpense(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashExpenseDecide)
	if !ok {
		return
	}
	var body expenseDecisionRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	id := strings.TrimSpace(r.PathValue("expenseId"))
	if id == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_expense", "expenseId is required.")
		return
	}
	expense, err := s.Service.DecideExpense(r.Context(), tenant, branch, subject(r), id,
		body.Decision, body.Reason)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, expenseViewOf(expense))
}

func expenseViewOf(e StoredExpense) expenseView {
	return expenseView{
		ID: e.ID, CashDayID: e.CashDayID, CategoryID: e.CategoryID,
		CategoryLabel: e.CategoryLabel, AmountMinor: e.AmountMinor, Currency: e.Currency,
		CounterCode: e.CounterCode, BusinessDate: e.BusinessDate,
		Note: e.Note, NeedsApproval: e.NeedsApproval, PhotoFileID: e.PhotoFileID,
		EnteredBy: e.EnteredBy,
		EnteredAt: e.EnteredAt.UTC().Format(time.RFC3339), Decision: e.Decision,
		DecisionReason: e.DecisionReason, DecidedBy: e.DecidedBy,
	}
}

// tokenPermissions returns the verified token's permissions. The receipt table's
// policy checks cash.receive, so the store needs the claim, not a boolean.
func tokenPermissions(r *http.Request) []string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return p.Permissions
	}
	return nil
}

func handoverViewOf(h StoredHandover) handoverView {
	return handoverView{
		ID: h.ID, SlipNo: h.SlipNo, CashDayID: h.CashDayID, BranchID: h.BranchID,
		BusinessDate: h.BusinessDate.Format(time.DateOnly), CounterCode: h.CounterCode,
		Currency: h.Currency, OpeningFloatMinor: h.OpeningFloatMinor,
		CashReceivedMinor: h.CashReceivedMinor, ExpensesMinor: h.ExpensesMinor,
		TotalMinor: h.TotalMinor, ClosedBy: h.ClosedBy,
		ClosedAt:         h.ClosedAt.UTC().Format(time.RFC3339),
		VerificationCode: h.VerificationCode, Replayed: !h.Created,
	}
}

func receiptViewOf(rc StoredReceipt) receiptView {
	return receiptView{
		ID: rc.ID, HandoverID: rc.HandoverID, ReceivedBy: rc.ReceivedBy,
		ApproverID: rc.ApproverID,
		Currency:   rc.Currency, CountedMinor: rc.CountedMinor,
		ExpectedMinor: rc.ExpectedMinor, VarianceMinor: rc.VarianceMinor,
		Outcome: rc.Outcome, Reason: rc.Reason,
		ReceivedAt: rc.ReceivedAt.UTC().Format(time.RFC3339), Replayed: !rc.Created,
	}
}

// pendingExpenses lists the above-cap expenses of the branch that wait for a
// decision. The supervisor screen reads it; the cashier's own day is not the
// place to approve it.
func (s *CashServer) pendingExpenses(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashExpenseDecide)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.PendingExpenses(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]expenseView, 0, len(items))
	for _, e := range items {
		out = append(out, expenseViewOf(e))
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": out})
}

// uploadExpensePhoto stores one evidence photo. The body is the image itself;
// the content type says which formats are accepted.
func (s *CashServer) uploadExpensePhoto(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashExpense)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, maxPhotoBytes)
	data, err := io.ReadAll(r.Body)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "photo_invalid", "The photo is too large.")
		return
	}
	contentType := strings.ToLower(strings.TrimSpace(r.Header.Get("Content-Type")))
	if index := strings.IndexByte(contentType, ';'); index >= 0 {
		contentType = strings.TrimSpace(contentType[:index])
	}
	// The client may send the expense's idempotency key, so a retry after a lost
	// reply returns the same photo row instead of storing it twice.
	key := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	id, err := s.Service.UploadExpensePhoto(r.Context(), tenant, branch, subject(r),
		ExpensePhoto{ContentType: contentType, Bytes: data}, key)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"fileId": id})
}

// readExpensePhoto returns the stored evidence image. An approver or an auditor
// may open it from the approval list or the history screen.
func (s *CashServer) readExpensePhoto(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorizeAny(w, r, ActionCashExpense, ActionCashExpenseDecide, ActionCashHistory)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	id := strings.TrimSpace(r.PathValue("photoId"))
	if id == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_photo", "photoId is required.")
		return
	}
	contentType, data, err := s.Service.ReadExpensePhoto(r.Context(), tenant, branch, id)
	if err != nil {
		s.fail(w, err)
		return
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Content-Length", fmt.Sprintf("%d", len(data)))
	w.Header().Set("Cache-Control", "private, max-age=300")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

// approvers lists the active users of the branch for the second-person picker.
func (s *CashServer) approvers(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashReopen)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	rows, err := s.Service.Approvers(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	items := make([]approverView, 0, len(rows))
	for _, a := range rows {
		items = append(items, approverView{ID: a.ID, DisplayName: a.DisplayName})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

type approverView struct {
	ID          string `json:"id"`
	DisplayName string `json:"displayName"`
}

// history lists the closed and disputed days of the branch for an auditor. It
// never writes and never returns a verification code.
func (s *CashServer) history(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionCashHistory)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.History(r.Context(), tenant, branch, tokenPermissions(r))
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]cashHistoryView, 0, len(items))
	for _, h := range items {
		view := cashHistoryView{
			CashDayID: h.CashDayID, CounterCode: h.CounterCode,
			BusinessDate: h.BusinessDate, Currency: h.Currency, State: h.State,
			SlipNo: h.SlipNo, ClosedBy: h.ClosedBy,
			TotalMinor: h.TotalMinor, CountedMinor: h.CountedMinor,
			VarianceMinor: h.VarianceMinor, Outcome: h.Outcome,
			Reason: h.Reason, ApproverID: h.ApproverID, ApproverName: h.ApproverName,
		}
		if !h.ClosedAt.IsZero() {
			view.ClosedAt = h.ClosedAt.UTC().Format(time.RFC3339)
		}
		out = append(out, view)
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": out})
}

func (s *CashServer) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrCloseStore):
		writeProblem(w, http.StatusServiceUnavailable, "cash_not_configured",
			"The cash day routes are not configured on this server.")
	case errors.Is(err, ErrCloseDate):
		writeProblem(w, http.StatusBadRequest, "invalid_business_date", err.Error())
	case errors.Is(err, ErrCloseAmount), errors.Is(err, ErrCloseTotal), errors.Is(err, ErrClose):
		writeProblem(w, http.StatusBadRequest, "invalid_close", err.Error())
	case errors.Is(err, ErrNoCashDay):
		writeProblem(w, http.StatusConflict, "cash_day_required",
			"Open the cash day for that counter and date before closing it.")
	case errors.Is(err, ErrDayNotOpen), errors.Is(err, ErrAlreadyClosed):
		writeProblem(w, http.StatusConflict, "cash_day_closed",
			"This cash day is already closed.")
	case errors.Is(err, ErrUnlinkedCash):
		writeProblem(w, http.StatusConflict, "unlinked_cash", err.Error())
	case errors.Is(err, ErrCashMismatch):
		writeProblem(w, http.StatusConflict, "cash_total_mismatch",
			"The cash total you sent does not match the ledger. Refresh and try again.")
	case errors.Is(err, ErrClosePerson):
		writeProblem(w, http.StatusForbidden, "receiver_is_closer",
			"The person who closed the day cannot receive it.")
	case errors.Is(err, ErrCloseVariance):
		writeProblem(w, http.StatusBadRequest, "variance_reason_required",
			"A difference between counted and expected cash needs a reason.")
	case errors.Is(err, ErrCloseOutcome):
		writeProblem(w, http.StatusConflict, "outcome_mismatch",
			"The outcome does not match the counted amount.")
	case errors.Is(err, ErrCloseConflict):
		writeProblem(w, http.StatusConflict, "close_conflict", err.Error())
	case errors.Is(err, ErrHandoverAbsent):
		writeProblem(w, http.StatusNotFound, "handover_not_found",
			"No handover slip with that id exists in this branch.")
	case errors.Is(err, ErrAlreadyHanded):
		writeProblem(w, http.StatusConflict, "already_received",
			"This slip was already received.")
	case errors.Is(err, ErrDayOwned):
		writeProblem(w, http.StatusConflict, "cash_day_owned",
			"Another cashier already opened that counter for that date.")
	case errors.Is(err, ErrNotCollector):
		writeProblem(w, http.StatusForbidden, "not_the_collector",
			"Only the cashier who opened the day can close it.")
	case errors.Is(err, ErrReceiptInvalid):
		writeProblem(w, http.StatusConflict, "receipt_rejected", err.Error())
	case errors.Is(err, ErrReopenReason):
		writeProblem(w, http.StatusBadRequest, "reopen_reason_required",
			"Write a short reason for reopening the day.")
	case errors.Is(err, ErrNotReopenable):
		writeProblem(w, http.StatusConflict, "cash_day_not_reopenable",
			"Only a closed or disputed day can be reopened.")
	case errors.Is(err, ErrExpensePending):
		writeProblem(w, http.StatusConflict, "expense_pending",
			"An expense still waits for approval. Approve or reject it before the close.")
	case errors.Is(err, ErrExpenseCategory):
		writeProblem(w, http.StatusBadRequest, "expense_category_invalid",
			"That expense category is not active in this branch.")
	case errors.Is(err, ErrExpensePhoto):
		writeProblem(w, http.StatusBadRequest, "expense_photo_required",
			"This expense category needs a photo.")
	case errors.Is(err, ErrExpenseAmount):
		writeProblem(w, http.StatusBadRequest, "invalid_expense_amount",
			"An expense needs a positive amount.")
	case errors.Is(err, ErrExpenseReason):
		writeProblem(w, http.StatusBadRequest, "expense_reason_required",
			"A rejected expense needs a reason.")
	case errors.Is(err, ErrExpenseSelfDecide):
		writeProblem(w, http.StatusForbidden, "approver_is_entrant",
			"The person who entered the expense cannot approve or reject it.")
	case errors.Is(err, ErrExpenseDecided):
		writeProblem(w, http.StatusConflict, "expense_already_decided",
			"This expense already has a different decision.")
	case errors.Is(err, ErrExpenseAbsent):
		writeProblem(w, http.StatusNotFound, "expense_not_found",
			"No expense with that id exists in this branch.")
	case errors.Is(err, ErrReceiptCode):
		writeProblem(w, http.StatusForbidden, "verification_code_mismatch",
			"The printed code does not match this slip.")
	case errors.Is(err, ErrDualControl):
		writeProblem(w, http.StatusForbidden, "dual_control_required",
			"A second, different person must approve this reopen.")
	case errors.Is(err, ErrPhotoType), errors.Is(err, ErrPhotoSize):
		writeProblem(w, http.StatusBadRequest, "photo_invalid", err.Error())
	case errors.Is(err, ErrPhotoAbsent):
		writeProblem(w, http.StatusNotFound, "photo_not_found",
			"No expense photo with that id exists in this branch.")
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "tenant, branch and cashier are required.")
	default:
		s.log.Error("cash route failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}
