package fees

import (
	"errors"
	"testing"
	"time"
)

func paymentInput() PaymentInput {
	return PaymentInput{
		TenantID:    "11111111-1111-4111-8111-111111111111",
		BranchID:    "22222222-2222-4222-8222-222222222222",
		StudentID:   "33333333-3333-4333-8333-333333333333",
		OperationID: "44444444-4444-4444-8444-444444444444",
		ActorID:     "55555555-5555-4555-8555-555555555555",
		Currency:    "pkr",
		Method:      "cash",
		AmountMinor: 150000,
		PostedAt:    time.Date(2026, 12, 11, 9, 0, 0, 0, time.UTC),
	}
}

var paymentNow = time.Date(2026, 12, 11, 18, 0, 0, 0, time.UTC)

func TestPlanPaymentRecordsTheMethodAndCollectionTime(t *testing.T) {
	guard, err := PlanPayment(paymentInput(), paymentNow)
	if err != nil {
		t.Fatalf("plan: %v", err)
	}
	if guard.Method != MethodCash || guard.AmountMinor != 150000 || guard.Currency != "PKR" {
		t.Fatalf("payment = %+v", guard)
	}
	if guard.Key != "sync-payment/44444444-4444-4444-8444-444444444444" {
		t.Fatalf("key = %q", guard.Key)
	}
	if !guard.PostedAt.Equal(paymentInput().PostedAt) {
		t.Fatalf("posted at = %v", guard.PostedAt)
	}
}

func TestCanonicalPaymentMethodAcceptsTheDeviceSpelling(t *testing.T) {
	for raw, want := range map[string]string{
		"cash":          MethodCash,
		"bankTransfer":  MethodBankTransfer,
		"bank_transfer": MethodBankTransfer,
		"JazzCash":      MethodJazzCash,
		"easy-paisa":    MethodEasyPaisa,
		"card":          MethodCard,
	} {
		got, err := CanonicalPaymentMethod(raw)
		if err != nil {
			t.Fatalf("%q: %v", raw, err)
		}
		if got != want {
			t.Fatalf("%q = %q, want %q", raw, got, want)
		}
	}
	if _, err := CanonicalPaymentMethod("barter"); !errors.Is(err, ErrPaymentMethod) {
		t.Fatalf("unknown method: %v", err)
	}
}

func TestPlanPaymentRefusesAnUnusableRow(t *testing.T) {
	for name, change := range map[string]func(*PaymentInput){
		"zero amount":        func(in *PaymentInput) { in.AmountMinor = 0 },
		"negative amount":    func(in *PaymentInput) { in.AmountMinor = -1 },
		"no student":         func(in *PaymentInput) { in.StudentID = "" },
		"no operation":       func(in *PaymentInput) { in.OperationID = "" },
		"bad currency":       func(in *PaymentInput) { in.Currency = "RUPEES" },
		"unknown method":     func(in *PaymentInput) { in.Method = "barter" },
		"no collection time": func(in *PaymentInput) { in.PostedAt = time.Time{} },
		"future collection":  func(in *PaymentInput) { in.PostedAt = paymentNow.Add(48 * time.Hour) },
	} {
		in := paymentInput()
		change(&in)
		if _, err := PlanPayment(in, paymentNow); err == nil {
			t.Fatalf("%s: accepted", name)
		}
	}
}
