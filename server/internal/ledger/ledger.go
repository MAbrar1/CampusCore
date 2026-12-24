// Package ledger validates and stores double-entry journals. The store is
// append-only: there is no update or delete API, and corrections are
// compensating reversal journals that mirror the original exactly.
package ledger

import (
	"errors"
	"fmt"
	"math"
	"slices"
	"strings"
	"sync"
)

type Line struct {
	Account     string
	DebitMinor  int64
	CreditMinor int64
}

type Journal struct {
	ID         string
	Currency   string
	Lines      []Line
	ReversesID string
}

var (
	ErrEmpty      = errors.New("ledger: journal has no lines")
	ErrUnbalanced = errors.New("ledger: debits and credits differ")
	ErrLine       = errors.New("ledger: invalid line")
	ErrCurrency   = errors.New("ledger: currency must be a 3-letter uppercase code")
	ErrJournalID  = errors.New("ledger: journal id is required")
	ErrDuplicate  = errors.New("ledger: journal id already posted")
	ErrReversal   = errors.New("ledger: reversal must mirror the original")
	ErrUnknown    = errors.New("ledger: reversed journal not found")
	ErrReversed   = errors.New("ledger: journal already reversed")
	ErrOverflow   = errors.New("ledger: amount overflow")
)

func isValidCurrency(code string) bool {
	if len(code) != 3 {
		return false
	}
	for i := 0; i < 3; i++ {
		if code[i] < 'A' || code[i] > 'Z' {
			return false
		}
	}
	return true
}

func addInt64Checked(a, b int64) (int64, error) {
	if b > 0 && a > math.MaxInt64-b {
		return 0, ErrOverflow
	}
	if b < 0 && a < math.MinInt64-b {
		return 0, ErrOverflow
	}
	return a + b, nil
}

// Validate checks structural and balance invariants.
func Validate(j Journal) error {
	if !isValidCurrency(j.Currency) {
		return ErrCurrency
	}
	if len(j.Lines) == 0 {
		return ErrEmpty
	}

	var totalDebit, totalCredit int64
	for _, l := range j.Lines {
		acct := strings.TrimSpace(l.Account)
		hasDebit := l.DebitMinor > 0
		hasCredit := l.CreditMinor > 0
		if acct == "" || l.DebitMinor < 0 || l.CreditMinor < 0 || hasDebit == hasCredit {
			return fmt.Errorf("%w: %+v", ErrLine, l)
		}

		var err error
		totalDebit, err = addInt64Checked(totalDebit, l.DebitMinor)
		if err != nil {
			return err
		}
		totalCredit, err = addInt64Checked(totalCredit, l.CreditMinor)
		if err != nil {
			return err
		}
	}

	if totalDebit != totalCredit {
		return ErrUnbalanced
	}
	return nil
}

// Store is an in-memory append-only journal book.
type Store struct {
	mu       sync.RWMutex
	journals map[string]Journal
	order    []string
	reversed map[string]string
}

func NewStore() *Store {
	return &Store{
		journals: make(map[string]Journal),
		reversed: make(map[string]string),
	}
}

func mirrors(orig, rev Journal) bool {
	if orig.Currency != rev.Currency || len(orig.Lines) != len(rev.Lines) {
		return false
	}
	for i, l := range orig.Lines {
		r := rev.Lines[i]
		if strings.TrimSpace(l.Account) != strings.TrimSpace(r.Account) ||
			l.DebitMinor != r.CreditMinor ||
			l.CreditMinor != r.DebitMinor {
			return false
		}
	}
	return true
}

// Post validates and appends a journal.
func (s *Store) Post(j Journal) error {
	id := strings.TrimSpace(j.ID)
	if id == "" {
		return ErrJournalID
	}
	if err := Validate(j); err != nil {
		return err
	}

	revID := strings.TrimSpace(j.ReversesID)
	if revID != "" && revID == id {
		return fmt.Errorf("%w: journal cannot reverse itself", ErrReversal)
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	if _, ok := s.journals[id]; ok {
		return ErrDuplicate
	}
	if revID != "" {
		orig, ok := s.journals[revID]
		if !ok {
			return ErrUnknown
		}
		if _, done := s.reversed[revID]; done {
			return ErrReversed
		}
		if !mirrors(orig, j) {
			return ErrReversal
		}
		s.reversed[revID] = id
	}

	stored := Journal{
		ID:         id,
		Currency:   j.Currency,
		Lines:      slices.Clone(j.Lines),
		ReversesID: revID,
	}
	for i := range stored.Lines {
		stored.Lines[i].Account = strings.TrimSpace(stored.Lines[i].Account)
	}

	s.journals[id] = stored
	s.order = append(s.order, id)
	return nil
}

// Get returns a defensive copy of a posted journal by ID.
func (s *Store) Get(id string) (Journal, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	j, ok := s.journals[strings.TrimSpace(id)]
	if !ok {
		return Journal{}, false
	}
	j.Lines = slices.Clone(j.Lines)
	return j, true
}

// Balance returns debit-minus-credit for an account across all posted journals.
func (s *Store) Balance(account string) int64 {
	bal, _ := s.BalanceChecked(account)
	return bal
}

// BalanceChecked returns debit-minus-credit for an account across all posted journals,
// reporting an error if accumulation overflows int64.
func (s *Store) BalanceChecked(account string) (int64, error) {
	acct := strings.TrimSpace(account)
	s.mu.RLock()
	defer s.mu.RUnlock()

	var bal int64
	for _, id := range s.order {
		for _, l := range s.journals[id].Lines {
			if l.Account == acct {
				delta := l.DebitMinor - l.CreditMinor
				next, err := addInt64Checked(bal, delta)
				if err != nil {
					return 0, err
				}
				bal = next
			}
		}
	}
	return bal, nil
}

// BalanceByCurrency returns debit-minus-credit for an account filtered to a single currency.
func (s *Store) BalanceByCurrency(account, currency string) (int64, error) {
	if !isValidCurrency(currency) {
		return 0, ErrCurrency
	}
	acct := strings.TrimSpace(account)

	s.mu.RLock()
	defer s.mu.RUnlock()

	var bal int64
	for _, id := range s.order {
		j := s.journals[id]
		if j.Currency != currency {
			continue
		}
		for _, l := range j.Lines {
			if l.Account == acct {
				delta := l.DebitMinor - l.CreditMinor
				next, err := addInt64Checked(bal, delta)
				if err != nil {
					return 0, err
				}
				bal = next
			}
		}
	}
	return bal, nil
}

// Len reports the number of posted journals.
func (s *Store) Len() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return len(s.order)
}
