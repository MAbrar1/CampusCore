// Package ledger validates and stores double-entry journals. The store is
// append-only: there is no update or delete API, and corrections are
// compensating reversal journals that mirror the original exactly.
package ledger

import (
	"errors"
	"fmt"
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
	ErrCurrency   = errors.New("ledger: currency must be a 3-letter code")
	ErrDuplicate  = errors.New("ledger: journal id already posted")
	ErrReversal   = errors.New("ledger: reversal must mirror the original")
	ErrUnknown    = errors.New("ledger: reversed journal not found")
	ErrReversed   = errors.New("ledger: journal already reversed")
)

// Validate checks structural and balance invariants.
func Validate(j Journal) error {
	if len(j.Currency) != 3 {
		return ErrCurrency
	}
	if len(j.Lines) == 0 {
		return ErrEmpty
	}
	var d, c int64
	for _, l := range j.Lines {
		if l.Account == "" || l.DebitMinor < 0 || l.CreditMinor < 0 ||
			(l.DebitMinor > 0) == (l.CreditMinor > 0) {
			return fmt.Errorf("%w: %+v", ErrLine, l)
		}
		if d+l.DebitMinor < d || c+l.CreditMinor < c {
			return ErrLine
		}
		d += l.DebitMinor
		c += l.CreditMinor
	}
	if d != c {
		return ErrUnbalanced
	}
	return nil
}

// Store is an in-memory append-only journal book.
type Store struct {
	mu       sync.Mutex
	journals map[string]Journal
	order    []string
	reversed map[string]string
}

func NewStore() *Store {
	return &Store{journals: map[string]Journal{}, reversed: map[string]string{}}
}

func mirrors(orig, rev Journal) bool {
	if orig.Currency != rev.Currency || len(orig.Lines) != len(rev.Lines) {
		return false
	}
	for i, l := range orig.Lines {
		r := rev.Lines[i]
		if l.Account != r.Account || l.DebitMinor != r.CreditMinor || l.CreditMinor != r.DebitMinor {
			return false
		}
	}
	return true
}

// Post validates and appends a journal.
func (s *Store) Post(j Journal) error {
	if err := Validate(j); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.journals[j.ID]; ok {
		return ErrDuplicate
	}
	if j.ReversesID != "" {
		orig, ok := s.journals[j.ReversesID]
		if !ok {
			return ErrUnknown
		}
		if _, done := s.reversed[j.ReversesID]; done {
			return ErrReversed
		}
		if !mirrors(orig, j) {
			return ErrReversal
		}
		s.reversed[j.ReversesID] = j.ID
	}
	j.Lines = append([]Line(nil), j.Lines...)
	s.journals[j.ID] = j
	s.order = append(s.order, j.ID)
	return nil
}

// Balance returns debit-minus-credit for an account across all posted journals.
func (s *Store) Balance(account string) int64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	var b int64
	for _, id := range s.order {
		for _, l := range s.journals[id].Lines {
			if l.Account == account {
				b += l.DebitMinor - l.CreditMinor
			}
		}
	}
	return b
}

// Len reports the number of posted journals.
func (s *Store) Len() int { s.mu.Lock(); defer s.mu.Unlock(); return len(s.order) }
