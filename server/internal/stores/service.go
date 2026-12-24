package stores

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists the branch stores document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies stores, canteen and wallet rules over a Store.
type Service struct {
	Store Store
	Now   func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func (s *Service) requireStore() error {
	if s == nil || s.Store == nil {
		return ErrStore
	}
	return nil
}

func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		now := s.now()
		changed, err := apply(&state, now)
		if err != nil {
			return State{}, err
		}
		if !changed {
			return state, nil
		}
		saved, err := s.Store.Save(ctx, tenant, branch, actor, state.Version, state)
		if errors.Is(err, ErrConflict) {
			continue
		}
		if err != nil {
			return State{}, err
		}
		return saved, nil
	}
	return State{}, ErrConflict
}

func actorOf(value string) (string, error) {
	actor := strings.TrimSpace(value)
	if actor == "" || len(actor) > 200 {
		return "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return actor, nil
}

func requireOp(value string) (string, error) {
	op := strings.TrimSpace(value)
	if op == "" || len(op) > 200 {
		return "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return op, nil
}

func scopeOf(tenantID, branchID string) (string, string, error) {
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return "", "", err
	}
	return tenant, branch, nil
}

func remember(state *State, op, kind, hash, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, ResultID: resultID}
}

func replay(state *State, op, kind, hash string) (OperationRecord, bool, error) {
	record, ok := state.Operations[op]
	if !ok {
		return OperationRecord{}, false, nil
	}
	if record.Kind != kind || record.Hash != hash {
		return OperationRecord{}, false, ErrOpConflict
	}
	return record, true, nil
}

func addAudit(state *State, actor, action, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{ID: newID(), Actor: actor, Action: action, Detail: detail, At: at.UTC()})
}

func findItemByID(state State, id string) (int, bool) {
	for i := range state.Items {
		if state.Items[i].ID == id {
			return i, true
		}
	}
	return -1, false
}

func findItem(state State, itemID, barcode string) (int, error) {
	id := strings.TrimSpace(itemID)
	code := strings.TrimSpace(barcode)
	if id == "" && code == "" {
		return -1, fmt.Errorf("%w: itemId or barcode is required", ErrInvalid)
	}
	if id != "" {
		if index, ok := findItemByID(state, id); ok {
			return index, nil
		}
		return -1, rule("unknown_item", "The store item does not exist.")
	}
	for i := range state.Items {
		if strings.EqualFold(strings.TrimSpace(state.Items[i].Barcode), code) {
			return i, nil
		}
	}
	return -1, rule("unknown_item", "No store item has that barcode.")
}

func stockOf(state State, itemID string) int {
	total := 0
	for _, movement := range state.Movements {
		if movement.ItemID == itemID {
			total += movement.QtyDelta
		}
	}
	return total
}

func reservedOf(state State, itemID string) int {
	total := 0
	for _, order := range state.Orders {
		if order.ItemID == itemID && order.Status == OrderReserved {
			total += order.Qty
		}
	}
	return total
}

func availableOf(state State, itemID string) int {
	return stockOf(state, itemID) - reservedOf(state, itemID)
}

// ensureReorder creates one open reorder suggestion when stock falls below the
// item's reorder level. Existing open suggestions are never duplicated.
func ensureReorder(state *State, itemID string, now time.Time) {
	index, ok := findItemByID(*state, itemID)
	if !ok {
		return
	}
	item := state.Items[index]
	stock := stockOf(*state, itemID)
	if stock >= item.ReorderLevel {
		return
	}
	for _, suggestion := range state.Reorders {
		if suggestion.ItemID == itemID && suggestion.Status == ReorderOpen {
			return
		}
	}
	qty := item.ReorderLevel - stock
	if qty < 1 {
		qty = 1
	}
	state.Reorders = append(state.Reorders, ReorderSuggestion{
		ID: newID(), ItemID: itemID, Status: ReorderOpen, SuggestedQty: qty,
		CreatedAt: now.Format(time.RFC3339),
	})
}

func walletBalance(state State, studentID string) int64 {
	var balance int64
	for _, entry := range state.Wallet {
		if entry.StudentID == studentID {
			balance += entry.AmountPaisa
		}
	}
	return balance
}

func dailyLimit(state State, studentID string) int64 {
	var limit int64
	for _, entry := range state.Limits {
		if entry.StudentID == studentID {
			limit = entry.DailyLimitPaisa
		}
	}
	return limit
}

func spentToday(state State, studentID, day string) int64 {
	var total int64
	for _, entry := range state.Wallet {
		if entry.StudentID == studentID && entry.Kind == WalletSpend && strings.HasPrefix(entry.CreatedAt, day) {
			total -= entry.AmountPaisa
		}
	}
	return total
}

func decorateItems(state State) []Item {
	items := make([]Item, len(state.Items))
	copy(items, state.Items)
	for i := range items {
		items[i].StockQty = stockOf(state, items[i].ID)
		items[i].ReservedQty = reservedOf(state, items[i].ID)
	}
	return items
}

func walletAccounts(state State, now time.Time) []WalletAccount {
	day := now.UTC().Format("2006-01-02")
	seen := map[string]bool{}
	out := []WalletAccount{}
	for _, entry := range state.Wallet {
		if seen[entry.StudentID] {
			continue
		}
		seen[entry.StudentID] = true
		out = append(out, WalletAccount{
			StudentID:       entry.StudentID,
			BalancePaisa:    walletBalance(state, entry.StudentID),
			DailyLimitPaisa: dailyLimit(state, entry.StudentID),
			SpentTodayPaisa: spentToday(state, entry.StudentID, day),
		})
	}
	for _, limit := range state.Limits {
		if seen[limit.StudentID] {
			continue
		}
		seen[limit.StudentID] = true
		out = append(out, WalletAccount{
			StudentID:       limit.StudentID,
			BalancePaisa:    0,
			DailyLimitPaisa: limit.DailyLimitPaisa,
			SpentTodayPaisa: 0,
		})
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].StudentID < out[j].StudentID })
	return out
}

// Overview returns the branch stores state with derived stock and wallet data.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	return Overview{
		Suppliers: state.Suppliers, Items: decorateItems(state), Movements: state.Movements,
		Sales: state.Sales, Orders: state.Orders, Menu: state.Menu, Allergies: state.Allergies,
		Wallet: state.Wallet, Limits: state.Limits, Accounts: walletAccounts(state, s.now()),
		Reorders: state.Reorders, AuditCount: len(state.Audit),
	}, nil
}

// AddSupplier records a supplier in the branch register.
func (s *Service) AddSupplier(ctx context.Context, tenant, branch, actor string, in SupplierInput) (Supplier, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Supplier{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Supplier{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Supplier{}, err
	}
	var result Supplier
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "supplier_add", hashOf(in)); err != nil || ok {
			if ok {
				for _, supplier := range state.Suppliers {
					if supplier.ID == rec.ResultID {
						result = supplier
					}
				}
			}
			return false, err
		}
		name := strings.TrimSpace(in.Name)
		if name == "" || len(name) > 120 {
			return false, fmt.Errorf("%w: supplier name is required", ErrInvalid)
		}
		contact := strings.TrimSpace(in.Contact)
		if len(contact) > 160 {
			return false, fmt.Errorf("%w: contact is too long", ErrInvalid)
		}
		supplier := Supplier{ID: newID(), Name: name, Contact: contact}
		state.Suppliers = append(state.Suppliers, supplier)
		remember(state, op, "supplier_add", hashOf(in), supplier.ID)
		addAudit(state, actor, "supplier.add", name, now)
		result = supplier
		return true, nil
	})
	return result, err
}

// AddItem records a stock item with its price, reorder level and supplier.
func (s *Service) AddItem(ctx context.Context, tenant, branch, actor string, in ItemInput) (Item, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Item{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Item{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Item{}, err
	}
	var result Item
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "item_add", hashOf(in)); err != nil || ok {
			if ok {
				if index, found := findItemByID(*state, rec.ResultID); found {
					result = state.Items[index]
					result.StockQty = stockOf(*state, result.ID)
					result.ReservedQty = reservedOf(*state, result.ID)
				}
			}
			return false, err
		}
		barcode := strings.TrimSpace(in.Barcode)
		name := strings.TrimSpace(in.Name)
		if barcode == "" || len(barcode) > 80 {
			return false, fmt.Errorf("%w: barcode is required", ErrInvalid)
		}
		if name == "" || len(name) > 120 {
			return false, fmt.Errorf("%w: item name is required", ErrInvalid)
		}
		if !validCategory(in.Category) {
			return false, fmt.Errorf("%w: category must be book, uniform, stationery or canteen", ErrInvalid)
		}
		if !validMoney(in.UnitPricePaisa) || !validMoney(in.CostPaisa) {
			return false, fmt.Errorf("%w: money values are out of range", ErrInvalid)
		}
		if in.ReorderLevel < 0 || in.ReorderLevel > maxQty {
			return false, fmt.Errorf("%w: reorderLevel is out of range", ErrInvalid)
		}
		for _, item := range state.Items {
			if strings.EqualFold(item.Barcode, barcode) {
				return false, rule("duplicate_barcode", "Another item already uses this barcode.")
			}
		}
		supplierID := strings.TrimSpace(in.SupplierID)
		if supplierID != "" {
			found := false
			for _, supplier := range state.Suppliers {
				if supplier.ID == supplierID {
					found = true
					break
				}
			}
			if !found {
				return false, rule("unknown_supplier", "The supplier does not exist.")
			}
		}
		item := Item{
			ID: newID(), Barcode: barcode, Name: name, Category: in.Category,
			UnitPricePaisa: in.UnitPricePaisa, CostPaisa: in.CostPaisa,
			ReorderLevel: in.ReorderLevel, SupplierID: supplierID, Active: true,
		}
		state.Items = append(state.Items, item)
		remember(state, op, "item_add", hashOf(in), item.ID)
		addAudit(state, actor, "item.add", name, now)
		result = item
		return true, nil
	})
	return result, err
}

// RecordMovement appends a receipt, issue, adjustment or stock count movement.
func (s *Service) RecordMovement(ctx context.Context, tenant, branch, actor string, in MovementInput) (StockMovement, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return StockMovement{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return StockMovement{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return StockMovement{}, err
	}
	var result StockMovement
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "movement_record", hashOf(in)); err != nil || ok {
			if ok {
				for _, movement := range state.Movements {
					if movement.ID == rec.ResultID {
						result = movement
					}
				}
			}
			return false, err
		}
		index, err := findItem(*state, in.ItemID, in.Barcode)
		if err != nil {
			return false, err
		}
		itemID := state.Items[index].ID
		delta := 0
		switch in.Kind {
		case MovementReceipt:
			if !validQty(in.Qty) {
				return false, fmt.Errorf("%w: qty must be positive", ErrInvalid)
			}
			delta = in.Qty
		case MovementIssue:
			if !validQty(in.Qty) {
				return false, fmt.Errorf("%w: qty must be positive", ErrInvalid)
			}
			if stockOf(*state, itemID) < in.Qty {
				return false, rule("insufficient_stock", "Stock is not enough for this issue.")
			}
			delta = -in.Qty
		case MovementAdjustment:
			if in.Qty == 0 || in.Qty < -maxQty || in.Qty > maxQty {
				return false, fmt.Errorf("%w: adjustment qty must be non-zero and in range", ErrInvalid)
			}
			if stockOf(*state, itemID)+in.Qty < 0 {
				return false, rule("insufficient_stock", "Stock cannot go below zero without an approved override.")
			}
			delta = in.Qty
		case MovementCount:
			if in.Qty < 0 || in.Qty > maxQty {
				return false, fmt.Errorf("%w: counted qty must be zero or more", ErrInvalid)
			}
			delta = in.Qty - stockOf(*state, itemID)
		default:
			return false, fmt.Errorf("%w: kind must be receipt, issue, adjustment or count", ErrInvalid)
		}
		movement := StockMovement{
			ID: newID(), ItemID: itemID, Kind: in.Kind, QtyDelta: delta,
			Reason: strings.TrimSpace(in.Reason), Actor: actor, CreatedAt: now.Format(time.RFC3339),
		}
		state.Movements = append(state.Movements, movement)
		ensureReorder(state, itemID, now)
		remember(state, op, "movement_record", hashOf(in), movement.ID)
		addAudit(state, actor, "stock."+in.Kind, itemID, now)
		result = movement
		return true, nil
	})
	return result, err
}

// RecordSale appends a counter sale. Stock may go negative only with the
// override permission, an explicit override flag and a reason.
func (s *Service) RecordSale(ctx context.Context, tenant, branch, actor string, allowOverride bool, in SaleInput) (Sale, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Sale{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Sale{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Sale{}, err
	}
	counter := strings.TrimSpace(in.CounterCode)
	if counter == "" || len(counter) > 60 {
		return Sale{}, fmt.Errorf("%w: counterCode is required", ErrInvalid)
	}
	if !validQty(in.Qty) {
		return Sale{}, fmt.Errorf("%w: qty must be positive", ErrInvalid)
	}
	reason := strings.TrimSpace(in.OverrideReason)
	if in.Override {
		if !allowOverride {
			return Sale{}, rule("override_not_allowed", "Only a manager may approve a negative stock override.")
		}
		if reason == "" {
			return Sale{}, fmt.Errorf("%w: overrideReason is required for an override", ErrInvalid)
		}
	}
	var result Sale
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "sale_record", hashOf(in)); err != nil || ok {
			if ok {
				for _, sale := range state.Sales {
					if sale.ID == rec.ResultID {
						result = sale
					}
				}
			}
			return false, err
		}
		index, err := findItem(*state, in.ItemID, in.Barcode)
		if err != nil {
			return false, err
		}
		item := state.Items[index]
		if !item.Active {
			return false, rule("item_inactive", "This item is not active for sale.")
		}
		available := availableOf(*state, item.ID)
		if available < in.Qty && !in.Override {
			return false, rule("insufficient_stock", fmt.Sprintf("Only %d available; stock cannot go negative without an approved override.", available))
		}
		total, ok := saleTotal(item.UnitPricePaisa, in.Qty)
		if !ok {
			return false, fmt.Errorf("%w: sale total is out of range", ErrInvalid)
		}
		sale := Sale{
			ID: newID(), ItemID: item.ID, Qty: in.Qty, UnitPricePaisa: item.UnitPricePaisa,
			TotalPaisa: total, CounterCode: counter, Override: in.Override,
			OverrideReason: reason, Actor: actor, CreatedAt: now.Format(time.RFC3339),
		}
		state.Sales = append(state.Sales, sale)
		state.Movements = append(state.Movements, StockMovement{
			ID: newID(), ItemID: item.ID, Kind: MovementSale, QtyDelta: -in.Qty,
			Reference: sale.ID, Actor: actor, CreatedAt: sale.CreatedAt,
		})
		ensureReorder(state, item.ID, now)
		remember(state, op, "sale_record", hashOf(in), sale.ID)
		action := "sale.record"
		if in.Override {
			action = "sale.override"
		}
		addAudit(state, actor, action, sale.ID, now)
		result = sale
		return true, nil
	})
	return result, err
}

// CreateOrder creates a uniform or book pre-order or a canteen pre-order.
// Canteen orders are blocked when the student has a declared allergy to any
// allergen on the menu entry.
func (s *Service) CreateOrder(ctx context.Context, tenant, branch, actor, kind string, in OrderInput) (Order, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Order{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Order{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Order{}, err
	}
	student := strings.TrimSpace(in.StudentID)
	guardian := strings.TrimSpace(in.GuardianID)
	if student == "" || guardian == "" {
		return Order{}, fmt.Errorf("%w: studentId and guardianId are required", ErrInvalid)
	}
	if !validQty(in.Qty) {
		return Order{}, fmt.Errorf("%w: qty must be positive", ErrInvalid)
	}
	slot := strings.TrimSpace(in.Slot)
	if slot == "" || len(slot) > 80 {
		return Order{}, fmt.Errorf("%w: slot is required", ErrInvalid)
	}
	var result Order
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "order_"+kind, hashOf(struct {
			Kind  string
			Input OrderInput
		}{kind, in})); err != nil || ok {
			if ok {
				for _, order := range state.Orders {
					if order.ID == rec.ResultID {
						result = order
					}
				}
			}
			return false, err
		}
		itemID := strings.TrimSpace(in.ItemID)
		menuEntryID := strings.TrimSpace(in.MenuEntryID)
		allergens := []string{}
		if kind == OrderCanteen {
			menuIndex := -1
			for i, entry := range state.Menu {
				if menuEntryID != "" && entry.ID == menuEntryID {
					menuIndex = i
					break
				}
			}
			if menuIndex < 0 {
				return false, rule("unknown_menu_entry", "The canteen menu entry does not exist.")
			}
			entry := state.Menu[menuIndex]
			if itemID != "" && itemID != entry.ItemID {
				return false, rule("unknown_menu_entry", "The menu entry does not match the item.")
			}
			itemID = entry.ItemID
			allergens = entry.Allergens
			blocked := map[string]bool{}
			for _, allergy := range state.Allergies {
				if allergy.StudentID == student {
					blocked[allergy.Allergen] = true
				}
			}
			for _, allergen := range allergens {
				if blocked[allergen] {
					return false, rule("allergy_blocked", fmt.Sprintf("This item contains %s, which is blocked for this student.", allergen))
				}
			}
		} else if kind == OrderPreOrder {
			if strings.TrimSpace(in.Size) == "" {
				return false, fmt.Errorf("%w: size is required for a pre-order", ErrInvalid)
			}
			if menuEntryID != "" {
				return false, fmt.Errorf("%w: menuEntryId is only for canteen orders", ErrInvalid)
			}
		} else {
			return false, fmt.Errorf("%w: unsupported order kind", ErrInvalid)
		}
		index, err := findItem(*state, itemID, "")
		if err != nil {
			return false, err
		}
		item := state.Items[index]
		if kind == OrderCanteen && item.Category != CategoryCanteen {
			return false, rule("not_canteen_item", "Only a canteen item can be ordered from the menu.")
		}
		if kind == OrderPreOrder && item.Category == CategoryCanteen {
			return false, rule("not_preorder_item", "Choose a uniform or book item for a pre-order.")
		}
		if availableOf(*state, item.ID) < in.Qty {
			return false, rule("insufficient_stock", "Stock is not enough to reserve this order.")
		}
		order := Order{
			ID: newID(), Kind: kind, StudentID: student, GuardianID: guardian, ItemID: item.ID,
			MenuEntryID: menuEntryID, Size: strings.TrimSpace(in.Size), Slot: slot, Qty: in.Qty,
			UnitPricePaisa: item.UnitPricePaisa, Status: OrderReserved, CreatedAt: now.Format(time.RFC3339),
		}
		state.Orders = append(state.Orders, order)
		remember(state, op, "order_"+kind, hashOf(struct {
			Kind  string
			Input OrderInput
		}{kind, in}), order.ID)
		addAudit(state, actor, "order."+kind, order.ID, now)
		result = order
		return true, nil
	})
	return result, err
}

// CollectOrder records the sale movement for a reserved order.
func (s *Service) CollectOrder(ctx context.Context, tenant, branch, actor, orderID, operationID string) (Order, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Order{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Order{}, err
	}
	op, err := requireOp(operationID)
	if err != nil {
		return Order{}, err
	}
	orderID = strings.TrimSpace(orderID)
	var result Order
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "order_collect", hashOf(struct {
			ID   string
			Body ScopeInput
		}{orderID, ScopeInput{BranchID: branch, OperationID: op}})); err != nil || ok {
			if ok {
				for _, order := range state.Orders {
					if order.ID == rec.ResultID {
						result = order
					}
				}
			}
			return false, err
		}
		index := -1
		for i := range state.Orders {
			if state.Orders[i].ID == orderID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		order := &state.Orders[index]
		if order.Status != OrderReserved {
			return false, rule("order_already_resolved", "This order is already collected.")
		}
		itemIndex, found := findItemByID(*state, order.ItemID)
		if !found {
			return false, rule("unknown_item", "The ordered item no longer exists.")
		}
		item := state.Items[itemIndex]
		total, ok := saleTotal(item.UnitPricePaisa, order.Qty)
		if !ok {
			return false, fmt.Errorf("%w: sale total is out of range", ErrInvalid)
		}
		sale := Sale{
			ID: newID(), ItemID: order.ItemID, Qty: order.Qty, UnitPricePaisa: item.UnitPricePaisa,
			TotalPaisa: total, CounterCode: "preorder", Actor: actor, CreatedAt: now.Format(time.RFC3339),
		}
		state.Sales = append(state.Sales, sale)
		state.Movements = append(state.Movements, StockMovement{
			ID: newID(), ItemID: order.ItemID, Kind: MovementSale, QtyDelta: -order.Qty,
			Reference: sale.ID, Actor: actor, CreatedAt: sale.CreatedAt,
		})
		order.Status = OrderCollected
		order.CollectedAt = now.Format(time.RFC3339)
		order.UnitPricePaisa = item.UnitPricePaisa
		ensureReorder(state, order.ItemID, now)
		remember(state, op, "order_collect", hashOf(struct {
			ID   string
			Body ScopeInput
		}{orderID, ScopeInput{BranchID: branch, OperationID: op}}), order.ID)
		addAudit(state, actor, "order.collect", order.ID, now)
		result = *order
		return true, nil
	})
	return result, err
}

// AddMenuEntry adds an item and its allergens to a weekday canteen menu.
func (s *Service) AddMenuEntry(ctx context.Context, tenant, branch, actor string, in MenuInput) (MenuEntry, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return MenuEntry{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return MenuEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return MenuEntry{}, err
	}
	day := strings.ToLower(strings.TrimSpace(in.Day))
	if !days[day] {
		return MenuEntry{}, fmt.Errorf("%w: day must be a weekday name", ErrInvalid)
	}
	allergens := cleanAllergens(in.Allergens)
	var result MenuEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "menu_add", hashOf(in)); err != nil || ok {
			if ok {
				for _, entry := range state.Menu {
					if entry.ID == rec.ResultID {
						result = entry
					}
				}
			}
			return false, err
		}
		itemID := strings.TrimSpace(in.ItemID)
		index, ok := findItemByID(*state, itemID)
		if !ok {
			return false, rule("unknown_item", "The store item does not exist.")
		}
		if state.Items[index].Category != CategoryCanteen {
			return false, rule("not_canteen_item", "Only a canteen item can be added to the menu.")
		}
		for _, entry := range state.Menu {
			if entry.Day == day && entry.ItemID == itemID {
				return false, rule("duplicate_menu_entry", "This item is already on that day's menu.")
			}
		}
		entry := MenuEntry{ID: newID(), Day: day, ItemID: itemID, Allergens: allergens}
		state.Menu = append(state.Menu, entry)
		remember(state, op, "menu_add", hashOf(in), entry.ID)
		addAudit(state, actor, "menu.add", day+":"+entry.ItemID, now)
		result = entry
		return true, nil
	})
	return result, err
}

// DeclareAllergy appends a parent-declared allergy for a student.
func (s *Service) DeclareAllergy(ctx context.Context, tenant, branch, actor string, in AllergyInput) (Allergy, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return Allergy{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return Allergy{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Allergy{}, err
	}
	student := strings.TrimSpace(in.StudentID)
	guardian := strings.TrimSpace(in.GuardianID)
	allergen := strings.ToLower(strings.TrimSpace(in.Allergen))
	if student == "" || guardian == "" || allergen == "" || len(allergen) > 60 {
		return Allergy{}, fmt.Errorf("%w: studentId, guardianId and allergen are required", ErrInvalid)
	}
	var result Allergy
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "allergy_declare", hashOf(in)); err != nil || ok {
			if ok {
				for _, allergy := range state.Allergies {
					if allergy.ID == rec.ResultID {
						result = allergy
					}
				}
			}
			return false, err
		}
		for _, allergy := range state.Allergies {
			if allergy.StudentID == student && allergy.Allergen == allergen {
				result = allergy
				remember(state, op, "allergy_declare", hashOf(in), allergy.ID)
				return true, nil
			}
		}
		allergy := Allergy{
			ID: newID(), StudentID: student, GuardianID: guardian, Allergen: allergen,
			CreatedAt: now.Format(time.RFC3339),
		}
		state.Allergies = append(state.Allergies, allergy)
		remember(state, op, "allergy_declare", hashOf(in), allergy.ID)
		addAudit(state, actor, "allergy.declare", student+":"+allergen, now)
		result = allergy
		return true, nil
	})
	return result, err
}

func appendWallet(state *State, studentID, kind string, amount int64, reason, actor string, now time.Time) WalletEntry {
	entry := WalletEntry{
		ID: newID(), StudentID: studentID, Kind: kind, AmountPaisa: amount,
		Reason: reason, Actor: actor, CreatedAt: now.Format(time.RFC3339),
	}
	state.Wallet = append(state.Wallet, entry)
	return entry
}

// WalletTopUp adds credit to a student's canteen wallet.
func (s *Service) WalletTopUp(ctx context.Context, tenant, branch, actor string, in WalletTopUpInput) (WalletEntry, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return WalletEntry{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return WalletEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return WalletEntry{}, err
	}
	student := strings.TrimSpace(in.StudentID)
	if student == "" || !validQtyAmount(in.AmountPaisa) {
		return WalletEntry{}, fmt.Errorf("%w: studentId and a positive amountPaisa are required", ErrInvalid)
	}
	var result WalletEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "wallet_topup", hashOf(in)); err != nil || ok {
			if ok {
				for _, entry := range state.Wallet {
					if entry.ID == rec.ResultID {
						result = entry
					}
				}
			}
			return false, err
		}
		if walletBalance(*state, student)+in.AmountPaisa > maxMoneyPaisa {
			return false, fmt.Errorf("%w: wallet balance would exceed the limit", ErrInvalid)
		}
		entry := appendWallet(state, student, WalletTopUp, in.AmountPaisa, strings.TrimSpace(in.Reason), actor, now)
		remember(state, op, "wallet_topup", hashOf(in), entry.ID)
		addAudit(state, actor, "wallet.topup", student, now)
		result = entry
		return true, nil
	})
	return result, err
}

// WalletSpend debits the wallet after checking the balance and daily limit.
func (s *Service) WalletSpend(ctx context.Context, tenant, branch, actor string, in WalletSpendInput) (WalletEntry, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return WalletEntry{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return WalletEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return WalletEntry{}, err
	}
	student := strings.TrimSpace(in.StudentID)
	if student == "" || !validQtyAmount(in.AmountPaisa) {
		return WalletEntry{}, fmt.Errorf("%w: studentId and a positive amountPaisa are required", ErrInvalid)
	}
	var result WalletEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "wallet_spend", hashOf(in)); err != nil || ok {
			if ok {
				for _, entry := range state.Wallet {
					if entry.ID == rec.ResultID {
						result = entry
					}
				}
			}
			return false, err
		}
		if walletBalance(*state, student) < in.AmountPaisa {
			return false, rule("insufficient_wallet", "The canteen wallet balance is not enough.")
		}
		limit := dailyLimit(*state, student)
		if limit > 0 {
			day := now.UTC().Format("2006-01-02")
			if spentToday(*state, student, day)+in.AmountPaisa > limit {
				return false, rule("wallet_limit_exceeded", "This spend would pass the daily wallet limit.")
			}
		}
		entry := appendWallet(state, student, WalletSpend, -in.AmountPaisa, strings.TrimSpace(in.Reason), actor, now)
		remember(state, op, "wallet_spend", hashOf(in), entry.ID)
		addAudit(state, actor, "wallet.spend", student, now)
		result = entry
		return true, nil
	})
	return result, err
}

// WalletRefund returns the remaining balance when a student exits.
func (s *Service) WalletRefund(ctx context.Context, tenant, branch, actor string, in WalletRefundInput) (WalletEntry, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return WalletEntry{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return WalletEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return WalletEntry{}, err
	}
	student := strings.TrimSpace(in.StudentID)
	if student == "" {
		return WalletEntry{}, fmt.Errorf("%w: studentId is required", ErrInvalid)
	}
	var result WalletEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "wallet_refund", hashOf(in)); err != nil || ok {
			if ok {
				for _, entry := range state.Wallet {
					if entry.ID == rec.ResultID {
						result = entry
					}
				}
			}
			return false, err
		}
		balance := walletBalance(*state, student)
		if balance <= 0 {
			return false, rule("no_wallet_balance", "There is no balance to refund.")
		}
		entry := appendWallet(state, student, WalletRefund, -balance, strings.TrimSpace(in.Reason), actor, now)
		remember(state, op, "wallet_refund", hashOf(in), entry.ID)
		addAudit(state, actor, "wallet.refund", student, now)
		result = entry
		return true, nil
	})
	return result, err
}

// SetWalletLimit appends a new daily spending limit for a student.
func (s *Service) SetWalletLimit(ctx context.Context, tenant, branch, actor string, in WalletLimitInput) (WalletLimit, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return WalletLimit{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return WalletLimit{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return WalletLimit{}, err
	}
	student := strings.TrimSpace(in.StudentID)
	if student == "" || !validMoney(in.DailyLimitPaisa) {
		return WalletLimit{}, fmt.Errorf("%w: studentId and dailyLimitPaisa are required", ErrInvalid)
	}
	var result WalletLimit
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if _, ok, err := replay(state, op, "wallet_limit", hashOf(in)); err != nil || ok {
			if ok {
				for _, limit := range state.Limits {
					if limit.StudentID == student && limit.DailyLimitPaisa == in.DailyLimitPaisa {
						result = limit
					}
				}
				if result.StudentID == "" {
					result = WalletLimit{StudentID: student, DailyLimitPaisa: in.DailyLimitPaisa, SetBy: actor, CreatedAt: now.Format(time.RFC3339)}
				}
			}
			return false, err
		}
		limit := WalletLimit{
			StudentID: student, DailyLimitPaisa: in.DailyLimitPaisa, SetBy: actor,
			CreatedAt: now.Format(time.RFC3339),
		}
		state.Limits = append(state.Limits, limit)
		remember(state, op, "wallet_limit", hashOf(in), student)
		addAudit(state, actor, "wallet.limit", student, now)
		result = limit
		return true, nil
	})
	return result, err
}

// ResolveReorder closes an open reorder suggestion as ordered or dismissed.
func (s *Service) ResolveReorder(ctx context.Context, tenant, branch, actor, suggestionID string, in ReorderActionInput) (ReorderSuggestion, error) {
	tenant, branch, err := scopeOf(tenant, branch)
	if err != nil {
		return ReorderSuggestion{}, err
	}
	actor, err = actorOf(actor)
	if err != nil {
		return ReorderSuggestion{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ReorderSuggestion{}, err
	}
	status := strings.ToLower(strings.TrimSpace(in.Status))
	if status != ReorderOrdered && status != ReorderDismissed {
		return ReorderSuggestion{}, fmt.Errorf("%w: status must be ordered or dismissed", ErrInvalid)
	}
	suggestionID = strings.TrimSpace(suggestionID)
	var result ReorderSuggestion
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "reorder_resolve", hashOf(struct {
			ID    string
			Input ReorderActionInput
		}{suggestionID, in})); err != nil || ok {
			if ok {
				for _, suggestion := range state.Reorders {
					if suggestion.ID == rec.ResultID {
						result = suggestion
					}
				}
			}
			return false, err
		}
		index := -1
		for i := range state.Reorders {
			if state.Reorders[i].ID == suggestionID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		if state.Reorders[index].Status != ReorderOpen {
			return false, rule("reorder_resolved", "This reorder suggestion is already resolved.")
		}
		state.Reorders[index].Status = status
		remember(state, op, "reorder_resolve", hashOf(struct {
			ID    string
			Input ReorderActionInput
		}{suggestionID, in}), suggestionID)
		addAudit(state, actor, "reorder."+status, suggestionID, now)
		result = state.Reorders[index]
		return true, nil
	})
	return result, err
}

func validQtyAmount(v int64) bool { return v > 0 && v <= maxMoneyPaisa }

// saleTotal multiplies price by qty without int64 overflow and keeps the
// result inside the supported money range.
func saleTotal(price int64, qty int) (int64, bool) {
	if price < 0 || !validQty(qty) || price > maxMoneyPaisa/int64(qty) {
		return 0, false
	}
	total := price * int64(qty)
	return total, total <= maxMoneyPaisa
}
