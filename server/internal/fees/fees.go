// Package fees builds monthly fee vouchers from a versioned fee plan.
//
// Every amount is an integer minor unit held in money.Money, so no step uses a
// float. The calculator is pure: the same input always gives the same voucher.
// A durable store makes the voucher key unique, so rerunning a period creates no
// duplicate.
package fees

import (
	"errors"
	"fmt"
	"math"
	"math/big"
	"strings"
	"time"

	"campuscore/server/internal/customisation_studio"
	"campuscore/server/internal/money"
)

var (
	ErrPlan             = errors.New("fees: invalid fee plan")
	ErrPeriod           = errors.New("fees: invalid billing period")
	ErrStudent          = errors.New("fees: invalid student")
	ErrDuplicateStudent = errors.New("fees: student appears twice in one run")
	ErrVoucher          = errors.New("fees: invalid voucher")
	ErrConcession       = errors.New("fees: invalid concession")
	ErrLateFee          = errors.New("fees: invalid late-fee rule")
	ErrOverflow         = errors.New("fees: amount overflow")
)

// LateFeeLineCode is the voucher line code used for an overdue late fee.
const LateFeeLineCode = "late_fee"

// Concession kinds understood by the calculator. Sibling discount comes from
// SiblingRule, not from this list.
const (
	KindSibling     = "sibling"
	KindStaffChild  = "staff_child"
	KindMerit       = "merit"
	KindHardship    = "hardship"
	KindScholarship = "scholarship"
	KindOrphan      = "orphan"
	KindHafiz       = "hafiz"
	KindNeed        = "need"
)

// Period is one billing month.
type Period struct {
	Year  int
	Month time.Month
}

// NewPeriod validates and returns a billing month.
func NewPeriod(year int, month time.Month) (Period, error) {
	p := Period{Year: year, Month: month}
	if err := p.validate(); err != nil {
		return Period{}, err
	}
	return p, nil
}

// Key is the stable period label used in idempotency keys: "2026-04".
func (p Period) Key() string {
	return fmt.Sprintf("%04d-%02d", p.Year, int(p.Month))
}

// Start is the first day of the period at 00:00 UTC.
func (p Period) Start() time.Time {
	return time.Date(p.Year, p.Month, 1, 0, 0, 0, 0, time.UTC)
}

// End is the last day of the period at 00:00 UTC.
func (p Period) End() time.Time {
	return p.Start().AddDate(0, 1, -1)
}

func (p Period) validate() error {
	if p.Year < 2000 || p.Year > 2200 || p.Month < time.January || p.Month > time.December {
		return fmt.Errorf("%w: %04d-%02d", ErrPeriod, p.Year, int(p.Month))
	}
	return nil
}

// Head is one billed item. An empty Class applies to every class; a set Class
// applies only to that class.
type Head struct {
	Code   string
	Name   string
	Class  string
	Amount money.Money
}

// SiblingRule is the automatic discount for the second and later child of one
// family. SiblingIndex on the student is 1 for the first child.
type SiblingRule struct {
	SecondPercent int
	ThirdPercent  int
}

// Concession is one approved discount rule. Exactly one of Percent and Fixed is
// used. Cap limits this rule's amount when it is set.
type Concession struct {
	Kind    string
	Percent int
	Fixed   money.Money
	Cap     money.Money
}

// Plan is a versioned monthly fee plan for one branch.
type Plan struct {
	ID          string
	TenantID    string
	BranchID    string
	Version     int
	Currency    string
	Cycle       string
	Heads       []Head
	Siblings    SiblingRule
	Concessions []Concession
	// MaxDiscountPercent caps the total discount. Zero means the gross amount
	// is the only cap.
	MaxDiscountPercent int
}

// Student is the fee-relevant part of one learner for a billing period.
type Student struct {
	ID           string
	Class        string
	SiblingIndex int
	JoinedOn     *time.Time
	LeftOn       *time.Time
	// Concessions lists the approved kinds for this student, for example
	// KindStaffChild. The sibling rule is applied automatically.
	Concessions []string
}

// Line is one billed head on a voucher.
type Line struct {
	Code   string
	Name   string
	Amount money.Money
}

// Discount is one applied discount on a voucher.
type Discount struct {
	Kind   string
	Amount money.Money
}

// Voucher is one monthly charge.
type Voucher struct {
	// Key is the idempotency key: tenant/branch/period/student.
	Key            string
	Number         string
	TenantID       string
	BranchID       string
	StudentID      string
	Period         Period
	PlanID         string
	PlanVersion    int
	Currency       string
	DueOn          time.Time
	Lines          []Line
	Discounts      []Discount
	Gross          money.Money
	DiscountTotal  money.Money
	Total          money.Money
	LateFee        money.Money
	LateFeePeriods int
}

// Skipped records a student who is not chargeable in the period.
type Skipped struct {
	StudentID string
	Reason    string
}

// RunInput is one monthly generation request.
type RunInput struct {
	Plan     Plan
	Period   Period
	Students []Student
	// DueOn is copied to every voucher. Zero means the 10th of the period.
	DueOn time.Time
	// LateFee applies the saved branch rule to a voucher whose due date and
	// grace days have passed by AsOf. A disabled rule changes nothing.
	LateFee customisationstudio.LateFeeRule
	AsOf    time.Time
}

// RunResult separates created vouchers from students who are not chargeable.
type RunResult struct {
	Vouchers []Voucher
	Skipped  []Skipped
}

// Generate validates the plan, then builds one voucher per chargeable student.
func Generate(in RunInput) (RunResult, error) {
	if err := in.Period.validate(); err != nil {
		return RunResult{}, err
	}
	if err := validatePlan(in.Plan); err != nil {
		return RunResult{}, err
	}
	due := dateOnly(in.DueOn)
	if in.DueOn.IsZero() {
		due = in.Period.Start().AddDate(0, 0, 9)
	}

	seen := make(map[string]bool, len(in.Students))
	var out RunResult
	for _, s := range in.Students {
		if err := validateStudent(s); err != nil {
			return RunResult{}, err
		}
		if seen[s.ID] {
			return RunResult{}, fmt.Errorf("%w: %s", ErrDuplicateStudent, s.ID)
		}
		seen[s.ID] = true

		days, ok := activeDays(in.Period, s)
		if !ok {
			out.Skipped = append(out.Skipped, Skipped{
				StudentID: s.ID,
				Reason:    "not enrolled during this period",
			})
			continue
		}
		voucher, err := buildVoucher(in.Plan, in.Period, s, days, due)
		if err != nil {
			return RunResult{}, err
		}
		voucher, err = applyLateFee(voucher, in.LateFee, in.AsOf)
		if err != nil {
			return RunResult{}, err
		}
		out.Vouchers = append(out.Vouchers, voucher)
	}
	return out, nil
}

func validatePlan(p Plan) error {
	if strings.TrimSpace(p.ID) == "" || strings.TrimSpace(p.TenantID) == "" || strings.TrimSpace(p.BranchID) == "" {
		return fmt.Errorf("%w: id, tenant and branch are required", ErrPlan)
	}
	if p.Version < 1 {
		return fmt.Errorf("%w: version must be >= 1", ErrPlan)
	}
	if !money.ValidCurrency(p.Currency) {
		return fmt.Errorf("%w: currency %q", ErrPlan, p.Currency)
	}
	if p.Cycle != "monthly" {
		return fmt.Errorf("%w: cycle %q is not monthly", ErrPlan, p.Cycle)
	}
	if len(p.Heads) == 0 {
		return fmt.Errorf("%w: at least one head is required", ErrPlan)
	}
	if p.MaxDiscountPercent < 0 || p.MaxDiscountPercent > 100 {
		return fmt.Errorf("%w: max discount percent %d", ErrPlan, p.MaxDiscountPercent)
	}
	if p.Siblings.SecondPercent < 0 || p.Siblings.SecondPercent > 100 ||
		p.Siblings.ThirdPercent < 0 || p.Siblings.ThirdPercent > 100 {
		return fmt.Errorf("%w: sibling percent out of range", ErrPlan)
	}

	codes := make(map[string]bool, len(p.Heads))
	for _, h := range p.Heads {
		if strings.TrimSpace(h.Code) == "" {
			return fmt.Errorf("%w: head code is required", ErrPlan)
		}
		if codes[h.Code] {
			return fmt.Errorf("%w: duplicate head %q", ErrPlan, h.Code)
		}
		codes[h.Code] = true
		if h.Amount.Minor < 0 {
			return fmt.Errorf("%w: head %q has a negative amount", ErrPlan, h.Code)
		}
		if h.Amount.Currency != "" && h.Amount.Currency != p.Currency {
			return fmt.Errorf("%w: head %q currency %q", ErrPlan, h.Code, h.Amount.Currency)
		}
	}

	kinds := make(map[string]bool, len(p.Concessions))
	for _, c := range p.Concessions {
		if strings.TrimSpace(c.Kind) == "" {
			return fmt.Errorf("%w: concession kind is required", ErrConcession)
		}
		if kinds[c.Kind] {
			return fmt.Errorf("%w: duplicate concession %q", ErrConcession, c.Kind)
		}
		kinds[c.Kind] = true
		if (c.Percent == 0) == (c.Fixed.Minor == 0) {
			return fmt.Errorf("%w: %q needs one of percent or a fixed amount", ErrConcession, c.Kind)
		}
		if c.Percent < 0 || c.Percent > 100 {
			return fmt.Errorf("%w: %q percent out of range", ErrConcession, c.Kind)
		}
		if c.Fixed.Minor < 0 {
			return fmt.Errorf("%w: %q fixed amount is negative", ErrConcession, c.Kind)
		}
		if c.Fixed.Minor != 0 && c.Fixed.Currency != "" && c.Fixed.Currency != p.Currency {
			return fmt.Errorf("%w: %q fixed currency %q", ErrConcession, c.Kind, c.Fixed.Currency)
		}
		if c.Cap.Minor < 0 || (c.Cap.Minor != 0 && c.Cap.Currency != "" && c.Cap.Currency != p.Currency) {
			return fmt.Errorf("%w: %q cap is invalid", ErrConcession, c.Kind)
		}
	}
	return nil
}

func validateStudent(s Student) error {
	if strings.TrimSpace(s.ID) == "" {
		return fmt.Errorf("%w: id is required", ErrStudent)
	}
	if s.SiblingIndex < 0 {
		return fmt.Errorf("%w: %s sibling index is negative", ErrStudent, s.ID)
	}
	if s.JoinedOn != nil && s.LeftOn != nil && dateOnly(*s.LeftOn).Before(dateOnly(*s.JoinedOn)) {
		return fmt.Errorf("%w: %s left before joining", ErrStudent, s.ID)
	}
	return nil
}

// VoucherKey is the idempotency key: tenant/branch/period/student.
func VoucherKey(tenantID, branchID string, period Period, studentID string) string {
	return strings.Join([]string{tenantID, branchID, period.Key(), studentID}, "/")
}

// activeDays returns the chargeable days in the period, or false when the
// student is outside it entirely.
func activeDays(period Period, s Student) (int, bool) {
	start, end := period.Start(), period.End()
	first, last := start, end
	if s.JoinedOn != nil {
		if joined := dateOnly(*s.JoinedOn); joined.After(first) {
			first = joined
		}
	}
	if s.LeftOn != nil {
		if left := dateOnly(*s.LeftOn); left.Before(last) {
			last = left
		}
	}
	if last.Before(first) || first.After(end) || last.Before(start) {
		return 0, false
	}
	return int(last.Sub(first).Hours()/24) + 1, true
}

func buildVoucher(p Plan, period Period, s Student, days int, due time.Time) (Voucher, error) {
	month := period.Start()
	daysInMonth := int(month.AddDate(0, 1, -1).Sub(month).Hours()/24) + 1

	currency := p.Currency
	gross := money.Money{Currency: currency}
	var lines []Line
	for _, h := range p.Heads {
		if h.Class != "" && h.Class != s.Class {
			continue
		}
		amount := h.Amount.Minor
		if days < daysInMonth {
			var err error
			amount, err = mulDivRound(amount, int64(days), int64(daysInMonth))
			if err != nil {
				return Voucher{}, err
			}
		}
		head := money.Money{Minor: amount, Currency: currency}
		var err error
		gross, err = gross.Add(head)
		if err != nil {
			return Voucher{}, fmt.Errorf("%w: gross total", ErrOverflow)
		}
		lines = append(lines, Line{Code: h.Code, Name: h.Name, Amount: head})
	}
	if len(lines) == 0 {
		return Voucher{}, fmt.Errorf("%w: no head applies to class %q", ErrPlan, s.Class)
	}

	limit := gross.Minor
	if p.MaxDiscountPercent > 0 {
		capped, err := mulDivRound(gross.Minor, int64(p.MaxDiscountPercent), 100)
		if err != nil {
			return Voucher{}, err
		}
		if capped < limit {
			limit = capped
		}
	}

	var discounts []Discount
	consumed := int64(0)
	apply := func(kind string, amount int64) {
		if amount <= 0 {
			return
		}
		remaining := limit - consumed
		if remaining <= 0 {
			return
		}
		if amount > remaining {
			amount = remaining
		}
		consumed += amount
		discounts = append(discounts, Discount{
			Kind:   kind,
			Amount: money.Money{Minor: amount, Currency: currency},
		})
	}

	// The sibling rule is automatic; grants then follow the plan's declaration
	// order, so the same input always produces the same voucher.
	if s.SiblingIndex >= 2 {
		percent := p.Siblings.SecondPercent
		if s.SiblingIndex >= 3 {
			percent = p.Siblings.ThirdPercent
		}
		amount, err := mulDivRound(gross.Minor, int64(percent), 100)
		if err != nil {
			return Voucher{}, err
		}
		apply(KindSibling, amount)
	}

	approved := make(map[string]bool, len(s.Concessions))
	for _, kind := range s.Concessions {
		approved[kind] = true
	}
	for _, rule := range p.Concessions {
		if !approved[rule.Kind] {
			continue
		}
		amount := rule.Fixed.Minor
		if rule.Percent > 0 {
			var err error
			amount, err = mulDivRound(gross.Minor, int64(rule.Percent), 100)
			if err != nil {
				return Voucher{}, err
			}
		}
		if rule.Cap.Minor > 0 && amount > rule.Cap.Minor {
			amount = rule.Cap.Minor
		}
		apply(rule.Kind, amount)
	}

	return Voucher{
		Key:           VoucherKey(p.TenantID, p.BranchID, period, s.ID),
		TenantID:      p.TenantID,
		BranchID:      p.BranchID,
		StudentID:     s.ID,
		Period:        period,
		PlanID:        p.ID,
		PlanVersion:   p.Version,
		Currency:      currency,
		DueOn:         due,
		Lines:         lines,
		Discounts:     discounts,
		Gross:         gross,
		DiscountTotal: money.Money{Minor: consumed, Currency: currency},
		Total:         money.Money{Minor: gross.Minor - consumed, Currency: currency},
	}, nil
}

// applyLateFee adds the saved late fee to one overdue voucher. The grace days
// start at the due date; one_time charges once, weekly charges per started
// 7-day period and monthly charges per started 30-day period after the grace
// date. A zero-total voucher is not overdue money and gets no late fee.
func applyLateFee(v Voucher, rule customisationstudio.LateFeeRule, asOf time.Time) (Voucher, error) {
	if !rule.Enabled {
		return v, nil
	}
	if rule.AmountMinor < 0 || rule.GraceDays < 0 || rule.GraceDays > 60 {
		return Voucher{}, fmt.Errorf("%w: amount and grace days are out of range", ErrLateFee)
	}
	if rule.AmountMinor == 0 {
		return Voucher{}, fmt.Errorf("%w: amount must be positive when enabled", ErrLateFee)
	}
	if asOf.IsZero() {
		asOf = time.Now().UTC()
	}
	graceEnd := dateOnly(v.DueOn).AddDate(0, 0, rule.GraceDays)
	daysLate := int(dateOnly(asOf).Sub(graceEnd).Hours() / 24)
	if daysLate <= 0 || v.Total.Minor <= 0 {
		return v, nil
	}
	periods := 1
	switch rule.Frequency {
	case "", customisationstudio.LateFeeOneTime:
		periods = 1
	case customisationstudio.LateFeeWeekly:
		periods = (daysLate + 6) / 7
	case customisationstudio.LateFeeMonthly:
		periods = (daysLate + 29) / 30
	default:
		return Voucher{}, fmt.Errorf("%w: frequency %q", ErrLateFee, rule.Frequency)
	}
	if periods < 1 {
		periods = 1
	}
	if rule.AmountMinor > math.MaxInt64/int64(periods) {
		return Voucher{}, ErrOverflow
	}
	fee := money.Money{Minor: rule.AmountMinor * int64(periods), Currency: v.Currency}
	gross, err := v.Gross.Add(fee)
	if err != nil {
		return Voucher{}, ErrOverflow
	}
	total, err := v.Total.Add(fee)
	if err != nil {
		return Voucher{}, ErrOverflow
	}
	v.Lines = append(v.Lines, Line{Code: LateFeeLineCode, Name: "Late fee", Amount: fee})
	v.Gross = gross
	v.Total = total
	v.LateFee = fee
	v.LateFeePeriods = periods
	return v, nil
}

// mulDivRound computes value*mul/div with half-up rounding, using big integers
// so a large amount cannot overflow on the way to the result.
func mulDivRound(value, mul, div int64) (int64, error) {
	if div <= 0 || mul < 0 || value < 0 {
		return 0, fmt.Errorf("%w: %d*%d/%d", ErrOverflow, value, mul, div)
	}
	product := new(big.Int).Mul(big.NewInt(value), big.NewInt(mul))
	product.Add(product, big.NewInt(div/2))
	product.Quo(product, big.NewInt(div))
	if !product.IsInt64() {
		return 0, ErrOverflow
	}
	return product.Int64(), nil
}

func dateOnly(t time.Time) time.Time {
	if t.IsZero() {
		return t
	}
	// Use the time's own location: a business date parsed as a date-only value is
	// UTC midnight, and "today" is passed in the branch's location.
	y, m, d := t.Date()
	return time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
}
