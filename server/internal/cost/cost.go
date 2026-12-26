// Package cost implements the platform cost and usage center: in-app usage
// metering, statement lines with actual/estimated labels, shared-cost
// allocation by usage share (with unallocated remainder shown), and monthly
// budgets with soft warning, hard cap and channel auto-throttle state.
package cost

import (
	"errors"
	"fmt"
	"math"
	"math/big"
	"sort"
	"strings"
	"time"
)

const (
	ActionRead   = "platform.cost.read"
	ActionManage = "platform.cost.manage"
)

var (
	ErrInvalid  = errors.New("cost: invalid request")
	ErrNotFound = errors.New("cost: not found")
	ErrConflict = errors.New("cost: budget version conflict")
)

const defaultCurrency = "PKR"

var validCategories = map[string]bool{
	"cloud_compute_database": true, "network": true, "storage_backup": true,
	"sync": true, "sms": true, "whatsapp": true, "voice": true,
	"ai_ocr": true, "email": true, "payment_fees": true,
	"hardware_service": true, "other": true,
}

var validClassifications = map[string]bool{"actual": true, "estimated": true}

var validAllocationMethods = map[string]bool{"direct": true, "usage_share": true}

// Channels that can be throttled when a hard cap is reached.
var validThrottleChannels = map[string]bool{
	"sms": true, "whatsapp": true, "voice": true, "ai_ocr": true, "email": true,
}

type BranchTarget struct {
	ID   string `json:"id"`
	Code string `json:"code"`
	Name string `json:"name"`
}

type TenantTarget struct {
	ID       string         `json:"id"`
	Code     string         `json:"code"`
	Branches []BranchTarget `json:"branches"`
}

type MeterEvent struct {
	ID                   string    `json:"id"`
	TenantID             string    `json:"tenantId"`
	BranchID             string    `json:"branchId"`
	Month                string    `json:"month"`
	Category             string    `json:"category"`
	Provider             string    `json:"provider"`
	MetricKey            string    `json:"metricKey"`
	Quantity             float64   `json:"quantity"`
	Unit                 string    `json:"unit"`
	UnitRateMinor        int64     `json:"unitRateMinor"`
	Currency             string    `json:"currency"`
	NativeCurrency       string    `json:"nativeCurrency"`
	ExchangeRate         float64   `json:"exchangeRate"`
	FxCapturedAt         time.Time `json:"fxCapturedAt"`
	AmountMinor          int64     `json:"amountMinor"`
	Classification       string    `json:"classification"`
	AllocationMethod     string    `json:"allocationMethod"`
	InvoiceRef           string    `json:"invoiceRef"`
	ReconciliationStatus string    `json:"reconciliationStatus"`
	OccurredAt           time.Time `json:"occurredAt"`
	IdempotencyKey       string    `json:"idempotencyKey"`
	CreatedBy            string    `json:"createdBy"`
	CreatedAt            time.Time `json:"createdAt"`
}

type SharedPool struct {
	ID                   string    `json:"id"`
	TenantID             string    `json:"tenantId"`
	BranchID             string    `json:"branchId"`
	Month                string    `json:"month"`
	Category             string    `json:"category"`
	Provider             string    `json:"provider"`
	Description          string    `json:"description"`
	TotalMinor           int64     `json:"totalMinor"`
	Currency             string    `json:"currency"`
	Classification       string    `json:"classification"`
	AllocationMethod     string    `json:"allocationMethod"`
	BasisMetricKey       string    `json:"basisMetricKey"`
	InvoiceRef           string    `json:"invoiceRef"`
	ReconciliationStatus string    `json:"reconciliationStatus"`
	IdempotencyKey       string    `json:"idempotencyKey"`
	CreatedBy            string    `json:"createdBy"`
	CreatedAt            time.Time `json:"createdAt"`
}

type Budget struct {
	ID               string    `json:"id"`
	TenantID         string    `json:"tenantId"`
	BranchID         string    `json:"branchId"`
	SoftWarningMinor int64     `json:"softWarningMinor"`
	HardCapMinor     int64     `json:"hardCapMinor"`
	AutoThrottle     bool      `json:"autoThrottle"`
	ThrottleChannels []string  `json:"throttleChannels"`
	Currency         string    `json:"currency"`
	Enabled          bool      `json:"enabled"`
	Version          int64     `json:"version"`
	LastOperationID  string    `json:"lastOperationId"`
	UpdatedBy        string    `json:"updatedBy"`
	UpdatedAt        time.Time `json:"updatedAt"`
}

type Alert struct {
	ID         string    `json:"id"`
	BudgetID   string    `json:"budgetId"`
	TenantID   string    `json:"tenantId"`
	BranchID   string    `json:"branchId"`
	Month      string    `json:"month"`
	Level      string    `json:"level"`
	SpentMinor int64     `json:"spentMinor"`
	CreatedAt  time.Time `json:"createdAt"`
}

type ActiveStudentCount struct {
	ID             string    `json:"id"`
	TenantID       string    `json:"tenantId"`
	BranchID       string    `json:"branchId"`
	Month          string    `json:"month"`
	ActiveStudents int       `json:"activeStudents"`
	UpdatedBy      string    `json:"updatedBy"`
	UpdatedAt      time.Time `json:"updatedAt"`
}

type BudgetView struct {
	Budget
	Month             string   `json:"month"`
	SpentMinor        int64    `json:"spentMinor"`
	Level             string   `json:"level"`
	ThrottleActive    bool     `json:"throttleActive"`
	ThrottledChannels []string `json:"throttledChannels"`
	Alerts            []Alert  `json:"alerts"`
}

type StatementLine struct {
	ID                   string  `json:"id"`
	Source               string  `json:"source"`
	TenantID             string  `json:"tenantId"`
	BranchID             string  `json:"branchId"`
	Category             string  `json:"category"`
	Provider             string  `json:"provider"`
	MetricKey            string  `json:"metricKey"`
	Description          string  `json:"description"`
	Quantity             float64 `json:"quantity"`
	Unit                 string  `json:"unit"`
	UnitRateMinor        int64   `json:"unitRateMinor"`
	Currency             string  `json:"currency"`
	NativeCurrency       string  `json:"nativeCurrency"`
	ExchangeRate         float64 `json:"exchangeRate"`
	FxCapturedAt         string  `json:"fxCapturedAt"`
	AmountMinor          int64   `json:"amountMinor"`
	Classification       string  `json:"classification"`
	AllocationMethod     string  `json:"allocationMethod"`
	InvoiceRef           string  `json:"invoiceRef"`
	ReconciliationStatus string  `json:"reconciliationStatus"`
	OccurredAt           string  `json:"occurredAt"`
	BasisMetricKey       string  `json:"basisMetricKey,omitempty"`
}

type Statement struct {
	Month                     string          `json:"month"`
	TenantID                  string          `json:"tenantId"`
	BranchID                  string          `json:"branchId"`
	Currency                  string          `json:"currency"`
	Lines                     []StatementLine `json:"lines"`
	TotalMinor                int64           `json:"totalMinor"`
	ActualMinor               int64           `json:"actualMinor"`
	EstimatedMinor            int64           `json:"estimatedMinor"`
	UnallocatedMinor          int64           `json:"unallocatedMinor"`
	MeteredEventCount         int             `json:"meteredEventCount"`
	ActiveStudents            int             `json:"activeStudents"`
	CostPerActiveStudentMinor *int64          `json:"costPerActiveStudentMinor"`
	GeneratedAt               string          `json:"generatedAt"`
}

// MeterInput is the API payload for recording one meter event.
type MeterInput struct {
	OperationID      string  `json:"operationId"`
	TenantID         string  `json:"tenantId"`
	BranchID         string  `json:"branchId"`
	Month            string  `json:"month"`
	Category         string  `json:"category"`
	Provider         string  `json:"provider"`
	MetricKey        string  `json:"metricKey"`
	Quantity         float64 `json:"quantity"`
	Unit             string  `json:"unit"`
	UnitRateMinor    int64   `json:"unitRateMinor"`
	Currency         string  `json:"currency"`
	NativeCurrency   string  `json:"nativeCurrency"`
	ExchangeRate     float64 `json:"exchangeRate"`
	Classification   string  `json:"classification"`
	AllocationMethod string  `json:"allocationMethod"`
	InvoiceRef       string  `json:"invoiceRef"`
	OccurredAt       string  `json:"occurredAt"`
}

// PoolInput is the API payload for adding a shared-cost pool.
type PoolInput struct {
	OperationID    string `json:"operationId"`
	TenantID       string `json:"tenantId"`
	BranchID       string `json:"branchId"`
	Month          string `json:"month"`
	Category       string `json:"category"`
	Provider       string `json:"provider"`
	Description    string `json:"description"`
	TotalMinor     int64  `json:"totalMinor"`
	Currency       string `json:"currency"`
	Classification string `json:"classification"`
	BasisMetricKey string `json:"basisMetricKey"`
	InvoiceRef     string `json:"invoiceRef"`
}

// BudgetInput is the API payload for creating or changing a budget.
type BudgetInput struct {
	OperationID      string   `json:"operationId"`
	TenantID         string   `json:"tenantId"`
	BranchID         string   `json:"branchId"`
	Month            string   `json:"month"`
	Reason           string   `json:"reason"`
	ExpectedVersion  int64    `json:"expectedVersion"`
	SoftWarningMinor int64    `json:"softWarningMinor"`
	HardCapMinor     int64    `json:"hardCapMinor"`
	AutoThrottle     bool     `json:"autoThrottle"`
	ThrottleChannels []string `json:"throttleChannels"`
	Currency         string   `json:"currency"`
	Enabled          *bool    `json:"enabled,omitempty"`
}

type ActiveStudentsInput struct {
	OperationID    string `json:"operationId"`
	TenantID       string `json:"tenantId"`
	BranchID       string `json:"branchId"`
	Month          string `json:"month"`
	Reason         string `json:"reason"`
	ActiveStudents int    `json:"activeStudents"`
}

func validMonth(s string) bool {
	if len(s) != 7 || s[4] != '-' {
		return false
	}
	for i, c := range s {
		if i == 4 {
			continue
		}
		if c < '0' || c > '9' {
			return false
		}
	}
	m := int(s[5]-'0')*10 + int(s[6]-'0')
	return m >= 1 && m <= 12
}

func validUUID(s string) bool {
	if len(s) != 36 {
		return false
	}
	for i, c := range s {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if c != '-' {
				return false
			}
			continue
		}
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}

func clean(value string) string { return strings.TrimSpace(value) }

func normalizeCurrency(value string) (string, error) {
	s := strings.ToUpper(clean(value))
	if s == "" {
		return defaultCurrency, nil
	}
	if len(s) != 3 {
		return "", fmt.Errorf("%w: currency must be a three-letter ISO code", ErrInvalid)
	}
	for _, c := range s {
		if c < 'A' || c > 'Z' {
			return "", fmt.Errorf("%w: currency must be a three-letter ISO code", ErrInvalid)
		}
	}
	return s, nil
}

func normalizeKey(value string, min int) (string, error) {
	s := clean(value)
	if len(s) < min {
		return "", fmt.Errorf("%w: value is too short", ErrInvalid)
	}
	if len(s) > 160 {
		return "", fmt.Errorf("%w: value is too long", ErrInvalid)
	}
	return s, nil
}

func normalizeChannels(values []string) ([]string, error) {
	seen := map[string]bool{}
	out := make([]string, 0, len(values))
	for _, raw := range values {
		ch := strings.ToLower(clean(raw))
		if ch == "" {
			continue
		}
		if !validThrottleChannels[ch] {
			return nil, fmt.Errorf("%w: unknown throttle channel %q", ErrInvalid, raw)
		}
		if !seen[ch] {
			seen[ch] = true
			out = append(out, ch)
		}
	}
	sort.Strings(out)
	if out == nil {
		out = []string{}
	}
	return out, nil
}

func validateTenantBranchMonth(tenantID, branchID, month string) error {
	if !validUUID(tenantID) {
		return fmt.Errorf("%w: tenantId must be a UUID", ErrInvalid)
	}
	if branchID != "" && !validUUID(branchID) {
		return fmt.Errorf("%w: branchId must be a UUID", ErrInvalid)
	}
	if !validMonth(month) {
		return fmt.Errorf("%w: month must be YYYY-MM", ErrInvalid)
	}
	return nil
}

// scopeFields validates the fields every cost command shares and returns them cleaned.
func scopeFields(operationID, tenantID, branchID, monthValue string) (op, tenant, branch, month string, err error) {
	op, err = normalizeKey(operationID, 8)
	if err != nil {
		return "", "", "", "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	tenant, branch, month = clean(tenantID), clean(branchID), clean(monthValue)
	if err := validateTenantBranchMonth(tenant, branch, month); err != nil {
		return "", "", "", "", err
	}
	return op, tenant, branch, month, nil
}

func prepareMeter(in MeterInput, now time.Time) (MeterEvent, error) {
	op, tenant, branch, month, err := scopeFields(in.OperationID, in.TenantID, in.BranchID, in.Month)
	if err != nil {
		return MeterEvent{}, err
	}
	category := strings.ToLower(clean(in.Category))
	if !validCategories[category] {
		return MeterEvent{}, fmt.Errorf("%w: unknown cost category", ErrInvalid)
	}
	provider, err := normalizeKey(in.Provider, 1)
	if err != nil {
		return MeterEvent{}, fmt.Errorf("%w: provider is required", ErrInvalid)
	}
	metric, err := normalizeKey(in.MetricKey, 1)
	if err != nil {
		return MeterEvent{}, fmt.Errorf("%w: metricKey is required", ErrInvalid)
	}
	unit, err := normalizeKey(in.Unit, 1)
	if err != nil {
		return MeterEvent{}, fmt.Errorf("%w: unit is required", ErrInvalid)
	}
	if math.IsNaN(in.Quantity) || math.IsInf(in.Quantity, 0) || in.Quantity <= 0 || in.Quantity > 1e12 {
		return MeterEvent{}, fmt.Errorf("%w: quantity must be a positive number", ErrInvalid)
	}
	if in.UnitRateMinor < 0 || in.UnitRateMinor > 1e15 {
		return MeterEvent{}, fmt.Errorf("%w: unitRateMinor must be zero or positive", ErrInvalid)
	}
	if in.UnitRateMinor > 0 && in.Quantity > float64(math.MaxInt64)/float64(in.UnitRateMinor) {
		return MeterEvent{}, fmt.Errorf("%w: amount is too large", ErrInvalid)
	}
	currency, err := normalizeCurrency(in.Currency)
	if err != nil {
		return MeterEvent{}, err
	}
	native, err := normalizeCurrency(in.NativeCurrency)
	if err != nil {
		return MeterEvent{}, err
	}
	fx := in.ExchangeRate
	if fx == 0 {
		fx = 1
	}
	if math.IsNaN(fx) || math.IsInf(fx, 0) || fx <= 0 {
		return MeterEvent{}, fmt.Errorf("%w: exchangeRate must be positive", ErrInvalid)
	}
	classification := strings.ToLower(clean(in.Classification))
	if !validClassifications[classification] {
		return MeterEvent{}, fmt.Errorf("%w: classification must be actual or estimated", ErrInvalid)
	}
	method := strings.ToLower(clean(in.AllocationMethod))
	if !validAllocationMethods[method] {
		return MeterEvent{}, fmt.Errorf("%w: allocationMethod must be direct or usage_share", ErrInvalid)
	}
	invoiceRef := strings.TrimSpace(in.InvoiceRef)
	if len(invoiceRef) > 120 {
		return MeterEvent{}, fmt.Errorf("%w: invoiceRef is too long", ErrInvalid)
	}
	occurred := now.UTC()
	if s := clean(in.OccurredAt); s != "" {
		t, err := time.Parse(time.RFC3339, s)
		if err != nil {
			return MeterEvent{}, fmt.Errorf("%w: occurredAt must be RFC3339", ErrInvalid)
		}
		occurred = t.UTC()
	}
	if occurred.Format("2006-01") != month {
		return MeterEvent{}, fmt.Errorf("%w: occurredAt must fall in the statement month", ErrInvalid)
	}
	amount := int64(math.Round(in.Quantity * float64(in.UnitRateMinor)))
	if amount < 0 {
		return MeterEvent{}, fmt.Errorf("%w: amount must be zero or positive", ErrInvalid)
	}
	return MeterEvent{
		TenantID: tenant, BranchID: branch, Month: month, Category: category,
		Provider: provider, MetricKey: metric, Quantity: in.Quantity, Unit: unit,
		UnitRateMinor: in.UnitRateMinor, Currency: currency, NativeCurrency: native,
		ExchangeRate: fx, FxCapturedAt: now.UTC(), AmountMinor: amount,
		Classification: classification, AllocationMethod: method,
		InvoiceRef: invoiceRef, ReconciliationStatus: "pending",
		OccurredAt: occurred, IdempotencyKey: op,
	}, nil
}

func preparePool(in PoolInput) (SharedPool, error) {
	op, tenant, branch, month, err := scopeFields(in.OperationID, in.TenantID, in.BranchID, in.Month)
	if err != nil {
		return SharedPool{}, err
	}
	category := strings.ToLower(clean(in.Category))
	if !validCategories[category] {
		return SharedPool{}, fmt.Errorf("%w: unknown cost category", ErrInvalid)
	}
	provider, err := normalizeKey(in.Provider, 1)
	if err != nil {
		return SharedPool{}, fmt.Errorf("%w: provider is required", ErrInvalid)
	}
	description, err := normalizeKey(in.Description, 2)
	if err != nil {
		return SharedPool{}, fmt.Errorf("%w: description is required", ErrInvalid)
	}
	if in.TotalMinor <= 0 {
		return SharedPool{}, fmt.Errorf("%w: totalMinor must be positive", ErrInvalid)
	}
	currency, err := normalizeCurrency(in.Currency)
	if err != nil {
		return SharedPool{}, err
	}
	classification := strings.ToLower(clean(in.Classification))
	if !validClassifications[classification] {
		return SharedPool{}, fmt.Errorf("%w: classification must be actual or estimated", ErrInvalid)
	}
	basis, err := normalizeKey(in.BasisMetricKey, 1)
	if err != nil {
		return SharedPool{}, fmt.Errorf("%w: basisMetricKey is required", ErrInvalid)
	}
	invoiceRef := strings.TrimSpace(in.InvoiceRef)
	if len(invoiceRef) > 120 {
		return SharedPool{}, fmt.Errorf("%w: invoiceRef is too long", ErrInvalid)
	}
	return SharedPool{
		TenantID: tenant, BranchID: branch, Month: month, Category: category,
		Provider: provider, Description: description, TotalMinor: in.TotalMinor,
		Currency: currency, Classification: classification, AllocationMethod: "usage_share",
		BasisMetricKey: basis, InvoiceRef: invoiceRef, ReconciliationStatus: "pending",
		IdempotencyKey: op,
	}, nil
}

func prepareBudget(in BudgetInput) (Budget, error) {
	op, tenant, branch, _, err := scopeFields(in.OperationID, in.TenantID, in.BranchID, in.Month)
	if err != nil {
		return Budget{}, err
	}
	if len(clean(in.Reason)) < 3 {
		return Budget{}, fmt.Errorf("%w: a reason of at least 3 characters is required", ErrInvalid)
	}
	if in.SoftWarningMinor < 0 || in.HardCapMinor <= 0 || in.SoftWarningMinor > in.HardCapMinor {
		return Budget{}, fmt.Errorf("%w: hard cap must be positive and at least the soft warning", ErrInvalid)
	}
	channels, err := normalizeChannels(in.ThrottleChannels)
	if err != nil {
		return Budget{}, err
	}
	currency, err := normalizeCurrency(in.Currency)
	if err != nil {
		return Budget{}, err
	}
	enabled := true
	if in.Enabled != nil {
		enabled = *in.Enabled
	}
	if in.ExpectedVersion < 0 {
		return Budget{}, fmt.Errorf("%w: expectedVersion cannot be negative", ErrInvalid)
	}
	return Budget{
		TenantID: tenant, BranchID: branch, SoftWarningMinor: in.SoftWarningMinor,
		HardCapMinor: in.HardCapMinor, AutoThrottle: in.AutoThrottle,
		ThrottleChannels: channels, Currency: currency, Enabled: enabled,
		LastOperationID: op,
	}, nil
}

func prepareActiveStudents(in ActiveStudentsInput) (ActiveStudentCount, error) {
	_, tenant, branch, month, err := scopeFields(in.OperationID, in.TenantID, in.BranchID, in.Month)
	if err != nil {
		return ActiveStudentCount{}, err
	}
	if in.ActiveStudents < 0 {
		return ActiveStudentCount{}, fmt.Errorf("%w: activeStudents cannot be negative", ErrInvalid)
	}
	if len(clean(in.Reason)) < 3 {
		return ActiveStudentCount{}, fmt.Errorf("%w: a reason of at least 3 characters is required", ErrInvalid)
	}
	return ActiveStudentCount{
		TenantID: tenant, BranchID: branch, Month: month, ActiveStudents: in.ActiveStudents,
	}, nil
}

// allocatePool splits total by usage quantity using largest-remainder rounding.
// The returned allocations never exceed total; the remainder is unallocated.
func allocatePool(total int64, usage map[string]float64) (map[string]int64, int64) {
	out := map[string]int64{}
	if total <= 0 || len(usage) == 0 {
		return out, total
	}
	type share struct {
		branch string
		qty    int64
		base   int64
		rem    *big.Int
	}
	shares := make([]share, 0, len(usage))
	var totalQty int64
	for branch, q := range usage {
		if q <= 0 || math.IsNaN(q) || math.IsInf(q, 0) {
			continue
		}
		scaled := int64(math.Round(q * 10000))
		if scaled <= 0 {
			continue
		}
		shares = append(shares, share{branch: branch, qty: scaled})
		totalQty += scaled
	}
	if totalQty <= 0 {
		return out, total
	}
	sort.Slice(shares, func(i, j int) bool { return shares[i].branch < shares[j].branch })
	denom := big.NewInt(totalQty)
	allocated := int64(0)
	for i := range shares {
		product := new(big.Int).Mul(big.NewInt(total), big.NewInt(shares[i].qty))
		base := new(big.Int).Quo(product, denom)
		rem := new(big.Int).Rem(product, denom)
		shares[i].base = base.Int64()
		shares[i].rem = rem
		allocated += shares[i].base
	}
	left := total - allocated
	if left > 0 {
		order := append([]share(nil), shares...)
		sort.SliceStable(order, func(i, j int) bool {
			c := order[i].rem.Cmp(order[j].rem)
			if c != 0 {
				return c > 0
			}
			return order[i].branch < order[j].branch
		})
		for i := 0; i < len(order) && left > 0; i++ {
			out[order[i].branch] = order[i].base + 1
			left--
		}
	}
	for _, sh := range shares {
		if _, set := out[sh.branch]; !set {
			out[sh.branch] = sh.base
		}
	}
	var sum int64
	for _, amount := range out {
		sum += amount
	}
	return out, total - sum
}

func buildStatement(tenantID, branchID, month string, events []MeterEvent, pools []SharedPool, counts []ActiveStudentCount, now time.Time) Statement {
	lines := make([]StatementLine, 0)
	usageByMetric := map[string]map[string]float64{}
	for _, ev := range events {
		if ev.BranchID != "" {
			if usageByMetric[ev.MetricKey] == nil {
				usageByMetric[ev.MetricKey] = map[string]float64{}
			}
			usageByMetric[ev.MetricKey][ev.BranchID] += ev.Quantity
		}
	}
	for _, ev := range events {
		if branchID != "" && ev.BranchID != branchID {
			continue
		}
		lines = append(lines, StatementLine{
			ID: ev.ID, Source: "meter_event", TenantID: ev.TenantID, BranchID: ev.BranchID,
			Category: ev.Category, Provider: ev.Provider, MetricKey: ev.MetricKey,
			Description: ev.MetricKey, Quantity: ev.Quantity, Unit: ev.Unit,
			UnitRateMinor: ev.UnitRateMinor, Currency: ev.Currency, NativeCurrency: ev.NativeCurrency,
			ExchangeRate: ev.ExchangeRate, FxCapturedAt: ev.FxCapturedAt.UTC().Format(time.RFC3339),
			AmountMinor: ev.AmountMinor, Classification: ev.Classification,
			AllocationMethod: ev.AllocationMethod, InvoiceRef: ev.InvoiceRef,
			ReconciliationStatus: ev.ReconciliationStatus,
			OccurredAt:           ev.OccurredAt.UTC().Format(time.RFC3339),
		})
	}
	meteredCount := len(lines)
	unallocatedTotal := int64(0)
	for _, pool := range pools {
		if branchID != "" && pool.BranchID != "" && pool.BranchID != branchID {
			continue
		}
		base := StatementLine{
			ID: pool.ID, Source: "shared_allocation", TenantID: pool.TenantID,
			Category: pool.Category, Provider: pool.Provider, MetricKey: pool.BasisMetricKey,
			Description: pool.Description, Currency: pool.Currency, NativeCurrency: pool.Currency,
			ExchangeRate: 1, FxCapturedAt: pool.CreatedAt.UTC().Format(time.RFC3339),
			Classification: pool.Classification, AllocationMethod: pool.AllocationMethod,
			InvoiceRef: pool.InvoiceRef, ReconciliationStatus: pool.ReconciliationStatus,
			OccurredAt: pool.CreatedAt.UTC().Format(time.RFC3339), BasisMetricKey: pool.BasisMetricKey,
		}
		if pool.BranchID != "" {
			if branchID == "" || branchID == pool.BranchID {
				base.BranchID = pool.BranchID
				base.AmountMinor = pool.TotalMinor
				lines = append(lines, base)
			}
			continue
		}
		usage := map[string]float64{}
		for b, q := range usageByMetric[pool.BasisMetricKey] {
			if q > 0 {
				usage[b] = q
			}
		}
		allocations, unallocated := allocatePool(pool.TotalMinor, usage)
		unallocatedTotal += unallocated
		if branchID != "" {
			if amount := allocations[branchID]; amount > 0 {
				line := base
				line.BranchID = branchID
				line.AmountMinor = amount
				lines = append(lines, line)
			}
			continue
		}
		branches := make([]string, 0, len(allocations))
		for b := range allocations {
			branches = append(branches, b)
		}
		sort.Strings(branches)
		for _, b := range branches {
			if allocations[b] <= 0 {
				continue
			}
			line := base
			line.BranchID = b
			line.AmountMinor = allocations[b]
			lines = append(lines, line)
		}
		if unallocated > 0 {
			line := base
			line.Source = "unallocated"
			line.AllocationMethod = "unallocated"
			line.AmountMinor = unallocated
			lines = append(lines, line)
		}
	}
	var total, actual, estimated int64
	for _, line := range lines {
		total += line.AmountMinor
		if line.Classification == "estimated" {
			estimated += line.AmountMinor
		} else {
			actual += line.AmountMinor
		}
	}
	active := 0
	hasTenantCount := false
	tenantCount := 0
	for _, c := range counts {
		if branchID != "" {
			if c.BranchID == branchID {
				active = c.ActiveStudents
			}
			continue
		}
		if c.BranchID == "" {
			hasTenantCount = true
			tenantCount = c.ActiveStudents
		} else {
			active += c.ActiveStudents
		}
	}
	if branchID == "" && hasTenantCount {
		active = tenantCount
	}
	var perStudent *int64
	if active > 0 {
		value := (total + int64(active)/2) / int64(active)
		perStudent = &value
	}
	currency := defaultCurrency
	for _, line := range lines {
		if line.Currency != "" {
			currency = line.Currency
			break
		}
	}
	return Statement{
		Month: month, TenantID: tenantID, BranchID: branchID, Currency: currency,
		Lines: lines, TotalMinor: total, ActualMinor: actual, EstimatedMinor: estimated,
		UnallocatedMinor: unallocatedTotal, MeteredEventCount: meteredCount,
		ActiveStudents: active, CostPerActiveStudentMinor: perStudent,
		GeneratedAt: now.UTC().Format(time.RFC3339),
	}
}
