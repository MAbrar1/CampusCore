package brand

import (
	"fmt"
	"math"
	"strconv"
	"strings"
)

// TextThreshold mirrors design/tokens.json contrastPolicy.text and the text
// pairs in tools/build_tokens.py.
const TextThreshold = 4.5

// Platform colours stay owned by CampusCore. A tenant brand version never
// replaces platform chrome. TestPlatformColoursMatchTokens keeps these values
// in step with design/tokens.json.
const (
	PlatformSurface = "#FFFFFF"
	PlatformInverse = "#FFFFFF"
	PlatformBrand   = "#0B6B58"
)

// ContrastCheck is one WCAG contrast pair evaluated for a brand colour.
type ContrastCheck struct {
	Name       string  `json:"name"`
	Foreground string  `json:"foreground"`
	Background string  `json:"background"`
	Ratio      float64 `json:"ratio"`
	Required   float64 `json:"required"`
	Passed     bool    `json:"passed"`
}

// RatioText formats the ratio for people, for example "6.45:1".
func (c ContrastCheck) RatioText() string {
	return strconv.FormatFloat(c.Ratio, 'f', 2, 64) + ":1"
}

// ContrastReport is the full result of checking a tenant primary colour.
type ContrastReport struct {
	Checks []ContrastCheck `json:"checks"`
	Passed bool            `json:"passed"`
}

// ContrastError refuses a publish with the failing ratio in the message.
type ContrastError struct {
	Report ContrastReport `json:"contrast"`
	Detail string         `json:"detail"`
}

func (e *ContrastError) Error() string {
	if e == nil {
		return ""
	}
	return e.Detail
}

// Unwrap lets callers test errors.Is(err, ErrContrast).
func (e *ContrastError) Unwrap() error { return ErrContrast }

// NormalizeHexColor validates #RRGGBB and returns uppercase hex.
func NormalizeHexColor(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	if len(value) != 7 || value[0] != '#' {
		return "", fmt.Errorf("primary colour must be a #RRGGBB hex value")
	}
	for i := 1; i < len(value); i++ {
		c := value[i]
		if (c < '0' || c > '9') && (c < 'a' || c > 'f') && (c < 'A' || c > 'F') {
			return "", fmt.Errorf("primary colour must be a #RRGGBB hex value")
		}
	}
	return strings.ToUpper(value), nil
}

func parseHexColor(value string) ([3]float64, error) {
	normalized, err := NormalizeHexColor(value)
	if err != nil {
		return [3]float64{}, err
	}
	var rgb [3]float64
	for i := 0; i < 3; i++ {
		part := normalized[1+i*2 : 3+i*2]
		n, parseErr := strconv.ParseUint(part, 16, 8)
		if parseErr != nil {
			return [3]float64{}, parseErr
		}
		rgb[i] = float64(n) / 255.0
	}
	return rgb, nil
}

// RelativeLuminance implements the WCAG 2.x sRGB relative luminance formula
// used by tools/build_tokens.py.
func RelativeLuminance(hex string) (float64, error) {
	rgb, err := parseHexColor(hex)
	if err != nil {
		return 0, err
	}
	linear := func(c float64) float64 {
		if c <= 0.04045 {
			return c / 12.92
		}
		return math.Pow((c+0.055)/1.055, 2.4)
	}
	return 0.2126*linear(rgb[0]) + 0.7152*linear(rgb[1]) + 0.0722*linear(rgb[2]), nil
}

// ContrastRatio returns the WCAG contrast ratio between two hex colours.
func ContrastRatio(foreground, background string) (float64, error) {
	l1, err := RelativeLuminance(foreground)
	if err != nil {
		return 0, err
	}
	l2, err := RelativeLuminance(background)
	if err != nil {
		return 0, err
	}
	hi, lo := math.Max(l1, l2), math.Min(l1, l2)
	return (hi + 0.05) / (lo + 0.05), nil
}

func round2(v float64) float64 {
	return math.Round(v*100) / 100
}

// EvaluateBrandContrast checks the same two text pairs build_tokens.py checks
// for tenant text and inverse text, both at 4.5:1: text.brand on bg.surface,
// and text.inverse on bg.brand.
func EvaluateBrandContrast(primary string) (ContrastReport, error) {
	normalized, err := NormalizeHexColor(primary)
	if err != nil {
		return ContrastReport{}, err
	}
	pairs := []struct {
		name       string
		foreground string
		background string
	}{
		{name: "text.brand on bg.surface", foreground: normalized, background: PlatformSurface},
		{name: "text.inverse on bg.brand", foreground: PlatformInverse, background: normalized},
	}
	report := ContrastReport{Passed: true, Checks: make([]ContrastCheck, 0, len(pairs))}
	for _, pair := range pairs {
		ratio, ratioErr := ContrastRatio(pair.foreground, pair.background)
		if ratioErr != nil {
			return ContrastReport{}, ratioErr
		}
		check := ContrastCheck{
			Name: pair.name, Foreground: pair.foreground, Background: pair.background,
			Ratio: round2(ratio), Required: TextThreshold, Passed: ratio >= TextThreshold,
		}
		if !check.Passed {
			report.Passed = false
		}
		report.Checks = append(report.Checks, check)
	}
	return report, nil
}

func contrastFailureDetail(primary string, report ContrastReport) string {
	for _, check := range report.Checks {
		if !check.Passed {
			return fmt.Sprintf(
				"Brand colour %s fails contrast: %s ratio %s is below %.1f:1 (%s on %s).",
				primary, check.Name, check.RatioText(), check.Required, check.Foreground, check.Background,
			)
		}
	}
	return "Brand colour fails the contrast gate."
}
