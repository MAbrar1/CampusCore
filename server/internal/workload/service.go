package workload

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists the branch workload document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies workload, substitution and duty roster rules over a Store.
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

func addAudit(state *State, actor, action, reason, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{Action: action, Actor: actor, At: at, Reason: reason, Detail: detail})
}

func computeLoads(slots []Slot) []Load {
	type teacher struct {
		subjects map[string]struct{}
		periods  int
	}
	byStaff := map[string]*teacher{}
	for _, slot := range slots {
		entry := byStaff[slot.StaffID]
		if entry == nil {
			entry = &teacher{subjects: map[string]struct{}{}}
			byStaff[slot.StaffID] = entry
		}
		entry.periods++
		if slot.Subject != "" {
			entry.subjects[slot.Subject] = struct{}{}
		}
	}
	ids := make([]string, 0, len(byStaff))
	for id := range byStaff {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	loads := make([]Load, 0, len(ids))
	for _, id := range ids {
		entry := byStaff[id]
		subjects := make([]string, 0, len(entry.subjects))
		for subject := range entry.subjects {
			subjects = append(subjects, subject)
		}
		sort.Strings(subjects)
		free := MaxPeriodsPerWeek - entry.periods
		if free < 0 {
			free = 0
		}
		loads = append(loads, Load{
			StaffID: id, Subjects: subjects, PeriodsPerWeek: entry.periods,
			MaxPeriods: MaxPeriodsPerWeek, FreePeriods: free,
			Overloaded: entry.periods > MaxPeriodsPerWeek,
		})
	}
	return loads
}

func computeFairness(duties []Duty) Fairness {
	counts := map[string]int{}
	for _, duty := range duties {
		counts[duty.StaffID]++
	}
	ids := make([]string, 0, len(counts))
	for id := range counts {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	rows := make([]StaffCount, 0, len(ids))
	min, max := 0, 0
	for i, id := range ids {
		count := counts[id]
		if i == 0 || count < min {
			min = count
		}
		if i == 0 || count > max {
			max = count
		}
		rows = append(rows, StaffCount{StaffID: id, Count: count})
	}
	return Fairness{DutyCounts: rows, Min: min, Max: max, Range: max - min}
}

// Overview returns the branch workload, substitution and duty roster view.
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
		Slots:         append([]Slot{}, state.Slots...),
		Loads:         computeLoads(state.Slots),
		Substitutions: append([]Substitution{}, state.Substitutions...),
		Duties:        append([]Duty{}, state.Duties...),
		Swaps:         append([]Swap{}, state.Swaps...),
		Alerts:        append([]Alert{}, state.Alerts...),
		Fairness:      computeFairness(state.Duties),
		AuditCount:    len(state.Audit),
	}, nil
}

// AddSlot records one timetable period for a teacher and rejects a double booking.
func (s *Service) AddSlot(ctx context.Context, tenantID, branchID, actorID string, in SlotInput) (Slot, error) {
	if err := s.requireStore(); err != nil {
		return Slot{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Slot{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Slot{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Slot{}, err
	}
	in.StaffID = strings.TrimSpace(in.StaffID)
	in.Subject = strings.TrimSpace(in.Subject)
	in.Day = strings.ToLower(strings.TrimSpace(in.Day))
	if in.StaffID == "" || len(in.StaffID) > 100 || in.Subject == "" || len(in.Subject) > 100 {
		return Slot{}, fmt.Errorf("%w: staffId and subject are required", ErrInvalid)
	}
	if !validDay(in.Day) || in.Period < 1 || in.Period > SlotsPerDay {
		return Slot{}, fmt.Errorf("%w: day must be mon..sat and period must be 1..%d", ErrInvalid, SlotsPerDay)
	}
	hash := hashOf(in)
	var out Slot
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "slot_add", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Slots {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		for _, item := range state.Slots {
			if item.StaffID == in.StaffID && item.Day == in.Day && item.Period == in.Period {
				refused = &RuleError{Code: "slot_conflict", Message: "This teacher already has a period at that day and period."}
				return false, nil
			}
		}
		out = Slot{ID: newID(), StaffID: in.StaffID, Subject: in.Subject, Day: in.Day, Period: in.Period, CreatedAt: now}
		state.Slots = append(state.Slots, out)
		remember(state, op, "slot_add", hash, out.ID)
		addAudit(state, actor, "workload.slot_added", "", "slot="+out.ID, now)
		return true, nil
	})
	if err != nil {
		return Slot{}, err
	}
	if refused != nil {
		return Slot{}, refused
	}
	return out, nil
}

// CreateSubstitution records an absence and suggests a free teacher who teaches
// the subject, preferring the lowest current substitution count.
func (s *Service) CreateSubstitution(ctx context.Context, tenantID, branchID, actorID string, in SubstitutionInput) (Substitution, error) {
	if err := s.requireStore(); err != nil {
		return Substitution{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Substitution{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Substitution{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Substitution{}, err
	}
	in.AbsentStaffID = strings.TrimSpace(in.AbsentStaffID)
	in.Date = strings.TrimSpace(in.Date)
	in.Day = strings.ToLower(strings.TrimSpace(in.Day))
	in.Subject = strings.TrimSpace(in.Subject)
	in.Reason = strings.TrimSpace(in.Reason)
	if in.AbsentStaffID == "" || len(in.AbsentStaffID) > 100 || in.Subject == "" || len(in.Subject) > 100 {
		return Substitution{}, fmt.Errorf("%w: absentStaffId and subject are required", ErrInvalid)
	}
	if !validDate(in.Date) {
		return Substitution{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	if !validDay(in.Day) || in.Period < 1 || in.Period > SlotsPerDay {
		return Substitution{}, fmt.Errorf("%w: day must be mon..sat and period must be 1..%d", ErrInvalid, SlotsPerDay)
	}
	if len(in.Reason) > 500 {
		return Substitution{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(in)
	var out Substitution
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "substitution_request", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Substitutions {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		for _, item := range state.Substitutions {
			if item.AbsentStaffID == in.AbsentStaffID && item.Date == in.Date &&
				item.Day == in.Day && item.Period == in.Period &&
				item.Status != StatusDeclined && item.Status != StatusRejected {
				refused = &RuleError{Code: "substitution_exists", Message: "This period already has a substitution request."}
				return false, nil
			}
		}
		teachers := map[string]struct{}{}
		for _, slot := range state.Slots {
			teachers[slot.StaffID] = struct{}{}
		}
		for _, duty := range state.Duties {
			teachers[duty.StaffID] = struct{}{}
		}
		type candidate struct {
			id       string
			matches  bool
			openJobs int
		}
		var candidates []candidate
		for id := range teachers {
			if id == in.AbsentStaffID {
				continue
			}
			free := true
			matches := false
			for _, slot := range state.Slots {
				if slot.StaffID != id {
					continue
				}
				if slot.Day == in.Day && slot.Period == in.Period {
					free = false
				}
				if strings.EqualFold(slot.Subject, in.Subject) {
					matches = true
				}
			}
			if !free {
				continue
			}
			openJobs := 0
			for _, item := range state.Substitutions {
				if item.SuggestedStaffID == id && (item.Status == StatusRequested || item.Status == StatusAccepted) {
					openJobs++
				}
			}
			candidates = append(candidates, candidate{id: id, matches: matches, openJobs: openJobs})
		}
		sort.Slice(candidates, func(i, j int) bool {
			if candidates[i].matches != candidates[j].matches {
				return candidates[i].matches
			}
			if candidates[i].openJobs != candidates[j].openJobs {
				return candidates[i].openJobs < candidates[j].openJobs
			}
			return candidates[i].id < candidates[j].id
		})
		if len(candidates) == 0 {
			refused = &RuleError{Code: "no_substitute", Message: "No free teacher is available for that period."}
			return false, nil
		}
		out = Substitution{
			ID: newID(), AbsentStaffID: in.AbsentStaffID, SuggestedStaffID: candidates[0].id,
			Date: in.Date, Day: in.Day, Period: in.Period, Subject: in.Subject, Reason: in.Reason,
			Status: StatusRequested, CreatedBy: actor, CreatedAt: now,
		}
		state.Substitutions = append(state.Substitutions, out)
		state.Alerts = append(state.Alerts, Alert{
			ID: newID(), StaffID: out.SuggestedStaffID, Kind: AlertSubstitution,
			Message: "Cover requested for " + out.Subject + " on " + out.Date + " period " + fmt.Sprint(out.Period),
			RefID:   out.ID, CreatedAt: now,
		})
		remember(state, op, "substitution_request", hash, out.ID)
		addAudit(state, actor, "workload.substitution_requested", in.Reason, "substitution="+out.ID, now)
		return true, nil
	})
	if err != nil {
		return Substitution{}, err
	}
	if refused != nil {
		return Substitution{}, refused
	}
	return out, nil
}

// DecideSubstitution accepts or declines a suggested cover and alerts the absent teacher.
func (s *Service) DecideSubstitution(ctx context.Context, tenantID, branchID, actorID, substitutionID string, in DecisionInput) (Substitution, error) {
	if err := s.requireStore(); err != nil {
		return Substitution{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Substitution{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Substitution{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Substitution{}, err
	}
	in.Decision = strings.ToLower(strings.TrimSpace(in.Decision))
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Decision != "accept" && in.Decision != "decline" {
		return Substitution{}, fmt.Errorf("%w: decision must be accept or decline", ErrInvalid)
	}
	if len(in.Reason) > 500 {
		return Substitution{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	substitutionID = strings.TrimSpace(substitutionID)
	hash := hashOf(struct{ ID, Decision, Reason string }{substitutionID, in.Decision, in.Reason})
	var out Substitution
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "substitution_decide", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Substitutions {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var target *Substitution
		for i := range state.Substitutions {
			if state.Substitutions[i].ID == substitutionID {
				target = &state.Substitutions[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if target.Status != StatusRequested {
			refused = &RuleError{Code: "substitution_decided", Message: "This substitution request is already decided."}
			return false, nil
		}
		decidedAt := now
		target.Status = StatusAccepted
		if in.Decision == "decline" {
			target.Status = StatusDeclined
		}
		target.DecidedBy = actor
		target.DecidedReason = in.Reason
		target.DecidedAt = &decidedAt
		state.Alerts = append(state.Alerts, Alert{
			ID: newID(), StaffID: target.AbsentStaffID, Kind: AlertSubstitutionUpdate,
			Message: "Cover " + target.Status + " for " + target.Subject + " on " + target.Date,
			RefID:   target.ID, CreatedAt: now,
		})
		remember(state, op, "substitution_decide", hash, target.ID)
		addAudit(state, actor, "workload.substitution_"+target.Status, in.Reason, "substitution="+target.ID, now)
		out = *target
		return true, nil
	})
	if err != nil {
		return Substitution{}, err
	}
	if refused != nil {
		return Substitution{}, refused
	}
	return out, nil
}

// AddDuty assigns one assembly, gate, break or exam duty to a teacher.
func (s *Service) AddDuty(ctx context.Context, tenantID, branchID, actorID string, in DutyInput) (Duty, error) {
	if err := s.requireStore(); err != nil {
		return Duty{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Duty{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Duty{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Duty{}, err
	}
	in.StaffID = strings.TrimSpace(in.StaffID)
	in.Kind = strings.ToLower(strings.TrimSpace(in.Kind))
	in.Date = strings.TrimSpace(in.Date)
	in.Note = strings.TrimSpace(in.Note)
	if in.StaffID == "" || len(in.StaffID) > 100 {
		return Duty{}, fmt.Errorf("%w: staffId is required", ErrInvalid)
	}
	if !validDutyKind(in.Kind) {
		return Duty{}, fmt.Errorf("%w: kind must be assembly, gate, break or exam", ErrInvalid)
	}
	if !validDate(in.Date) {
		return Duty{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	if len(in.Note) > 300 {
		return Duty{}, fmt.Errorf("%w: note is too long", ErrInvalid)
	}
	hash := hashOf(in)
	var out Duty
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "duty_add", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Duties {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		for _, item := range state.Duties {
			if item.StaffID == in.StaffID && item.Kind == in.Kind && item.Date == in.Date {
				refused = &RuleError{Code: "duty_conflict", Message: "This teacher already has that duty on that date."}
				return false, nil
			}
		}
		out = Duty{ID: newID(), StaffID: in.StaffID, Kind: in.Kind, Date: in.Date, Note: in.Note, CreatedAt: now}
		state.Duties = append(state.Duties, out)
		remember(state, op, "duty_add", hash, out.ID)
		addAudit(state, actor, "workload.duty_added", "", "duty="+out.ID, now)
		return true, nil
	})
	if err != nil {
		return Duty{}, err
	}
	if refused != nil {
		return Duty{}, refused
	}
	return out, nil
}

// RequestSwap opens a duty swap request and alerts the teacher asked to take it.
func (s *Service) RequestSwap(ctx context.Context, tenantID, branchID, actorID string, in SwapInput) (Swap, error) {
	if err := s.requireStore(); err != nil {
		return Swap{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Swap{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Swap{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Swap{}, err
	}
	in.DutyID = strings.TrimSpace(in.DutyID)
	in.ToStaffID = strings.TrimSpace(in.ToStaffID)
	in.Reason = strings.TrimSpace(in.Reason)
	if in.DutyID == "" || in.ToStaffID == "" || len(in.ToStaffID) > 100 {
		return Swap{}, fmt.Errorf("%w: dutyId and toStaffId are required", ErrInvalid)
	}
	if len(in.Reason) > 500 {
		return Swap{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(in)
	var out Swap
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "swap_request", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Swaps {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var duty *Duty
		for i := range state.Duties {
			if state.Duties[i].ID == in.DutyID {
				duty = &state.Duties[i]
				break
			}
		}
		if duty == nil {
			return false, ErrNotFound
		}
		if duty.StaffID == in.ToStaffID {
			refused = &RuleError{Code: "swap_same_staff", Message: "A teacher cannot swap a duty with themselves."}
			return false, nil
		}
		for _, item := range state.Duties {
			if item.StaffID == in.ToStaffID && item.Kind == duty.Kind && item.Date == duty.Date {
				refused = &RuleError{Code: "duty_conflict", Message: "The teacher already has that duty on that date."}
				return false, nil
			}
		}
		for _, item := range state.Swaps {
			if item.DutyID == duty.ID && item.Status == StatusPending {
				refused = &RuleError{Code: "swap_exists", Message: "This duty already has a pending swap request."}
				return false, nil
			}
		}
		out = Swap{
			ID: newID(), DutyID: duty.ID, FromStaffID: duty.StaffID, ToStaffID: in.ToStaffID,
			Reason: in.Reason, Status: StatusPending, CreatedBy: actor, CreatedAt: now,
		}
		state.Swaps = append(state.Swaps, out)
		state.Alerts = append(state.Alerts, Alert{
			ID: newID(), StaffID: in.ToStaffID, Kind: AlertSwap,
			Message: "Duty swap requested for " + duty.Kind + " on " + duty.Date,
			RefID:   out.ID, CreatedAt: now,
		})
		remember(state, op, "swap_request", hash, out.ID)
		addAudit(state, actor, "workload.swap_requested", in.Reason, "swap="+out.ID, now)
		return true, nil
	})
	if err != nil {
		return Swap{}, err
	}
	if refused != nil {
		return Swap{}, refused
	}
	return out, nil
}

// DecideSwap approves or rejects a duty swap. Approval moves the duty to the target teacher.
func (s *Service) DecideSwap(ctx context.Context, tenantID, branchID, actorID, swapID string, in DecisionInput) (Swap, error) {
	if err := s.requireStore(); err != nil {
		return Swap{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Swap{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Swap{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Swap{}, err
	}
	in.Decision = strings.ToLower(strings.TrimSpace(in.Decision))
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Decision != "approve" && in.Decision != "reject" {
		return Swap{}, fmt.Errorf("%w: decision must be approve or reject", ErrInvalid)
	}
	if len(in.Reason) > 500 {
		return Swap{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	swapID = strings.TrimSpace(swapID)
	hash := hashOf(struct{ ID, Decision, Reason string }{swapID, in.Decision, in.Reason})
	var out Swap
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "swap_decide", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Swaps {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var target *Swap
		for i := range state.Swaps {
			if state.Swaps[i].ID == swapID {
				target = &state.Swaps[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if target.Status != StatusPending {
			refused = &RuleError{Code: "swap_decided", Message: "This swap request is already decided."}
			return false, nil
		}
		decidedAt := now
		target.Status = StatusRejected
		if in.Decision == "approve" {
			for i := range state.Duties {
				if state.Duties[i].ID == target.DutyID {
					if state.Duties[i].StaffID != target.FromStaffID {
						refused = &RuleError{Code: "duty_changed", Message: "The duty changed after the swap was requested."}
						return false, nil
					}
					state.Duties[i].StaffID = target.ToStaffID
					break
				}
			}
			target.Status = StatusApproved
		}
		target.DecidedBy = actor
		target.DecidedReason = in.Reason
		target.DecidedAt = &decidedAt
		remember(state, op, "swap_decide", hash, target.ID)
		addAudit(state, actor, "workload.swap_"+target.Status, in.Reason, "swap="+target.ID, now)
		out = *target
		return true, nil
	})
	if err != nil {
		return Swap{}, err
	}
	if refused != nil {
		return Swap{}, refused
	}
	return out, nil
}
