package brand

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func validInput(tenant string) PublishInput {
	return PublishInput{
		TenantID: tenant, NameLatin: "Al Noor Public School", NameUrdu: "النور پبلک سکول",
		LogoURL: "tenant/logo.png", PrimaryColor: "#0B6B58",
		ReceiptFooter: "Fee receipt footer", IDFooter: "ID card footer", Actor: "admin-1",
	}
}

func TestContrastUsesWCAGMathAndThresholds(t *testing.T) {
	ratio, err := ContrastRatio("#000000", "#FFFFFF")
	if err != nil {
		t.Fatal(err)
	}
	if math.Abs(ratio-21.0) > 0.001 {
		t.Fatalf("black/white ratio = %.4f, want 21", ratio)
	}
	if TextThreshold != 4.5 {
		t.Fatalf("threshold changed: %.1f", TextThreshold)
	}
	report, err := EvaluateBrandContrast("#0B6B58")
	if err != nil {
		t.Fatal(err)
	}
	if !report.Passed || len(report.Checks) != 2 {
		t.Fatalf("emerald report = %+v", report)
	}
	for _, check := range report.Checks {
		if check.Required != TextThreshold || !check.Passed || check.Ratio < TextThreshold {
			t.Fatalf("emerald check = %+v", check)
		}
	}

	low, err := EvaluateBrandContrast("#F0CF7A")
	if err != nil {
		t.Fatal(err)
	}
	if low.Passed {
		t.Fatalf("low contrast gold unexpectedly passed: %+v", low)
	}
	for _, check := range low.Checks {
		if check.Passed || check.Ratio >= check.Required || check.Required != TextThreshold {
			t.Fatalf("gold check = %+v", check)
		}
	}
}

func TestPublishRefusesLowContrastWithRatioAndSavesNothing(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryStore()
	svc := &Service{Store: store, Now: func() time.Time { return time.Date(2026, 12, 16, 8, 0, 0, 0, time.UTC) }}
	input := validInput("tenant-1")
	input.PrimaryColor = "#F0CF7A"

	_, err := svc.Publish(ctx, input)
	if !errors.Is(err, ErrContrast) {
		t.Fatalf("publish low contrast = %v, want ErrContrast", err)
	}
	var contrastErr *ContrastError
	if !errors.As(err, &contrastErr) {
		t.Fatalf("error type = %T, want *ContrastError", err)
	}
	if contrastErr.Report.Passed || len(contrastErr.Report.Checks) != 2 {
		t.Fatalf("contrast report = %+v", contrastErr.Report)
	}
	if !strings.Contains(err.Error(), "#F0CF7A") || !strings.Contains(err.Error(), "1.") || !strings.Contains(err.Error(), ":1") {
		t.Fatalf("refusal must show the colour and ratio: %q", err.Error())
	}
	if _, activeErr := svc.Active(ctx, "tenant-1"); !errors.Is(activeErr, ErrNotFound) {
		t.Fatalf("active after refused publish = %v, want ErrNotFound", activeErr)
	}
	versions, listErr := svc.List(ctx, "tenant-1")
	if listErr != nil || len(versions) != 0 {
		t.Fatalf("versions after refused publish = %+v, %v", versions, listErr)
	}
}

func TestPublishVersionsAndRollback(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryStore()
	now := time.Date(2026, 12, 16, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	first, err := svc.Publish(ctx, validInput("tenant-1"))
	if err != nil {
		t.Fatal(err)
	}
	if first.Version != 1 || !first.Active || first.PrimaryColor != "#0B6B58" ||
		!first.PublishedAt.Equal(now) || first.PublishedBy != "admin-1" {
		t.Fatalf("first version = %+v", first)
	}

	secondInput := validInput("tenant-1")
	secondInput.NameLatin = "Al Noor Academy"
	secondInput.NameUrdu = "النور اکیڈمی"
	secondInput.PrimaryColor = "#064E3B"
	secondInput.ReceiptFooter = ""
	now = now.Add(time.Hour)
	second, err := svc.Publish(ctx, secondInput)
	if err != nil {
		t.Fatal(err)
	}
	if second.Version != 2 || !second.Active {
		t.Fatalf("second version = %+v", second)
	}

	versions, err := svc.List(ctx, "tenant-1")
	if err != nil {
		t.Fatal(err)
	}
	if len(versions) != 2 || versions[0].Version != 1 || versions[0].Active ||
		versions[1].Version != 2 || !versions[1].Active {
		t.Fatalf("versions = %+v", versions)
	}

	rolled, err := svc.Rollback(ctx, "tenant-1", 1, "admin-2")
	if err != nil {
		t.Fatal(err)
	}
	if rolled.Version != 1 || !rolled.Active || rolled.NameLatin != "Al Noor Public School" {
		t.Fatalf("rolled back = %+v", rolled)
	}
	active, err := svc.Active(ctx, "tenant-1")
	if err != nil || active.Version != 1 || !active.Active {
		t.Fatalf("active after rollback = %+v, %v", active, err)
	}
	versions, err = svc.List(ctx, "tenant-1")
	if err != nil || !versions[0].Active || versions[1].Active {
		t.Fatalf("versions after rollback = %+v, %v", versions, err)
	}

	// A new publish after rollback gets the next number and becomes active.
	now = now.Add(time.Hour)
	third, err := svc.Publish(ctx, validInput("tenant-1"))
	if err != nil || third.Version != 3 || !third.Active {
		t.Fatalf("third version = %+v, %v", third, err)
	}
	if _, err := svc.Rollback(ctx, "tenant-1", 99, "admin-2"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown rollback = %v, want ErrNotFound", err)
	}

	// Another tenant cannot read or roll back this tenant's versions.
	if _, err := svc.Active(ctx, "tenant-2"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other tenant active = %v, want ErrNotFound", err)
	}
	if _, err := svc.Rollback(ctx, "tenant-2", 1, "admin-2"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("other tenant rollback = %v, want ErrNotFound", err)
	}
}

func TestPublishValidatesIdentity(t *testing.T) {
	ctx := context.Background()
	svc := &Service{Store: NewMemoryStore()}
	cases := []struct {
		name   string
		mutate func(*PublishInput)
	}{
		{"missing tenant", func(in *PublishInput) { in.TenantID = " " }},
		{"missing actor", func(in *PublishInput) { in.Actor = "" }},
		{"missing latin", func(in *PublishInput) { in.NameLatin = "  " }},
		{"missing urdu", func(in *PublishInput) { in.NameUrdu = "" }},
		{"missing logo", func(in *PublishInput) { in.LogoURL = "" }},
		{"bad colour", func(in *PublishInput) { in.PrimaryColor = "#FFF" }},
		{"word colour", func(in *PublishInput) { in.PrimaryColor = "green" }},
		{"long footer", func(in *PublishInput) { in.ReceiptFooter = strings.Repeat("x", 301) }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			input := validInput("tenant-1")
			tc.mutate(&input)
			if _, err := svc.Publish(ctx, input); !errors.Is(err, ErrInvalid) {
				t.Fatalf("publish = %v, want ErrInvalid", err)
			}
		})
	}
	trimmed := validInput(" tenant-1 ")
	trimmed.NameLatin = "  Al Noor  "
	trimmed.PrimaryColor = " #0b6b58 "
	saved, err := svc.Publish(ctx, trimmed)
	if err != nil {
		t.Fatal(err)
	}
	if saved.TenantID != "tenant-1" || saved.NameLatin != "Al Noor" || saved.PrimaryColor != "#0B6B58" {
		t.Fatalf("saved = %+v", saved)
	}
	if _, err := svc.Rollback(ctx, "tenant-1", 1, "  "); !errors.Is(err, ErrInvalid) {
		t.Fatalf("rollback without actor = %v, want ErrInvalid", err)
	}
}

func TestPlatformChromeStaysCampusCore(t *testing.T) {
	ctx := context.Background()
	svc := &Service{Store: NewMemoryStore()}
	if _, err := svc.Publish(ctx, validInput("tenant-1")); err != nil {
		t.Fatal(err)
	}
	if PlatformSurface != "#FFFFFF" || PlatformInverse != "#FFFFFF" || PlatformBrand != "#0B6B58" {
		t.Fatalf("platform chrome changed: surface=%s inverse=%s brand=%s",
			PlatformSurface, PlatformInverse, PlatformBrand)
	}
}

// TestPlatformColoursMatchTokens stops the server contrast gate from drifting
// away from design/tokens.json and tools/build_tokens.py.
func TestPlatformColoursMatchTokens(t *testing.T) {
	candidates := []string{}
	if root := strings.TrimSpace(os.Getenv("CAMPUSCORE_REPO_ROOT")); root != "" {
		candidates = append(candidates, filepath.Join(root, "design", "tokens.json"))
	}
	candidates = append(candidates,
		filepath.Join("..", "..", "..", "design", "tokens.json"),
		filepath.Join("design", "tokens.json"),
	)
	var raw []byte
	var err error
	for _, candidate := range candidates {
		raw, err = os.ReadFile(candidate)
		if err == nil {
			break
		}
	}
	if err != nil {
		t.Skip("design/tokens.json is not mounted beside the server test tree")
	}
	var tokens struct {
		Palette  map[string]map[string]string `json:"palette"`
		Semantic struct {
			Light map[string]string `json:"light"`
		} `json:"semantic"`
		ContrastPolicy struct {
			Text float64 `json:"text"`
		} `json:"contrastPolicy"`
	}
	if err := json.Unmarshal(raw, &tokens); err != nil {
		t.Fatalf("parse tokens.json: %v", err)
	}
	resolve := func(token string) string {
		ref := tokens.Semantic.Light[token]
		parts := strings.Split(ref, ".")
		if len(parts) != 2 {
			t.Fatalf("token %s has bad ref %q", token, ref)
		}
		return strings.ToUpper(tokens.Palette[parts[0]][parts[1]])
	}
	if got := resolve("bg.surface"); got != PlatformSurface {
		t.Fatalf("PlatformSurface = %s, tokens bg.surface = %s", PlatformSurface, got)
	}
	if got := resolve("text.inverse"); got != PlatformInverse {
		t.Fatalf("PlatformInverse = %s, tokens text.inverse = %s", PlatformInverse, got)
	}
	if got := resolve("bg.brand"); got != PlatformBrand {
		t.Fatalf("PlatformBrand = %s, tokens bg.brand = %s", PlatformBrand, got)
	}
	if tokens.ContrastPolicy.Text != TextThreshold {
		t.Fatalf("TextThreshold = %.1f, tokens contrastPolicy.text = %.1f", TextThreshold, tokens.ContrastPolicy.Text)
	}
}
