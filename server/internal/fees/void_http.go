// HTTP routes for receipt void requests (C-35).
//
// Three steps stay three calls: request (POST .../requests), decision
// (POST .../decisions) and the ledger reversal written by the service on
// approval. The full trail and report are read from GET .../voids.
package fees

import (
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
)

// ActionVoidRequest lets a cashier request a void. Approval still needs the
// reversal permission and the server policy, so a request alone changes nothing.
const ActionVoidRequest = "fees.void.request"

// VoidServer mounts the void request routes next to the voucher and reversal routes.
type VoidServer struct {
	Service *VoidService
	log     *slog.Logger
}

func NewVoidServer(service *VoidService, logger *slog.Logger) *VoidServer {
	if logger == nil {
		logger = slog.Default()
	}
	return &VoidServer{Service: service, log: logger}
}

func (s *VoidServer) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/fees/voids/requests", s.request)
	mux.HandleFunc("POST /v1/fees/voids/decisions", s.decide)
	mux.HandleFunc("GET /v1/fees/voids", s.list)
}

type voidRequestInput struct {
	BranchID   string `json:"branchId"`
	ReceiptKey string `json:"receiptKey"`
	Reason     string `json:"reason"`
}

type voidDecisionBody struct {
	BranchID  string `json:"branchId"`
	RequestID string `json:"requestId"`
	Decision  string `json:"decision"`
	Reason    string `json:"reason"`
}

type voidRequestView struct {
	ID             string `json:"id"`
	ReceiptKey     string `json:"receiptKey"`
	StudentID      string `json:"studentId,omitempty"`
	AmountMinor    int64  `json:"amountMinor"`
	Currency       string `json:"currency,omitempty"`
	Reason         string `json:"reason"`
	RequestedBy    string `json:"requestedBy"`
	RequestedAt    string `json:"requestedAt"`
	State          string `json:"state"`
	DecidedBy      string `json:"decidedBy,omitempty"`
	DecisionReason string `json:"decisionReason,omitempty"`
	DecidedAt      string `json:"decidedAt,omitempty"`
	ReversalKey    string `json:"reversalKey,omitempty"`
	ReversalID     string `json:"reversalId,omitempty"`
}

type voidUserView struct {
	UserID        string `json:"userId"`
	Count         int    `json:"count"`
	ApprovedCount int    `json:"approvedCount"`
	Flagged       bool   `json:"flagged"`
}

type voidReasonView struct {
	Reason string `json:"reason"`
	Count  int    `json:"count"`
}

type voidReportView struct {
	Total             int              `json:"total"`
	Pending           int              `json:"pending"`
	Approved          int              `json:"approved"`
	Rejected          int              `json:"rejected"`
	VoidedMinor       int64            `json:"voidedMinor"`
	ByUser            []voidUserView   `json:"byUser"`
	ByReason          []voidReasonView `json:"byReason"`
	FlaggedUsers      []string         `json:"flaggedUsers"`
	FlagThreshold     int              `json:"flagThreshold"`
	WindowDays        int              `json:"windowDays"`
	OwnerApprovalOnly bool             `json:"ownerApprovalOnly"`
}

func (s *VoidServer) request(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionVoidRequest)
	if !ok {
		return
	}
	var body voidRequestInput
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	req, err := s.Service.Request(r.Context(), tenant, branch, subject(r), VoidRequestInput{
		ReceiptKey: body.ReceiptKey, Reason: body.Reason,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, voidView(req))
}

func (s *VoidServer) decide(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionReversalPost)
	if !ok {
		return
	}
	var body voidDecisionBody
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	approve, err := ParseVoidDecision(body.Decision)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_decision", "decision must be approve or reject.")
		return
	}
	approver := VoidApprover{UserID: subject(r)}
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		approver.Roles = p.Roles
		approver.PlatformSuperAdmin = p.Platform || hasRole(p.Roles, "super_admin")
	}
	req, err := s.Service.Decide(r.Context(), tenant, branch, approver, body.RequestID, approve, body.Reason)
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, voidView(req))
}

type voidListView struct {
	Items  []voidRequestView `json:"items"`
	Report voidReportView    `json:"report"`
}

func (s *VoidServer) list(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionVoucherRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	items, err := s.Service.List(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	report, err := s.Service.Report(r.Context(), tenant, branch)
	if err != nil {
		s.fail(w, err)
		return
	}
	views := make([]voidRequestView, 0, len(items))
	for _, item := range items {
		views = append(views, voidView(item))
	}
	byUser := make([]voidUserView, 0, len(report.ByUser))
	for _, row := range report.ByUser {
		byUser = append(byUser, voidUserView(row))
	}
	byReason := make([]voidReasonView, 0, len(report.ByReason))
	for _, row := range report.ByReason {
		byReason = append(byReason, voidReasonView(row))
	}
	flagged := report.FlaggedUsers
	if flagged == nil {
		flagged = []string{}
	}
	writeJSON(w, http.StatusOK, voidListView{
		Items: views,
		Report: voidReportView{
			Total: report.Total, Pending: report.Pending, Approved: report.Approved,
			Rejected: report.Rejected, VoidedMinor: report.VoidedMinor,
			ByUser: byUser, ByReason: byReason, FlaggedUsers: flagged,
			FlagThreshold: report.FlagThreshold, WindowDays: report.WindowDays,
			OwnerApprovalOnly: report.OwnerApprovalOnly,
		},
	})
}

func (s *VoidServer) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrVoidReason), errors.Is(err, ErrVoidRejectReason):
		writeProblem(w, http.StatusBadRequest, "reason_required", "A void needs a reason.")
	case errors.Is(err, ErrVoidDecision):
		writeProblem(w, http.StatusBadRequest, "invalid_decision", "decision must be approve or reject.")
	case errors.Is(err, ErrVoidNotFound), errors.Is(err, ErrOriginalNotFound):
		writeProblem(w, http.StatusNotFound, "void_not_found", "The receipt or void request does not exist in this branch.")
	case errors.Is(err, ErrVoidSelfDecision):
		writeProblem(w, http.StatusForbidden, "approver_is_requester", "The approver cannot be the person who requested the void.")
	case errors.Is(err, ErrVoidApproverRole):
		writeProblem(w, http.StatusForbidden, "approver_role", "Only the Owner or Super Admin may approve this void.")
	case errors.Is(err, ErrVoidAlreadyDecided):
		writeProblem(w, http.StatusConflict, "already_decided", "This void request already has a decision.")
	case errors.Is(err, ErrVoid), errors.Is(err, ErrScope), errors.Is(err, ErrReversalOriginal),
		errors.Is(err, ErrReversalReason), errors.Is(err, ErrReversalAmount):
		writeProblem(w, http.StatusBadRequest, "invalid_void", err.Error())
	case errors.Is(err, ErrVoidStore), errors.Is(err, ErrVoidLedger), errors.Is(err, ErrReversalStore):
		writeProblem(w, http.StatusServiceUnavailable, "void_not_configured", "Void requests are not configured on this server.")
	default:
		s.log.Error("fee void route failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}

func voidView(req VoidRequest) voidRequestView {
	view := voidRequestView{
		ID: req.ID, ReceiptKey: req.ReceiptKey, StudentID: req.StudentID,
		AmountMinor: req.AmountMinor, Currency: req.Currency, Reason: req.Reason,
		RequestedBy: req.RequestedBy, State: req.State,
		DecidedBy: req.DecidedBy, DecisionReason: req.DecisionReason,
		ReversalKey: req.ReversalKey, ReversalID: req.ReversalID,
	}
	if !req.RequestedAt.IsZero() {
		view.RequestedAt = req.RequestedAt.UTC().Format(time.RFC3339)
	}
	if !req.DecidedAt.IsZero() {
		view.DecidedAt = req.DecidedAt.UTC().Format(time.RFC3339)
	}
	return view
}

func hasRole(roles []string, want string) bool {
	for _, raw := range roles {
		if strings.EqualFold(strings.TrimSpace(raw), want) {
			return true
		}
	}
	return false
}
