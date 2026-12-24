package safety

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Store persists the branch safety document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies incident, protection, counselling and health room rules over a Store.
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
	if !isUUID(tenant) || !isUUID(branch) {
		return "", "", fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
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

func findIncident(state State, id string) (int, bool) {
	for i := range state.Incidents {
		if state.Incidents[i].ID == id {
			return i, true
		}
	}
	return -1, false
}

func findCase(state State, id string) (int, bool) {
	for i := range state.ProtectionCases {
		if state.ProtectionCases[i].ID == id {
			return i, true
		}
	}
	return -1, false
}

func addIncident(state *State, actor string, in IncidentInput, now time.Time) Incident {
	incident := Incident{
		ID: newID(), Kind: strings.TrimSpace(in.Kind), Severity: strings.TrimSpace(in.Severity),
		Title: strings.TrimSpace(in.Title), Description: strings.TrimSpace(in.Description),
		StudentID: strings.TrimSpace(in.StudentID), Location: strings.TrimSpace(in.Location),
		Status: IncidentStatusOpen, FollowUpDueAt: strings.TrimSpace(in.FollowUpDueAt),
		FollowUps: []IncidentFollowUp{}, CreatedBy: actor, CreatedAt: now.Format(time.RFC3339),
	}
	state.Incidents = append(state.Incidents, incident)
	return incident
}

// RecordIncident adds an injury, discipline or other incident. Records are append-only.
func (s *Service) RecordIncident(ctx context.Context, tenantID, branchID, actorID string, in IncidentInput) (Incident, error) {
	if err := s.requireStore(); err != nil {
		return Incident{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Incident{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Incident{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Incident{}, err
	}
	title, err := requireText(in.Title, 200, "title")
	if err != nil {
		return Incident{}, err
	}
	description, err := requireText(in.Description, 2000, "description")
	if err != nil {
		return Incident{}, err
	}
	if !validIncidentKind(strings.TrimSpace(in.Kind)) {
		return Incident{}, fmt.Errorf("%w: kind must be injury, discipline or other", ErrInvalid)
	}
	if !validSeverity(strings.TrimSpace(in.Severity)) {
		return Incident{}, fmt.Errorf("%w: severity must be low, medium or high", ErrInvalid)
	}
	in.Title, in.Description = title, description
	hash := hashOf(in)
	var result Incident
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "incident_add", hash); err != nil {
			return false, err
		} else if ok {
			if idx, found := findIncident(*state, record.ResultID); found {
				result = state.Incidents[idx]
			}
			return false, nil
		}
		result = addIncident(state, actor, in, now)
		addAudit(state, actor, "incident.created", "incident "+result.ID+" created", now)
		remember(state, op, "incident_add", hash, result.ID)
		return true, nil
	})
	if err != nil {
		return Incident{}, err
	}
	return result, nil
}

// AddIncidentFollowUp appends a follow-up note and optional minimal parent notice.
func (s *Service) AddIncidentFollowUp(ctx context.Context, tenantID, branchID, actorID, incidentID string, in FollowUpInput) (Incident, error) {
	if err := s.requireStore(); err != nil {
		return Incident{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Incident{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Incident{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Incident{}, err
	}
	note, err := requireText(in.Note, 2000, "note")
	if err != nil {
		return Incident{}, err
	}
	status := strings.TrimSpace(in.Status)
	if status == "" {
		status = IncidentStatusFollowUp
	}
	if !validIncidentStatus(status) {
		return Incident{}, fmt.Errorf("%w: status must be open, follow_up or closed", ErrInvalid)
	}
	in.Note = note
	hash := hashOf(in)
	var result Incident
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		idx, found := findIncident(*state, strings.TrimSpace(incidentID))
		if !found {
			return false, ErrNotFound
		}
		if _, ok, err := replay(state, op, "incident_followup", hash); err != nil {
			return false, err
		} else if ok {
			result = state.Incidents[idx]
			return false, nil
		}
		followUp := IncidentFollowUp{ID: newID(), Note: note, Status: status, ParentNotice: in.ParentNotice, At: now.Format(time.RFC3339), By: actor}
		if in.ParentNotice {
			followUp.Message = "An incident record needs your attention. Please contact the school office."
			state.Incidents[idx].ParentNotified = true
		}
		state.Incidents[idx].FollowUps = append(state.Incidents[idx].FollowUps, followUp)
		state.Incidents[idx].Status = status
		addAudit(state, actor, "incident.followup", "follow-up added to incident "+state.Incidents[idx].ID, now)
		remember(state, op, "incident_followup", hash, state.Incidents[idx].ID)
		result = state.Incidents[idx]
		return true, nil
	})
	if err != nil {
		return Incident{}, err
	}
	return result, nil
}

// OpenProtectionCase opens a restricted child-protection case with a named safeguarding lead.
func (s *Service) OpenProtectionCase(ctx context.Context, tenantID, branchID, actorID string, in ProtectionInput) (ProtectionCase, error) {
	if err := s.requireStore(); err != nil {
		return ProtectionCase{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ProtectionCase{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ProtectionCase{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ProtectionCase{}, err
	}
	studentID, err := requireText(in.StudentID, 120, "studentId")
	if err != nil {
		return ProtectionCase{}, err
	}
	concern, err := requireText(in.Concern, 2000, "concern")
	if err != nil {
		return ProtectionCase{}, err
	}
	lead, err := requireText(in.SafeguardingLead, 120, "safeguardingLead")
	if err != nil {
		return ProtectionCase{}, err
	}
	if !validSeverity(strings.TrimSpace(in.Severity)) {
		return ProtectionCase{}, fmt.Errorf("%w: severity must be low, medium or high", ErrInvalid)
	}
	in.StudentID, in.Concern, in.SafeguardingLead = studentID, concern, lead
	hash := hashOf(in)
	var result ProtectionCase
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "protection_case", hash); err != nil {
			return false, err
		} else if ok {
			if idx, found := findCase(*state, record.ResultID); found {
				result = state.ProtectionCases[idx]
			}
			return false, nil
		}
		pc := ProtectionCase{
			ID: newID(), StudentID: studentID, Concern: concern, Severity: strings.TrimSpace(in.Severity),
			SafeguardingLead: lead, Status: CaseStatusOpen, Steps: []ProtectionStep{}, Evidence: []EvidenceEntry{},
			CreatedBy: actor, CreatedAt: now.Format(time.RFC3339),
		}
		state.ProtectionCases = append(state.ProtectionCases, pc)
		addAudit(state, actor, "protection.case_opened", "protection case "+pc.ID+" opened", now)
		remember(state, op, "protection_case", hash, pc.ID)
		result = pc
		return true, nil
	})
	if err != nil {
		return ProtectionCase{}, err
	}
	return result, nil
}

// AddProtectionStep appends a reporting, contact, evidence or close step. A case
// cannot close before a mandatory report step exists.
func (s *Service) AddProtectionStep(ctx context.Context, tenantID, branchID, actorID, caseID string, in ProtectionStepInput) (ProtectionCase, error) {
	if err := s.requireStore(); err != nil {
		return ProtectionCase{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ProtectionCase{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ProtectionCase{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ProtectionCase{}, err
	}
	kind := strings.TrimSpace(in.Kind)
	if kind != "report" && kind != "contact" && kind != "close" && kind != "evidence" {
		return ProtectionCase{}, fmt.Errorf("%w: kind must be report, contact, evidence or close", ErrInvalid)
	}
	if kind == "evidence" {
		if _, err := requireText(in.Title, 200, "title"); err != nil {
			return ProtectionCase{}, err
		}
	} else {
		if _, err := requireText(in.Note, 2000, "note"); err != nil {
			return ProtectionCase{}, err
		}
	}
	hash := hashOf(in)
	var result ProtectionCase
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		idx, found := findCase(*state, strings.TrimSpace(caseID))
		if !found {
			return false, ErrNotFound
		}
		if _, ok, err := replay(state, op, "protection_step", hash); err != nil {
			return false, err
		} else if ok {
			result = state.ProtectionCases[idx]
			return false, nil
		}
		pc := &state.ProtectionCases[idx]
		if kind == "close" {
			reported := false
			for _, step := range pc.Steps {
				if step.Kind == "report" {
					reported = true
					break
				}
			}
			if !reported {
				return false, rule("mandatory_report_required", "Record the mandatory report step before closing this case.")
			}
			pc.Status = CaseStatusClosed
		} else if kind == "report" && pc.Status != CaseStatusClosed {
			pc.Status = CaseStatusReported
		}
		if kind == "evidence" {
			pc.Evidence = append(pc.Evidence, EvidenceEntry{
				ID: newID(), CaseID: pc.ID, Title: strings.TrimSpace(in.Title), Note: strings.TrimSpace(in.Note),
				AddedBy: actor, AddedAt: now.Format(time.RFC3339),
			})
		} else {
			pc.Steps = append(pc.Steps, ProtectionStep{
				ID: newID(), Kind: kind, Note: strings.TrimSpace(in.Note), At: now.Format(time.RFC3339), By: actor,
			})
		}
		addAudit(state, actor, "protection.step", kind+" step added to protection case "+pc.ID, now)
		remember(state, op, "protection_step", hash, pc.ID)
		result = *pc
		return true, nil
	})
	if err != nil {
		return ProtectionCase{}, err
	}
	return result, nil
}

// RecordCounsellingSession appends a confidential counselling session note.
func (s *Service) RecordCounsellingSession(ctx context.Context, tenantID, branchID, actorID string, in CounsellingInput) (CounsellingSession, error) {
	if err := s.requireStore(); err != nil {
		return CounsellingSession{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return CounsellingSession{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return CounsellingSession{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return CounsellingSession{}, err
	}
	studentID, err := requireText(in.StudentID, 120, "studentId")
	if err != nil {
		return CounsellingSession{}, err
	}
	sessionAt, err := requireText(in.SessionAt, 40, "sessionAt")
	if err != nil {
		return CounsellingSession{}, err
	}
	notes, err := requireText(in.Notes, 4000, "notes")
	if err != nil {
		return CounsellingSession{}, err
	}
	if !validRisk(strings.TrimSpace(in.RiskLevel)) {
		return CounsellingSession{}, fmt.Errorf("%w: riskLevel must be low, medium or high", ErrInvalid)
	}
	in.StudentID, in.SessionAt, in.Notes = studentID, sessionAt, notes
	hash := hashOf(in)
	var result CounsellingSession
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "counselling_session", hash); err != nil {
			return false, err
		} else if ok {
			for _, session := range state.Counselling {
				if session.ID == record.ResultID {
					result = session
					break
				}
			}
			return false, nil
		}
		session := CounsellingSession{
			ID: newID(), StudentID: studentID, SessionAt: sessionAt, Notes: notes,
			RiskLevel: strings.TrimSpace(in.RiskLevel), Referral: strings.TrimSpace(in.Referral),
			Counsellor: actor, CreatedAt: now.Format(time.RFC3339),
		}
		state.Counselling = append(state.Counselling, session)
		addAudit(state, actor, "counselling.session_added", "counselling session "+session.ID+" recorded", now)
		remember(state, op, "counselling_session", hash, session.ID)
		result = session
		return true, nil
	})
	if err != nil {
		return CounsellingSession{}, err
	}
	return result, nil
}

// RecordHealthConsent appends a guardian consent decision. The latest event decides.
func (s *Service) RecordHealthConsent(ctx context.Context, tenantID, branchID, actorID string, in ConsentInput) (ConsentEvent, error) {
	if err := s.requireStore(); err != nil {
		return ConsentEvent{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ConsentEvent{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ConsentEvent{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ConsentEvent{}, err
	}
	studentID, err := requireText(in.StudentID, 120, "studentId")
	if err != nil {
		return ConsentEvent{}, err
	}
	guardianID, err := requireText(in.GuardianID, 120, "guardianId")
	if err != nil {
		return ConsentEvent{}, err
	}
	in.StudentID, in.GuardianID = studentID, guardianID
	hash := hashOf(in)
	var result ConsentEvent
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "health_consent", hash); err != nil {
			return false, err
		} else if ok {
			for _, event := range state.HealthConsents {
				if event.ID == record.ResultID {
					result = event
					break
				}
			}
			return false, nil
		}
		event := ConsentEvent{
			ID: newID(), StudentID: studentID, GuardianID: guardianID, Granted: in.Granted,
			Note: strings.TrimSpace(in.Note), RecordedBy: actor, At: now.Format(time.RFC3339),
		}
		state.HealthConsents = append(state.HealthConsents, event)
		addAudit(state, actor, "health.consent_recorded", "health consent event "+event.ID+" recorded", now)
		remember(state, op, "health_consent", hash, event.ID)
		result = event
		return true, nil
	})
	if err != nil {
		return ConsentEvent{}, err
	}
	return result, nil
}

func requireConsent(state State, studentID string) error {
	if !consentGiven(state, studentID) {
		return rule("consent_required", "Guardian consent is required for health room records.")
	}
	return nil
}

// RecordHealthVisit appends a minimal health-room visit log entry.
func (s *Service) RecordHealthVisit(ctx context.Context, tenantID, branchID, actorID string, in HealthVisitInput) (HealthVisit, error) {
	if err := s.requireStore(); err != nil {
		return HealthVisit{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return HealthVisit{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return HealthVisit{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return HealthVisit{}, err
	}
	studentID, err := requireText(in.StudentID, 120, "studentId")
	if err != nil {
		return HealthVisit{}, err
	}
	complaint, err := requireText(in.Complaint, 200, "complaint")
	if err != nil {
		return HealthVisit{}, err
	}
	care, err := requireText(in.Care, 500, "care")
	if err != nil {
		return HealthVisit{}, err
	}
	in.StudentID, in.Complaint, in.Care = studentID, complaint, care
	hash := hashOf(in)
	var result HealthVisit
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "health_visit", hash); err != nil {
			return false, err
		} else if ok {
			for _, visit := range state.HealthVisits {
				if visit.ID == record.ResultID {
					result = visit
					break
				}
			}
			return false, nil
		}
		if err := requireConsent(*state, studentID); err != nil {
			return false, err
		}
		visit := HealthVisit{
			ID: newID(), StudentID: studentID, Complaint: complaint, Care: care,
			GuardianNotified: in.GuardianNotified, RecordedBy: actor, At: now.Format(time.RFC3339),
		}
		state.HealthVisits = append(state.HealthVisits, visit)
		addAudit(state, actor, "health.visit_logged", "health visit "+visit.ID+" logged", now)
		remember(state, op, "health_visit", hash, visit.ID)
		result = visit
		return true, nil
	})
	if err != nil {
		return HealthVisit{}, err
	}
	return result, nil
}

// RecordMedication appends a medication-at-school log entry.
func (s *Service) RecordMedication(ctx context.Context, tenantID, branchID, actorID string, in MedicationInput) (MedicationLog, error) {
	if err := s.requireStore(); err != nil {
		return MedicationLog{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return MedicationLog{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return MedicationLog{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return MedicationLog{}, err
	}
	studentID, err := requireText(in.StudentID, 120, "studentId")
	if err != nil {
		return MedicationLog{}, err
	}
	medicine, err := requireText(in.Medicine, 160, "medicine")
	if err != nil {
		return MedicationLog{}, err
	}
	dose, err := requireText(in.Dose, 80, "dose")
	if err != nil {
		return MedicationLog{}, err
	}
	in.StudentID, in.Medicine, in.Dose = studentID, medicine, dose
	hash := hashOf(in)
	var result MedicationLog
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "health_medication", hash); err != nil {
			return false, err
		} else if ok {
			for _, med := range state.Medications {
				if med.ID == record.ResultID {
					result = med
					break
				}
			}
			return false, nil
		}
		if err := requireConsent(*state, studentID); err != nil {
			return false, err
		}
		med := MedicationLog{
			ID: newID(), StudentID: studentID, Medicine: medicine, Dose: dose,
			GuardianNotified: in.GuardianNotified, RecordedBy: actor, At: now.Format(time.RFC3339),
		}
		state.Medications = append(state.Medications, med)
		addAudit(state, actor, "health.medication_logged", "medication log "+med.ID+" recorded", now)
		remember(state, op, "health_medication", hash, med.ID)
		result = med
		return true, nil
	})
	if err != nil {
		return MedicationLog{}, err
	}
	return result, nil
}

// AddHealthReminder appends an immunisation or checkup reminder for a consented student.
func (s *Service) AddHealthReminder(ctx context.Context, tenantID, branchID, actorID string, in ReminderInput) (HealthReminder, error) {
	if err := s.requireStore(); err != nil {
		return HealthReminder{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return HealthReminder{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return HealthReminder{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return HealthReminder{}, err
	}
	studentID, err := requireText(in.StudentID, 120, "studentId")
	if err != nil {
		return HealthReminder{}, err
	}
	if kind := strings.TrimSpace(in.Kind); kind != "immunisation" && kind != "checkup" {
		return HealthReminder{}, fmt.Errorf("%w: kind must be immunisation or checkup", ErrInvalid)
	}
	label, err := requireText(in.Label, 160, "label")
	if err != nil {
		return HealthReminder{}, err
	}
	dueAt, err := requireText(in.DueAt, 40, "dueAt")
	if err != nil {
		return HealthReminder{}, err
	}
	in.StudentID, in.Label, in.DueAt = studentID, label, dueAt
	hash := hashOf(in)
	var result HealthReminder
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "health_reminder", hash); err != nil {
			return false, err
		} else if ok {
			for _, reminder := range state.HealthReminders {
				if reminder.ID == record.ResultID {
					result = reminder
					break
				}
			}
			return false, nil
		}
		if err := requireConsent(*state, studentID); err != nil {
			return false, err
		}
		reminder := HealthReminder{
			ID: newID(), StudentID: studentID, Kind: strings.TrimSpace(in.Kind), Label: label,
			DueAt: dueAt, CreatedBy: actor, CreatedAt: now.Format(time.RFC3339),
		}
		state.HealthReminders = append(state.HealthReminders, reminder)
		addAudit(state, actor, "health.reminder_added", "health reminder "+reminder.ID+" added", now)
		remember(state, op, "health_reminder", hash, reminder.ID)
		result = reminder
		return true, nil
	})
	if err != nil {
		return HealthReminder{}, err
	}
	return result, nil
}

// RecordEmergencyCard appends an emergency medical card for a consented student.
func (s *Service) RecordEmergencyCard(ctx context.Context, tenantID, branchID, actorID string, in EmergencyCardInput) (EmergencyCard, error) {
	if err := s.requireStore(); err != nil {
		return EmergencyCard{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return EmergencyCard{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return EmergencyCard{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return EmergencyCard{}, err
	}
	studentID, err := requireText(in.StudentID, 120, "studentId")
	if err != nil {
		return EmergencyCard{}, err
	}
	blood, err := requireText(in.BloodGroup, 20, "bloodGroup")
	if err != nil {
		return EmergencyCard{}, err
	}
	contact, err := requireText(in.EmergencyContact, 120, "emergencyContact")
	if err != nil {
		return EmergencyCard{}, err
	}
	in.StudentID, in.BloodGroup, in.EmergencyContact = studentID, blood, contact
	hash := hashOf(in)
	var result EmergencyCard
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "health_card", hash); err != nil {
			return false, err
		} else if ok {
			for _, card := range state.HealthCards {
				if card.ID == record.ResultID {
					result = card
					break
				}
			}
			return false, nil
		}
		if err := requireConsent(*state, studentID); err != nil {
			return false, err
		}
		card := EmergencyCard{
			ID: newID(), StudentID: studentID, BloodGroup: blood, Allergies: strings.TrimSpace(in.Allergies),
			EmergencyContact: contact, RecordedBy: actor, CreatedAt: now.Format(time.RFC3339),
		}
		state.HealthCards = append(state.HealthCards, card)
		addAudit(state, actor, "health.card_saved", "emergency card "+card.ID+" saved", now)
		remember(state, op, "health_card", hash, card.ID)
		result = card
		return true, nil
	})
	if err != nil {
		return EmergencyCard{}, err
	}
	return result, nil
}

// FlagOutbreak appends a branch outbreak flag.
func (s *Service) FlagOutbreak(ctx context.Context, tenantID, branchID, actorID string, in OutbreakInput) (OutbreakFlag, error) {
	if err := s.requireStore(); err != nil {
		return OutbreakFlag{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return OutbreakFlag{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return OutbreakFlag{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return OutbreakFlag{}, err
	}
	condition, err := requireText(in.Condition, 160, "condition")
	if err != nil {
		return OutbreakFlag{}, err
	}
	if in.Cases < 1 || in.Cases > 10000 {
		return OutbreakFlag{}, fmt.Errorf("%w: cases must be between 1 and 10000", ErrInvalid)
	}
	in.Condition = condition
	hash := hashOf(in)
	var result OutbreakFlag
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if record, ok, err := replay(state, op, "health_outbreak", hash); err != nil {
			return false, err
		} else if ok {
			for _, flag := range state.Outbreaks {
				if flag.ID == record.ResultID {
					result = flag
					break
				}
			}
			return false, nil
		}
		flag := OutbreakFlag{
			ID: newID(), Condition: condition, Cases: in.Cases, Note: strings.TrimSpace(in.Note),
			RecordedBy: actor, At: now.Format(time.RFC3339),
		}
		state.Outbreaks = append(state.Outbreaks, flag)
		addAudit(state, actor, "health.outbreak_flagged", "outbreak flag "+flag.ID+" recorded", now)
		remember(state, op, "health_outbreak", hash, flag.ID)
		result = flag
		return true, nil
	})
	if err != nil {
		return OutbreakFlag{}, err
	}
	return result, nil
}

func latestCards(cards []EmergencyCard) []EmergencyCard {
	order := []string{}
	latest := map[string]EmergencyCard{}
	for _, card := range cards {
		if _, seen := latest[card.StudentID]; !seen {
			order = append(order, card.StudentID)
		}
		latest[card.StudentID] = card
	}
	out := make([]EmergencyCard, 0, len(order))
	for _, studentID := range order {
		out = append(out, latest[studentID])
	}
	return out
}

// Overview returns only the sections the caller may read and appends one access
// log event per section read. Cards for students without consent are omitted.
func (s *Service) Overview(ctx context.Context, tenantID, branchID, actorID string, allowed Sections) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Overview{}, err
	}
	if !allowed.any() {
		return Overview{}, rule("permission_denied", "You do not have permission to read any safety section.")
	}
	out := Overview{
		Incidents: []Incident{}, ProtectionCases: []ProtectionCase{}, Counselling: []CounsellingSession{},
		HealthConsents: []ConsentEvent{}, HealthVisits: []HealthVisit{}, HealthMedications: []MedicationLog{},
		HealthReminders: []HealthReminder{}, HealthCards: []EmergencyCard{}, Outbreaks: []OutbreakFlag{},
	}
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		log := func(section string) {
			state.AccessLog = append(state.AccessLog, AccessEvent{ID: newID(), Actor: actor, Section: section, At: now.UTC()})
		}
		if allowed.Incidents {
			log("incidents")
			out.Incidents = append([]Incident{}, state.Incidents...)
		}
		if allowed.Protection {
			log("protection")
			out.ProtectionCases = append([]ProtectionCase{}, state.ProtectionCases...)
		}
		if allowed.Counselling {
			log("counselling")
			out.Counselling = append([]CounsellingSession{}, state.Counselling...)
		}
		if allowed.Health {
			log("health")
			out.HealthConsents = append([]ConsentEvent{}, state.HealthConsents...)
			out.HealthVisits = append([]HealthVisit{}, state.HealthVisits...)
			out.HealthMedications = append([]MedicationLog{}, state.Medications...)
			out.HealthReminders = append([]HealthReminder{}, state.HealthReminders...)
			out.Outbreaks = append([]OutbreakFlag{}, state.Outbreaks...)
			cards := []EmergencyCard{}
			for _, card := range latestCards(state.HealthCards) {
				if consentGiven(*state, card.StudentID) {
					cards = append(cards, card)
				}
			}
			out.HealthCards = cards
		}
		out.AccessCount = len(state.AccessLog)
		out.AuditCount = len(state.Audit)
		return true, nil
	})
	if err != nil {
		return Overview{}, err
	}
	return out, nil
}
