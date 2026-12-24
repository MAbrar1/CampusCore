// Package stores serves stores, uniform and canteen (FAM-11: M-01, M-02,
// M-05, M-06). Stock is derived from an append-only movement list, sales and
// wallet entries are append-only, and every money value is integer paisa.
package stores

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	ActionRead     = "stores.read"
	ActionWrite    = "stores.write"
	ActionSell     = "stores.sell"
	ActionWallet   = "stores.wallet"
	ActionOverride = "stores.override"

	CategoryBook       = "book"
	CategoryUniform    = "uniform"
	CategoryStationery = "stationery"
	CategoryCanteen    = "canteen"

	MovementReceipt    = "receipt"
	MovementIssue      = "issue"
	MovementSale       = "sale"
	MovementAdjustment = "adjustment"
	MovementCount      = "count"

	OrderPreOrder  = "preorder"
	OrderCanteen   = "canteen"
	OrderReserved  = "reserved"
	OrderCollected = "collected"

	WalletTopUp  = "topup"
	WalletSpend  = "spend"
	WalletRefund = "refund"

	ReorderOpen      = "open"
	ReorderOrdered   = "ordered"
	ReorderDismissed = "dismissed"

	maxMoneyPaisa = 100_000_000_000_000
	maxQty        = 1_000_000
)

var (
	ErrScope      = errors.New("stores: tenant and branch are required")
	ErrStore      = errors.New("stores: store is not configured")
	ErrInvalid    = errors.New("stores: invalid request")
	ErrNotFound   = errors.New("stores: not found")
	ErrConflict   = errors.New("stores: state changed on another device")
	ErrOpConflict = errors.New("stores: operation id was used for another payload")

	uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	days        = map[string]bool{
		"monday": true, "tuesday": true, "wednesday": true, "thursday": true,
		"friday": true, "saturday": true, "sunday": true,
	}
)

// RuleError is a domain refusal with a stable problem code.
type RuleError struct {
	Code    string
	Message string
}

func (e *RuleError) Error() string {
	if e == nil {
		return "stores rule refused the request"
	}
	return e.Message
}

func rule(code, message string) error { return &RuleError{Code: code, Message: message} }

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

func validateScope(tenant, branch string) error {
	if !isUUID(tenant) || !isUUID(branch) {
		return fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return nil
}

func newID() string {
	bytes := make([]byte, 16)
	_, _ = rand.Read(bytes)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	h := hex.EncodeToString(bytes)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

func hashOf(value any) string {
	raw, _ := json.Marshal(value)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func validMoney(v int64) bool { return v >= 0 && v <= maxMoneyPaisa }

func validQty(v int) bool { return v > 0 && v <= maxQty }

func validCategory(value string) bool {
	switch value {
	case CategoryBook, CategoryUniform, CategoryStationery, CategoryCanteen:
		return true
	}
	return false
}

func cleanAllergens(values []string) []string {
	out := make([]string, 0, len(values))
	seen := map[string]bool{}
	for _, raw := range values {
		value := strings.ToLower(strings.TrimSpace(raw))
		if value == "" || seen[value] || len(value) > 60 {
			continue
		}
		seen[value] = true
		out = append(out, value)
	}
	return out
}

type OperationRecord struct {
	Kind     string `json:"kind"`
	Hash     string `json:"hash"`
	ResultID string `json:"resultId"`
}

type AuditEvent struct {
	ID     string    `json:"id"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Detail string    `json:"detail"`
	At     time.Time `json:"at"`
}

type Supplier struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Contact string `json:"contact"`
}

type Item struct {
	ID             string `json:"id"`
	Barcode        string `json:"barcode"`
	Name           string `json:"name"`
	Category       string `json:"category"`
	UnitPricePaisa int64  `json:"unitPricePaisa"`
	CostPaisa      int64  `json:"costPaisa"`
	ReorderLevel   int    `json:"reorderLevel"`
	SupplierID     string `json:"supplierId,omitempty"`
	Active         bool   `json:"active"`
	StockQty       int    `json:"stockQty"`
	ReservedQty    int    `json:"reservedQty"`
}

type StockMovement struct {
	ID        string `json:"id"`
	ItemID    string `json:"itemId"`
	Kind      string `json:"kind"`
	QtyDelta  int    `json:"qtyDelta"`
	Reference string `json:"reference,omitempty"`
	Reason    string `json:"reason,omitempty"`
	Actor     string `json:"actor"`
	CreatedAt string `json:"createdAt"`
}

type Sale struct {
	ID             string `json:"id"`
	ItemID         string `json:"itemId"`
	Qty            int    `json:"qty"`
	UnitPricePaisa int64  `json:"unitPricePaisa"`
	TotalPaisa     int64  `json:"totalPaisa"`
	CounterCode    string `json:"counterCode"`
	Override       bool   `json:"override"`
	OverrideReason string `json:"overrideReason,omitempty"`
	Actor          string `json:"actor"`
	CreatedAt      string `json:"createdAt"`
}

type Order struct {
	ID             string `json:"id"`
	Kind           string `json:"kind"`
	StudentID      string `json:"studentId"`
	GuardianID     string `json:"guardianId"`
	ItemID         string `json:"itemId"`
	MenuEntryID    string `json:"menuEntryId,omitempty"`
	Size           string `json:"size,omitempty"`
	Slot           string `json:"slot"`
	Qty            int    `json:"qty"`
	UnitPricePaisa int64  `json:"unitPricePaisa"`
	Status         string `json:"status"`
	CreatedAt      string `json:"createdAt"`
	CollectedAt    string `json:"collectedAt,omitempty"`
}

type MenuEntry struct {
	ID        string   `json:"id"`
	Day       string   `json:"day"`
	ItemID    string   `json:"itemId"`
	Allergens []string `json:"allergens"`
}

type Allergy struct {
	ID         string `json:"id"`
	StudentID  string `json:"studentId"`
	GuardianID string `json:"guardianId"`
	Allergen   string `json:"allergen"`
	CreatedAt  string `json:"createdAt"`
}

type WalletEntry struct {
	ID          string `json:"id"`
	StudentID   string `json:"studentId"`
	Kind        string `json:"kind"`
	AmountPaisa int64  `json:"amountPaisa"`
	Reason      string `json:"reason,omitempty"`
	Actor       string `json:"actor"`
	CreatedAt   string `json:"createdAt"`
}

type WalletLimit struct {
	StudentID       string `json:"studentId"`
	DailyLimitPaisa int64  `json:"dailyLimitPaisa"`
	SetBy           string `json:"setBy"`
	CreatedAt       string `json:"createdAt"`
}

type WalletAccount struct {
	StudentID       string `json:"studentId"`
	BalancePaisa    int64  `json:"balancePaisa"`
	DailyLimitPaisa int64  `json:"dailyLimitPaisa"`
	SpentTodayPaisa int64  `json:"spentTodayPaisa"`
}

type ReorderSuggestion struct {
	ID           string `json:"id"`
	ItemID       string `json:"itemId"`
	Status       string `json:"status"`
	SuggestedQty int    `json:"suggestedQty"`
	CreatedAt    string `json:"createdAt"`
}

type State struct {
	Version    int64                      `json:"-"`
	Suppliers  []Supplier                 `json:"suppliers"`
	Items      []Item                     `json:"items"`
	Movements  []StockMovement            `json:"movements"`
	Sales      []Sale                     `json:"sales"`
	Orders     []Order                    `json:"orders"`
	Menu       []MenuEntry                `json:"menu"`
	Allergies  []Allergy                  `json:"allergies"`
	Wallet     []WalletEntry              `json:"wallet"`
	Limits     []WalletLimit              `json:"limits"`
	Reorders   []ReorderSuggestion        `json:"reorders"`
	Audit      []AuditEvent               `json:"audit"`
	Operations map[string]OperationRecord `json:"operations"`
}

func ensureState(state *State) {
	if state.Suppliers == nil {
		state.Suppliers = []Supplier{}
	}
	if state.Items == nil {
		state.Items = []Item{}
	}
	if state.Movements == nil {
		state.Movements = []StockMovement{}
	}
	if state.Sales == nil {
		state.Sales = []Sale{}
	}
	if state.Orders == nil {
		state.Orders = []Order{}
	}
	if state.Menu == nil {
		state.Menu = []MenuEntry{}
	}
	if state.Allergies == nil {
		state.Allergies = []Allergy{}
	}
	if state.Wallet == nil {
		state.Wallet = []WalletEntry{}
	}
	if state.Limits == nil {
		state.Limits = []WalletLimit{}
	}
	if state.Reorders == nil {
		state.Reorders = []ReorderSuggestion{}
	}
	if state.Audit == nil {
		state.Audit = []AuditEvent{}
	}
	if state.Operations == nil {
		state.Operations = map[string]OperationRecord{}
	}
}

type Overview struct {
	Suppliers  []Supplier          `json:"suppliers"`
	Items      []Item              `json:"items"`
	Movements  []StockMovement     `json:"movements"`
	Sales      []Sale              `json:"sales"`
	Orders     []Order             `json:"orders"`
	Menu       []MenuEntry         `json:"menu"`
	Allergies  []Allergy           `json:"allergies"`
	Wallet     []WalletEntry       `json:"wallet"`
	Limits     []WalletLimit       `json:"limits"`
	Accounts   []WalletAccount     `json:"accounts"`
	Reorders   []ReorderSuggestion `json:"reorders"`
	AuditCount int                 `json:"auditCount"`
}

type SupplierInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Name        string `json:"name"`
	Contact     string `json:"contact"`
}

type ItemInput struct {
	BranchID       string `json:"branchId"`
	OperationID    string `json:"operationId"`
	Barcode        string `json:"barcode"`
	Name           string `json:"name"`
	Category       string `json:"category"`
	UnitPricePaisa int64  `json:"unitPricePaisa"`
	CostPaisa      int64  `json:"costPaisa"`
	ReorderLevel   int    `json:"reorderLevel"`
	SupplierID     string `json:"supplierId,omitempty"`
}

type MovementInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	ItemID      string `json:"itemId,omitempty"`
	Barcode     string `json:"barcode,omitempty"`
	Kind        string `json:"kind"`
	Qty         int    `json:"qty"`
	Reason      string `json:"reason,omitempty"`
}

type SaleInput struct {
	BranchID       string `json:"branchId"`
	OperationID    string `json:"operationId"`
	ItemID         string `json:"itemId,omitempty"`
	Barcode        string `json:"barcode,omitempty"`
	Qty            int    `json:"qty"`
	CounterCode    string `json:"counterCode"`
	Override       bool   `json:"override"`
	OverrideReason string `json:"overrideReason,omitempty"`
}

type OrderInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	GuardianID  string `json:"guardianId"`
	ItemID      string `json:"itemId"`
	MenuEntryID string `json:"menuEntryId,omitempty"`
	Size        string `json:"size,omitempty"`
	Slot        string `json:"slot"`
	Qty         int    `json:"qty"`
}

type MenuInput struct {
	BranchID    string   `json:"branchId"`
	OperationID string   `json:"operationId"`
	Day         string   `json:"day"`
	ItemID      string   `json:"itemId"`
	Allergens   []string `json:"allergens"`
}

type AllergyInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	GuardianID  string `json:"guardianId"`
	Allergen    string `json:"allergen"`
}

type WalletTopUpInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	AmountPaisa int64  `json:"amountPaisa"`
	Reason      string `json:"reason,omitempty"`
}

type WalletSpendInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	AmountPaisa int64  `json:"amountPaisa"`
	Reason      string `json:"reason,omitempty"`
}

type WalletRefundInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	StudentID   string `json:"studentId"`
	Reason      string `json:"reason,omitempty"`
}

type WalletLimitInput struct {
	BranchID        string `json:"branchId"`
	OperationID     string `json:"operationId"`
	StudentID       string `json:"studentId"`
	DailyLimitPaisa int64  `json:"dailyLimitPaisa"`
}

type ReorderActionInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
	Status      string `json:"status"`
}

type ScopeInput struct {
	BranchID    string `json:"branchId"`
	OperationID string `json:"operationId"`
}
