package multibranch

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Store persists the tenant group document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID string) (State, error)
	Save(ctx context.Context, tenantID, actorID string, expectedVersion int64, state State) (State, error)
}

// Directory checks that a branch belongs to the tenant and returns the
// tenant's branch-limit entitlement.
type Directory interface {
	BranchBelongs(ctx context.Context, tenantID, branchID string) (bool, error)
	BranchLimit(ctx context.Context, tenantID string) (int, error)
}

// Service applies the multi-branch rules for one tenant.
type Service struct {
	Store     Store
	Directory Directory
	Now       func() time.Time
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

func (s *Service) branchAllowed(ctx context.Context, tenant, branchID string) error {
	if s == nil || s.Directory == nil {
		return ErrStore
	}
	ok, err := s.Directory.BranchBelongs(ctx, tenant, branchID)
	if err != nil {
		return err
	}
	if !ok {
		return rule("unknown_branch", "The branch does not belong to this tenant.")
	}
	return nil
}

func (s *Service) branchLimit(ctx context.Context, tenant string) (int, error) {
	if s == nil || s.Directory == nil {
		return 0, ErrStore
	}
	limit, err := s.Directory.BranchLimit(ctx, tenant)
	if err != nil {
		return 0, err
	}
	if limit <= 0 {
		return 1, nil
	}
	return limit, nil
}

func (s *Service) update(ctx context.Context, tenant, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant)
		if err != nil {
			return State{}, err
		}
		ensureState(&state)
		changed, err := apply(&state, s.now())
		if err != nil {
			return State{}, err
		}
		if !changed {
			return state, nil
		}
		saved, err := s.Store.Save(ctx, tenant, actor, state.Version, state)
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

func opHash(payload any) string {
	raw, _ := json.Marshal(payload)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// beginOp reports a replay for a repeated operation id with the same payload
// and actor, refuses a reused id with different data or actor, and otherwise
// reports new. Records written before actors were stored never replay.
func beginOp(state *State, op, kind, hash, actor string) (replayed bool, resultID string, err error) {
	record, ok := state.Operations[op]
	if !ok {
		return false, "", nil
	}
	if record.Kind != kind || record.Hash != hash || record.Actor != actor {
		return false, "", ErrOpConflict
	}
	return true, record.ResultID, nil
}

func rememberOp(state *State, op, kind, hash, actor, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, Actor: actor, ResultID: resultID}
}

func appendAudit(state *State, now time.Time, actor, action, branchID, targetType, targetID, reason, detail string) {
	state.Audit = append(state.Audit, AuditEvent{
		ID: newID(), Actor: actor, Action: action, BranchID: branchID,
		TargetType: targetType, TargetID: targetID, Reason: reason, Detail: detail, At: stamp(now),
	})
}

func historyEvent(now time.Time, actor, action, branchID, detail string) TransferEvent {
	return TransferEvent{ID: newID(), Action: action, Actor: actor, BranchID: branchID, Detail: detail, At: stamp(now)}
}

func findTransfer(state State, id string) int {
	for i := range state.Transfers {
		if state.Transfers[i].ID == id {
			return i
		}
	}
	return -1
}

func findInterBranch(state State, id string) int {
	for i := range state.InterBranch {
		if state.InterBranch[i].ID == id {
			return i
		}
	}
	return -1
}

func findStructure(state State, id string) int {
	for i := range state.FeeStructures {
		if state.FeeStructures[i].ID == id {
			return i
		}
	}
	return -1
}

// priorStudentHistory collects the history that is already attached to earlier
// transfers of the same student, so each new transfer carries the full record.
func priorStudentHistory(state State, studentID string) []TransferEvent {
	history := []TransferEvent{}
	for _, t := range state.Transfers {
		if t.StudentID != studentID {
			continue
		}
		history = append(history, t.StudentHistory...)
	}
	return history
}

// Overview returns the group dashboard, branch comparison, live totals, owner
// morning brief, transfers, inter-branch ledger, consolidated books and fee
// structures.
func (s *Service) Overview(ctx context.Context, tenantID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return Overview{}, err
	}
	state, err := s.Store.Load(ctx, tenant)
	if err != nil {
		return Overview{}, err
	}
	ensureState(&state)
	return buildOverview(state, s.now()), nil
}

// RecordBranch stores the latest figures for one branch. The snapshot is
// replaced for that branch and audited.
func (s *Service) RecordBranch(ctx context.Context, tenantID, actorID string, in BranchSnapshotInput) (BranchComparison, error) {
	if err := s.requireStore(); err != nil {
		return BranchComparison{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return BranchComparison{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return BranchComparison{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return BranchComparison{}, err
	}
	branchID := strings.TrimSpace(in.BranchID)
	if !isUUID(branchID) {
		return BranchComparison{}, fmt.Errorf("%w: branchId must be a UUID", ErrInvalid)
	}
	if err := s.branchAllowed(ctx, tenant, branchID); err != nil {
		return BranchComparison{}, err
	}
	limit, err := s.branchLimit(ctx, tenant)
	if err != nil {
		return BranchComparison{}, err
	}
	name, err := textOf(in.BranchName, 120, "branchName", true)
	if err != nil {
		return BranchComparison{}, err
	}
	asOf := strings.TrimSpace(in.AsOfDate)
	if !validDate(asOf) {
		return BranchComparison{}, fmt.Errorf("%w: asOfDate must be YYYY-MM-DD", ErrInvalid)
	}
	if in.ActiveStudents < 0 || in.FeeCollectedMinor < 0 || in.FeeExpectedMinor < 0 ||
		in.AttendancePresent < 0 || in.AttendanceTotal < 0 || in.CashInMinor < 0 || in.ExpensesMinor < 0 {
		return BranchComparison{}, fmt.Errorf("%w: figures cannot be negative", ErrInvalid)
	}
	if in.AttendancePresent > in.AttendanceTotal {
		return BranchComparison{}, fmt.Errorf("%w: attendancePresent cannot exceed attendanceTotal", ErrInvalid)
	}
	syncedAt := strings.TrimSpace(in.SyncedAt)
	if syncedAt == "" {
		syncedAt = stamp(s.now())
	}
	if _, err := time.Parse(time.RFC3339, syncedAt); err != nil {
		return BranchComparison{}, fmt.Errorf("%w: syncedAt must be RFC 3339", ErrInvalid)
	}
	snapshot := BranchSnapshot{
		BranchID: branchID, BranchName: name, AsOfDate: asOf, SyncedAt: syncedAt,
		ActiveStudents: in.ActiveStudents, FeeCollectedMinor: in.FeeCollectedMinor,
		FeeExpectedMinor: in.FeeExpectedMinor, AttendancePresent: in.AttendancePresent,
		AttendanceTotal: in.AttendanceTotal, CashInMinor: in.CashInMinor, ExpensesMinor: in.ExpensesMinor,
	}
	kind := "branch_snapshot"
	hash := opHash(snapshot)
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, _, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			return false, nil
		}
		replaced := false
		for i := range state.Branches {
			if state.Branches[i].BranchID == branchID {
				state.Branches[i] = snapshot
				replaced = true
				break
			}
		}
		if !replaced {
			if len(state.Branches) >= limit {
				return false, rule("branch_limit", fmt.Sprintf("This plan allows %d active branch(es) in the group.", limit))
			}
			state.Branches = append(state.Branches, snapshot)
		}
		rememberOp(state, op, kind, hash, actor, branchID)
		appendAudit(state, now, actor, "branch_snapshot_recorded", branchID, "branch", branchID, "", "figures refreshed")
		return true, nil
	})
	if err != nil {
		return BranchComparison{}, err
	}
	for _, b := range compareBranches(state, s.now()) {
		if b.BranchID == branchID {
			return b, nil
		}
	}
	return BranchComparison{}, ErrNotFound
}

// RequestTransfer starts a student transfer. The requester is the first
// approval; a different authorised person must approve it.
func (s *Service) RequestTransfer(ctx context.Context, tenantID, actorID string, in TransferInput) (Transfer, error) {
	if err := s.requireStore(); err != nil {
		return Transfer{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return Transfer{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Transfer{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Transfer{}, err
	}
	studentID := strings.TrimSpace(in.StudentID)
	if !isUUID(studentID) {
		return Transfer{}, fmt.Errorf("%w: studentId must be a UUID", ErrInvalid)
	}
	reference, err := textOf(in.StudentReference, 80, "studentReference", true)
	if err != nil {
		return Transfer{}, err
	}
	from := strings.TrimSpace(in.FromBranchID)
	to := strings.TrimSpace(in.ToBranchID)
	if !isUUID(from) || !isUUID(to) {
		return Transfer{}, fmt.Errorf("%w: branch ids must be UUIDs", ErrInvalid)
	}
	if from == to {
		return Transfer{}, rule("same_branch", "The sending and receiving branches must be different.")
	}
	if err := s.branchAllowed(ctx, tenant, from); err != nil {
		return Transfer{}, err
	}
	if err := s.branchAllowed(ctx, tenant, to); err != nil {
		return Transfer{}, err
	}
	limit, err := s.branchLimit(ctx, tenant)
	if err != nil {
		return Transfer{}, err
	}
	if in.BalanceMinor < 0 {
		return Transfer{}, fmt.Errorf("%w: balanceMinor cannot be negative", ErrInvalid)
	}
	currency := strings.TrimSpace(in.Currency)
	if currency == "" {
		currency = "PKR"
	}
	if !validCurrency(currency) {
		return Transfer{}, fmt.Errorf("%w: currency must be a 3-letter uppercase code", ErrInvalid)
	}
	reason, err := textOf(in.Reason, 300, "reason", true)
	if err != nil {
		return Transfer{}, err
	}
	payload := struct {
		StudentID, StudentReference, From, To, Currency, Reason string
		BalanceMinor                                            int64
	}{studentID, reference, from, to, currency, reason, in.BalanceMinor}
	kind := "transfer_request"
	hash := opHash(payload)
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		if limit < 2 {
			return false, rule("branch_limit", fmt.Sprintf("This plan allows %d active branch(es); a transfer needs two.", limit))
		}
		id := newID()
		event := historyEvent(now, actor, "requested", from, reason)
		studentHistory := append(priorStudentHistory(*state, studentID), event)
		state.Transfers = append(state.Transfers, Transfer{
			ID: id, StudentID: studentID, StudentReference: reference,
			FromBranchID: from, ToBranchID: to, BalanceMinor: in.BalanceMinor,
			Currency: currency, Reason: reason, Status: TransferPending,
			RequestedBy: actor, RequestedAt: stamp(now),
			Approvals: []Approval{{By: actor, At: stamp(now)}},
			History:   []TransferEvent{event}, StudentHistory: studentHistory,
		})
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "transfer_requested", from, "transfer", id, reason, "first approval recorded")
		resultID = id
		return true, nil
	})
	if err != nil {
		return Transfer{}, err
	}
	index := findTransfer(state, resultID)
	if index < 0 {
		return Transfer{}, ErrNotFound
	}
	return state.Transfers[index], nil
}

// ApproveTransfer records the second approval from a different person, posts
// the paired ledger entries for the carried balance, moves the student history
// and opens the reversal window.
func (s *Service) ApproveTransfer(ctx context.Context, tenantID, actorID, transferID string, in TransferApproveInput) (Transfer, error) {
	if err := s.requireStore(); err != nil {
		return Transfer{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return Transfer{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Transfer{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Transfer{}, err
	}
	id := strings.TrimSpace(transferID)
	if !isUUID(id) {
		return Transfer{}, fmt.Errorf("%w: transferId must be a UUID", ErrInvalid)
	}
	kind := "transfer_approve"
	hash := opHash(id)
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		index := findTransfer(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		if err := s.branchAllowed(ctx, tenant, state.Transfers[index].FromBranchID); err != nil {
			return false, err
		}
		if err := s.branchAllowed(ctx, tenant, state.Transfers[index].ToBranchID); err != nil {
			return false, err
		}
		if state.Transfers[index].Status != TransferPending {
			return false, rule("invalid_status", "Only a pending transfer can be approved.")
		}
		if state.Transfers[index].RequestedBy == actor {
			return false, rule("self_approval", "A second, different person must approve the transfer.")
		}
		nowText := stamp(now)
		transfer := &state.Transfers[index]
		transfer.Status = TransferApproved
		transfer.Approvals = append(transfer.Approvals, Approval{By: actor, At: nowText})
		transfer.ApprovedBy = actor
		transfer.ApprovedAt = nowText
		transfer.ReversibleUntil = stamp(now.Add(time.Duration(state.Settings.UndoHours) * time.Hour))
		if transfer.BalanceMinor > 0 {
			transfer.PairedEntries = []PairLine{
				{BranchID: transfer.FromBranchID, Account: AccountClearance, DebitMinor: transfer.BalanceMinor},
				{BranchID: transfer.FromBranchID, Account: AccountReceivable, CreditMinor: transfer.BalanceMinor},
				{BranchID: transfer.ToBranchID, Account: AccountReceivable, DebitMinor: transfer.BalanceMinor},
				{BranchID: transfer.ToBranchID, Account: AccountClearance, CreditMinor: transfer.BalanceMinor},
			}
		}
		approved := historyEvent(now, actor, "approved", transfer.FromBranchID, "second approval recorded")
		received := historyEvent(now, actor, "received", transfer.ToBranchID, "student history moved to the receiving branch")
		transfer.History = append(transfer.History, approved, received)
		transfer.StudentHistory = append(transfer.StudentHistory, approved, received)
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "transfer_approved", transfer.FromBranchID, "transfer", id, transfer.Reason, "paired ledger entries posted; sending branch record kept")
		appendAudit(state, now, actor, "transfer_received", transfer.ToBranchID, "transfer", id, transfer.Reason, "student history moved in")
		resultID = id
		return true, nil
	})
	if err != nil {
		return Transfer{}, err
	}
	index := findTransfer(state, resultID)
	if index < 0 {
		return Transfer{}, ErrNotFound
	}
	return state.Transfers[index], nil
}

// ReverseTransfer reverses an approved transfer inside its window with paired
// reversal entries. It never edits or deletes the earlier entries.
func (s *Service) ReverseTransfer(ctx context.Context, tenantID, actorID, transferID string, in TransferReverseInput) (Transfer, error) {
	if err := s.requireStore(); err != nil {
		return Transfer{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return Transfer{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Transfer{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Transfer{}, err
	}
	reason, err := textOf(in.Reason, 300, "reason", true)
	if err != nil {
		return Transfer{}, err
	}
	id := strings.TrimSpace(transferID)
	if !isUUID(id) {
		return Transfer{}, fmt.Errorf("%w: transferId must be a UUID", ErrInvalid)
	}
	kind := "transfer_reverse"
	hash := opHash(struct{ ID, Reason string }{id, reason})
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		index := findTransfer(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		transfer := &state.Transfers[index]
		if transfer.Status != TransferApproved {
			return false, rule("invalid_status", "Only an approved transfer can be reversed.")
		}
		until, _ := time.Parse(time.RFC3339, transfer.ReversibleUntil)
		if until.IsZero() || now.After(until) {
			return false, rule("undo_window_expired", "The reversal window for this transfer has closed.")
		}
		if len(transfer.PairedEntries) > 0 {
			reversal := make([]PairLine, 0, len(transfer.PairedEntries))
			for _, line := range transfer.PairedEntries {
				reversal = append(reversal, PairLine{
					BranchID: line.BranchID, Account: line.Account,
					DebitMinor: line.CreditMinor, CreditMinor: line.DebitMinor,
				})
			}
			transfer.ReversalEntries = reversal
		}
		nowText := stamp(now)
		transfer.Status = TransferReversed
		transfer.ReversedBy = actor
		transfer.ReversedAt = nowText
		transfer.ReversalReason = reason
		event := historyEvent(now, actor, "reversed", transfer.FromBranchID, reason)
		transfer.History = append(transfer.History, event)
		transfer.StudentHistory = append(transfer.StudentHistory, event)
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "transfer_reversed", transfer.FromBranchID, "transfer", id, reason, "paired reversal entries posted")
		appendAudit(state, now, actor, "transfer_reversed", transfer.ToBranchID, "transfer", id, reason, "receiving branch record updated")
		resultID = id
		return true, nil
	})
	if err != nil {
		return Transfer{}, err
	}
	index := findTransfer(state, resultID)
	if index < 0 {
		return Transfer{}, ErrNotFound
	}
	return state.Transfers[index], nil
}

// RequestInterBranch records one inter-branch entry pending a second approval.
func (s *Service) RequestInterBranch(ctx context.Context, tenantID, actorID string, in InterBranchInput) (InterBranchEntry, error) {
	if err := s.requireStore(); err != nil {
		return InterBranchEntry{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return InterBranchEntry{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return InterBranchEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return InterBranchEntry{}, err
	}
	from := strings.TrimSpace(in.FromBranchID)
	to := strings.TrimSpace(in.ToBranchID)
	if !isUUID(from) || !isUUID(to) {
		return InterBranchEntry{}, fmt.Errorf("%w: branch ids must be UUIDs", ErrInvalid)
	}
	if from == to {
		return InterBranchEntry{}, rule("same_branch", "The sending and receiving branches must be different.")
	}
	if err := s.branchAllowed(ctx, tenant, from); err != nil {
		return InterBranchEntry{}, err
	}
	if err := s.branchAllowed(ctx, tenant, to); err != nil {
		return InterBranchEntry{}, err
	}
	limit, err := s.branchLimit(ctx, tenant)
	if err != nil {
		return InterBranchEntry{}, err
	}
	if in.AmountMinor <= 0 {
		return InterBranchEntry{}, fmt.Errorf("%w: amountMinor must be positive", ErrInvalid)
	}
	currency := strings.TrimSpace(in.Currency)
	if currency == "" {
		currency = "PKR"
	}
	if !validCurrency(currency) {
		return InterBranchEntry{}, fmt.Errorf("%w: currency must be a 3-letter uppercase code", ErrInvalid)
	}
	description, err := textOf(in.Description, 200, "description", true)
	if err != nil {
		return InterBranchEntry{}, err
	}
	payload := struct {
		From, To, Currency, Description string
		AmountMinor                     int64
	}{from, to, currency, description, in.AmountMinor}
	kind := "inter_branch_request"
	hash := opHash(payload)
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		if limit < 2 {
			return false, rule("branch_limit", fmt.Sprintf("This plan allows %d active branch(es); an inter-branch entry needs two.", limit))
		}
		id := newID()
		state.InterBranch = append(state.InterBranch, InterBranchEntry{
			ID: id, FromBranchID: from, ToBranchID: to, AmountMinor: in.AmountMinor,
			Currency: currency, Description: description, Status: InterBranchPending,
			RequestedBy: actor, RequestedAt: stamp(now),
		})
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "inter_branch_requested", from, "inter_branch_entry", id, description, "first approval recorded")
		resultID = id
		return true, nil
	})
	if err != nil {
		return InterBranchEntry{}, err
	}
	index := findInterBranch(state, resultID)
	if index < 0 {
		return InterBranchEntry{}, ErrNotFound
	}
	return state.InterBranch[index], nil
}

// ApproveInterBranch records the second approval from a different person and
// posts the paired entries on both branch books.
func (s *Service) ApproveInterBranch(ctx context.Context, tenantID, actorID, entryID string, in InterBranchApproveInput) (InterBranchEntry, error) {
	if err := s.requireStore(); err != nil {
		return InterBranchEntry{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return InterBranchEntry{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return InterBranchEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return InterBranchEntry{}, err
	}
	id := strings.TrimSpace(entryID)
	if !isUUID(id) {
		return InterBranchEntry{}, fmt.Errorf("%w: entryId must be a UUID", ErrInvalid)
	}
	kind := "inter_branch_approve"
	hash := opHash(id)
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		index := findInterBranch(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		if err := s.branchAllowed(ctx, tenant, state.InterBranch[index].FromBranchID); err != nil {
			return false, err
		}
		if err := s.branchAllowed(ctx, tenant, state.InterBranch[index].ToBranchID); err != nil {
			return false, err
		}
		entry := &state.InterBranch[index]
		if entry.Status != InterBranchPending {
			return false, rule("invalid_status", "Only a pending inter-branch entry can be approved.")
		}
		if entry.RequestedBy == actor {
			return false, rule("self_approval", "A second, different person must approve the inter-branch entry.")
		}
		entry.Status = InterBranchPosted
		entry.ApprovedBy = actor
		entry.ApprovedAt = stamp(now)
		entry.PairedEntries = []PairLine{
			{BranchID: entry.FromBranchID, Account: AccountClearance, DebitMinor: entry.AmountMinor},
			{BranchID: entry.FromBranchID, Account: AccountPayable, CreditMinor: entry.AmountMinor},
			{BranchID: entry.ToBranchID, Account: AccountReceivable2, DebitMinor: entry.AmountMinor},
			{BranchID: entry.ToBranchID, Account: AccountIncome, CreditMinor: entry.AmountMinor},
		}
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "inter_branch_posted", entry.FromBranchID, "inter_branch_entry", id, entry.Description, "paired entries posted")
		appendAudit(state, now, actor, "inter_branch_posted", entry.ToBranchID, "inter_branch_entry", id, entry.Description, "paired entries posted")
		resultID = id
		return true, nil
	})
	if err != nil {
		return InterBranchEntry{}, err
	}
	index := findInterBranch(state, resultID)
	if index < 0 {
		return InterBranchEntry{}, ErrNotFound
	}
	return state.InterBranch[index], nil
}

// CreateFeeStructure creates one versioned group fee structure. A published
// structure allows controlled branch overrides on unlocked heads.
func (s *Service) CreateFeeStructure(ctx context.Context, tenantID, actorID string, in FeeStructureInput) (FeeStructure, error) {
	if err := s.requireStore(); err != nil {
		return FeeStructure{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return FeeStructure{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return FeeStructure{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return FeeStructure{}, err
	}
	name, err := textOf(in.Name, 120, "name", true)
	if err != nil {
		return FeeStructure{}, err
	}
	currency := strings.TrimSpace(in.Currency)
	if currency == "" {
		currency = "PKR"
	}
	if !validCurrency(currency) {
		return FeeStructure{}, fmt.Errorf("%w: currency must be a 3-letter uppercase code", ErrInvalid)
	}
	effectiveFrom := strings.TrimSpace(in.EffectiveFrom)
	if !validDate(effectiveFrom) {
		return FeeStructure{}, fmt.Errorf("%w: effectiveFrom must be YYYY-MM-DD", ErrInvalid)
	}
	if len(in.Heads) == 0 || len(in.Heads) > 20 {
		return FeeStructure{}, fmt.Errorf("%w: heads must contain 1 to 20 rows", ErrInvalid)
	}
	heads := make([]FeeHead, 0, len(in.Heads))
	seen := map[string]bool{}
	for _, h := range in.Heads {
		code, err := textOf(h.Code, 40, "heads.code", true)
		if err != nil {
			return FeeStructure{}, err
		}
		if seen[strings.ToUpper(code)] {
			return FeeStructure{}, fmt.Errorf("%w: duplicate fee head code", ErrInvalid)
		}
		seen[strings.ToUpper(code)] = true
		label, err := textOf(h.Label, 80, "heads.label", true)
		if err != nil {
			return FeeStructure{}, err
		}
		if h.AmountMinor < 0 {
			return FeeStructure{}, fmt.Errorf("%w: heads.amountMinor cannot be negative", ErrInvalid)
		}
		heads = append(heads, FeeHead{Code: strings.ToUpper(code), Label: label, AmountMinor: h.AmountMinor, Locked: h.Locked})
	}
	payload := struct {
		Name, Currency, EffectiveFrom string
		Heads                         []FeeHead
		Publish                       bool
	}{strings.ToLower(name), currency, effectiveFrom, heads, in.Publish}
	kind := "fee_structure_create"
	hash := opHash(payload)
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		version := 1
		for _, existing := range state.FeeStructures {
			if strings.EqualFold(existing.Name, name) {
				if existing.EffectiveFrom == effectiveFrom {
					return false, rule("duplicate_effective_date", "A group fee structure with that name and effective date already exists.")
				}
				if existing.Version >= version {
					version = existing.Version + 1
				}
			}
		}
		id := newID()
		nowText := stamp(now)
		structure := FeeStructure{
			ID: id, Name: name, Currency: currency, EffectiveFrom: effectiveFrom,
			Status: FeeDraft, Version: version, Heads: heads, Overrides: []BranchOverride{},
			CreatedBy: actor, CreatedAt: nowText,
		}
		if in.Publish {
			structure.Status = FeePublished
			structure.PublishedBy = actor
			structure.PublishedAt = nowText
		}
		state.FeeStructures = append(state.FeeStructures, structure)
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "fee_structure_created", "", "fee_structure", id, "", name+" effective "+effectiveFrom)
		if in.Publish {
			appendAudit(state, now, actor, "fee_structure_published", "", "fee_structure", id, "", "version "+fmt.Sprintf("%d", version))
		}
		resultID = id
		return true, nil
	})
	if err != nil {
		return FeeStructure{}, err
	}
	index := findStructure(state, resultID)
	if index < 0 {
		return FeeStructure{}, ErrNotFound
	}
	return state.FeeStructures[index], nil
}

// PublishFeeStructure publishes a draft so branches may override unlocked heads.
func (s *Service) PublishFeeStructure(ctx context.Context, tenantID, actorID, structureID string, in PublishFeeInput) (FeeStructure, error) {
	if err := s.requireStore(); err != nil {
		return FeeStructure{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return FeeStructure{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return FeeStructure{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return FeeStructure{}, err
	}
	id := strings.TrimSpace(structureID)
	if !isUUID(id) {
		return FeeStructure{}, fmt.Errorf("%w: structureId must be a UUID", ErrInvalid)
	}
	kind := "fee_structure_publish"
	hash := opHash(id)
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		index := findStructure(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		if state.FeeStructures[index].Status == FeePublished {
			return false, rule("already_published", "The fee structure is already published.")
		}
		state.FeeStructures[index].Status = FeePublished
		state.FeeStructures[index].PublishedBy = actor
		state.FeeStructures[index].PublishedAt = stamp(now)
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "fee_structure_published", "", "fee_structure", id, "", "published")
		resultID = id
		return true, nil
	})
	if err != nil {
		return FeeStructure{}, err
	}
	index := findStructure(state, resultID)
	if index < 0 {
		return FeeStructure{}, ErrNotFound
	}
	return state.FeeStructures[index], nil
}

// SetFeeOverride adds a controlled branch override on unlocked heads of a
// published structure. Locked heads are refused.
func (s *Service) SetFeeOverride(ctx context.Context, tenantID, actorID, structureID string, in FeeOverrideInput) (FeeStructure, error) {
	if err := s.requireStore(); err != nil {
		return FeeStructure{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return FeeStructure{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return FeeStructure{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return FeeStructure{}, err
	}
	id := strings.TrimSpace(structureID)
	if !isUUID(id) {
		return FeeStructure{}, fmt.Errorf("%w: structureId must be a UUID", ErrInvalid)
	}
	branchID := strings.TrimSpace(in.BranchID)
	if !isUUID(branchID) {
		return FeeStructure{}, fmt.Errorf("%w: branchId must be a UUID", ErrInvalid)
	}
	if err := s.branchAllowed(ctx, tenant, branchID); err != nil {
		return FeeStructure{}, err
	}
	effectiveFrom := strings.TrimSpace(in.EffectiveFrom)
	if !validDate(effectiveFrom) {
		return FeeStructure{}, fmt.Errorf("%w: effectiveFrom must be YYYY-MM-DD", ErrInvalid)
	}
	reason, err := textOf(in.Reason, 300, "reason", true)
	if err != nil {
		return FeeStructure{}, err
	}
	if len(in.Heads) == 0 || len(in.Heads) > 20 {
		return FeeStructure{}, fmt.Errorf("%w: heads must contain 1 to 20 rows", ErrInvalid)
	}
	overrideHeads := make([]OverrideHead, 0, len(in.Heads))
	seen := map[string]bool{}
	for _, h := range in.Heads {
		code := strings.ToUpper(strings.TrimSpace(h.Code))
		if code == "" {
			return FeeStructure{}, fmt.Errorf("%w: heads.code is required", ErrInvalid)
		}
		if seen[code] {
			return FeeStructure{}, fmt.Errorf("%w: duplicate override head code", ErrInvalid)
		}
		seen[code] = true
		if h.AmountMinor < 0 {
			return FeeStructure{}, fmt.Errorf("%w: heads.amountMinor cannot be negative", ErrInvalid)
		}
		overrideHeads = append(overrideHeads, OverrideHead{Code: code, AmountMinor: h.AmountMinor})
	}
	payload := struct {
		ID, BranchID, EffectiveFrom, Reason string
		Heads                               []OverrideHead
	}{id, branchID, effectiveFrom, reason, overrideHeads}
	kind := "fee_override_set"
	hash := opHash(payload)
	var resultID string
	state, err := s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultID = existingID
			return false, nil
		}
		index := findStructure(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		structure := &state.FeeStructures[index]
		if structure.Status != FeePublished {
			return false, rule("structure_not_published", "Publish the group fee structure before adding branch overrides.")
		}
		if effectiveFrom < structure.EffectiveFrom {
			return false, rule("override_before_structure", "A branch override cannot start before the group structure takes effect.")
		}
		groupHeads := map[string]FeeHead{}
		for _, h := range structure.Heads {
			groupHeads[h.Code] = h
		}
		for _, h := range overrideHeads {
			head, ok := groupHeads[h.Code]
			if !ok {
				return false, rule("unknown_fee_head", "The override names a fee head that is not in the group structure.")
			}
			if head.Locked {
				return false, rule("head_locked", "This fee head is locked by the group and cannot be overridden.")
			}
		}
		for _, existing := range structure.Overrides {
			if existing.BranchID == branchID && existing.EffectiveFrom == effectiveFrom {
				return false, rule("duplicate_override", "That branch already has an override for this effective date.")
			}
		}
		overrideID := newID()
		structure.Overrides = append(structure.Overrides, BranchOverride{
			ID: overrideID, BranchID: branchID, EffectiveFrom: effectiveFrom,
			Reason: reason, Heads: overrideHeads, CreatedBy: actor, CreatedAt: stamp(now),
		})
		rememberOp(state, op, kind, hash, actor, id)
		appendAudit(state, now, actor, "fee_override_added", branchID, "fee_structure", id, reason, "override effective "+effectiveFrom+" ("+overrideID+")")
		resultID = id
		return true, nil
	})
	if err != nil {
		return FeeStructure{}, err
	}
	index := findStructure(state, resultID)
	if index < 0 {
		return FeeStructure{}, ErrNotFound
	}
	return state.FeeStructures[index], nil
}

// SetDelegation sets one setting area in the Branch Manager delegation matrix.
// The operation is idempotent and actor-aware. A row locked by Super Admin is
// refused with delegation_locked.
func (s *Service) SetDelegation(ctx context.Context, tenantID, actorID string, in DelegationInput) (DelegationRow, error) {
	if err := s.requireStore(); err != nil {
		return DelegationRow{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return DelegationRow{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return DelegationRow{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return DelegationRow{}, err
	}
	area := strings.TrimSpace(in.Area)
	if !validDelegationArea(area) {
		return DelegationRow{}, fmt.Errorf("%w: area is not a known setting area", ErrInvalid)
	}
	mode := strings.TrimSpace(in.Mode)
	if mode != DelegationAdminOnly && mode != DelegationDelegable {
		return DelegationRow{}, fmt.Errorf("%w: mode must be admin_only or delegable", ErrInvalid)
	}
	reason, err := textOf(in.Reason, 300, "reason", false)
	if err != nil {
		return DelegationRow{}, err
	}
	payload := struct{ Area, Mode string }{area, mode}
	kind := "delegation_set"
	hash := opHash(payload)
	resultArea := area
	_, err = s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		replayed, existingID, err := beginOp(state, op, kind, hash, actor)
		if err != nil {
			return false, err
		}
		if replayed {
			resultArea = existingID
			return false, nil
		}
		index := findDelegation(*state, area)
		if index < 0 {
			return false, ErrNotFound
		}
		if state.DelegationMatrix[index].Locked {
			return false, rule("delegation_locked", "Super Admin has locked this setting area.")
		}
		state.DelegationMatrix[index].Mode = mode
		state.DelegationMatrix[index].UpdatedBy = actor
		state.DelegationMatrix[index].UpdatedAt = stamp(now)
		rememberOp(state, op, kind, hash, actor, area)
		auditReason := reason
		if auditReason == "" {
			auditReason = "mode=" + mode
		}
		appendAudit(state, now, actor, "delegation_updated", "", "delegation_area", area, auditReason, "mode="+mode)
		return true, nil
	})
	if err != nil {
		return DelegationRow{}, err
	}
	// Read the current row back so a replay returns the latest state.
	state, err := s.Store.Load(ctx, tenant)
	if err != nil {
		return DelegationRow{}, err
	}
	ensureState(&state)
	index := findDelegation(state, resultArea)
	if index < 0 {
		return DelegationRow{}, ErrNotFound
	}
	return state.DelegationMatrix[index], nil
}

// SetDelegationLock locks or unlocks one matrix row for Super Admin. The tenant
// can still read the row but cannot change a locked row. A reason is required.
func (s *Service) SetDelegationLock(ctx context.Context, tenantID, actorID, area string, locked bool, reason string) (DelegationRow, error) {
	if err := s.requireStore(); err != nil {
		return DelegationRow{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return DelegationRow{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return DelegationRow{}, err
	}
	area = strings.TrimSpace(area)
	if !validDelegationArea(area) {
		return DelegationRow{}, fmt.Errorf("%w: area is not a known setting area", ErrInvalid)
	}
	reason, err = textOf(reason, 300, "reason", true)
	if err != nil {
		return DelegationRow{}, err
	}
	_, err = s.update(ctx, tenant, actor, func(state *State, now time.Time) (bool, error) {
		index := findDelegation(*state, area)
		if index < 0 {
			return false, ErrNotFound
		}
		row := &state.DelegationMatrix[index]
		if row.Locked == locked {
			return false, nil
		}
		row.Locked = locked
		row.UpdatedBy = actor
		row.UpdatedAt = stamp(now)
		action := "delegation_unlocked"
		if locked {
			row.LockedBy = actor
			row.LockedAt = stamp(now)
			action = "delegation_locked"
		} else {
			row.LockedBy = ""
			row.LockedAt = ""
		}
		appendAudit(state, now, actor, action, "", "delegation_area", area, reason, fmt.Sprintf("locked=%t", locked))
		return true, nil
	})
	if err != nil {
		return DelegationRow{}, err
	}
	state, err := s.Store.Load(ctx, tenant)
	if err != nil {
		return DelegationRow{}, err
	}
	ensureState(&state)
	index := findDelegation(state, area)
	if index < 0 {
		return DelegationRow{}, ErrNotFound
	}
	return state.DelegationMatrix[index], nil
}

func findDelegation(state State, area string) int {
	for i := range state.DelegationMatrix {
		if state.DelegationMatrix[i].Area == area {
			return i
		}
	}
	return -1
}

// ResolveFee returns the fee a branch pays on a date after overrides apply.
func (s *Service) ResolveFee(ctx context.Context, tenantID, structureID, branchID, onDate string) (EffectiveFee, error) {
	if err := s.requireStore(); err != nil {
		return EffectiveFee{}, err
	}
	tenant, err := scopeOf(tenantID)
	if err != nil {
		return EffectiveFee{}, err
	}
	id := strings.TrimSpace(structureID)
	if !isUUID(id) {
		return EffectiveFee{}, fmt.Errorf("%w: structureId must be a UUID", ErrInvalid)
	}
	branch := strings.TrimSpace(branchID)
	if !isUUID(branch) {
		return EffectiveFee{}, fmt.Errorf("%w: branchId must be a UUID", ErrInvalid)
	}
	if err := s.branchAllowed(ctx, tenant, branch); err != nil {
		return EffectiveFee{}, err
	}
	date := strings.TrimSpace(onDate)
	if date == "" {
		date = s.now().Format("2006-01-02")
	}
	if !validDate(date) {
		return EffectiveFee{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	state, err := s.Store.Load(ctx, tenant)
	if err != nil {
		return EffectiveFee{}, err
	}
	index := findStructure(state, id)
	if index < 0 {
		return EffectiveFee{}, ErrNotFound
	}
	structure := state.FeeStructures[index]
	return EffectiveFee{
		StructureID: structure.ID, BranchID: branch, OnDate: date,
		Currency: structure.Currency, Heads: resolveFee(structure, branch, date),
	}, nil
}
