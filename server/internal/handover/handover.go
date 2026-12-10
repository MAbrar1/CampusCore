// Package handover models the collector's day: opening float, cash receipts, petty expenses, one-click close
// into exactly one slip, and receipt of that slip by a different person. All amounts are integer minor units.
package handover

import (
	"errors"
	"fmt"
	"sync"

	"campuscore/server/internal/money"
)

var (
	ErrDayClosed      = errors.New("handover: day is not open; request a reopen")
	ErrSelfReceive    = errors.New("handover: the person who closed the day cannot receive it")
	ErrReasonRequired = errors.New("handover: a reason is required for a difference or a dispute")
	ErrNoSlip         = errors.New("handover: no slip to receive")
	ErrAlreadyDone    = errors.New("handover: slip already received")
	ErrAmount         = errors.New("handover: amount must be positive")
)

type State string

const (
	Open     State = "open"
	Closed   State = "closed"
	Received State = "received"
	Disputed State = "disputed"
)

type Expense struct {
	Key           string
	Category      string
	Amount        money.Money
	NeedsApproval bool
	Approved      bool
	Rejected      bool
}

// Counted reports whether the expense reduces the hand-over amount.
func (e Expense) Counted() bool { return !e.Rejected && (!e.NeedsApproval || e.Approved) }

type Slip struct {
	No       string
	Float    money.Money
	Cash     money.Money
	Expenses money.Money
	Total    money.Money
	ClosedBy string
}

type Outcome string

const (
	Accepted             Outcome = "accepted"
	AcceptedWithVariance Outcome = "accepted_with_variance"
	DisputedOutcome      Outcome = "disputed"
)

type Receipt struct {
	By       string
	Counted  money.Money
	Variance money.Money
	Outcome  Outcome
	Reason   string
}

// Day is one collector's cash day at one counter. It is safe for concurrent use.
type Day struct {
	mu       sync.Mutex
	cur      string
	float    money.Money
	cash     money.Money
	expenses map[string]*Expense
	order    []string
	state    State
	slip     *Slip
	slipKey  string
	receipt  *Receipt
	capMinor int64 // per-entry cap above which an expense needs approval; 0 means no cap
}

func NewDay(currency string, openingFloorMinor int64, perEntryCapMinor int64) (*Day, error) {
	f, err := money.New(openingFloorMinor, currency)
	if err != nil || openingFloorMinor < 0 {
		return nil, fmt.Errorf("handover: bad float: %w", errors.Join(err, ErrAmount))
	}
	z, _ := money.New(0, currency)
	return &Day{cur: currency, float: f, cash: z, expenses: map[string]*Expense{}, state: Open, capMinor: perEntryCapMinor}, nil
}

func (d *Day) State() State { d.mu.Lock(); defer d.mu.Unlock(); return d.state }

// AddCash records a cash receipt. Receipts are not accepted after close.
func (d *Day) AddCash(minor int64) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.state != Open {
		return ErrDayClosed
	}
	if minor <= 0 {
		return ErrAmount
	}
	m, _ := money.New(minor, d.cur)
	s, err := d.cash.Add(m)
	if err != nil {
		return err
	}
	d.cash = s
	return nil
}

// AddExpense records a petty expense once per idempotency key. Above the cap it waits for approval and is not counted.
func (d *Day) AddExpense(key, category string, minor int64) (Expense, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if e, ok := d.expenses[key]; ok {
		return *e, nil // retry after a power cut or a double tap: same result, no second entry
	}
	if d.state != Open {
		return Expense{}, ErrDayClosed
	}
	if minor <= 0 {
		return Expense{}, ErrAmount
	}
	m, _ := money.New(minor, d.cur)
	e := &Expense{Key: key, Category: category, Amount: m, NeedsApproval: d.capMinor > 0 && minor > d.capMinor}
	d.expenses[key] = e
	d.order = append(d.order, key)
	return *e, nil
}

// Decide approves or rejects a pending expense. Only allowed while the day is open.
func (d *Day) Decide(key string, approve bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	e, ok := d.expenses[key]
	if !ok {
		return errors.New("handover: unknown expense")
	}
	if d.state != Open {
		return ErrDayClosed
	}
	e.Approved, e.Rejected = approve, !approve
	return nil
}

func (d *Day) expensesTotal() money.Money {
	t, _ := money.New(0, d.cur)
	for _, k := range d.order {
		if e := d.expenses[k]; e.Counted() {
			t, _ = t.Add(e.Amount)
		}
	}
	return t
}

// Expected is float plus cash received minus counted expenses.
func (d *Day) Expected() (money.Money, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.expectedLocked()
}

func (d *Day) expectedLocked() (money.Money, error) {
	s, err := d.float.Add(d.cash)
	if err != nil {
		return money.Money{}, err
	}
	return s.Sub(d.expensesTotal())
}

// Close creates exactly one slip. Calling it again with the same key, or any key after close, returns the same slip.
func (d *Day) Close(key, by, slipNo string) (Slip, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.slip != nil {
		return *d.slip, nil
	}
	tot, err := d.expectedLocked()
	if err != nil {
		return Slip{}, err
	}
	d.slip = &Slip{No: slipNo, Float: d.float, Cash: d.cash, Expenses: d.expensesTotal(), Total: tot, ClosedBy: by}
	d.slipKey, d.state = key, Closed
	return *d.slip, nil
}

// Receive is performed by a different person. A count that differs from the slip, or a dispute, needs a reason.
func (d *Day) Receive(by string, counted int64, dispute bool, reason string) (Receipt, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.slip == nil {
		return Receipt{}, ErrNoSlip
	}
	if d.receipt != nil {
		return *d.receipt, ErrAlreadyDone
	}
	if by == d.slip.ClosedBy {
		return Receipt{}, ErrSelfReceive
	}
	c, err := money.New(counted, d.cur)
	if err != nil || counted < 0 {
		return Receipt{}, ErrAmount
	}
	v, err := c.Sub(d.slip.Total)
	if err != nil {
		return Receipt{}, err
	}
	r := Receipt{By: by, Counted: c, Variance: v, Reason: reason}
	switch {
	case dispute:
		r.Outcome = DisputedOutcome
	case v.Minor != 0:
		r.Outcome = AcceptedWithVariance
	default:
		r.Outcome = Accepted
	}
	if r.Outcome != Accepted && reason == "" {
		return Receipt{}, ErrReasonRequired
	}
	d.receipt = &r
	if r.Outcome == Accepted {
		d.state = Received
	} else {
		d.state = Disputed
	}
	return r, nil
}
