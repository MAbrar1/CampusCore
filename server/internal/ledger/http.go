// HTTP routes for the double-entry ledger: post a balanced journal, read one
// journal and read an account balance.
//
// The tenant comes from the verified principal. The branch is checked against
// the token's branch list. Amounts are integer minor units. A duplicate
// idempotency key returns the journal stored first, unchanged, so a retried
// post is safe.
package ledger

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/policy"
)

const (
	maxBodyBytes = 256 << 10

	// ActionPost posts a balanced journal.
	ActionPost = "ledger.post"
	// ActionRead reads a journal and an account balance.
	ActionRead = "ledger.read"
)

// PostingStore is the part of the database the routes need. PostgresStore
// satisfies it.
type PostingStore interface {
	Post(ctx context.Context, p Posting) (Posted, error)
	Get(ctx context.Context, tenantID, branchID, journalID string) (Posted, error)
	Balance(ctx context.Context, tenantID, branchID, accountID string, asOf time.Time) (int64, error)
}

// Server mounts the ledger routes.
type Server struct {
	Store PostingStore
	log   *slog.Logger
}

// NewServer requires a store.
func NewServer(store PostingStore, logger *slog.Logger) (*Server, error) {
	if store == nil {
		return nil, errors.New("ledger: a store is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Store: store, log: logger}, nil
}

// Mount registers the routes. A journal id is read by path; a balance takes the
// account id as a query parameter because an account is not a journal.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/ledger/journals", s.post)
	mux.HandleFunc("GET /v1/ledger/journals/{journalId}", s.get)
	mux.HandleFunc("GET /v1/ledger/balance", s.balance)
}

type lineRequest struct {
	AccountID   string `json:"accountId"`
	DebitMinor  int64  `json:"debitMinor"`
	CreditMinor int64  `json:"creditMinor"`
}

type postRequest struct {
	BranchID          string        `json:"branchId"`
	Currency          string        `json:"currency"`
	Memo              string        `json:"memo"`
	IdempotencyKey    string        `json:"idempotencyKey"`
	ReversesJournalID string        `json:"reversesJournalId"`
	Lines             []lineRequest `json:"lines"`
}

type lineView struct {
	LineNo      int    `json:"lineNo"`
	AccountID   string `json:"accountId"`
	DebitMinor  int64  `json:"debitMinor"`
	CreditMinor int64  `json:"creditMinor"`
}

type journalView struct {
	ID                string     `json:"id"`
	BranchID          string     `json:"branchId"`
	Currency          string     `json:"currency"`
	Memo              string     `json:"memo,omitempty"`
	PostedBy          string     `json:"postedBy"`
	IdempotencyKey    string     `json:"idempotencyKey"`
	ReversesJournalID string     `json:"reversesJournalId,omitempty"`
	PostedAt          string     `json:"postedAt"`
	Lines             []lineView `json:"lines"`
}

func view(p Posted) journalView {
	lines := make([]lineView, 0, len(p.Lines))
	for _, l := range p.Lines {
		lines = append(lines, lineView{
			LineNo: l.LineNo, AccountID: l.AccountID,
			DebitMinor: l.DebitMinor, CreditMinor: l.CreditMinor,
		})
	}
	return journalView{
		ID: p.ID, BranchID: p.BranchID, Currency: p.Currency, Memo: p.Memo,
		PostedBy: p.PostedBy, IdempotencyKey: p.IdempotencyKey,
		ReversesJournalID: p.ReversesJournalID,
		PostedAt:          p.PostedAt.UTC().Format(time.RFC3339), Lines: lines,
	}
}

func (s *Server) post(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionPost)
	if !ok {
		return
	}
	var body postRequest
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	lines := make([]PostingLine, 0, len(body.Lines))
	for _, l := range body.Lines {
		lines = append(lines, PostingLine{AccountID: l.AccountID, DebitMinor: l.DebitMinor, CreditMinor: l.CreditMinor})
	}
	journal, err := s.Store.Post(r.Context(), Posting{
		TenantID: tenant, BranchID: branch, PostedBy: subject(r),
		IdempotencyKey: body.IdempotencyKey, Currency: body.Currency,
		Memo: body.Memo, ReversesJournalID: body.ReversesJournalID, Lines: lines,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, view(journal))
}

func (s *Server) get(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	journal, err := s.Store.Get(r.Context(), tenant, branch, r.PathValue("journalId"))
	if errors.Is(err, ErrUnknown) {
		writeProblem(w, http.StatusNotFound, "journal_not_found", "No journal exists for that id in this branch.")
		return
	}
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, view(journal))
}

func (s *Server) balance(w http.ResponseWriter, r *http.Request) {
	tenant, ok := s.authorize(w, r, ActionRead)
	if !ok {
		return
	}
	query := r.URL.Query()
	branch, ok := branchScope(w, r, query.Get("branchId"))
	if !ok {
		return
	}
	account := strings.TrimSpace(query.Get("accountId"))
	if account == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_account", "accountId is required.")
		return
	}
	var asOf time.Time
	if raw := strings.TrimSpace(query.Get("asOf")); raw != "" {
		parsed, err := time.Parse(time.RFC3339, raw)
		if err != nil {
			writeProblem(w, http.StatusBadRequest, "invalid_as_of", "asOf must be RFC3339.")
			return
		}
		asOf = parsed
	}
	value, err := s.Store.Balance(r.Context(), tenant, branch, account, asOf)
	if err != nil {
		s.fail(w, err)
		return
	}
	payload := map[string]any{"accountId": account, "debitMinusCreditMinor": value}
	if !asOf.IsZero() {
		payload["asOf"] = asOf.UTC().Format(time.RFC3339)
	}
	writeJSON(w, http.StatusOK, payload)
}

func (s *Server) authorize(w http.ResponseWriter, r *http.Request, action string) (string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return "", false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return "", false
	}
	return p.TenantID, true
}

func branchScope(w http.ResponseWriter, r *http.Request, branchID string) (string, bool) {
	branch := strings.TrimSpace(branchID)
	if branch == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_branch", "branchId is required.")
		return "", false
	}
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Admin || len(p.Branches) == 0 {
		return branch, true
	}
	for _, allowed := range p.Branches {
		if strings.TrimSpace(allowed) == "*" || strings.EqualFold(allowed, branch) {
			return branch, true
		}
	}
	writeProblem(w, http.StatusForbidden, "branch_scope", "The token is not valid for this branch.")
	return "", false
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "tenant, branch, poster and idempotency key are required.")
	case errors.Is(err, ErrEmpty), errors.Is(err, ErrLine):
		writeProblem(w, http.StatusBadRequest, "invalid_line", err.Error())
	case errors.Is(err, ErrCurrency):
		writeProblem(w, http.StatusBadRequest, "invalid_currency", "currency must be a supported 3-letter code.")
	case errors.Is(err, ErrUnbalanced):
		writeProblem(w, http.StatusConflict, "unbalanced", "Debits and credits must be equal.")
	case errors.Is(err, ErrAccount):
		writeProblem(w, http.StatusBadRequest, "unknown_account", "An account id is invalid or not in this tenant.")
	case errors.Is(err, ErrUnknown):
		writeProblem(w, http.StatusNotFound, "journal_not_found", "The journal to reverse does not exist in this branch.")
	case errors.Is(err, ErrReversal), errors.Is(err, ErrReversed):
		writeProblem(w, http.StatusConflict, "invalid_reversal", err.Error())
	case errors.Is(err, ErrOverflow):
		writeProblem(w, http.StatusUnprocessableEntity, "amount_overflow", "The amount is too large.")
	default:
		s.log.Error("ledger route failure", "error", err)
		writeProblem(w, http.StatusInternalServerError, "internal_error", "The request could not be completed.")
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, status int, code, detail string) {
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"type": "about:blank", "title": http.StatusText(status),
		"status": status, "code": code, "detail": detail,
	})
}
