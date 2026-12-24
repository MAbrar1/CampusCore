package fees

import (
	"errors"
	"testing"
	"time"
)

func slipInput() SlipInput {
	return SlipInput{
		BranchID:          "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa",
		CounterCode:       "C-1",
		CollectorID:       "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb",
		BusinessDate:      time.Date(2026, 8, 14, 9, 0, 0, 0, time.UTC),
		Today:             time.Date(2026, 8, 14, 18, 0, 0, 0, time.UTC),
		Currency:          "pkr",
		OpeningFloatMinor: 500000,
		CashReceivedMinor: 1250000,
		ExpensesMinor:     100000,
	}
}

func receiptInput() ReceiptInput {
	return ReceiptInput{
		ClosedBy:      "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb",
		ReceivedBy:    "cccccccc-cccc-7ccc-8ccc-cccccccccccc",
		Currency:      "PKR",
		ExpectedMinor: 1650000,
		CountedMinor:  1650000,
	}
}

func TestPlanSlipComputesTheTotal(t *testing.T) {
	plan, err := PlanSlip(slipInput())
	if err != nil {
		t.Fatalf("plan: %v", err)
	}
	if plan.TotalMinor != 1650000 {
		t.Fatalf("total = %d, want 1650000", plan.TotalMinor)
	}
	if plan.BusinessDate != "2026-08-14" || plan.Currency != "PKR" {
		t.Fatalf("date/currency = %s/%s", plan.BusinessDate, plan.Currency)
	}
	if plan.CollectorID != "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb" {
		t.Fatalf("collector = %s", plan.CollectorID)
	}
}

func TestPlanSlipRefusesAnUnusableClose(t *testing.T) {
	for name, change := range map[string]func(*SlipInput){
		"negative opening":  func(in *SlipInput) { in.OpeningFloatMinor = -1 },
		"negative cash":     func(in *SlipInput) { in.CashReceivedMinor = -1 },
		"negative expenses": func(in *SlipInput) { in.ExpensesMinor = -1 },
		"expenses too high": func(in *SlipInput) { in.ExpensesMinor = 5000000 },
		// Two days ahead: a UTC clock and a local date may differ by one.
		"future day":   func(in *SlipInput) { in.BusinessDate = in.Today.Add(48 * time.Hour) },
		"no date":      func(in *SlipInput) { in.BusinessDate = time.Time{} },
		"no today":     func(in *SlipInput) { in.Today = time.Time{} },
		"no counter":   func(in *SlipInput) { in.CounterCode = " " },
		"bad currency": func(in *SlipInput) { in.Currency = "RUPEES" },
	} {
		in := slipInput()
		change(&in)
		if _, err := PlanSlip(in); err == nil {
			t.Fatalf("%s: accepted an invalid close", name)
		}
	}
}

func TestPlanReceiptAcceptsAMatchingCount(t *testing.T) {
	plan, err := PlanReceipt(receiptInput())
	if err != nil {
		t.Fatalf("plan: %v", err)
	}
	if plan.Outcome != OutcomeAccepted || plan.VarianceMinor != 0 {
		t.Fatalf("outcome/variance = %s/%d", plan.Outcome, plan.VarianceMinor)
	}
}

func TestPlanReceiptRefusesAnUnexplainedVariance(t *testing.T) {
	in := receiptInput()
	in.CountedMinor = 1600000

	if _, err := PlanReceipt(in); !errors.Is(err, ErrCloseVariance) {
		t.Fatalf("err = %v, want ErrCloseVariance", err)
	}

	in.VarianceReason = "PKR 500 short, small change given twice"
	plan, err := PlanReceipt(in)
	if err != nil {
		t.Fatalf("plan with reason: %v", err)
	}
	if plan.VarianceMinor != -50000 || plan.Outcome != OutcomeAcceptedWithVariance {
		t.Fatalf("variance/outcome = %d/%s", plan.VarianceMinor, plan.Outcome)
	}
}

func TestPlanReceiptRefusesAnOutcomeTheCountDoesNotSupport(t *testing.T) {
	in := receiptInput()
	in.CountedMinor = 1500000
	in.Outcome = OutcomeAccepted
	in.VarianceReason = "counting error"
	if _, err := PlanReceipt(in); !errors.Is(err, ErrCloseOutcome) {
		t.Fatalf("accepted with a difference: %v", err)
	}

	disputed := receiptInput()
	disputed.Outcome = OutcomeDisputed
	disputed.VarianceReason = "the drawer is with the principal"
	if _, err := PlanReceipt(disputed); !errors.Is(err, ErrCloseOutcome) {
		t.Fatalf("a dispute with no variance was accepted: %v", err)
	}
}

func TestPlanReceiptHonoursADisputedHandover(t *testing.T) {
	in := receiptInput()
	in.CountedMinor = 1600000
	in.Outcome = OutcomeDisputed
	in.VarianceReason = "the drawer is with the principal"

	plan, err := PlanReceipt(in)
	if err != nil {
		t.Fatalf("plan: %v", err)
	}
	if plan.Outcome != OutcomeDisputed || plan.VarianceMinor != -50000 {
		t.Fatalf("outcome/variance = %s/%d", plan.Outcome, plan.VarianceMinor)
	}
}

func TestPlanReceiptRefusesTheCloserAndBadInput(t *testing.T) {
	same := receiptInput()
	same.ReceivedBy = same.ClosedBy
	if _, err := PlanReceipt(same); !errors.Is(err, ErrClosePerson) {
		t.Fatalf("same person: %v", err)
	}

	negative := receiptInput()
	negative.CountedMinor = -1
	if _, err := PlanReceipt(negative); !errors.Is(err, ErrCloseAmount) {
		t.Fatalf("negative count: %v", err)
	}

	unknown := receiptInput()
	unknown.Outcome = "maybe"
	if _, err := PlanReceipt(unknown); !errors.Is(err, ErrClose) {
		t.Fatalf("unknown outcome: %v", err)
	}
}
