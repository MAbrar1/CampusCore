package fees

import (
	"errors"
	"math"
	"strconv"
	"testing"
	"time"

	"campuscore/server/internal/customisation_studio"
	"campuscore/server/internal/money"
)

func pkr(minor int64) money.Money {
	m, err := money.New(minor, "PKR")
	if err != nil {
		panic(err)
	}
	return m
}

func day(y int, m time.Month, d int) *time.Time {
	t := time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
	return &t
}

func april(t *testing.T) Period {
	t.Helper()
	p, err := NewPeriod(2026, time.April)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func basePlan() Plan {
	return Plan{
		ID: "plan-1", TenantID: "tenant-1", BranchID: "branch-1", Version: 3,
		Currency: "PKR", Cycle: "monthly",
		Heads: []Head{
			{Code: "tuition", Name: "Tuition", Amount: pkr(500000)},
			{Code: "transport", Name: "Transport", Amount: pkr(120000)},
		},
	}
}

func TestVoucherTotalsEqualPlan(t *testing.T) {
	res, err := Generate(RunInput{
		Plan: basePlan(), Period: april(t),
		Students: []Student{{ID: "s1", Class: "Grade 5"}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Vouchers) != 1 {
		t.Fatalf("created %d vouchers, want 1", len(res.Vouchers))
	}
	v := res.Vouchers[0]
	if v.Gross.Minor != 620000 || v.Total.Minor != 620000 || v.DiscountTotal.Minor != 0 {
		t.Fatalf("totals = gross %d, total %d, discount %d", v.Gross.Minor, v.Total.Minor, v.DiscountTotal.Minor)
	}
	if len(v.Lines) != 2 || v.Lines[0].Amount.Minor != 500000 || v.Lines[1].Amount.Minor != 120000 {
		t.Fatalf("lines = %+v", v.Lines)
	}
	if got, want := v.DueOn, time.Date(2026, time.April, 10, 0, 0, 0, 0, time.UTC); !got.Equal(want) {
		t.Fatalf("due date = %v, want %v", got, want)
	}
	if v.Key != "tenant-1/branch-1/2026-04/s1" {
		t.Fatalf("key = %q", v.Key)
	}
}

func TestProRataGolden(t *testing.T) {
	res, err := Generate(RunInput{
		Plan: basePlan(), Period: april(t),
		Students: []Student{{ID: "s1", JoinedOn: day(2026, time.April, 20)}},
	})
	if err != nil {
		t.Fatal(err)
	}
	v := res.Vouchers[0]
	// 20 April to 30 April is 11 days of 30.
	if v.Lines[0].Amount.Minor != 183333 {
		t.Fatalf("tuition = %d, want 183333", v.Lines[0].Amount.Minor)
	}
	if v.Lines[1].Amount.Minor != 44000 {
		t.Fatalf("transport = %d, want 44000", v.Lines[1].Amount.Minor)
	}
	if v.Total.Minor != 227333 {
		t.Fatalf("total = %d, want 227333", v.Total.Minor)
	}
}

func TestProRataRoundsHalfUp(t *testing.T) {
	plan := basePlan()
	plan.Heads = []Head{{Code: "odd", Name: "Odd", Amount: pkr(15)}}
	res, err := Generate(RunInput{
		Plan: plan, Period: april(t),
		Students: []Student{{ID: "s1", JoinedOn: day(2026, time.April, 30)}},
	})
	if err != nil {
		t.Fatal(err)
	}
	// 15 * 1 / 30 = 0.5, which rounds up to 1 paisa.
	if got := res.Vouchers[0].Lines[0].Amount.Minor; got != 1 {
		t.Fatalf("amount = %d, want 1", got)
	}
}

func TestConcessionsGolden(t *testing.T) {
	plan := basePlan()
	plan.Siblings = SiblingRule{SecondPercent: 10, ThirdPercent: 15}
	plan.Concessions = []Concession{{Kind: KindStaffChild, Percent: 25}}

	res, err := Generate(RunInput{
		Plan: plan, Period: april(t),
		Students: []Student{{
			ID: "s2", SiblingIndex: 2,
			Concessions: []string{KindStaffChild},
		}},
	})
	if err != nil {
		t.Fatal(err)
	}
	v := res.Vouchers[0]
	if v.DiscountTotal.Minor != 217000 {
		t.Fatalf("discount = %d, want 217000", v.DiscountTotal.Minor)
	}
	if v.Total.Minor != 403000 {
		t.Fatalf("total = %d, want 403000", v.Total.Minor)
	}
	if len(v.Discounts) != 2 || v.Discounts[0].Kind != "sibling" || v.Discounts[0].Amount.Minor != 62000 {
		t.Fatalf("discounts = %+v", v.Discounts)
	}
}

func TestDiscountCap(t *testing.T) {
	plan := basePlan()
	plan.Siblings = SiblingRule{SecondPercent: 10, ThirdPercent: 15}
	plan.Concessions = []Concession{{Kind: KindStaffChild, Percent: 25}}
	plan.MaxDiscountPercent = 20

	res, err := Generate(RunInput{
		Plan: plan, Period: april(t),
		Students: []Student{{ID: "s2", SiblingIndex: 2, Concessions: []string{KindStaffChild}}},
	})
	if err != nil {
		t.Fatal(err)
	}
	v := res.Vouchers[0]
	if v.DiscountTotal.Minor != 124000 {
		t.Fatalf("discount = %d, want the 20%% cap 124000", v.DiscountTotal.Minor)
	}
	if v.Total.Minor != 496000 {
		t.Fatalf("total = %d, want 496000", v.Total.Minor)
	}
}

func TestFixedConcessionWithCap(t *testing.T) {
	plan := basePlan()
	plan.Concessions = []Concession{{
		Kind:  KindHardship,
		Fixed: pkr(200000),
		Cap:   pkr(150000),
	}}
	res, err := Generate(RunInput{
		Plan: plan, Period: april(t),
		Students: []Student{{ID: "s1", Concessions: []string{KindHardship}}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := res.Vouchers[0].DiscountTotal.Minor; got != 150000 {
		t.Fatalf("discount = %d, want the 150000 cap", got)
	}
}

func TestNotEnrolledIsSkipped(t *testing.T) {
	res, err := Generate(RunInput{
		Plan: basePlan(), Period: april(t),
		Students: []Student{{ID: "left", LeftOn: day(2026, time.March, 15)}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Vouchers) != 0 || len(res.Skipped) != 1 {
		t.Fatalf("created %d, skipped %d", len(res.Vouchers), len(res.Skipped))
	}
	if res.Skipped[0].StudentID != "left" {
		t.Fatalf("skipped %+v", res.Skipped)
	}
}

func TestClassScopedHead(t *testing.T) {
	plan := basePlan()
	plan.Heads = append(plan.Heads, Head{Code: "lab", Name: "Lab", Class: "Grade 9", Amount: pkr(50000)})
	res, err := Generate(RunInput{
		Plan: plan, Period: april(t),
		Students: []Student{{ID: "grade5", Class: "Grade 5"}, {ID: "grade9", Class: "Grade 9"}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := res.Vouchers[0].Gross.Minor; got != 620000 {
		t.Fatalf("Grade 5 gross = %d, want 620000", got)
	}
	if got := res.Vouchers[1].Gross.Minor; got != 670000 {
		t.Fatalf("Grade 9 gross = %d, want 670000", got)
	}
}

func TestInvalidInputs(t *testing.T) {
	period := april(t)

	badCurrency := basePlan()
	badCurrency.Currency = "US"
	if _, err := Generate(RunInput{Plan: badCurrency, Period: period, Students: []Student{{ID: "s"}}}); !errors.Is(err, ErrPlan) {
		t.Fatalf("bad currency: %v", err)
	}

	headCurrency := basePlan()
	headCurrency.Heads[0].Amount = money.Money{Minor: 1, Currency: "EUR"}
	if _, err := Generate(RunInput{Plan: headCurrency, Period: period, Students: []Student{{ID: "s"}}}); !errors.Is(err, ErrPlan) {
		t.Fatalf("head currency: %v", err)
	}

	noHeads := basePlan()
	noHeads.Heads = nil
	if _, err := Generate(RunInput{Plan: noHeads, Period: period, Students: []Student{{ID: "s"}}}); !errors.Is(err, ErrPlan) {
		t.Fatalf("no heads: %v", err)
	}

	if _, err := Generate(RunInput{
		Plan: basePlan(), Period: period,
		Students: []Student{{ID: "s"}, {ID: "s"}},
	}); !errors.Is(err, ErrDuplicateStudent) {
		t.Fatalf("duplicate student: %v", err)
	}

	if _, err := Generate(RunInput{
		Plan: basePlan(), Period: period,
		Students: []Student{{ID: "s", JoinedOn: day(2026, time.May, 1), LeftOn: day(2026, time.April, 1)}},
	}); !errors.Is(err, ErrStudent) {
		t.Fatalf("left before joined: %v", err)
	}

	twoRules := basePlan()
	twoRules.Concessions = []Concession{{Kind: KindMerit, Percent: 10, Fixed: pkr(1000)}}
	if _, err := Generate(RunInput{Plan: twoRules, Period: period, Students: []Student{{ID: "s"}}}); !errors.Is(err, ErrConcession) {
		t.Fatalf("two amounts on one rule: %v", err)
	}
}

func TestOverflowIsReported(t *testing.T) {
	plan := basePlan()
	plan.Heads = []Head{
		{Code: "huge", Name: "Huge", Amount: money.Money{Minor: math.MaxInt64 - 1, Currency: "PKR"}},
		{Code: "more", Name: "More", Amount: pkr(10)},
	}
	_, err := Generate(RunInput{Plan: plan, Period: april(t), Students: []Student{{ID: "s"}}})
	if !errors.Is(err, ErrOverflow) {
		t.Fatalf("overflow error = %v", err)
	}
}

func TestLateFeeRuleAppliesAfterGraceToOverdueVoucher(t *testing.T) {
	rule := customisationstudio.LateFeeRule{
		Enabled: true, GraceDays: 5, AmountMinor: 25000, Frequency: customisationstudio.LateFeeOneTime,
	}
	in := RunInput{
		Plan: basePlan(), Period: april(t), Students: []Student{{ID: "s1"}},
		LateFee: rule, AsOf: time.Date(2026, 5, 1, 0, 0, 0, 0, time.UTC),
	}
	run, err := Generate(in)
	if err != nil {
		t.Fatalf("generate overdue: %v", err)
	}
	v := run.Vouchers[0]
	if v.LateFee.Minor != 25000 || v.LateFeePeriods != 1 || v.Total.Minor != 645000 || v.Gross.Minor != 645000 {
		t.Fatalf("overdue voucher = %+v", v)
	}
	if len(v.Lines) != 3 || v.Lines[2].Code != LateFeeLineCode || v.Lines[2].Amount.Minor != 25000 {
		t.Fatalf("late fee lines = %+v", v.Lines)
	}

	// Inside the grace period no late fee is added.
	in.AsOf = time.Date(2026, 4, 15, 0, 0, 0, 0, time.UTC)
	notYet, err := Generate(in)
	if err != nil || notYet.Vouchers[0].LateFee.Minor != 0 || notYet.Vouchers[0].Total.Minor != 620000 {
		t.Fatalf("inside grace = %+v err=%v", notYet.Vouchers, err)
	}

	// A disabled rule changes nothing even after the due date.
	in.LateFee.Enabled = false
	in.AsOf = time.Date(2026, 8, 1, 0, 0, 0, 0, time.UTC)
	disabled, err := Generate(in)
	if err != nil || disabled.Vouchers[0].Total.Minor != 620000 || len(disabled.Vouchers[0].Lines) != 2 {
		t.Fatalf("disabled rule = %+v err=%v", disabled.Vouchers, err)
	}
}

func BenchmarkAllocateFees(b *testing.B) {
	period, err := NewPeriod(2026, time.April)
	if err != nil {
		b.Fatal(err)
	}
	plan := basePlan()
	plan.Concessions = []Concession{{Kind: KindStaffChild, Percent: 10}}
	plan.Siblings = SiblingRule{SecondPercent: 10, ThirdPercent: 15}
	students := make([]Student, 100)
	for i := range students {
		students[i] = Student{
			ID: "student-" + strconv.Itoa(i), Class: "Grade 5",
			SiblingIndex: i%3 + 1, Concessions: []string{KindStaffChild},
		}
	}
	in := RunInput{Plan: plan, Period: period, Students: students}
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := Generate(in); err != nil {
			b.Fatal(err)
		}
	}
}

func TestLateFeeWeeklyAndMonthlyPeriods(t *testing.T) {
	rule := customisationstudio.LateFeeRule{
		Enabled: true, GraceDays: 5, AmountMinor: 10000, Frequency: customisationstudio.LateFeeWeekly,
	}
	run, err := Generate(RunInput{
		Plan: basePlan(), Period: april(t), Students: []Student{{ID: "s1"}},
		LateFee: rule, AsOf: time.Date(2026, 5, 3, 0, 0, 0, 0, time.UTC),
	})
	if err != nil {
		t.Fatal(err)
	}
	// Due 10 April + 5 grace days = 15 April; 3 May is 18 days late -> 3 started weeks.
	if got := run.Vouchers[0].LateFee.Minor; got != 30000 {
		t.Fatalf("weekly late fee = %d, want 30000", got)
	}
	rule.Frequency = customisationstudio.LateFeeMonthly
	rule.AmountMinor = 12500
	run, err = Generate(RunInput{
		Plan: basePlan(), Period: april(t), Students: []Student{{ID: "s1"}},
		LateFee: rule, AsOf: time.Date(2026, 5, 20, 0, 0, 0, 0, time.UTC),
	})
	if err != nil {
		t.Fatal(err)
	}
	// 15 April to 20 May is 35 days -> 2 started 30-day periods.
	if got := run.Vouchers[0].LateFee.Minor; got != 25000 {
		t.Fatalf("monthly late fee = %d, want 25000", got)
	}
}
