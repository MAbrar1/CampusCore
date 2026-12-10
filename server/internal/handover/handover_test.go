package handover

import (
	"errors"
	"sync"
	"testing"
)

func day(t *testing.T) *Day {
	t.Helper()
	d, err := NewDay("PKR", 500_000, 100_000) // float Rs 5,000.00, cap Rs 1,000.00
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func TestExpectedMatchesAcceptanceScenario(t *testing.T) {
	d := day(t)
	if err := d.AddCash(4_200_000); err != nil { // Rs 42,000.00
		t.Fatal(err)
	}
	if _, err := d.AddExpense("e1", "Stationery", 65_000); err != nil { // Rs 650.00
		t.Fatal(err)
	}
	got, _ := d.Expected()
	if got.Minor != 4_635_000 { // Rs 46,350.00
		t.Fatalf("expected 4635000, got %d", got.Minor)
	}
}

func TestAboveCapNeedsApprovalAndIsNotCounted(t *testing.T) {
	d := day(t)
	e, _ := d.AddExpense("e1", "Repairs", 250_000)
	if !e.NeedsApproval || e.Counted() {
		t.Fatal("above-cap expense must wait for approval")
	}
	if g, _ := d.Expected(); g.Minor != 500_000 {
		t.Fatalf("pending expense must not reduce expected cash, got %d", g.Minor)
	}
	_ = d.Decide("e1", true)
	if g, _ := d.Expected(); g.Minor != 250_000 {
		t.Fatalf("approved expense must reduce expected cash, got %d", g.Minor)
	}
}

func TestExpenseRetryIsIdempotent(t *testing.T) {
	d := day(t)
	d.AddExpense("k", "Tea", 30_000)
	d.AddExpense("k", "Tea", 30_000)
	if g, _ := d.Expected(); g.Minor != 470_000 {
		t.Fatalf("retry created a second entry, got %d", g.Minor)
	}
}

func TestCloseCreatesExactlyOneSlipUnderConcurrency(t *testing.T) {
	d := day(t)
	d.AddCash(1_000_000)
	var wg sync.WaitGroup
	nos := make(chan string, 20)
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			s, err := d.Close("k", "pooja", "HS-1")
			if err != nil {
				t.Error(err)
			}
			nos <- s.No
		}(i)
	}
	wg.Wait()
	close(nos)
	for n := range nos {
		if n != "HS-1" {
			t.Fatalf("unexpected slip %s", n)
		}
	}
	if d.State() != Closed {
		t.Fatal("day must be closed")
	}
}

func TestNothingAcceptedAfterClose(t *testing.T) {
	d := day(t)
	d.Close("k", "pooja", "HS-1")
	if err := d.AddCash(100); !errors.Is(err, ErrDayClosed) {
		t.Fatalf("cash after close: %v", err)
	}
	if _, err := d.AddExpense("n", "Tea", 100); !errors.Is(err, ErrDayClosed) {
		t.Fatalf("expense after close: %v", err)
	}
}

func TestReceiveRules(t *testing.T) {
	d := day(t)
	d.AddCash(4_200_000)
	s, _ := d.Close("k", "pooja", "HS-1")
	if _, err := d.Receive("pooja", s.Total.Minor, false, ""); !errors.Is(err, ErrSelfReceive) {
		t.Fatalf("self receive must be blocked: %v", err)
	}
	if _, err := d.Receive("principal", s.Total.Minor-25_000, false, ""); !errors.Is(err, ErrReasonRequired) {
		t.Fatalf("difference needs a reason: %v", err)
	}
	r, err := d.Receive("principal", s.Total.Minor-25_000, false, "Counting error")
	if err != nil || r.Outcome != AcceptedWithVariance || r.Variance.Minor != -25_000 {
		t.Fatalf("unexpected receipt %+v %v", r, err)
	}
	if d.State() != Disputed {
		t.Fatal("variance must open a case")
	}
	if _, err := d.Receive("principal", s.Total.Minor, false, ""); !errors.Is(err, ErrAlreadyDone) {
		t.Fatalf("second receive: %v", err)
	}
}

func TestCleanReceiveCompletesDay(t *testing.T) {
	d := day(t)
	s, _ := d.Close("k", "pooja", "HS-1")
	r, err := d.Receive("principal", s.Total.Minor, false, "")
	if err != nil || r.Outcome != Accepted || d.State() != Received {
		t.Fatalf("clean receive failed %+v %v", r, err)
	}
}
