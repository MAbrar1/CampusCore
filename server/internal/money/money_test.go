package money

import (
	"errors"
	"math"
	"math/rand"
	"testing"
)

func pkr(n int64) Money { return Money{n, "PKR"} }

func TestAddSub(t *testing.T) {
	if r, err := pkr(100).Add(pkr(250)); err != nil || r != pkr(350) {
		t.Fatal(r, err)
	}
	if r, err := pkr(100).Sub(pkr(250)); err != nil || r != pkr(-150) {
		t.Fatal(r, err)
	}
	if _, err := pkr(1).Add(Money{1, "USD"}); !errors.Is(err, ErrCurrency) {
		t.Fatal("currency mismatch")
	}
	if _, err := pkr(1).Sub(Money{1, "USD"}); !errors.Is(err, ErrCurrency) {
		t.Fatal("currency mismatch")
	}
}

func TestOverflow(t *testing.T) {
	cases := []struct {
		name string
		f    func() error
	}{
		{"max+1", func() error { _, e := pkr(math.MaxInt64).Add(pkr(1)); return e }},
		{"min-1", func() error { _, e := pkr(math.MinInt64).Sub(pkr(1)); return e }},
		{"min+(-1)", func() error { _, e := pkr(math.MinInt64).Add(pkr(-1)); return e }},
		{"0-min", func() error { _, e := pkr(0).Sub(pkr(math.MinInt64)); return e }},
		{"neg min", func() error { _, e := pkr(math.MinInt64).Neg(); return e }},
	}
	for _, c := range cases {
		if err := c.f(); !errors.Is(err, ErrOverflow) {
			t.Errorf("%s: %v", c.name, err)
		}
	}
	if r, err := pkr(math.MaxInt64).Add(pkr(math.MinInt64)); err != nil || r.Minor != -1 {
		t.Fatal("max+min is -1", r, err)
	}
	if r, err := pkr(math.MinInt64).Add(pkr(math.MaxInt64)); err != nil || r.Minor != -1 {
		t.Fatal("min+max is -1", r, err)
	}
}

func TestAllocateKnown(t *testing.T) {
	cases := []struct {
		total  int64
		ratios []int64
		want   []int64
	}{
		{100, []int64{1, 1, 1}, []int64{34, 33, 33}},
		{100, []int64{1}, []int64{100}},
		{5, []int64{1, 1}, []int64{3, 2}},
		{0, []int64{1, 2}, []int64{0, 0}},
		{10, []int64{0, 1, 0}, []int64{0, 10, 0}},
		{-100, []int64{1, 1, 1}, []int64{-34, -33, -33}},
		{1, []int64{1, 1, 1}, []int64{1, 0, 0}},
		{7, []int64{50, 30, 20}, []int64{4, 2, 1}},
	}
	for _, c := range cases {
		got, err := Allocate(pkr(c.total), c.ratios...)
		if err != nil || len(got) != len(c.want) {
			t.Fatal(c, got, err)
		}
		for i := range got {
			if got[i].Minor != c.want[i] || got[i].Currency != "PKR" {
				t.Errorf("total %d ratios %v: got %v want %v", c.total, c.ratios, got, c.want)
				break
			}
		}
	}
}

func TestAllocateErrors(t *testing.T) {
	for _, r := range [][]int64{nil, {}, {0, 0}, {-1, 2}} {
		if _, err := Allocate(pkr(10), r...); !errors.Is(err, ErrRatios) {
			t.Errorf("%v: %v", r, err)
		}
	}
	if _, err := Allocate(pkr(10), math.MaxInt64, math.MaxInt64, math.MaxInt64); !errors.Is(err, ErrOverflow) {
		t.Error("ratio sum overflow")
	}
}

func TestAllocateExtremes(t *testing.T) {
	for _, total := range []int64{math.MaxInt64, math.MinInt64, math.MinInt64 + 1} {
		got, err := Allocate(pkr(total), math.MaxInt64, math.MaxInt64, 1)
		if err != nil {
			t.Fatal(err)
		}
		checkSum(t, total, got)
	}
	got, err := Allocate(pkr(math.MinInt64), 1)
	if err != nil || got[0].Minor != math.MinInt64 {
		t.Fatal(got, err)
	}
}

func checkSum(t *testing.T, total int64, parts []Money) {
	t.Helper()
	var sum int64
	for _, p := range parts {
		if (total >= 0 && p.Minor < 0) || (total <= 0 && p.Minor > 0) {
			t.Fatalf("part sign differs from total: %d %v", total, parts)
		}
		sum += p.Minor // cannot overflow: all parts share the total's sign
	}
	if sum != total {
		t.Fatalf("lost minor units: total %d parts %v sum %d", total, parts, sum)
	}
}

func TestAllocateProperty(t *testing.T) {
	rng := rand.New(rand.NewSource(42))
	for i := 0; i < 20000; i++ {
		n := 1 + rng.Intn(8)
		ratios := make([]int64, n)
		var any bool
		for j := range ratios {
			ratios[j] = rng.Int63n(1000)
			if rng.Intn(5) == 0 {
				ratios[j] = 0
			}
			any = any || ratios[j] > 0
		}
		if !any {
			ratios[0] = 1
		}
		total := rng.Int63n(2_000_000) - 1_000_000
		if rng.Intn(10) == 0 {
			total = rng.Int63() * int64(1-2*rng.Intn(2))
		}
		parts, err := Allocate(pkr(total), ratios...)
		if err != nil {
			t.Fatal(err)
		}
		checkSum(t, total, parts)
		for j, p := range parts {
			if ratios[j] == 0 && p.Minor != 0 {
				t.Fatalf("zero ratio got money: %v %v", ratios, parts)
			}
		}
		if total >= 0 && total < 1<<40 { // each part within 1 unit of its exact share
			var s int64
			for _, r := range ratios {
				s += r
			}
			for j, p := range parts {
				exact := float64(total) * float64(ratios[j]) / float64(s)
				if d := float64(p.Minor) - exact; d > 1 || d < -1 {
					t.Fatalf("part %d off by %f", j, d)
				}
			}
		}
	}
}

func TestParseFormat(t *testing.T) {
	ok := []struct {
		in   string
		want int64
		out  string
	}{
		{"0", 0, "0.00"}, {"1250", 125000, "1250.00"}, {"1250.5", 125050, "1250.50"}, {"1250.50", 125050, "1250.50"},
		{"0.05", 5, "0.05"}, {"-0.05", -5, "-0.05"}, {"-12", -1200, "-12.00"}, {"0.5", 50, "0.50"},
		{"92233720368547758.07", math.MaxInt64, "92233720368547758.07"},
		{"-92233720368547758.08", math.MinInt64, "-92233720368547758.08"},
	}
	for _, c := range ok {
		m, err := ParseDecimal(c.in, "PKR")
		if err != nil || m.Minor != c.want || m.Format() != c.out {
			t.Errorf("%q: got %v %q err %v", c.in, m.Minor, m.Format(), err)
		}
		back, err := ParseDecimal(m.Format(), "PKR")
		if err != nil || back != m {
			t.Errorf("round trip %q failed", c.in)
		}
	}
	bad := []string{"", "-", ".5", "5.", "1.234", "1,000", "1e3", "abc", "+5", " 5", "--5", "1.2.3", "5 "}
	for _, s := range bad {
		if _, err := ParseDecimal(s, "PKR"); !errors.Is(err, ErrParse) {
			t.Errorf("%q should be a parse error, got %v", s, err)
		}
	}
	for _, s := range []string{"92233720368547758.08", "-92233720368547758.09", "99999999999999999999999999"} {
		if _, err := ParseDecimal(s, "PKR"); !errors.Is(err, ErrOverflow) {
			t.Errorf("%q should overflow, got %v", s, err)
		}
	}
	if _, err := ParseDecimal("1", "XXX"); !errors.Is(err, ErrCurrency) {
		t.Error("unknown currency")
	}
	if m, err := ParseDecimal("500", "JPY"); err != nil || m.Minor != 500 || m.Format() != "500" {
		t.Error("JPY has no minor digits", m, err)
	}
	if _, err := ParseDecimal("5.5", "JPY"); err == nil {
		t.Error("JPY rejects fractions")
	}
	if s := pkr(125050).String(); s != "PKR 1250.50" {
		t.Error(s)
	}
}

func TestParseFormatProperty(t *testing.T) {
	rng := rand.New(rand.NewSource(7))
	for i := 0; i < 20000; i++ {
		n := rng.Int63() >> uint(rng.Intn(63))
		if rng.Intn(2) == 0 {
			n = -n
		}
		m := pkr(n)
		back, err := ParseDecimal(m.Format(), "PKR")
		if err != nil || back != m {
			t.Fatalf("%d -> %q -> %v %v", n, m.Format(), back, err)
		}
	}
}

func TestNew(t *testing.T) {
	if _, err := New(1, "PKR"); err != nil {
		t.Fatal(err)
	}
	if _, err := New(1, "pkr"); err == nil {
		t.Fatal("lowercase code rejected")
	}
	if !ValidCurrency("USD") || ValidCurrency("") {
		t.Fatal("ValidCurrency")
	}
}
