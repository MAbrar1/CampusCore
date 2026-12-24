// Package money represents amounts as int64 minor units plus an ISO 4217 currency code.
// No floating point is used anywhere; every arithmetic step is overflow-checked.
package money

import (
	"errors"
	"fmt"
	"math"
	"math/bits"
	"sort"
	"strings"
)

var (
	ErrCurrency   = errors.New("money: currency mismatch or unsupported")
	ErrOverflow   = errors.New("money: overflow")
	ErrParse      = errors.New("money: invalid decimal")
	ErrRatios     = errors.New("money: invalid ratios")
	ErrNoExponent = errors.New("money: unknown currency exponent")
)

// exponents lists supported currencies and their minor-unit digits.
var exponents = map[string]int{
	"PKR": 2,
	"USD": 2,
	"EUR": 2,
	"GBP": 2,
	"AED": 2,
	"SAR": 2,
	"JPY": 0,
}

type Money struct {
	Minor    int64
	Currency string
}

// New returns an amount, rejecting unsupported currencies.
func New(minor int64, currency string) (Money, error) {
	code := strings.TrimSpace(currency)
	if _, ok := exponents[code]; !ok {
		return Money{}, fmt.Errorf("%w: %q", ErrCurrency, currency)
	}
	return Money{Minor: minor, Currency: code}, nil
}

// ValidCurrency reports whether the code is supported.
func ValidCurrency(code string) bool {
	_, ok := exponents[strings.TrimSpace(code)]
	return ok
}

// Exponent returns the minor-unit exponent for a supported currency.
func Exponent(code string) (int, bool) {
	exp, ok := exponents[strings.TrimSpace(code)]
	return exp, ok
}

func (m Money) Add(o Money) (Money, error) {
	if m.Currency == "" || o.Currency == "" || m.Currency != o.Currency {
		return Money{}, ErrCurrency
	}
	s := m.Minor + o.Minor
	if (o.Minor > 0 && s < m.Minor) || (o.Minor < 0 && s > m.Minor) {
		return Money{}, ErrOverflow
	}
	return Money{Minor: s, Currency: m.Currency}, nil
}

func (m Money) Sub(o Money) (Money, error) {
	if m.Currency == "" || o.Currency == "" || m.Currency != o.Currency {
		return Money{}, ErrCurrency
	}
	if o.Minor == math.MinInt64 {
		return Money{}, ErrOverflow
	}
	return m.Add(Money{Minor: -o.Minor, Currency: o.Currency})
}

// Neg negates, failing for MinInt64.
func (m Money) Neg() (Money, error) {
	if m.Minor == math.MinInt64 {
		return Money{}, ErrOverflow
	}
	return Money{Minor: -m.Minor, Currency: m.Currency}, nil
}

func absToUint64(v int64) uint64 {
	if v < 0 {
		return uint64(-(v + 1)) + 1 // safe for math.MinInt64
	}
	return uint64(v)
}

// Allocate splits total across ratios by the largest-remainder method. The parts always
// sum to total exactly; leftover minor units go to the largest fractional remainders,
// ties to the lowest index. Ratios must be non-negative with a positive sum.
func Allocate(total Money, ratios ...int64) ([]Money, error) {
	if !ValidCurrency(total.Currency) {
		return nil, fmt.Errorf("%w: %q", ErrCurrency, total.Currency)
	}
	if len(ratios) == 0 {
		return nil, ErrRatios
	}

	var sum uint64
	for _, r := range ratios {
		if r < 0 {
			return nil, ErrRatios
		}
		var carry uint64
		sum, carry = bits.Add64(sum, uint64(r), 0)
		if carry != 0 {
			return nil, ErrOverflow
		}
	}
	if sum == 0 {
		return nil, ErrRatios
	}

	neg := total.Minor < 0
	abs := absToUint64(total.Minor)

	parts := make([]uint64, len(ratios))
	rems := make([]uint64, len(ratios))
	var used uint64
	for i, r := range ratios {
		// abs*r/sum: r <= sum so the quotient is <= abs and Div64 cannot overflow.
		hi, lo := bits.Mul64(abs, uint64(r))
		parts[i], rems[i] = bits.Div64(hi, lo, sum)
		used += parts[i]
	}

	idx := make([]int, len(ratios))
	for i := range idx {
		idx[i] = i
	}
	sort.SliceStable(idx, func(a, b int) bool { return rems[idx[a]] > rems[idx[b]] })

	leftover := abs - used
	for n := uint64(0); n < leftover; n++ {
		parts[idx[n]]++
	}

	out := make([]Money, len(parts))
	for i, p := range parts {
		out[i] = Money{Currency: total.Currency}
		if neg {
			if p == uint64(1)<<63 {
				out[i].Minor = math.MinInt64
			} else {
				out[i].Minor = -int64(p)
			}
		} else {
			out[i].Minor = int64(p)
		}
	}
	return out, nil
}

// ParseDecimal parses a plain decimal such as "1250", "1250.5" or "-0.05". It accepts at
// most the currency's minor digits (no rounding), no grouping separators, no exponent.
func ParseDecimal(s, currency string) (Money, error) {
	code := strings.TrimSpace(currency)
	exp, ok := exponents[code]
	if !ok {
		return Money{}, fmt.Errorf("%w: %q", ErrCurrency, currency)
	}

	// Money literals are strict: no surrounding space and no leading plus sign, so a
	// pasted cell cannot carry an invisible difference into the ledger.
	raw := s
	if raw == "" || raw != strings.TrimSpace(raw) {
		return Money{}, fmt.Errorf("%w: %q", ErrParse, s)
	}

	neg := false
	if strings.HasPrefix(raw, "-") {
		neg = true
		raw = raw[1:]
	}

	whole, frac, hasDot := strings.Cut(raw, ".")
	if whole == "" || !digits(whole) || (hasDot && (frac == "" || !digits(frac))) || len(frac) > exp {
		return Money{}, fmt.Errorf("%w: %q", ErrParse, s)
	}

	if exp > 0 {
		frac += strings.Repeat("0", exp-len(frac))
	}

	var v uint64
	combined := whole + frac
	for i := 0; i < len(combined); i++ {
		d := uint64(combined[i] - '0')
		if v > (math.MaxUint64-d)/10 {
			return Money{}, ErrOverflow
		}
		v = v*10 + d
	}

	switch {
	case neg && v <= uint64(1)<<63:
		if v == uint64(1)<<63 {
			return Money{Minor: math.MinInt64, Currency: code}, nil
		}
		return Money{Minor: -int64(v), Currency: code}, nil
	case !neg && v <= math.MaxInt64:
		return Money{Minor: int64(v), Currency: code}, nil
	default:
		return Money{}, ErrOverflow
	}
}

func digits(s string) bool {
	if len(s) == 0 {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

// Format renders the amount as a plain decimal with the currency's fixed digits, no
// symbol and no grouping, e.g. "1250.50".
func (m Money) Format() string {
	exp, ok := exponents[m.Currency]
	if !ok {
		exp = 0
	}
	u := absToUint64(m.Minor)
	s := fmt.Sprintf("%d", u)
	if exp > 0 {
		if len(s) <= exp {
			s = strings.Repeat("0", exp-len(s)+1) + s
		}
		s = s[:len(s)-exp] + "." + s[len(s)-exp:]
	}
	if m.Minor < 0 {
		s = "-" + s
	}
	return s
}

// String is "PKR 1250.50".
func (m Money) String() string {
	if m.Currency == "" {
		return m.Format()
	}
	return m.Currency + " " + m.Format()
}
