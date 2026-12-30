// HTTP routes for fees: generate and read vouchers, and post a reversal.
//
// Every route takes the tenant from the verified principal, never from the
// body. The branch is checked against the token's branch list as well as
// policy.Decide, and a platform principal cannot call a tenant route. Money is
// passed and returned in integer minor units only.
package fees

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"campuscore/server/internal/customisation_studio"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/money"
	"campuscore/server/internal/policy"
)

const (
	maxBodyBytes = 512 << 10

	// ActionVoucherRead reads a stored voucher and its breakdown.
	ActionVoucherRead = "fees.voucher.read"
	// ActionVoucherGenerate builds and saves the monthly vouchers.
	ActionVoucherGenerate = "fees.voucher.generate"
	// ActionReversalPost posts a compensating reversal.
	ActionReversalPost = "fees.reversal.post"
)

// VoucherStore is the part of the database the voucher routes need.
type VoucherStore interface {
	Save(ctx context.Context, tenantID, branchID, actorID string, vouchers []Voucher) (SaveResult, error)
	List(ctx context.Context, tenantID, branchID string, period Period) ([]StoredVoucher, error)
	Get(ctx context.Context, tenantID, branchID, key string) (StoredVoucher, error)
}

// DocumentNumberIssuer allocates the next saved setup voucher number.
type DocumentNumberIssuer interface {
	NextDocumentNumber(ctx context.Context, tenantID, branchID, actorID, kind string) (string, error)
}

// SetupConfigReader reads the saved branch setup configuration.
type SetupConfigReader interface {
	Config(ctx context.Context, tenantID, branchID string) (customisationstudio.Config, error)
}

// Server mounts the fee routes.
type Server struct {
	Vouchers  VoucherStore
	Reversals *ReversalService
	// Voids mounts the receipt void request routes when set (C-35).
	Voids *VoidServer
	// Numbers allocates saved voucher numbers; Setup reads the late-fee rule.
	Numbers DocumentNumberIssuer
	Setup   SetupConfigReader
	Now     func() time.Time
	log     *slog.Logger
}

// NewServer requires a voucher store. A nil reversal service answers 503 on
// the reversal route instead of storing an unplanned reversal.
func NewServer(vouchers VoucherStore, reversals *ReversalService, logger *slog.Logger) (*Server, error) {
	if vouchers == nil {
		return nil, errors.New("fees: a voucher store is required")
	}
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{Vouchers: vouchers, Reversals: reversals, log: logger}, nil
}

// Mount registers the routes on the API mux.
func (s *Server) Mount(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/fees/vouchers", s.generate)
	mux.HandleFunc("GET /v1/fees/vouchers", s.list)
	mux.HandleFunc("GET /v1/fees/vouchers/{branchId}/{period}/{studentId}", s.get)
	mux.HandleFunc("POST /v1/fees/reversals", s.reverse)
	if s.Voids != nil && s.Voids.Service != nil {
		s.Voids.Mount(mux)
	}
}

type headRequest struct {
	Code        string `json:"code"`
	Name        string `json:"name"`
	Class       string `json:"class"`
	AmountMinor int64  `json:"amountMinor"`
}

type siblingRequest struct {
	SecondPercent int `json:"secondPercent"`
	ThirdPercent  int `json:"thirdPercent"`
}

type concessionRequest struct {
	Kind            string `json:"kind"`
	Percent         int    `json:"percent"`
	FixedMinor      int64  `json:"fixedMinor"`
	CapMinor        int64  `json:"capMinor"`
	FixedCurrency   string `json:"fixedCurrency"`
	CapCurrencyCode string `json:"capCurrency"`
}

type planRequest struct {
	ID                 string              `json:"id"`
	Version            int                 `json:"version"`
	Currency           string              `json:"currency"`
	Cycle              string              `json:"cycle"`
	Heads              []headRequest       `json:"heads"`
	Siblings           siblingRequest      `json:"siblings"`
	Concessions        []concessionRequest `json:"concessions"`
	MaxDiscountPercent int                 `json:"maxDiscountPercent"`
}

type studentRequest struct {
	ID           string   `json:"id"`
	Class        string   `json:"class"`
	SiblingIndex int      `json:"siblingIndex"`
	JoinedOn     string   `json:"joinedOn"`
	LeftOn       string   `json:"leftOn"`
	Concessions  []string `json:"concessions"`
}

type generateRequest struct {
	BranchID string           `json:"branchId"`
	Period   string           `json:"period"`
	DueOn    string           `json:"dueOn"`
	Plan     planRequest      `json:"plan"`
	Students []studentRequest `json:"students"`
}

type lineView struct {
	Code        string `json:"code"`
	Name        string `json:"name"`
	AmountMinor int64  `json:"amountMinor"`
}

type discountView struct {
	Kind        string `json:"kind"`
	AmountMinor int64  `json:"amountMinor"`
}

type voucherView struct {
	ID             string         `json:"id,omitempty"`
	Key            string         `json:"key"`
	Number         string         `json:"number,omitempty"`
	StudentID      string         `json:"studentId"`
	Period         string         `json:"period"`
	Currency       string         `json:"currency"`
	DueOn          string         `json:"dueOn,omitempty"`
	Lines          []lineView     `json:"lines"`
	Discounts      []discountView `json:"discounts"`
	GrossMinor     int64          `json:"grossMinor"`
	DiscountMinor  int64          `json:"discountTotalMinor"`
	LateFeeMinor   int64          `json:"lateFeeMinor,omitempty"`
	TotalMinor     int64          `json:"totalMinor"`
	PostedAt       string         `json:"postedAt,omitempty"`
	DetailsMissing bool           `json:"detailsMissing,omitempty"`
}

type reversalView struct {
	ID          string `json:"id"`
	Key         string `json:"key"`
	OriginalKey string `json:"originalKey"`
	StudentID   string `json:"studentId"`
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
	Reason      string `json:"reason"`
	PostedAt    string `json:"postedAt"`
	Replayed    bool   `json:"replayed"`
}

func (s *Server) generate(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionVoucherGenerate)
	if !ok {
		return
	}
	var body generateRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	period, err := ParsePeriodKey(body.Period)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_period", "period must be YYYY-MM.")
		return
	}

	plan, err := buildPlan(tenant, branch, body.Plan)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_plan", err.Error())
		return
	}
	students, err := buildStudents(body.Students)
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_student", err.Error())
		return
	}
	var dueOn time.Time
	if strings.TrimSpace(body.DueOn) != "" {
		dueOn, err = time.Parse("2006-01-02", strings.TrimSpace(body.DueOn))
		if err != nil {
			writeProblem(w, http.StatusBadRequest, "invalid_due_date", "dueOn must be YYYY-MM-DD.")
			return
		}
	}

	var lateFee customisationstudio.LateFeeRule
	if s.Setup != nil {
		cfg, cfgErr := s.Setup.Config(r.Context(), tenant, branch)
		if cfgErr != nil {
			s.fail(w, cfgErr)
			return
		}
		lateFee = cfg.LateFee
	}
	now := time.Now().UTC()
	if s.Now != nil {
		now = s.Now().UTC()
	}
	run, err := Generate(RunInput{
		Plan: plan, Period: period, Students: students, DueOn: dueOn,
		LateFee: lateFee, AsOf: now,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	if len(run.Vouchers) == 0 {
		writeJSON(w, http.StatusOK, map[string]any{
			"created": []voucherView{}, "existing": []voucherView{},
			"skippedZero": 0, "skipped": run.Skipped,
		})
		return
	}
	if s.Numbers != nil {
		for i := range run.Vouchers {
			v := &run.Vouchers[i]
			if v.Total.Minor == 0 {
				continue
			}
			existing, getErr := s.Vouchers.Get(r.Context(), tenant, branch, v.Key)
			if getErr == nil && (existing.Key != "" || existing.ID != "") {
				continue
			}
			if getErr != nil && !errors.Is(getErr, ErrVoucher) {
				s.fail(w, getErr)
				return
			}
			number, numErr := s.Numbers.NextDocumentNumber(
				r.Context(), tenant, branch, subject(r), customisationstudio.NumberingVoucher,
			)
			if numErr != nil {
				s.fail(w, numErr)
				return
			}
			v.Number = number
		}
	}
	saved, err := s.Vouchers.Save(r.Context(), tenant, branch, subject(r), run.Vouchers)
	if err != nil {
		s.fail(w, err)
		return
	}
	created := make([]voucherView, 0, len(saved.Created))
	for _, v := range saved.Created {
		created = append(created, storedView(v))
	}
	existing := make([]voucherView, 0, len(saved.Existing))
	for _, v := range saved.Existing {
		existing = append(existing, storedView(v))
	}
	status := http.StatusOK
	if len(created) > 0 {
		status = http.StatusCreated
	}
	writeJSON(w, status, map[string]any{
		"created": created, "existing": existing,
		"skippedZero": saved.SkippedZero, "skipped": run.Skipped,
	})
}

func (s *Server) list(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionVoucherRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.URL.Query().Get("branchId"))
	if !ok {
		return
	}
	period, err := ParsePeriodKey(r.URL.Query().Get("period"))
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_period", "period must be YYYY-MM.")
		return
	}
	rows, err := s.Vouchers.List(r.Context(), tenant, branch, period)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := make([]voucherView, 0, len(rows))
	for _, v := range rows {
		out = append(out, storedView(v))
	}
	writeJSON(w, http.StatusOK, map[string]any{"vouchers": out})
}

func (s *Server) get(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionVoucherRead)
	if !ok {
		return
	}
	branch, ok := branchScope(w, r, r.PathValue("branchId"))
	if !ok {
		return
	}
	period, err := ParsePeriodKey(r.PathValue("period"))
	if err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_period", "period must be YYYY-MM.")
		return
	}
	student := strings.TrimSpace(r.PathValue("studentId"))
	if student == "" {
		writeProblem(w, http.StatusBadRequest, "invalid_student", "studentId is required.")
		return
	}
	key := VoucherKey(tenant, branch, period, student)
	stored, err := s.Vouchers.Get(r.Context(), tenant, branch, key)
	if errors.Is(err, ErrVoucher) {
		writeProblem(w, http.StatusNotFound, "voucher_not_found",
			"No voucher exists for that student and period.")
		return
	}
	if err != nil {
		s.fail(w, err)
		return
	}
	writeJSON(w, http.StatusOK, storedView(stored))
}

type reverseRequest struct {
	BranchID   string `json:"branchId"`
	Key        string `json:"key"`
	Reason     string `json:"reason"`
	ApprovedBy string `json:"approvedBy"`
}

func (s *Server) reverse(w http.ResponseWriter, r *http.Request) {
	tenant, ok := authorize(w, r, ActionReversalPost)
	if !ok {
		return
	}
	if s.Reversals == nil || s.Reversals.Store == nil {
		writeProblem(w, http.StatusServiceUnavailable, "reversal_not_configured",
			"Reversals are not configured on this server.")
		return
	}
	var body reverseRequest
	if !decode(w, r, &body) {
		return
	}
	branch, ok := branchScope(w, r, body.BranchID)
	if !ok {
		return
	}
	result, err := s.Reversals.Reverse(r.Context(), tenant, branch, subject(r), ReverseInput{
		Key: body.Key, Reason: body.Reason, ApprovedBy: body.ApprovedBy,
	})
	if err != nil {
		s.fail(w, err)
		return
	}
	status := http.StatusCreated
	if !result.Created {
		w.Header().Set("Idempotent-Replayed", "true")
	}
	writeJSON(w, status, reversalView{
		ID: result.ID, Key: result.Key, OriginalKey: result.OriginalKey,
		StudentID: result.StudentID, AmountMinor: result.AmountMinor,
		Currency: result.Currency, Reason: result.Reason,
		PostedAt: result.PostedAt.UTC().Format(time.RFC3339), Replayed: !result.Created,
	})
}

// ParsePeriodKey reads "YYYY-MM" into a billing period.
func ParsePeriodKey(raw string) (Period, error) {
	value := strings.TrimSpace(raw)
	parsed, err := time.Parse("2006-01", value)
	if err != nil || len(value) != 7 {
		return Period{}, fmt.Errorf("%w: %q", ErrPeriod, raw)
	}
	return NewPeriod(parsed.Year(), parsed.Month())
}

func buildPlan(tenant, branch string, in planRequest) (Plan, error) {
	heads := make([]Head, 0, len(in.Heads))
	for _, h := range in.Heads {
		heads = append(heads, Head{
			Code: h.Code, Name: h.Name, Class: h.Class,
			Amount: money.Money{Minor: h.AmountMinor, Currency: in.Currency},
		})
	}
	concessions := make([]Concession, 0, len(in.Concessions))
	for _, c := range in.Concessions {
		fixedCurrency := firstNonEmpty(c.FixedCurrency, in.Currency)
		capCurrency := firstNonEmpty(c.CapCurrencyCode, in.Currency)
		concessions = append(concessions, Concession{
			Kind: c.Kind, Percent: c.Percent,
			Fixed: money.Money{Minor: c.FixedMinor, Currency: fixedCurrency},
			Cap:   money.Money{Minor: c.CapMinor, Currency: capCurrency},
		})
	}
	return Plan{
		ID: in.ID, TenantID: tenant, BranchID: branch, Version: in.Version,
		Currency: in.Currency, Cycle: in.Cycle, Heads: heads,
		Siblings: SiblingRule{
			SecondPercent: in.Siblings.SecondPercent,
			ThirdPercent:  in.Siblings.ThirdPercent,
		},
		Concessions:        concessions,
		MaxDiscountPercent: in.MaxDiscountPercent,
	}, nil
}

func buildStudents(in []studentRequest) ([]Student, error) {
	out := make([]Student, 0, len(in))
	for _, s := range in {
		student := Student{ID: s.ID, Class: s.Class, SiblingIndex: s.SiblingIndex, Concessions: s.Concessions}
		if strings.TrimSpace(s.JoinedOn) != "" {
			joined, err := time.Parse("2006-01-02", strings.TrimSpace(s.JoinedOn))
			if err != nil {
				return nil, fmt.Errorf("student %s: joinedOn must be YYYY-MM-DD", s.ID)
			}
			student.JoinedOn = &joined
		}
		if strings.TrimSpace(s.LeftOn) != "" {
			left, err := time.Parse("2006-01-02", strings.TrimSpace(s.LeftOn))
			if err != nil {
				return nil, fmt.Errorf("student %s: leftOn must be YYYY-MM-DD", s.ID)
			}
			student.LeftOn = &left
		}
		out = append(out, student)
	}
	return out, nil
}

func storedView(v StoredVoucher) voucherView {
	lines := make([]lineView, 0, len(v.Lines))
	for _, l := range v.Lines {
		lines = append(lines, lineView{Code: l.Code, Name: l.Name, AmountMinor: l.Amount.Minor})
	}
	discounts := make([]discountView, 0, len(v.Discounts))
	for _, d := range v.Discounts {
		discounts = append(discounts, discountView{Kind: d.Kind, AmountMinor: d.Amount.Minor})
	}
	view := voucherView{
		ID: v.ID, Key: v.Key, Number: v.Number, StudentID: v.StudentID, Currency: v.Amount.Currency,
		Lines: lines, Discounts: discounts, TotalMinor: v.Amount.Minor,
		DetailsMissing: v.DetailsMissing,
	}
	// A gross and a discount total are only known for a freshly generated
	// voucher; a stored one keeps the net amount and its lines.
	for _, l := range v.Lines {
		view.GrossMinor += l.Amount.Minor
		if l.Code == LateFeeLineCode {
			view.LateFeeMinor += l.Amount.Minor
		}
	}
	for _, d := range v.Discounts {
		view.DiscountMinor += d.Amount.Minor
	}
	if len(v.Lines) == 0 {
		view.GrossMinor = v.Amount.Minor
	}
	if !v.PostedAt.IsZero() {
		view.PostedAt = v.PostedAt.UTC().Format(time.RFC3339)
	}
	if key := strings.Split(v.Key, "/"); len(key) == 4 {
		view.Period = key[2]
	}
	return view
}

func subject(r *http.Request) string {
	if p := httpx.PrincipalFrom(r.Context()); p != nil {
		return strings.TrimSpace(p.Subject)
	}
	return ""
}

// authorize checks authentication, tenant scope, branch scope and the
// permission. A platform principal cannot call a tenant money route.
func authorize(w http.ResponseWriter, r *http.Request, action string) (string, bool) {
	tenant, _, ok := authorizeAction(w, r, action)
	return tenant, ok
}

// authorizeAny allows a route that several roles read for different reasons,
// such as an expense list read by the cashier and by an auditor. Every action
// still goes through policy.Decide; this only says any one of them is enough.
func authorizeAny(w http.ResponseWriter, r *http.Request, actions ...string) (string, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return "", false
	}
	for _, action := range actions {
		decision := policy.Decide(
			&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
			action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
		)
		if decision.Allow {
			return p.TenantID, true
		}
	}
	writeProblem(w, http.StatusForbidden, "forbidden", "You do not have permission for this action.")
	return "", false
}

// authorizeAction is authorize plus the full policy decision. A route that acts
// on a high-risk action needs decision.DualControl, not only allow/deny.
func authorizeAction(w http.ResponseWriter, r *http.Request, action string) (string, policy.Decision, bool) {
	p := httpx.PrincipalFrom(r.Context())
	if p == nil {
		writeProblem(w, http.StatusUnauthorized, "unauthenticated", "Authentication is required.")
		return "", policy.Decision{}, false
	}
	if p.Platform || strings.TrimSpace(p.TenantID) == "" {
		writeProblem(w, http.StatusForbidden, "tenant_scope", "A tenant token is required.")
		return "", policy.Decision{}, false
	}
	decision := policy.Decide(
		&policy.Principal{Subject: p.Subject, TenantID: p.TenantID, Permissions: p.Permissions},
		action, policy.Resource{TenantID: p.TenantID}, policy.Entitlements{}, "",
	)
	if !decision.Allow {
		writeProblem(w, http.StatusForbidden, decision.Reason, "You do not have permission for this action.")
		return "", decision, false
	}
	return p.TenantID, decision, true
}

// branchScope validates the requested branch against the token's branch list.
// A token without a list is tenant-wide; a list is authoritative.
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

func decode(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(io.LimitReader(r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		writeProblem(w, http.StatusBadRequest, "invalid_request", "Body must be a JSON object with known fields.")
		return false
	}
	return true
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if strings.TrimSpace(v) != "" {
			return v
		}
	}
	return ""
}

func (s *Server) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrPeriod):
		writeProblem(w, http.StatusBadRequest, "invalid_period", err.Error())
	case errors.Is(err, ErrOriginalNotFound):
		writeProblem(w, http.StatusNotFound, "entry_not_found", "The entry to reverse does not exist in this branch.")
	case errors.Is(err, ErrVoucher):
		writeProblem(w, http.StatusBadRequest, "invalid_voucher", err.Error())
	case errors.Is(err, ErrDetailsMissing):
		writeProblem(w, http.StatusUnprocessableEntity, "voucher_details_missing",
			"This voucher was saved without its breakdown, so it cannot be reprinted.")
	case errors.Is(err, ErrStudent), errors.Is(err, ErrPlan), errors.Is(err, ErrConcession),
		errors.Is(err, ErrDuplicateStudent), errors.Is(err, ErrOverflow), errors.Is(err, ErrLateFee):
		writeProblem(w, http.StatusBadRequest, "invalid_fee_data", err.Error())
	case errors.Is(err, ErrReversalReason):
		writeProblem(w, http.StatusBadRequest, "reason_required", "A reversal needs a reason.")
	case errors.Is(err, ErrReversalApproval):
		writeProblem(w, http.StatusConflict, "approval_required", "This amount needs a second approver.")
	case errors.Is(err, ErrReversalApprover):
		writeProblem(w, http.StatusForbidden, "approver_is_cashier", "The approver cannot be the cashier.")
	case errors.Is(err, ErrReversalOriginal), errors.Is(err, ErrReversalAmount):
		writeProblem(w, http.StatusConflict, "not_reversible", err.Error())
	case errors.Is(err, ErrReversal), errors.Is(err, ErrReversalConflict):
		writeProblem(w, http.StatusConflict, "invalid_reversal", err.Error())
	case errors.Is(err, ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_scope", "tenant, branch and actor are required.")
	case errors.Is(err, customisationstudio.ErrStore):
		writeProblem(w, http.StatusServiceUnavailable, "setup_readiness_not_configured", "The setup readiness service is not configured on this server.")
	case errors.Is(err, customisationstudio.ErrInvalid), errors.Is(err, customisationstudio.ErrScope):
		writeProblem(w, http.StatusBadRequest, "invalid_request", err.Error())
	default:
		s.log.Error("fee route failure", "error", err)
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
