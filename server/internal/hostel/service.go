package hostel

import (
	"context"
	"crypto/subtle"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Store persists the branch hostel document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies hostel rules over a Store.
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
	if err := s.requireStore(); err != nil {
		return State{}, err
	}
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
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
	if !isUUID(tenant) || !isUUID(branch) {
		return "", "", fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return tenant, branch, nil
}

func remember(state *State, op, kind, hash, actor, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, Actor: actor, ResultID: resultID}
}

func replay(state *State, op, kind, hash, actor string) (OperationRecord, bool, error) {
	record, ok := state.Operations[op]
	if !ok {
		return OperationRecord{}, false, nil
	}
	if record.Kind != kind || record.Hash != hash || record.Actor != actor {
		return OperationRecord{}, false, ErrOpConflict
	}
	return record, true, nil
}

func addAudit(state *State, branch, actor, action, targetID, detail string, at time.Time) {
	state.Audit = append(state.Audit, AuditEvent{
		ID: newID(), Actor: actor, Action: action, BranchID: branch,
		TargetID: targetID, Detail: detail, At: at.UTC().Format(time.RFC3339),
	})
}

func addMovement(state *State, branch, actor, kind, residentID, reference, passID, roomID, bedCode, detail string, at time.Time) {
	state.Movements = append(state.Movements, Movement{
		ID: newID(), BranchID: branch, Kind: kind, ResidentID: residentID,
		StudentReference: reference, PassID: passID, RoomID: roomID, BedCode: bedCode,
		Detail: detail, Actor: actor, At: at.UTC().Format(time.RFC3339),
	})
}

func findRoom(state State, roomID string) int {
	for i := range state.Rooms {
		if state.Rooms[i].ID == roomID {
			return i
		}
	}
	return -1
}

func findResident(state State, residentID string) int {
	for i := range state.Residents {
		if state.Residents[i].ID == residentID {
			return i
		}
	}
	return -1
}

func findResidentByStudent(state State, studentID string) int {
	for i := range state.Residents {
		if state.Residents[i].StudentID == studentID {
			return i
		}
	}
	return -1
}

func findPass(state State, passID string) int {
	for i := range state.Passes {
		if state.Passes[i].ID == passID {
			return i
		}
	}
	return -1
}

func publicPasses(passes []Pass) []Pass {
	out := make([]Pass, len(passes))
	for i, pass := range passes {
		out[i] = sanitizePass(pass)
	}
	return out
}

func activeInRoom(state State, roomID, excludeResidentID string) int {
	count := 0
	for _, resident := range state.Residents {
		if resident.RoomID != roomID || resident.Status == ResidentCheckedOut || resident.ID == excludeResidentID {
			continue
		}
		count++
	}
	return count
}

// Overview returns the branch hostel document with all lists non-nil.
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
	view := Overview{
		GeneratedAt: s.now().Format(time.RFC3339),
		Rooms:       state.Rooms,
		Residents:   state.Residents,
		RollCalls:   state.RollCalls,
		Alerts:      state.Alerts,
		Passes:      publicPasses(state.Passes),
		Movements:   state.Movements,
		AuditCount:  len(state.Audit),
	}
	view.Empty = len(state.Rooms) == 0 && len(state.Residents) == 0 &&
		len(state.RollCalls) == 0 && len(state.Passes) == 0
	return view, nil
}

// SaveRoom creates a room or updates its name, capacity, warden, wing and
// active flag. Capacity can never drop below the current occupancy.
func (s *Service) SaveRoom(ctx context.Context, tenantID, branchID, actorID string, in RoomInput) (Room, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Room{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Room{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Room{}, err
	}
	name, err := textOf(in.Name, 120, "name", true)
	if err != nil {
		return Room{}, err
	}
	warden, err := textOf(in.Warden, 120, "warden", true)
	if err != nil {
		return Room{}, err
	}
	wing, err := textOf(in.Wing, 60, "wing", false)
	if err != nil {
		return Room{}, err
	}
	if in.Capacity < 1 || in.Capacity > 200 {
		return Room{}, fmt.Errorf("%w: capacity must be between 1 and 200", ErrInvalid)
	}
	roomID := strings.TrimSpace(in.RoomID)
	if roomID != "" && !isUUID(roomID) {
		return Room{}, fmt.Errorf("%w: roomId must be a UUID", ErrInvalid)
	}
	hash := hashOf(in)
	var result Room
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "room_save", hash, actor); err != nil || ok {
			if ok {
				if index := findRoom(*state, rec.ResultID); index >= 0 {
					result = state.Rooms[index]
				}
			}
			return false, err
		}
		for _, existing := range state.Rooms {
			if existing.ID != roomID && strings.EqualFold(strings.TrimSpace(existing.Name), name) {
				return false, rule("duplicate_room", "Another hostel room already uses this name.")
			}
		}
		if roomID == "" {
			if in.Active != nil && !*in.Active {
				return false, fmt.Errorf("%w: a new room must be active", ErrInvalid)
			}
			room := Room{
				ID: newID(), Name: name, Capacity: in.Capacity, Warden: warden, Wing: wing,
				Active: true,
			}
			state.Rooms = append(state.Rooms, room)
			remember(state, op, "room_save", hash, actor, room.ID)
			addAudit(state, branch, actor, "room.created", room.ID, name, now)
			result = room
			return true, nil
		}
		index := findRoom(*state, roomID)
		if index < 0 {
			return false, rule("unknown_room", "The hostel room does not exist.")
		}
		if occupied := activeInRoom(*state, roomID, ""); in.Capacity < occupied {
			return false, rule("capacity_below_occupancy", "The room has more residents than that capacity.")
		}
		room := &state.Rooms[index]
		room.Name, room.Capacity, room.Warden, room.Wing = name, in.Capacity, warden, wing
		if in.Active != nil {
			room.Active = *in.Active
		}
		remember(state, op, "room_save", hash, actor, room.ID)
		addAudit(state, branch, actor, "room.updated", room.ID, name, now)
		result = *room
		return true, nil
	})
	return result, err
}

// AllocateResident assigns a student to a bed or transfers an existing
// resident. History appends and moves are logged; capacity and bed occupancy
// are enforced.
func (s *Service) AllocateResident(ctx context.Context, tenantID, branchID, actorID string, in ResidentInput) (Resident, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Resident{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Resident{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Resident{}, err
	}
	studentID, err := textOf(in.StudentID, 200, "studentId", true)
	if err != nil {
		return Resident{}, err
	}
	reference, err := textOf(in.StudentReference, 120, "studentReference", true)
	if err != nil {
		return Resident{}, err
	}
	roomID := strings.TrimSpace(in.RoomID)
	if !isUUID(roomID) {
		return Resident{}, fmt.Errorf("%w: roomId must be a UUID", ErrInvalid)
	}
	bedCode, err := textOf(in.BedCode, 40, "bedCode", true)
	if err != nil {
		return Resident{}, err
	}
	guardianRef, err := textOf(in.GuardianRef, 200, "guardianRef", true)
	if err != nil {
		return Resident{}, err
	}
	reason, err := textOf(in.Reason, 300, "reason", false)
	if err != nil {
		return Resident{}, err
	}
	hash := hashOf(in)
	var result Resident
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "resident_allocate", hash, actor); err != nil || ok {
			if ok {
				if index := findResident(*state, rec.ResultID); index >= 0 {
					result = state.Residents[index]
				}
			}
			return false, err
		}
		roomIndex := findRoom(*state, roomID)
		if roomIndex < 0 {
			return false, rule("unknown_room", "The hostel room does not exist.")
		}
		room := state.Rooms[roomIndex]
		if !room.Active {
			return false, rule("room_inactive", "The hostel room is inactive.")
		}
		existingIndex := findResidentByStudent(*state, studentID)
		existingID := ""
		if existingIndex >= 0 {
			existing := state.Residents[existingIndex]
			existingID = existing.ID
			if existing.Status == ResidentOnLeave {
				return false, rule("resident_on_leave", "This resident is on approved leave.")
			}
			if existing.Status != ResidentCheckedOut && existing.RoomID == roomID && existing.BedCode == bedCode {
				return false, rule("already_allocated", "This student already has that bed in this room.")
			}
		}
		if capacity := activeInRoom(*state, roomID, existingID); capacity >= room.Capacity {
			return false, rule("room_full", "The room has no free bed.")
		}
		for _, resident := range state.Residents {
			if resident.ID != existingID && resident.RoomID == roomID && resident.BedCode == bedCode && resident.Status != ResidentCheckedOut {
				return false, rule("bed_occupied", "Another resident already uses that bed.")
			}
		}
		stamp := now.UTC().Format(time.RFC3339)
		if existingIndex >= 0 {
			existing := &state.Residents[existingIndex]
			oldRoom, oldBed := existing.RoomID, existing.BedCode
			action := "transferred"
			if existing.Status == ResidentCheckedOut {
				action = "reallocated"
			}
			existing.StudentReference = reference
			existing.RoomID, existing.BedCode = roomID, bedCode
			existing.GuardianRef = guardianRef
			existing.Status = ResidentActive
			existing.History = append(existing.History, ResidentHistory{
				ID: newID(), Action: action, Actor: actor, RoomID: roomID, BedCode: bedCode, Detail: reason, At: stamp,
			})
			remember(state, op, "resident_allocate", hash, actor, existing.ID)
			addAudit(state, branch, actor, "resident."+action, existing.ID, fmt.Sprintf("%s bed %s -> %s bed %s", oldRoom, oldBed, roomID, bedCode), now)
			addMovement(state, branch, actor, MovementBedTransfer, existing.ID, reference, "", roomID, bedCode, reason, now)
			result = *existing
			return true, nil
		}
		resident := Resident{
			ID: newID(), StudentID: studentID, StudentReference: reference,
			RoomID: roomID, BedCode: bedCode, GuardianRef: guardianRef,
			Status: ResidentActive, AllocatedAt: stamp,
			History: []ResidentHistory{{
				ID: newID(), Action: "allocated", Actor: actor, RoomID: roomID, BedCode: bedCode, Detail: reason, At: stamp,
			}},
		}
		state.Residents = append(state.Residents, resident)
		remember(state, op, "resident_allocate", hash, actor, resident.ID)
		addAudit(state, branch, actor, "resident.allocated", resident.ID, roomID+" bed "+bedCode, now)
		addMovement(state, branch, actor, MovementBedAllocation, resident.ID, reference, "", roomID, bedCode, reason, now)
		result = resident
		return true, nil
	})
	return result, err
}

// RecordRollCall appends one resident's evening or night roll-call entry and
// creates a queued guardian alert for an absence.
func (s *Service) RecordRollCall(ctx context.Context, tenantID, branchID, actorID string, in RollCallInput) (RollCall, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return RollCall{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return RollCall{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return RollCall{}, err
	}
	rollDate := strings.TrimSpace(in.RollDate)
	if !validDate(rollDate) {
		return RollCall{}, fmt.Errorf("%w: rollDate must be YYYY-MM-DD", ErrInvalid)
	}
	session := strings.TrimSpace(in.Session)
	if session != SessionEvening && session != SessionNight {
		return RollCall{}, fmt.Errorf("%w: session must be evening or night", ErrInvalid)
	}
	status := strings.TrimSpace(in.Status)
	if status != RollPresent && status != RollAbsent && status != RollOnLeave {
		return RollCall{}, fmt.Errorf("%w: status must be present, absent or on_leave", ErrInvalid)
	}
	residentID := strings.TrimSpace(in.ResidentID)
	if !isUUID(residentID) {
		return RollCall{}, fmt.Errorf("%w: residentId must be a UUID", ErrInvalid)
	}
	note, err := textOf(in.Note, 200, "note", false)
	if err != nil {
		return RollCall{}, err
	}
	lightsOut := strings.TrimSpace(in.LightsOutAt)
	if lightsOut != "" && !validTime(lightsOut) {
		return RollCall{}, fmt.Errorf("%w: lightsOutAt must be HH:MM", ErrInvalid)
	}
	hash := hashOf(in)
	var result RollCall
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "roll_call_record", hash, actor); err != nil || ok {
			if ok {
				for _, call := range state.RollCalls {
					if call.ID == rec.ResultID {
						result = call
					}
				}
			}
			return false, err
		}
		index := findResident(*state, residentID)
		if index < 0 {
			return false, rule("unknown_resident", "The resident does not exist.")
		}
		resident := state.Residents[index]
		if resident.Status == ResidentCheckedOut {
			return false, rule("resident_checked_out", "The resident has checked out of the hostel.")
		}
		if resident.Status == ResidentOnLeave {
			if status != RollOnLeave {
				return false, rule("resident_on_leave", "This resident is on approved leave.")
			}
		} else if status == RollOnLeave {
			return false, rule("invalid_status", "Only a resident on approved leave can be marked on leave.")
		}
		for _, call := range state.RollCalls {
			if call.RollDate == rollDate && call.Session == session && call.ResidentID == residentID {
				return false, rule("duplicate_roll_call", "This resident already has a roll-call entry for that session.")
			}
		}
		stamp := now.UTC().Format(time.RFC3339)
		call := RollCall{
			ID: newID(), RollDate: rollDate, Session: session,
			ResidentID: resident.ID, StudentReference: resident.StudentReference,
			RoomID: resident.RoomID, BedCode: resident.BedCode,
			Status: status, Note: note, LightsOutAt: lightsOut,
			TakenBy: actor, TakenAt: stamp,
		}
		state.RollCalls = append(state.RollCalls, call)
		remember(state, op, "roll_call_record", hash, actor, call.ID)
		detail := session + " " + status
		if lightsOut != "" {
			detail += " lights-out " + lightsOut
		}
		addAudit(state, branch, actor, "roll_call.recorded", call.ID, detail, now)
		if status == RollAbsent {
			alert := GuardianAlert{
				ID: newID(), RollCallID: call.ID, ResidentID: resident.ID,
				StudentReference: resident.StudentReference, GuardianRef: resident.GuardianRef,
				Message: "Night roll call marked this resident absent. Contact the guardian.",
				Status:  AlertQueued, CreatedAt: stamp,
			}
			state.Alerts = append(state.Alerts, alert)
			addAudit(state, branch, actor, "guardian_alert.queued", alert.ID, resident.ID, now)
		}
		result = call
		return true, nil
	})
	return result, err
}

// RequestPass creates a leave-out pass waiting for guardian approval, or a
// visitor pass waiting for OTP check-in. The plaintext code is returned once.
func (s *Service) RequestPass(ctx context.Context, tenantID, branchID, actorID string, in PassInput) (Pass, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Pass{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Pass{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Pass{}, err
	}
	passType := strings.TrimSpace(in.Type)
	if passType != PassTypeLeave && passType != PassTypeVisitor {
		return Pass{}, fmt.Errorf("%w: type must be leave or visitor", ErrInvalid)
	}
	residentID := strings.TrimSpace(in.ResidentID)
	if !isUUID(residentID) {
		return Pass{}, fmt.Errorf("%w: residentId must be a UUID", ErrInvalid)
	}
	fromDate := strings.TrimSpace(in.FromDate)
	if !validDate(fromDate) {
		return Pass{}, fmt.Errorf("%w: fromDate must be YYYY-MM-DD", ErrInvalid)
	}
	toDate := strings.TrimSpace(in.ToDate)
	if toDate == "" && passType == PassTypeVisitor {
		toDate = fromDate
	}
	if !validDate(toDate) || toDate < fromDate {
		return Pass{}, fmt.Errorf("%w: toDate must be a valid date on or after fromDate", ErrInvalid)
	}
	reason, err := textOf(in.Reason, 300, "reason", passType == PassTypeLeave)
	if err != nil {
		return Pass{}, err
	}
	visitorName, err := textOf(in.VisitorName, 120, "visitorName", passType == PassTypeVisitor)
	if err != nil {
		return Pass{}, err
	}
	visitorContact, err := textOf(in.VisitorContact, 120, "visitorContact", false)
	if err != nil {
		return Pass{}, err
	}
	purpose, err := textOf(in.Purpose, 200, "purpose", passType == PassTypeVisitor)
	if err != nil {
		return Pass{}, err
	}
	reference, err := textOf(in.StudentReference, 120, "studentReference", false)
	if err != nil {
		return Pass{}, err
	}
	hash := hashOf(in)
	var result Pass
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "pass_request", hash, actor); err != nil || ok {
			if ok {
				if index := findPass(*state, rec.ResultID); index >= 0 {
					result = sanitizePass(state.Passes[index])
				}
			}
			return false, err
		}
		index := findResident(*state, residentID)
		if index < 0 {
			return false, rule("unknown_resident", "The resident does not exist.")
		}
		resident := state.Residents[index]
		if resident.Status == ResidentCheckedOut {
			return false, rule("resident_checked_out", "The resident has checked out of the hostel.")
		}
		if passType == PassTypeLeave && resident.Status == ResidentOnLeave {
			return false, rule("resident_on_leave", "This resident is on approved leave.")
		}
		if reference == "" {
			reference = resident.StudentReference
		}
		code := newCode()
		status := VisitorPending
		if passType == PassTypeLeave {
			status = LeavePendingGuardian
		}
		pass := Pass{
			ID: newID(), Type: passType, ResidentID: resident.ID,
			StudentReference: reference, FromDate: fromDate, ToDate: toDate,
			Reason: reason, VisitorName: visitorName, VisitorContact: visitorContact,
			Purpose: purpose, Status: status, RequestedBy: actor,
			RequestedAt: now.UTC().Format(time.RFC3339), CodeHash: codeHash(code),
		}
		state.Passes = append(state.Passes, pass)
		remember(state, op, "pass_request", hash, actor, pass.ID)
		addAudit(state, branch, actor, "pass.requested", pass.ID, passType+" "+fromDate+".."+toDate, now)
		result = sanitizePass(pass)
		result.Code = code
		return true, nil
	})
	return result, err
}

// ApprovePass records the guardian approval for a pending leave pass. The
// requester cannot approve their own request.
func (s *Service) ApprovePass(ctx context.Context, tenantID, branchID, actorID, passID string, in PassActionInput) (Pass, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Pass{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Pass{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Pass{}, err
	}
	id := strings.TrimSpace(passID)
	if !isUUID(id) {
		return Pass{}, fmt.Errorf("%w: passId must be a UUID", ErrInvalid)
	}
	hash := hashOf(struct{ ID string }{id})
	var result Pass
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "pass_approve", hash, actor); err != nil || ok {
			if ok {
				if index := findPass(*state, rec.ResultID); index >= 0 {
					result = sanitizePass(state.Passes[index])
				}
			}
			return false, err
		}
		index := findPass(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		pass := &state.Passes[index]
		if pass.Type != PassTypeLeave {
			return false, rule("invalid_pass_type", "Only a leave-out pass needs guardian approval.")
		}
		if pass.Status != LeavePendingGuardian {
			return false, rule("invalid_status", "Only a pending leave pass can be approved.")
		}
		if pass.RequestedBy == actor {
			return false, rule("self_approval", "A guardian other than the requester must approve the leave pass.")
		}
		stamp := now.UTC().Format(time.RFC3339)
		pass.Status = LeaveApproved
		pass.GuardianApproved = true
		pass.GuardianApprovedBy = actor
		pass.GuardianApprovedAt = stamp
		remember(state, op, "pass_approve", hash, actor, id)
		addAudit(state, branch, actor, "pass.guardian_approved", id, pass.StudentReference, now)
		result = sanitizePass(*pass)
		return true, nil
	})
	return result, err
}

// ExitPass records the leave checkout, marks the resident on leave and logs
// the movement.
func (s *Service) ExitPass(ctx context.Context, tenantID, branchID, actorID, passID string, in PassActionInput) (Pass, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Pass{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Pass{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Pass{}, err
	}
	id := strings.TrimSpace(passID)
	if !isUUID(id) {
		return Pass{}, fmt.Errorf("%w: passId must be a UUID", ErrInvalid)
	}
	hash := hashOf(struct{ ID string }{id})
	var result Pass
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "pass_exit", hash, actor); err != nil || ok {
			if ok {
				if index := findPass(*state, rec.ResultID); index >= 0 {
					result = sanitizePass(state.Passes[index])
				}
			}
			return false, err
		}
		index := findPass(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		pass := &state.Passes[index]
		if pass.Type != PassTypeLeave {
			return false, rule("invalid_pass_type", "This pass is not a leave-out pass.")
		}
		if pass.Status != LeaveApproved {
			return false, rule("invalid_status", "The leave pass needs guardian approval before checkout.")
		}
		stamp := now.UTC().Format(time.RFC3339)
		pass.Status = LeaveCheckedOut
		pass.CheckedOutAt = stamp
		residentIndex := findResident(*state, pass.ResidentID)
		resident := Resident{}
		if residentIndex >= 0 {
			state.Residents[residentIndex].Status = ResidentOnLeave
			resident = state.Residents[residentIndex]
		}
		remember(state, op, "pass_exit", hash, actor, id)
		addAudit(state, branch, actor, "pass.exited", id, pass.StudentReference, now)
		addMovement(state, branch, actor, MovementLeaveExit, pass.ResidentID, pass.StudentReference, id,
			resident.RoomID, resident.BedCode, pass.FromDate+".."+pass.ToDate+" "+pass.Reason, now)
		result = sanitizePass(*pass)
		return true, nil
	})
	return result, err
}

// ReturnPass closes a checked-out leave pass, restores the resident and flags
// a late return.
func (s *Service) ReturnPass(ctx context.Context, tenantID, branchID, actorID, passID string, in PassActionInput) (Pass, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Pass{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Pass{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Pass{}, err
	}
	id := strings.TrimSpace(passID)
	if !isUUID(id) {
		return Pass{}, fmt.Errorf("%w: passId must be a UUID", ErrInvalid)
	}
	hash := hashOf(struct{ ID string }{id})
	var result Pass
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "pass_return", hash, actor); err != nil || ok {
			if ok {
				if index := findPass(*state, rec.ResultID); index >= 0 {
					result = sanitizePass(state.Passes[index])
				}
			}
			return false, err
		}
		index := findPass(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		pass := &state.Passes[index]
		if pass.Type != PassTypeLeave {
			return false, rule("invalid_pass_type", "This pass is not a leave-out pass.")
		}
		if pass.Status != LeaveCheckedOut {
			return false, rule("invalid_status", "Only a checked-out leave pass can return.")
		}
		stamp := now.UTC().Format(time.RFC3339)
		late := false
		if limit, parseErr := time.Parse("2006-01-02", pass.ToDate); parseErr == nil {
			late = now.After(limit.Add(24 * time.Hour))
		}
		pass.Status = LeaveReturned
		pass.ReturnedAt = stamp
		pass.LateReturn = late
		residentIndex := findResident(*state, pass.ResidentID)
		resident := Resident{}
		if residentIndex >= 0 {
			if state.Residents[residentIndex].Status == ResidentOnLeave {
				state.Residents[residentIndex].Status = ResidentActive
			}
			resident = state.Residents[residentIndex]
		}
		remember(state, op, "pass_return", hash, actor, id)
		detail := pass.StudentReference
		if late {
			detail += " (late return)"
		}
		addAudit(state, branch, actor, "pass.returned", id, detail, now)
		addMovement(state, branch, actor, MovementLeaveReturn, pass.ResidentID, pass.StudentReference, id,
			resident.RoomID, resident.BedCode, pass.ToDate, now)
		result = sanitizePass(*pass)
		return true, nil
	})
	return result, err
}

// VisitorCheckIn verifies the visitor pass OTP, records the entry and logs the
// movement.
func (s *Service) VisitorCheckIn(ctx context.Context, tenantID, branchID, actorID, passID string, in PassActionInput) (Pass, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Pass{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Pass{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Pass{}, err
	}
	id := strings.TrimSpace(passID)
	if !isUUID(id) {
		return Pass{}, fmt.Errorf("%w: passId must be a UUID", ErrInvalid)
	}
	code := strings.TrimSpace(in.Code)
	if code == "" {
		return Pass{}, fmt.Errorf("%w: code is required", ErrInvalid)
	}
	hash := hashOf(struct{ ID, Code string }{id, code})
	var result Pass
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "visitor_checkin", hash, actor); err != nil || ok {
			if ok {
				if index := findPass(*state, rec.ResultID); index >= 0 {
					result = sanitizePass(state.Passes[index])
				}
			}
			return false, err
		}
		index := findPass(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		pass := &state.Passes[index]
		if pass.Type != PassTypeVisitor {
			return false, rule("invalid_pass_type", "This pass is not a visitor pass.")
		}
		if pass.Status != VisitorPending {
			return false, rule("invalid_status", "Only a pending visitor pass can check in.")
		}
		if subtle.ConstantTimeCompare([]byte(codeHash(code)), []byte(pass.CodeHash)) != 1 {
			return false, rule("invalid_code", "The visitor pass code does not match.")
		}
		stamp := now.UTC().Format(time.RFC3339)
		pass.Status = VisitorCheckedIn
		pass.CheckedInAt = stamp
		resident := Resident{}
		if residentIndex := findResident(*state, pass.ResidentID); residentIndex >= 0 {
			resident = state.Residents[residentIndex]
		}
		remember(state, op, "visitor_checkin", hash, actor, id)
		addAudit(state, branch, actor, "visitor.checked_in", id, pass.VisitorName, now)
		addMovement(state, branch, actor, MovementVisitorIn, pass.ResidentID, pass.StudentReference, id,
			resident.RoomID, resident.BedCode, pass.VisitorName+" "+pass.Purpose, now)
		result = sanitizePass(*pass)
		return true, nil
	})
	return result, err
}

// VisitorCheckOut closes a checked-in visitor pass and logs the movement.
func (s *Service) VisitorCheckOut(ctx context.Context, tenantID, branchID, actorID, passID string, in PassActionInput) (Pass, error) {
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Pass{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Pass{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Pass{}, err
	}
	id := strings.TrimSpace(passID)
	if !isUUID(id) {
		return Pass{}, fmt.Errorf("%w: passId must be a UUID", ErrInvalid)
	}
	hash := hashOf(struct{ ID string }{id})
	var result Pass
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if rec, ok, err := replay(state, op, "visitor_checkout", hash, actor); err != nil || ok {
			if ok {
				if index := findPass(*state, rec.ResultID); index >= 0 {
					result = sanitizePass(state.Passes[index])
				}
			}
			return false, err
		}
		index := findPass(*state, id)
		if index < 0 {
			return false, ErrNotFound
		}
		pass := &state.Passes[index]
		if pass.Type != PassTypeVisitor {
			return false, rule("invalid_pass_type", "This pass is not a visitor pass.")
		}
		if pass.Status != VisitorCheckedIn {
			return false, rule("invalid_status", "Only a checked-in visitor pass can check out.")
		}
		stamp := now.UTC().Format(time.RFC3339)
		pass.Status = VisitorCheckedOut
		pass.CheckedOutAt = stamp
		resident := Resident{}
		if residentIndex := findResident(*state, pass.ResidentID); residentIndex >= 0 {
			resident = state.Residents[residentIndex]
		}
		remember(state, op, "visitor_checkout", hash, actor, id)
		addAudit(state, branch, actor, "visitor.checked_out", id, pass.VisitorName, now)
		addMovement(state, branch, actor, MovementVisitorOut, pass.ResidentID, pass.StudentReference, id,
			resident.RoomID, resident.BedCode, pass.VisitorName, now)
		result = sanitizePass(*pass)
		return true, nil
	})
	return result, err
}
