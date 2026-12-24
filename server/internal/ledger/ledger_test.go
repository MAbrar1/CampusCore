package ledger

import (
	"errors"
	"testing"
)

func fee(id string) Journal {
	return Journal{ID: id, Currency: "PKR", Lines: []Line{
		{Account: "cash", DebitMinor: 500000}, {Account: "fee_income", CreditMinor: 500000}}}
}

func TestValidate(t *testing.T) {
	bad := map[string]Journal{
		"unbalanced": {ID: "a", Currency: "PKR", Lines: []Line{{Account: "x", DebitMinor: 5}, {Account: "y", CreditMinor: 4}}},
		"both sides": {ID: "a", Currency: "PKR", Lines: []Line{{Account: "x", DebitMinor: 5, CreditMinor: 5}}},
		"negative":   {ID: "a", Currency: "PKR", Lines: []Line{{Account: "x", DebitMinor: -5}, {Account: "y", CreditMinor: -5}}},
		"empty":      {ID: "a", Currency: "PKR"},
		"currency":   {ID: "a", Currency: "RS", Lines: fee("z").Lines},
	}
	for n, j := range bad {
		if Validate(j) == nil {
			t.Errorf("%s accepted", n)
		}
	}
	if err := Validate(fee("ok")); err != nil {
		t.Fatal(err)
	}
}

func TestPostAndReverse(t *testing.T) {
	s := NewStore()
	if err := s.Post(fee("j1")); err != nil {
		t.Fatal(err)
	}
	if err := s.Post(fee("j1")); !errors.Is(err, ErrDuplicate) {
		t.Fatal("duplicate accepted")
	}
	rev := Journal{ID: "r1", Currency: "PKR", ReversesID: "j1", Lines: []Line{
		{Account: "cash", CreditMinor: 500000}, {Account: "fee_income", DebitMinor: 500000}}}
	if err := s.Post(rev); err != nil {
		t.Fatal(err)
	}
	if s.Balance("cash") != 0 {
		t.Fatal("reversal did not net to zero")
	}
	rev2 := rev
	rev2.ID = "r2"
	if err := s.Post(rev2); !errors.Is(err, ErrReversed) {
		t.Fatalf("double reversal: %v", err)
	}
}

func TestBadReversal(t *testing.T) {
	s := NewStore()
	_ = s.Post(fee("j1"))
	wrong := Journal{ID: "r", Currency: "PKR", ReversesID: "j1", Lines: []Line{
		{Account: "cash", CreditMinor: 100}, {Account: "fee_income", DebitMinor: 100}}}
	if err := s.Post(wrong); !errors.Is(err, ErrReversal) {
		t.Fatalf("got %v", err)
	}
	wrong.ReversesID = "nope"
	if err := s.Post(wrong); !errors.Is(err, ErrUnknown) {
		t.Fatalf("got %v", err)
	}
}
