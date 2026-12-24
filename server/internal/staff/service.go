package staff

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Store persists the branch staff document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies staff records and leave rules over a Store.
type Service struct {
	Store    Store
	Now      func() time.Time
	VaultKey []byte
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

func findProfile(state *State, staffID string) *Profile {
	for i := range state.Profiles {
		if state.Profiles[i].ID == staffID {
			return &state.Profiles[i]
		}
	}
	return nil
}

func entitlements() map[string]int {
	return map[string]int{LeaveCasual: 12, LeaveSick: 8, LeaveEarned: 15}
}

func leaveBalance(state *State, staffID string) []LeaveBalance {
	used := map[string]int{}
	for _, leave := range state.Leaves {
		if leave.StaffID == staffID && leave.Status == StatusApproved {
			used[leave.LeaveType] += leave.Days
		}
	}
	out := []LeaveBalance{}
	for _, kind := range []string{LeaveCasual, LeaveSick, LeaveEarned} {
		entitlement := entitlements()[kind]
		remaining := entitlement - used[kind]
		if remaining < 0 {
			remaining = 0
		}
		out = append(out, LeaveBalance{
			StaffID: staffID, LeaveType: kind, Entitlement: entitlement,
			Used: used[kind], Remaining: remaining,
		})
	}
	return out
}

// SaveProfile creates or updates a staff records profile.
func (s *Service) SaveProfile(ctx context.Context, tenantID, branchID, actorID string, in ProfileInput) (Profile, error) {
	if err := s.requireStore(); err != nil {
		return Profile{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Profile{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Profile{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Profile{}, err
	}
	in.StaffID = strings.TrimSpace(in.StaffID)
	in.EmployeeNumber = strings.TrimSpace(in.EmployeeNumber)
	in.LegalName = strings.TrimSpace(in.LegalName)
	in.Department = strings.TrimSpace(in.Department)
	in.Designation = strings.TrimSpace(in.Designation)
	in.EmploymentStatus = strings.ToLower(strings.TrimSpace(in.EmploymentStatus))
	in.ContractEndDate = strings.TrimSpace(in.ContractEndDate)
	in.Phone = strings.TrimSpace(in.Phone)
	if in.EmployeeNumber == "" || len(in.EmployeeNumber) > 50 {
		return Profile{}, fmt.Errorf("%w: employeeNumber is required", ErrInvalid)
	}
	if in.LegalName == "" || len(in.LegalName) > 200 {
		return Profile{}, fmt.Errorf("%w: legalName is required", ErrInvalid)
	}
	if len(in.Department) > 100 || len(in.Designation) > 100 || len(in.Phone) > 40 {
		return Profile{}, fmt.Errorf("%w: profile text is too long", ErrInvalid)
	}
	switch in.EmploymentStatus {
	case EmploymentActive, EmploymentLeave, EmploymentSuspended, EmploymentTerminated:
	default:
		return Profile{}, fmt.Errorf("%w: employmentStatus is invalid", ErrInvalid)
	}
	if in.ContractEndDate != "" && !validDate(in.ContractEndDate) {
		return Profile{}, fmt.Errorf("%w: contractEndDate must be YYYY-MM-DD", ErrInvalid)
	}
	hash := hashOf(in)
	var out Profile
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "profile_save", hash)
		if err != nil {
			return false, err
		}
		if ok {
			if found := findProfile(state, record.ResultID); found != nil {
				out = *found
				return false, nil
			}
			return false, ErrNotFound
		}
		for _, item := range state.Profiles {
			if item.ID != in.StaffID && strings.EqualFold(item.EmployeeNumber, in.EmployeeNumber) {
				refused = &RuleError{Code: "duplicate_employee", Message: "This employee number is already in use."}
				return false, nil
			}
		}
		if in.StaffID != "" {
			existing := findProfile(state, in.StaffID)
			if existing == nil {
				return false, ErrNotFound
			}
			existing.EmployeeNumber = in.EmployeeNumber
			existing.LegalName = in.LegalName
			existing.Department = in.Department
			existing.Designation = in.Designation
			existing.EmploymentStatus = in.EmploymentStatus
			existing.ContractEndDate = in.ContractEndDate
			existing.Phone = in.Phone
			existing.UpdatedAt = now
			out = *existing
		} else {
			out = Profile{
				ID: newID(), EmployeeNumber: in.EmployeeNumber, LegalName: in.LegalName,
				Department: in.Department, Designation: in.Designation, EmploymentStatus: in.EmploymentStatus,
				ContractEndDate: in.ContractEndDate, Phone: in.Phone, CreatedAt: now, UpdatedAt: now,
			}
			state.Profiles = append(state.Profiles, out)
		}
		remember(state, op, "profile_save", hash, out.ID)
		addAudit(state, actor, "staff.profile_saved", "", "staff="+out.ID, now)
		return true, nil
	})
	if err != nil {
		return Profile{}, err
	}
	if refused != nil {
		return Profile{}, refused
	}
	return out, nil
}

// UploadDocument encrypts and stores a staff document. Only metadata is ever
// returned; the plaintext is never logged or sent back.
func (s *Service) UploadDocument(ctx context.Context, tenantID, branchID, actorID, staffID string, in DocumentInput) (Document, error) {
	if err := s.requireStore(); err != nil {
		return Document{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Document{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Document{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Document{}, err
	}
	staffID = strings.TrimSpace(staffID)
	in.Kind = strings.ToLower(strings.TrimSpace(in.Kind))
	in.Label = strings.TrimSpace(in.Label)
	if len(in.Plaintext) == 0 || len(in.Plaintext) > 4000 {
		return Document{}, fmt.Errorf("%w: document content is required and must be at most 4000 bytes", ErrInvalid)
	}
	switch in.Kind {
	case DocCNIC, DocBank, DocQualification, DocContract:
	default:
		return Document{}, fmt.Errorf("%w: document kind is invalid", ErrInvalid)
	}
	if in.Label == "" || len(in.Label) > 120 {
		return Document{}, fmt.Errorf("%w: document label is required", ErrInvalid)
	}
	hash := hashOf(struct {
		StaffID, Kind, Label, PlaintextHash string
	}{staffID, in.Kind, in.Label, hashOf(in.Plaintext)})
	ciphertext, nonce, err := encryptContent(s.VaultKey, in.Plaintext)
	if err != nil {
		return Document{}, err
	}
	var out Document
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "document_add", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Documents {
				if item.ID == record.ResultID {
					out = documentView(item)
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		if findProfile(state, staffID) == nil {
			return false, ErrNotFound
		}
		stored := StoredDocument{
			ID: newID(), StaffID: staffID, Kind: in.Kind, Label: in.Label,
			Ciphertext: ciphertext, Nonce: nonce, UploadedBy: actor, UploadedAt: now,
		}
		state.Documents = append(state.Documents, stored)
		remember(state, op, "document_add", hash, stored.ID)
		addAudit(state, actor, "staff.document_added", "", "staff="+staffID+" kind="+in.Kind, now)
		out = documentView(stored)
		return true, nil
	})
	if err != nil {
		return Document{}, err
	}
	return out, nil
}

func documentView(stored StoredDocument) Document {
	return Document{
		ID: stored.ID, StaffID: stored.StaffID, Kind: stored.Kind, Label: stored.Label,
		UploadedBy: stored.UploadedBy, UploadedAt: stored.UploadedAt,
	}
}

// RecordAttendance stores one check-in per staff member per day.
func (s *Service) RecordAttendance(ctx context.Context, tenantID, branchID, actorID string, in AttendanceInput) (AttendanceRecord, error) {
	if err := s.requireStore(); err != nil {
		return AttendanceRecord{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return AttendanceRecord{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return AttendanceRecord{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return AttendanceRecord{}, err
	}
	in.StaffID = strings.TrimSpace(in.StaffID)
	in.Date = strings.TrimSpace(in.Date)
	in.Method = strings.ToLower(strings.TrimSpace(in.Method))
	in.Status = strings.ToLower(strings.TrimSpace(in.Status))
	if in.Date != "" && !validDate(in.Date) {
		return AttendanceRecord{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	switch in.Method {
	case MethodQR, MethodGeofence, MethodManual:
	default:
		return AttendanceRecord{}, fmt.Errorf("%w: method must be qr, geofence or manual", ErrInvalid)
	}
	if in.Method == MethodGeofence && (in.Latitude == 0 || in.Longitude == 0) {
		return AttendanceRecord{}, fmt.Errorf("%w: latitude and longitude are required for geofence check-in", ErrInvalid)
	}
	switch in.Status {
	case AttendancePresent, AttendanceAbsent, AttendanceLate:
	default:
		return AttendanceRecord{}, fmt.Errorf("%w: status is invalid", ErrInvalid)
	}
	hash := hashOf(in)
	var out AttendanceRecord
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "attendance_record", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Attendance {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		if findProfile(state, in.StaffID) == nil {
			return false, ErrNotFound
		}
		date := in.Date
		if date == "" {
			date = dateOf(now)
		}
		for _, item := range state.Attendance {
			if item.StaffID == in.StaffID && item.Date == date {
				refused = &RuleError{Code: "duplicate_attendance", Message: "This staff member already has attendance for that day."}
				return false, nil
			}
		}
		out = AttendanceRecord{
			ID: newID(), StaffID: in.StaffID, Date: date, Method: in.Method, Status: in.Status,
			Latitude: in.Latitude, Longitude: in.Longitude, RecordedBy: actor, RecordedAt: now,
		}
		state.Attendance = append(state.Attendance, out)
		remember(state, op, "attendance_record", hash, out.ID)
		addAudit(state, actor, "staff.attendance_recorded", "", "staff="+in.StaffID+" status="+in.Status, now)
		return true, nil
	})
	if err != nil {
		return AttendanceRecord{}, err
	}
	if refused != nil {
		return AttendanceRecord{}, refused
	}
	return out, nil
}

// CreateLeave opens a leave request with its computed days.
func (s *Service) CreateLeave(ctx context.Context, tenantID, branchID, actorID string, in LeaveInput) (LeaveRequest, error) {
	if err := s.requireStore(); err != nil {
		return LeaveRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return LeaveRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return LeaveRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return LeaveRequest{}, err
	}
	in.StaffID = strings.TrimSpace(in.StaffID)
	in.LeaveType = strings.ToLower(strings.TrimSpace(in.LeaveType))
	in.FromDate = strings.TrimSpace(in.FromDate)
	in.ToDate = strings.TrimSpace(in.ToDate)
	in.Reason = strings.TrimSpace(in.Reason)
	switch in.LeaveType {
	case LeaveCasual, LeaveSick, LeaveEarned, LeaveUnpaid:
	default:
		return LeaveRequest{}, fmt.Errorf("%w: leaveType is invalid", ErrInvalid)
	}
	if !validDate(in.FromDate) || !validDate(in.ToDate) {
		return LeaveRequest{}, fmt.Errorf("%w: fromDate and toDate must be YYYY-MM-DD", ErrInvalid)
	}
	days := daysInclusive(in.FromDate, in.ToDate)
	if days < 1 {
		return LeaveRequest{}, fmt.Errorf("%w: toDate must not be before fromDate", ErrInvalid)
	}
	if len(in.Reason) > 500 {
		return LeaveRequest{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(in)
	var out LeaveRequest
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "leave_create", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Leaves {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		if findProfile(state, in.StaffID) == nil {
			return false, ErrNotFound
		}
		for _, item := range state.Leaves {
			if item.StaffID != in.StaffID || item.Status == StatusRejected {
				continue
			}
			if in.FromDate <= item.ToDate && item.FromDate <= in.ToDate {
				refused = &RuleError{Code: "leave_overlap", Message: "Another leave request already covers these dates."}
				return false, nil
			}
		}
		out = LeaveRequest{
			ID: newID(), StaffID: in.StaffID, LeaveType: in.LeaveType, FromDate: in.FromDate,
			ToDate: in.ToDate, Days: days, Reason: in.Reason, Status: StatusPending,
			CreatedBy: actor, CreatedAt: now,
		}
		state.Leaves = append(state.Leaves, out)
		remember(state, op, "leave_create", hash, out.ID)
		addAudit(state, actor, "staff.leave_requested", in.Reason, "staff="+in.StaffID+" days="+fmt.Sprint(days), now)
		return true, nil
	})
	if err != nil {
		return LeaveRequest{}, err
	}
	if refused != nil {
		return LeaveRequest{}, refused
	}
	return out, nil
}

// DecideLeave approves or rejects a leave request. Approval checks the leave
// balance and adds one substitution queue entry for every affected day.
func (s *Service) DecideLeave(ctx context.Context, tenantID, branchID, actorID, leaveID string, in DecisionInput) (LeaveRequest, error) {
	if err := s.requireStore(); err != nil {
		return LeaveRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return LeaveRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return LeaveRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return LeaveRequest{}, err
	}
	in.Decision = strings.ToLower(strings.TrimSpace(in.Decision))
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Decision != "approve" && in.Decision != "reject" {
		return LeaveRequest{}, fmt.Errorf("%w: decision must be approve or reject", ErrInvalid)
	}
	if len(in.Reason) > 500 {
		return LeaveRequest{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	leaveID = strings.TrimSpace(leaveID)
	hash := hashOf(struct{ LeaveID, Decision, Reason string }{leaveID, in.Decision, in.Reason})
	var out LeaveRequest
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "leave_decide", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Leaves {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var target *LeaveRequest
		for i := range state.Leaves {
			if state.Leaves[i].ID == leaveID {
				target = &state.Leaves[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if target.Status != StatusPending {
			refused = &RuleError{Code: "leave_decided", Message: "This leave request is already decided."}
			return false, nil
		}
		if in.Decision == "approve" {
			if entitlement, ok := entitlements()[target.LeaveType]; ok {
				used := 0
				for _, balance := range leaveBalance(state, target.StaffID) {
					if balance.LeaveType == target.LeaveType {
						used = balance.Used
						break
					}
				}
				if used+target.Days > entitlement {
					refused = &RuleError{Code: "leave_balance", Message: "The staff member does not have enough leave balance."}
					return false, nil
				}
			}
		}
		decidedAt := now
		target.Status = StatusApproved
		if in.Decision == "reject" {
			target.Status = StatusRejected
		}
		target.DecidedBy = actor
		target.DecidedReason = in.Reason
		target.DecidedAt = &decidedAt
		if target.Status == StatusApproved {
			for _, day := range datesBetween(target.FromDate, target.ToDate) {
				state.Substitutions = append(state.Substitutions, Substitution{
					ID: newID(), StaffID: target.StaffID, Date: day, LeaveID: target.ID,
					Note: "Cover needed for approved leave", CreatedAt: now,
				})
			}
		}
		remember(state, op, "leave_decide", hash, target.ID)
		addAudit(state, actor, "staff.leave_"+target.Status, in.Reason, "leave="+target.ID, now)
		out = *target
		return true, nil
	})
	if err != nil {
		return LeaveRequest{}, err
	}
	if refused != nil {
		return LeaveRequest{}, refused
	}
	return out, nil
}

// CreateRequest opens a staff self-service request (letter or certificate).
func (s *Service) CreateRequest(ctx context.Context, tenantID, branchID, actorID string, in SelfServiceInput) (SelfServiceRequest, error) {
	if err := s.requireStore(); err != nil {
		return SelfServiceRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return SelfServiceRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return SelfServiceRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return SelfServiceRequest{}, err
	}
	in.StaffID = strings.TrimSpace(in.StaffID)
	in.Kind = strings.ToLower(strings.TrimSpace(in.Kind))
	in.Note = strings.TrimSpace(in.Note)
	switch in.Kind {
	case RequestLeaveLetter, RequestExperience, RequestSalary:
	default:
		return SelfServiceRequest{}, fmt.Errorf("%w: kind must be leave_letter, experience or salary", ErrInvalid)
	}
	if len(in.Note) > 500 {
		return SelfServiceRequest{}, fmt.Errorf("%w: note is too long", ErrInvalid)
	}
	hash := hashOf(in)
	var out SelfServiceRequest
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "request_create", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Requests {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		if findProfile(state, in.StaffID) == nil {
			return false, ErrNotFound
		}
		out = SelfServiceRequest{
			ID: newID(), StaffID: in.StaffID, Kind: in.Kind, Note: in.Note,
			Status: StatusPending, CreatedBy: actor, CreatedAt: now,
		}
		state.Requests = append(state.Requests, out)
		remember(state, op, "request_create", hash, out.ID)
		addAudit(state, actor, "staff.request_created", "", "request="+out.ID+" kind="+in.Kind, now)
		return true, nil
	})
	if err != nil {
		return SelfServiceRequest{}, err
	}
	return out, nil
}

// DecideRequest approves or rejects a self-service request and builds the
// letter template on approval.
func (s *Service) DecideRequest(ctx context.Context, tenantID, branchID, actorID, requestID string, in DecisionInput) (SelfServiceRequest, error) {
	if err := s.requireStore(); err != nil {
		return SelfServiceRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return SelfServiceRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return SelfServiceRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return SelfServiceRequest{}, err
	}
	in.Decision = strings.ToLower(strings.TrimSpace(in.Decision))
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Decision != "approve" && in.Decision != "reject" {
		return SelfServiceRequest{}, fmt.Errorf("%w: decision must be approve or reject", ErrInvalid)
	}
	if len(in.Reason) > 500 {
		return SelfServiceRequest{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	requestID = strings.TrimSpace(requestID)
	hash := hashOf(struct{ RequestID, Decision, Reason string }{requestID, in.Decision, in.Reason})
	var out SelfServiceRequest
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "request_decide", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Requests {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var target *SelfServiceRequest
		for i := range state.Requests {
			if state.Requests[i].ID == requestID {
				target = &state.Requests[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if target.Status != StatusPending {
			refused = &RuleError{Code: "request_decided", Message: "This request is already decided."}
			return false, nil
		}
		decidedAt := now
		target.Status = StatusApproved
		if in.Decision == "reject" {
			target.Status = StatusRejected
		}
		target.DecidedBy = actor
		target.DecidedReason = in.Reason
		target.DecidedAt = &decidedAt
		if target.Status == StatusApproved {
			name := target.StaffID
			if profile := findProfile(state, target.StaffID); profile != nil {
				name = profile.LegalName
			}
			target.Template = "Staff " + target.Kind + " for " + name + ": " + target.Note
		}
		remember(state, op, "request_decide", hash, target.ID)
		addAudit(state, actor, "staff.request_"+target.Status, in.Reason, "request="+target.ID, now)
		out = *target
		return true, nil
	})
	if err != nil {
		return SelfServiceRequest{}, err
	}
	if refused != nil {
		return SelfServiceRequest{}, refused
	}
	return out, nil
}

// RunContractAlerts creates one alert per contract that ends within 30 days.
// Running the job again does not repeat an alert or an audit event. Replaying
// the same operationId returns the alerts still due and creates nothing new.
func (s *Service) RunContractAlerts(ctx context.Context, tenantID, branchID, actorID string, in AlertRunInput) ([]ContractAlert, error) {
	if err := s.requireStore(); err != nil {
		return nil, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return nil, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return nil, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return nil, err
	}
	in.AsOfDate = strings.TrimSpace(in.AsOfDate)
	if in.AsOfDate != "" && !validDate(in.AsOfDate) {
		return nil, fmt.Errorf("%w: asOfDate must be YYYY-MM-DD", ErrInvalid)
	}
	hash := hashOf(in)
	alerts := []ContractAlert{}
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		_, replayed, err := replay(state, op, "alert_run", hash)
		if err != nil {
			return false, err
		}
		asOf := in.AsOfDate
		if asOf == "" {
			asOf = dateOf(now)
		}
		until := addDays(asOf, 30)
		if replayed {
			for _, alert := range state.ContractAlerts {
				if alert.ContractEndDate >= asOf && alert.ContractEndDate <= until {
					alerts = append(alerts, alert)
				}
			}
			return false, nil
		}
		for _, profile := range state.Profiles {
			if profile.ContractEndDate == "" || profile.ContractEndDate < asOf || profile.ContractEndDate > until {
				continue
			}
			exists := false
			for _, alert := range state.ContractAlerts {
				if alert.StaffID == profile.ID && alert.ContractEndDate == profile.ContractEndDate {
					exists = true
					alerts = append(alerts, alert)
					break
				}
			}
			if exists {
				continue
			}
			alert := ContractAlert{
				StaffID: profile.ID, EmployeeNumber: profile.EmployeeNumber, LegalName: profile.LegalName,
				ContractEndDate: profile.ContractEndDate, DaysLeft: daysInclusive(asOf, profile.ContractEndDate) - 1,
				AlertedAt: now,
			}
			state.ContractAlerts = append(state.ContractAlerts, alert)
			alerts = append(alerts, alert)
			addAudit(state, actor, "staff.contract_expiry_alerted", "", "staff="+profile.ID+" ends="+profile.ContractEndDate, now)
		}
		remember(state, op, "alert_run", hash, "alerts")
		return true, nil
	})
	if err != nil {
		return nil, err
	}
	return alerts, nil
}

// Overview returns the branch staff view. Document metadata is included only
// when includeDocuments is true, which callers set only for staff.write holders.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string, includeDocuments bool) (Overview, error) {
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
	overview := Overview{
		Profiles:       append([]Profile{}, state.Profiles...),
		Balances:       []LeaveBalance{},
		Attendance:     append([]AttendanceRecord{}, state.Attendance...),
		Leaves:         append([]LeaveRequest{}, state.Leaves...),
		Requests:       append([]SelfServiceRequest{}, state.Requests...),
		Substitutions:  append([]Substitution{}, state.Substitutions...),
		ContractAlerts: append([]ContractAlert{}, state.ContractAlerts...),
		AuditCount:     len(state.Audit),
	}
	for _, profile := range state.Profiles {
		overview.Balances = append(overview.Balances, leaveBalance(&state, profile.ID)...)
	}
	if includeDocuments {
		for _, stored := range state.Documents {
			overview.Documents = append(overview.Documents, documentView(stored))
		}
	}
	return overview, nil
}
