package lifecycle

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Store persists the branch lifecycle document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies lifecycle, graduation, certificate, donation and retention rules.
type Service struct {
	Store  Store
	Ledger DonationLedger
	Now    func() time.Time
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

func text(value string, max int, field string, required bool) (string, error) {
	trimmed := strings.TrimSpace(value)
	if required && trimmed == "" {
		return "", fmt.Errorf("%w: %s is required", ErrInvalid, field)
	}
	if len(trimmed) > max {
		return "", fmt.Errorf("%w: %s is too long", ErrInvalid, field)
	}
	return trimmed, nil
}

func remember(state *State, op, kind, hash, resultID string) {
	state.Operations[op] = OperationRecord{Kind: kind, Hash: hash, ResultID: resultID}
}

// freshOperation reports whether op is new. A repeated op with the same kind
// and hash is a replay and returns false.
func freshOperation(state *State, op, kind, hash string) (bool, error) {
	if record, ok := state.Operations[op]; ok {
		if record.Kind != kind || record.Hash != hash {
			return false, ErrOpConflict
		}
		return false, nil
	}
	return true, nil
}

func audit(state *State, now time.Time, actor, action, detail string) {
	state.Audit = append(state.Audit, AuditEvent{ID: newID(), Actor: actor, Action: action, Detail: detail, At: now})
}

func findPerson(state *State, personID string) int {
	for i := range state.People {
		if state.People[i].ID == personID {
			return i
		}
	}
	return -1
}

func findPersonByOp(state *State, resultID string) Person {
	if idx := findPerson(state, resultID); idx >= 0 {
		return state.People[idx]
	}
	return Person{}
}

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
	certs := make([]CertificateView, 0, len(state.Certificates))
	for _, c := range state.Certificates {
		certs = append(certs, certView(c))
	}
	gaps, duplicates := certificateRegisterReport(state)
	return Overview{
		Settings:              state.Settings,
		People:                state.People,
		GraduationRuns:        state.GraduationRuns,
		Certificates:          certs,
		Alumni:                state.Alumni,
		Donations:             state.Donations,
		Retention:             state.Retention,
		Purges:                state.Purges,
		CertificateSerialGaps: gaps,
		CertificateDuplicates: duplicates,
		GeneratedAt:           s.now().Format(time.RFC3339),
		AuditCount:            len(state.Audit),
	}, nil
}

// certificateRegisterReport finds missing and duplicate branch serials. A purge
// can remove old certificates, so the register must expose gaps, not hide them.
func certificateRegisterReport(state State) (gaps, duplicates []string) {
	gaps = []string{}
	duplicates = []string{}
	counts := map[string]int{}
	maxSerial := 0
	for _, cert := range state.Certificates {
		counts[cert.Serial]++
		var number int
		if _, err := fmt.Sscanf(cert.Serial, "CERT-%06d", &number); err == nil && number > maxSerial {
			maxSerial = number
		}
	}
	limit := int(state.NextCertificateSerial) - 1
	if maxSerial > limit {
		limit = maxSerial
	}
	for number := 1; number <= limit; number++ {
		serial := fmt.Sprintf("CERT-%06d", number)
		if counts[serial] == 0 {
			gaps = append(gaps, serial)
		}
	}
	for serial, count := range counts {
		if count > 1 {
			duplicates = append(duplicates, serial)
		}
	}
	sort.Strings(duplicates)
	return gaps, duplicates
}

// ConfigureSettings updates the configurable grace and undo windows.
func (s *Service) ConfigureSettings(ctx context.Context, tenantID, branchID, actorID string, in SettingsInput) (Settings, error) {
	if err := s.requireStore(); err != nil {
		return Settings{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Settings{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Settings{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Settings{}, err
	}
	if in.GraceDays < 1 || in.GraceDays > 120 {
		return Settings{}, fmt.Errorf("%w: graceDays must be between 1 and 120", ErrInvalid)
	}
	if in.UndoDays < 1 || in.UndoDays > 30 {
		return Settings{}, fmt.Errorf("%w: undoDays must be between 1 and 30", ErrInvalid)
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)
	var result Settings
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "settings.update", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			result = state.Settings
			return false, nil
		}
		state.Settings.GraceDays = in.GraceDays
		state.Settings.UndoDays = in.UndoDays
		state.Settings.UpdatedBy = actor
		state.Settings.UpdatedAt = now.Format(time.RFC3339)
		audit(state, now, actor, "lifecycle.settings.update", fmt.Sprintf("grace=%d undo=%d", in.GraceDays, in.UndoDays))
		remember(state, op, "settings.update", hash, branch)
		result = state.Settings
		return true, nil
	})
	if err != nil {
		return Settings{}, err
	}
	return result, nil
}

// RegisterPerson creates one person in the active state.
func (s *Service) RegisterPerson(ctx context.Context, tenantID, branchID, actorID string, in RegisterPersonInput) (Person, error) {
	if err := s.requireStore(); err != nil {
		return Person{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Person{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Person{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Person{}, err
	}
	kind := strings.ToLower(strings.TrimSpace(in.Kind))
	if kind != KindStudent && kind != KindStaff {
		return Person{}, fmt.Errorf("%w: kind must be student or staff", ErrInvalid)
	}
	if in.Reference, err = text(in.Reference, MaxReference, "reference", true); err != nil {
		return Person{}, err
	}
	if in.Cohort, err = text(in.Cohort, 80, "cohort", kind == KindStudent); err != nil {
		return Person{}, err
	}
	if in.DuesOutstandingMinor < 0 || in.DuesOutstandingMinor > MaxDonationMinor {
		return Person{}, fmt.Errorf("%w: duesOutstandingMinor is out of range", ErrInvalid)
	}
	now := s.now()
	if in.EffectiveDate, err = normalizeOptionalDate(in.EffectiveDate, dateOf(now), "effectiveDate"); err != nil {
		return Person{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)
	var result Person
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "person.register", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			result = findPersonByOp(state, rec.ResultID)
			if result.ID == "" {
				return false, ErrNotFound
			}
			return false, nil
		}
		for _, p := range state.People {
			if strings.EqualFold(p.Reference, in.Reference) {
				return false, rule("duplicate_reference", "A person with this reference already exists in the branch.")
			}
		}
		id := newID()
		person := Person{
			ID: id, Kind: kind, Reference: in.Reference, Cohort: in.Cohort,
			State: StateActive, EffectiveDate: in.EffectiveDate,
			DuesOutstandingMinor: in.DuesOutstandingMinor, ClearanceHold: in.ClearanceHold,
			Version: 1, StateChangedAt: now, CreatedAt: now, CreatedBy: actor,
			UpdatedAt: now, UpdatedBy: actor,
			History: []Transition{{
				ID: newID(), From: "", To: StateActive, Reason: "registered",
				EffectiveDate: in.EffectiveDate, Actor: actor, At: now,
			}},
		}
		state.People = append(state.People, person)
		audit(state, now, actor, "lifecycle.person.register", id+" "+in.Reference)
		remember(state, op, "person.register", hash, id)
		result = person
		return true, nil
	})
	if err != nil {
		return Person{}, err
	}
	return result, nil
}

// TransitionPerson applies one legal lifecycle transition and appends it to
// the immutable history.
func (s *Service) TransitionPerson(ctx context.Context, tenantID, branchID, actorID, personID string, in TransitionInput) (Person, error) {
	if err := s.requireStore(); err != nil {
		return Person{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Person{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Person{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Person{}, err
	}
	personID = strings.TrimSpace(personID)
	if !isUUID(personID) {
		return Person{}, fmt.Errorf("%w: personId must be a UUID", ErrInvalid)
	}
	toState := strings.ToLower(strings.TrimSpace(in.ToState))
	if !validState(toState) {
		return Person{}, fmt.Errorf("%w: unknown state", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return Person{}, err
	}
	now := s.now()
	if in.EffectiveDate, err = normalizeOptionalDate(in.EffectiveDate, dateOf(now), "effectiveDate"); err != nil {
		return Person{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hashInput := struct {
		PersonID      string `json:"personId"`
		ToState       string `json:"toState"`
		EffectiveDate string `json:"effectiveDate"`
		Reason        string `json:"reason"`
	}{personID, toState, in.EffectiveDate, in.Reason}
	hash := hashOf(hashInput)
	var result Person
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "person.transition", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			result = findPersonByOp(state, rec.ResultID)
			if result.ID == "" {
				return false, ErrNotFound
			}
			return false, nil
		}
		idx := findPerson(state, personID)
		if idx < 0 {
			return false, ErrNotFound
		}
		person := &state.People[idx]
		if person.State == toState {
			return false, rule("same_state", "The person is already in that state.")
		}
		if !canTransition(person.State, toState) {
			return false, rule("invalid_transition", "That lifecycle transition is not allowed.")
		}
		from := person.State
		undoUntil := addDays(now, state.Settings.UndoDays).Format(time.RFC3339)
		person.History = append(person.History, Transition{
			ID: newID(), From: from, To: toState, Reason: in.Reason,
			EffectiveDate: in.EffectiveDate, Actor: actor, At: now, UndoUntil: undoUntil,
		})
		person.State = toState
		person.EffectiveDate = in.EffectiveDate
		person.StateChangedAt = now
		person.UpdatedAt, person.UpdatedBy = now, actor
		person.Version++
		if toState == StateGrace {
			effective, _ := time.Parse("2006-01-02", in.EffectiveDate)
			person.GraceUntil = dateOf(addDays(effective, state.Settings.GraceDays))
		} else if from == StateGrace {
			person.GraceUntil = ""
		}
		audit(state, now, actor, "lifecycle.person.transition", person.ID+" "+from+"->"+toState)
		remember(state, op, "person.transition", hash, person.ID)
		result = *person
		return true, nil
	})
	if err != nil {
		return Person{}, err
	}
	return result, nil
}

// UndoTransition appends a correction back to the previous state while the
// transition is still inside its undo window. History is never edited.
func (s *Service) UndoTransition(ctx context.Context, tenantID, branchID, actorID, personID string, in UndoTransitionInput) (Person, error) {
	if err := s.requireStore(); err != nil {
		return Person{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Person{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Person{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Person{}, err
	}
	personID = strings.TrimSpace(personID)
	transitionID := strings.TrimSpace(in.TransitionID)
	if !isUUID(personID) || transitionID == "" {
		return Person{}, fmt.Errorf("%w: personId and transitionId are required", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return Person{}, err
	}
	hashInput := struct {
		PersonID     string `json:"personId"`
		TransitionID string `json:"transitionId"`
		Reason       string `json:"reason"`
	}{personID, transitionID, in.Reason}
	hash := hashOf(hashInput)
	var result Person
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "person.undo", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			result = findPersonByOp(state, rec.ResultID)
			if result.ID == "" {
				return false, ErrNotFound
			}
			return false, nil
		}
		idx := findPerson(state, personID)
		if idx < 0 {
			return false, ErrNotFound
		}
		person := &state.People[idx]
		if len(person.History) < 2 {
			return false, rule("nothing_to_undo", "There is no transition to undo.")
		}
		last := person.History[len(person.History)-1]
		if last.ID != transitionID {
			return false, rule("not_latest_transition", "Only the latest transition can be undone.")
		}
		if last.UndoUntil == "" {
			return false, rule("undo_window_expired", "This transition is outside its undo window.")
		}
		undoUntil, parseErr := time.Parse(time.RFC3339, last.UndoUntil)
		if parseErr != nil || now.After(undoUntil) {
			return false, rule("undo_window_expired", "This transition is outside its undo window.")
		}
		from, to := person.State, last.From
		person.History = append(person.History, Transition{
			ID: newID(), From: from, To: to, Reason: in.Reason,
			EffectiveDate: dateOf(now), Actor: actor, At: now,
		})
		person.State = to
		person.EffectiveDate = dateOf(now)
		person.StateChangedAt = now
		person.UpdatedAt, person.UpdatedBy = now, actor
		person.Version++
		if from == StateGrace && to != StateGrace {
			person.GraceUntil = ""
		}
		audit(state, now, actor, "lifecycle.transition.undo", person.ID+" "+from+"->"+to)
		remember(state, op, "person.undo", hash, person.ID)
		result = *person
		return true, nil
	})
	if err != nil {
		return Person{}, err
	}
	return result, nil
}

// PreviewGraduation saves a dry run of a cohort graduation and its clearance
// checks. Nothing is transitioned.
func (s *Service) PreviewGraduation(ctx context.Context, tenantID, branchID, actorID string, in GraduationPreviewInput) (DryRun, error) {
	if err := s.requireStore(); err != nil {
		return DryRun{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return DryRun{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return DryRun{}, err
	}
	cohort, err := text(in.Cohort, 80, "cohort", true)
	if err != nil {
		return DryRun{}, err
	}
	op := strings.TrimSpace(in.OperationID)
	if len(op) > 200 {
		return DryRun{}, fmt.Errorf("%w: operationId is too long", ErrInvalid)
	}
	now := s.now()
	effectiveDate, err := normalizeOptionalDate(in.EffectiveDate, dateOf(now), "effectiveDate")
	if err != nil {
		return DryRun{}, err
	}
	in.BranchID, in.OperationID, in.Cohort, in.EffectiveDate = branch, op, cohort, effectiveDate
	hash := hashOf(struct {
		Cohort        string `json:"cohort"`
		EffectiveDate string `json:"effectiveDate"`
	}{cohort, effectiveDate})
	var result DryRun
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if op != "" {
			fresh, err := freshOperation(state, op, "graduation.preview", hash)
			if err != nil {
				return false, err
			}
			if !fresh {
				rec := state.Operations[op]
				for _, dry := range state.DryRuns {
					if dry.ID == rec.ResultID {
						result = dry
						return false, nil
					}
				}
				return false, ErrNotFound
			}
		}
		rows, room, blocked, planHash := graduationPlan(state, cohort, effectiveDate)
		run := DryRun{
			ID: newID(), Cohort: cohort, EffectiveDate: effectiveDate,
			People: rows, Ready: room, Blocked: blocked, Hash: planHash,
			CreatedAt: now, CreatedBy: actor,
		}
		state.DryRuns = append(state.DryRuns, run)
		if op != "" {
			remember(state, op, "graduation.preview", hash, run.ID)
		}
		result = run
		return true, nil
	})
	if err != nil {
		return DryRun{}, err
	}
	return result, nil
}

func graduationPlan(state *State, cohort, effectiveDate string) ([]DryRunPerson, int, int, string) {
	rows := []DryRunPerson{}
	ready, blocked := 0, 0
	for _, p := range state.People {
		if p.Kind != KindStudent || p.State != StateActive || !strings.EqualFold(strings.TrimSpace(p.Cohort), cohort) {
			continue
		}
		row := DryRunPerson{
			PersonID: p.ID, Reference: p.Reference,
			DuesOutstandingMinor: p.DuesOutstandingMinor, ClearanceHold: p.ClearanceHold,
		}
		switch {
		case p.ClearanceHold:
			row.Reason = "clearance_hold"
			blocked++
		case p.DuesOutstandingMinor > 0:
			row.Reason = "dues_outstanding"
			blocked++
		default:
			row.Ready = true
			ready++
		}
		rows = append(rows, row)
	}
	sort.SliceStable(rows, func(i, j int) bool {
		if rows[i].Reference == rows[j].Reference {
			return rows[i].PersonID < rows[j].PersonID
		}
		return rows[i].Reference < rows[j].Reference
	})
	hashInput := struct {
		Cohort        string         `json:"cohort"`
		EffectiveDate string         `json:"effectiveDate"`
		People        []DryRunPerson `json:"people"`
	}{cohort, effectiveDate, rows}
	return rows, ready, blocked, hashOf(hashInput)
}

// CommitGraduation graduates the cohort of a saved dry run. A stale dry run or
// uncleared dues block the commit unless a second person approves the override.
func (s *Service) CommitGraduation(ctx context.Context, tenantID, branchID, actorID string, in GraduationCommitInput) (GraduationRun, error) {
	if err := s.requireStore(); err != nil {
		return GraduationRun{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return GraduationRun{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return GraduationRun{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return GraduationRun{}, err
	}
	dryRunID := strings.TrimSpace(in.DryRunID)
	if !isUUID(dryRunID) {
		return GraduationRun{}, fmt.Errorf("%w: dryRunId must be a UUID", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return GraduationRun{}, err
	}
	if in.OverrideReason, err = text(in.OverrideReason, MaxReasonLength, "overrideReason", false); err != nil {
		return GraduationRun{}, err
	}
	if in.OverrideApprovedBy, err = text(in.OverrideApprovedBy, 200, "overrideApprovedBy", false); err != nil {
		return GraduationRun{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hashInput := struct {
		DryRunID           string `json:"dryRunId"`
		Reason             string `json:"reason"`
		OverrideReason     string `json:"overrideReason"`
		OverrideApprovedBy string `json:"overrideApprovedBy"`
	}{dryRunID, in.Reason, in.OverrideReason, in.OverrideApprovedBy}
	hash := hashOf(hashInput)
	var result GraduationRun
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "graduation.commit", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, run := range state.GraduationRuns {
				if run.ID == rec.ResultID {
					result = run
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var dry *DryRun
		for i := range state.DryRuns {
			if state.DryRuns[i].ID == dryRunID {
				dry = &state.DryRuns[i]
				break
			}
		}
		if dry == nil {
			return false, ErrNotFound
		}
		rows, ready, blocked, planHash := graduationPlan(state, dry.Cohort, dry.EffectiveDate)
		if planHash != dry.Hash {
			return false, rule("dry_run_stale", "The cohort or clearance state changed after the preview. Run a new dry run.")
		}
		if len(rows) == 0 || ready == 0 {
			return false, rule("no_eligible_people", "No active student in this cohort is ready to graduate.")
		}
		override := false
		if blocked > 0 {
			if in.OverrideReason == "" || in.OverrideApprovedBy == "" || in.OverrideApprovedBy == actor {
				return false, rule("clearance_required", "Dues or clearance checks block this cohort; a second-person override is required.")
			}
			override = true
		}
		undoUntil := addDays(now, state.Settings.UndoDays).Format(time.RFC3339)
		personIDs := make([]string, 0, len(rows))
		for _, row := range rows {
			idx := findPerson(state, row.PersonID)
			if idx < 0 {
				continue
			}
			person := &state.People[idx]
			if person.State != StateActive {
				continue
			}
			person.History = append(person.History, Transition{
				ID: newID(), From: person.State, To: StatePassedOut, Reason: in.Reason,
				EffectiveDate: dry.EffectiveDate, Actor: actor, At: now, UndoUntil: undoUntil,
			})
			person.State = StatePassedOut
			person.EffectiveDate = dry.EffectiveDate
			person.StateChangedAt = now
			person.UpdatedAt, person.UpdatedBy = now, actor
			person.Version++
			person.GraceUntil = ""
			person.AccessBanned = true
			person.IdentifierRetired = true
			person.ParentAccessEnded = true
			personIDs = append(personIDs, person.ID)
			if !hasAlumni(state, person.ID) {
				state.Alumni = append(state.Alumni, Alumni{
					ID: newID(), PersonID: person.ID, Reference: person.Reference,
					Cohort: person.Cohort, Status: "invited", CreatedAt: now, CreatedBy: actor,
				})
			}
		}
		if len(personIDs) == 0 {
			return false, rule("no_eligible_people", "No active student in this cohort is ready to graduate.")
		}
		run := GraduationRun{
			ID: newID(), Cohort: dry.Cohort, EffectiveDate: dry.EffectiveDate,
			DryRunID: dry.ID, Reason: in.Reason, PersonIDs: personIDs,
			ClearanceOverride: override, OverrideReason: in.OverrideReason,
			OverrideApprovedBy: in.OverrideApprovedBy, UndoUntil: undoUntil,
			Status: "committed", CreatedAt: now, CreatedBy: actor,
		}
		state.GraduationRuns = append(state.GraduationRuns, run)
		detail := run.ID + " " + run.Cohort + " people=" + strconv.Itoa(len(personIDs))
		if override {
			detail += " clearance_override approved_by=" + in.OverrideApprovedBy
		}
		audit(state, now, actor, "lifecycle.graduation.commit", detail)
		remember(state, op, "graduation.commit", hash, run.ID)
		result = run
		return true, nil
	})
	if err != nil {
		return GraduationRun{}, err
	}
	return result, nil
}

func hasAlumni(state *State, personID string) bool {
	for _, a := range state.Alumni {
		if a.PersonID == personID && a.Status != "revoked" {
			return true
		}
	}
	return false
}

// UndoGraduation reverses a committed graduation inside its undo window by
// appending correction transitions and revoking the pending alumni invites.
func (s *Service) UndoGraduation(ctx context.Context, tenantID, branchID, actorID, runID string, in GraduationUndoInput) (GraduationRun, error) {
	if err := s.requireStore(); err != nil {
		return GraduationRun{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return GraduationRun{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return GraduationRun{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return GraduationRun{}, err
	}
	runID = strings.TrimSpace(runID)
	if !isUUID(runID) {
		return GraduationRun{}, fmt.Errorf("%w: runId must be a UUID", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return GraduationRun{}, err
	}
	hashInput := struct {
		RunID  string `json:"runId"`
		Reason string `json:"reason"`
	}{runID, in.Reason}
	hash := hashOf(hashInput)
	var result GraduationRun
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "graduation.undo", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, run := range state.GraduationRuns {
				if run.ID == rec.ResultID {
					result = run
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		idx := -1
		for i := range state.GraduationRuns {
			if state.GraduationRuns[i].ID == runID {
				idx = i
				break
			}
		}
		if idx < 0 {
			return false, ErrNotFound
		}
		run := &state.GraduationRuns[idx]
		if run.Status != "committed" {
			return false, rule("already_undone", "This graduation is not open for undo.")
		}
		undoUntil, parseErr := time.Parse(time.RFC3339, run.UndoUntil)
		if parseErr != nil || now.After(undoUntil) {
			return false, rule("undo_window_expired", "The graduation undo window has closed.")
		}
		for _, personID := range run.PersonIDs {
			pIdx := findPerson(state, personID)
			if pIdx < 0 {
				continue
			}
			person := &state.People[pIdx]
			if person.State == StatePassedOut {
				person.History = append(person.History, Transition{
					ID: newID(), From: StatePassedOut, To: StateActive, Reason: in.Reason,
					EffectiveDate: dateOf(now), Actor: actor, At: now,
				})
				person.State = StateActive
				person.EffectiveDate = dateOf(now)
				person.StateChangedAt = now
				person.UpdatedAt, person.UpdatedBy = now, actor
				person.Version++
			}
			person.AccessBanned = false
			person.IdentifierRetired = false
			person.ParentAccessEnded = false
			for i := range state.Alumni {
				if state.Alumni[i].PersonID == personID && state.Alumni[i].Status == "invited" {
					state.Alumni[i].Status = "revoked"
					state.Alumni[i].RevokedAt = now.Format(time.RFC3339)
					state.Alumni[i].RevokedBy = actor
				}
			}
		}
		run.Status = "undone"
		run.UndoneAt = now.Format(time.RFC3339)
		run.UndoneBy = actor
		run.UndoReason = in.Reason
		audit(state, now, actor, "lifecycle.graduation.undo", run.ID+" "+run.Cohort)
		remember(state, op, "graduation.undo", hash, run.ID)
		result = *run
		return true, nil
	})
	if err != nil {
		return GraduationRun{}, err
	}
	return result, nil
}

// IssueCertificate issues one branch-serial certificate with a verification
// token. A duplicate needs a second person's approval and is watermarked.
func (s *Service) IssueCertificate(ctx context.Context, tenantID, branchID, actorID string, in CertificateInput) (CertificateIssued, error) {
	if err := s.requireStore(); err != nil {
		return CertificateIssued{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return CertificateIssued{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return CertificateIssued{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return CertificateIssued{}, err
	}
	personID := strings.TrimSpace(in.PersonID)
	if !isUUID(personID) {
		return CertificateIssued{}, fmt.Errorf("%w: personId must be a UUID", ErrInvalid)
	}
	certType := strings.ToLower(strings.TrimSpace(in.Type))
	if !validCertificateType(certType) {
		return CertificateIssued{}, fmt.Errorf("%w: type must be leaving, character, graduation, bonafide, fee_clearance or transfer", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return CertificateIssued{}, err
	}
	if in.DuplicateApprovedBy, err = text(in.DuplicateApprovedBy, 200, "duplicateApprovedBy", false); err != nil {
		return CertificateIssued{}, err
	}
	if in.DuplicateReason, err = text(in.DuplicateReason, MaxReasonLength, "duplicateReason", false); err != nil {
		return CertificateIssued{}, err
	}
	in.BranchID, in.OperationID, in.PersonID, in.Type = branch, op, personID, certType
	hashInput := struct {
		PersonID            string `json:"personId"`
		Type                string `json:"type"`
		Reason              string `json:"reason"`
		DuplicateApprovedBy string `json:"duplicateApprovedBy"`
		DuplicateReason     string `json:"duplicateReason"`
	}{personID, certType, in.Reason, in.DuplicateApprovedBy, in.DuplicateReason}
	hash := hashOf(hashInput)
	var result CertificateIssued
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "certificate.issue", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, cert := range state.Certificates {
				if cert.ID == rec.ResultID {
					result = CertificateIssued{CertificateView: certView(cert), Replayed: true}
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		idx := findPerson(state, personID)
		if idx < 0 {
			return false, ErrNotFound
		}
		person := state.People[idx]
		if certType == "fee_clearance" || certType == "transfer" {
			if person.DuesOutstandingMinor > 0 || person.ClearanceHold {
				return false, rule("clearance_required", "Dues or clearance checks block this certificate.")
			}
		}
		switch certType {
		case "character", "bonafide", "fee_clearance":
			// Current and former people can request these certificates.
		default:
			switch person.State {
			case StateGraduating, StatePassedOut, StateWithdrawn, StateTransferred, StateArchived, StateVerificationOnly:
			default:
				return false, rule("invalid_state_for_certificate", "A certificate needs a leaving or graduated person.")
			}
		}
		duplicate := false
		for _, cert := range state.Certificates {
			if cert.PersonID == personID && cert.Type == certType {
				duplicate = true
				break
			}
		}
		if duplicate {
			if in.DuplicateApprovedBy == "" || in.DuplicateApprovedBy == actor || in.DuplicateReason == "" {
				return false, rule("duplicate_approval_required", "A second person must approve a duplicate certificate.")
			}
		}
		serial := fmt.Sprintf("CERT-%06d", state.NextCertificateSerial)
		state.NextCertificateSerial++
		token := newToken()
		cert := Certificate{
			ID: newID(), Serial: serial, PersonID: personID, Type: certType,
			Status: CertStatusValid, Reason: in.Reason, IssuedAt: now, IssuedBy: actor,
			Duplicate: duplicate, VerifyTokenHash: tokenHash(token),
		}
		if duplicate {
			cert.Watermark = "DUPLICATE"
			cert.DuplicateBy = in.DuplicateApprovedBy
			cert.DuplicateReason = in.DuplicateReason
		}
		state.Certificates = append(state.Certificates, cert)
		audit(state, now, actor, "lifecycle.certificate.issue", cert.ID+" "+serial+" "+certType)
		if duplicate {
			audit(state, now, actor, "lifecycle.certificate.duplicate", serial+" approved_by="+in.DuplicateApprovedBy)
		}
		remember(state, op, "certificate.issue", hash, cert.ID)
		qr := "campuscore://verify/certificate/" + url.PathEscape(tenant) + "/" + url.PathEscape(branch) +
			"/" + url.PathEscape(serial) + "?token=" + url.QueryEscape(token)
		result = CertificateIssued{CertificateView: certView(cert), VerifyToken: token, QrPayload: qr}
		return true, nil
	})
	if err != nil {
		return CertificateIssued{}, err
	}
	return result, nil
}

// RevokeCertificate marks one certificate revoked while keeping its register
// row, audit trail and hash-only verification token.
func (s *Service) RevokeCertificate(ctx context.Context, tenantID, branchID, actorID, serial string, in CertificateRevokeInput) (CertificateView, error) {
	if err := s.requireStore(); err != nil {
		return CertificateView{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return CertificateView{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return CertificateView{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return CertificateView{}, err
	}
	serial = strings.TrimSpace(serial)
	if serial == "" {
		return CertificateView{}, fmt.Errorf("%w: serial is required", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return CertificateView{}, err
	}
	hashInput := struct {
		Serial string `json:"serial"`
		Reason string `json:"reason"`
	}{serial, in.Reason}
	hash := hashOf(hashInput)
	var result CertificateView
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "certificate.revoke", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, cert := range state.Certificates {
				if cert.ID == rec.ResultID {
					result = certView(cert)
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		for i := range state.Certificates {
			cert := &state.Certificates[i]
			if cert.Serial != serial {
				continue
			}
			if cert.Status != CertStatusRevoked {
				cert.Status = CertStatusRevoked
				cert.RevokedAt = now.Format(time.RFC3339)
				cert.RevokedBy = actor
				cert.RevokedReason = in.Reason
				audit(state, now, actor, "lifecycle.certificate.revoke", cert.Serial+" "+cert.ID)
			}
			remember(state, op, "certificate.revoke", hash, cert.ID)
			result = certView(*cert)
			return true, nil
		}
		return false, ErrNotFound
	})
	if err != nil {
		return CertificateView{}, err
	}
	return result, nil
}

// VerifyCertificate answers the minimal verification status for a scanned QR.
// A wrong token and an unknown serial both answer invalid; a revoked token
// answers invalid with status revoked and no personal data.
func (s *Service) VerifyCertificate(ctx context.Context, tenantID, branchID, serial, token string) (VerifyResult, error) {
	if err := s.requireStore(); err != nil {
		return VerifyResult{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return VerifyResult{}, err
	}
	serial = strings.TrimSpace(serial)
	token = strings.TrimSpace(token)
	if serial == "" || token == "" {
		return VerifyResult{Valid: false, Status: "invalid"}, nil
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return VerifyResult{}, err
	}
	ensureState(&state)
	for _, cert := range state.Certificates {
		if cert.Serial != serial {
			continue
		}
		if cert.VerifyTokenHash != tokenHash(token) {
			return VerifyResult{Valid: false, Status: "invalid", Serial: serial}, nil
		}
		status := CertStatusValid
		valid := true
		if cert.Status == CertStatusRevoked {
			status = CertStatusRevoked
			valid = false
		}
		return VerifyResult{
			Valid: valid, Serial: cert.Serial, Type: cert.Type, Status: status,
			IssuedAt: cert.IssuedAt.UTC().Format(time.RFC3339), Duplicate: cert.Duplicate,
			Watermark: cert.Watermark,
		}, nil
	}
	return VerifyResult{Valid: false, Status: "invalid", Serial: serial}, nil
}

// RecordDonation posts one alumni donation to the general ledger and stores
// its receipt. Donations never enter fee_ledger_entries, so fee totals exclude
// them.
func (s *Service) RecordDonation(ctx context.Context, tenantID, branchID, actorID string, in DonationInput) (Donation, error) {
	if err := s.requireStore(); err != nil {
		return Donation{}, err
	}
	if s.Ledger == nil {
		return Donation{}, ErrLedger
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Donation{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Donation{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Donation{}, err
	}
	alumniID := strings.TrimSpace(in.AlumniID)
	if !isUUID(alumniID) {
		return Donation{}, fmt.Errorf("%w: alumniId must be a UUID", ErrInvalid)
	}
	if in.AmountMinor <= 0 || in.AmountMinor > MaxDonationMinor {
		return Donation{}, fmt.Errorf("%w: amountMinor must be a positive integer in minor units", ErrInvalid)
	}
	currency := strings.ToUpper(strings.TrimSpace(in.Currency))
	if !currencyPattern.MatchString(currency) {
		return Donation{}, fmt.Errorf("%w: currency must be a 3-letter uppercase code", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return Donation{}, err
	}
	in.BranchID, in.OperationID, in.AlumniID, in.Currency = branch, op, alumniID, currency
	hashInput := struct {
		AlumniID    string `json:"alumniId"`
		AmountMinor int64  `json:"amountMinor"`
		Currency    string `json:"currency"`
		Reason      string `json:"reason"`
	}{alumniID, in.AmountMinor, currency, in.Reason}
	hash := hashOf(hashInput)
	var result Donation
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "donation.record", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, d := range state.Donations {
				if d.ID == rec.ResultID {
					result = d
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var alumni *Alumni
		for i := range state.Alumni {
			if state.Alumni[i].ID == alumniID {
				alumni = &state.Alumni[i]
				break
			}
		}
		if alumni == nil {
			return false, ErrNotFound
		}
		if alumni.Status == "revoked" {
			return false, rule("alumni_revoked", "This alumni invitation was revoked.")
		}
		posting, err := s.Ledger.PostDonation(ctx, tenant, branch, actor, op, in.AmountMinor, currency, in.Reason)
		if err != nil {
			return false, err
		}
		receiptNo := fmt.Sprintf("DON-%06d", state.NextDonationReceipt)
		state.NextDonationReceipt++
		donation := Donation{
			ID: newID(), ReceiptNo: receiptNo, AlumniID: alumni.ID, PersonID: alumni.PersonID,
			AmountMinor: in.AmountMinor, Currency: currency, Reason: in.Reason,
			JournalID: posting.JournalID, FeeTotalsExcluded: true, At: now, By: actor,
		}
		state.Donations = append(state.Donations, donation)
		audit(state, now, actor, "lifecycle.donation.record",
			receiptNo+" "+strconv.FormatInt(in.AmountMinor, 10)+" "+currency+" journal="+posting.JournalID)
		remember(state, op, "donation.record", hash, donation.ID)
		result = donation
		return true, nil
	})
	if err != nil {
		return Donation{}, err
	}
	return result, nil
}

// ConfigureRetention sets the retention clock for one data class.
func (s *Service) ConfigureRetention(ctx context.Context, tenantID, branchID, actorID string, in RetentionInput) (RetentionRule, error) {
	if err := s.requireStore(); err != nil {
		return RetentionRule{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return RetentionRule{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return RetentionRule{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return RetentionRule{}, err
	}
	class := strings.ToLower(strings.TrimSpace(in.DataClass))
	if !validDataClass(class) {
		return RetentionRule{}, fmt.Errorf("%w: unknown data class", ErrInvalid)
	}
	if in.RetentionDays < 1 || in.RetentionDays > 3650 {
		return RetentionRule{}, fmt.Errorf("%w: retentionDays must be between 1 and 3650", ErrInvalid)
	}
	hashInput := struct {
		DataClass     string `json:"dataClass"`
		RetentionDays int    `json:"retentionDays"`
	}{class, in.RetentionDays}
	hash := hashOf(hashInput)
	var result RetentionRule
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "retention.configure", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			for _, r := range state.Retention {
				if r.DataClass == class {
					result = r
					return false, nil
				}
			}
			return false, nil
		}
		ruleRow := RetentionRule{
			DataClass: class, RetentionDays: in.RetentionDays,
			UpdatedAt: now, UpdatedBy: actor,
		}
		found := false
		for i := range state.Retention {
			if state.Retention[i].DataClass == class {
				state.Retention[i] = ruleRow
				found = true
				break
			}
		}
		if !found {
			state.Retention = append(state.Retention, ruleRow)
		}
		audit(state, now, actor, "lifecycle.retention.configure",
			class+" days="+strconv.Itoa(in.RetentionDays))
		remember(state, op, "retention.configure", hash, class)
		result = ruleRow
		return true, nil
	})
	if err != nil {
		return RetentionRule{}, err
	}
	return result, nil
}

// SchedulePurge creates a purge request for a scheduled date after the data
// class retention clock. It needs an export offer and writes an audit event.
func (s *Service) SchedulePurge(ctx context.Context, tenantID, branchID, actorID string, in PurgeScheduleInput) (PurgeRequest, error) {
	if err := s.requireStore(); err != nil {
		return PurgeRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PurgeRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PurgeRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PurgeRequest{}, err
	}
	class := strings.ToLower(strings.TrimSpace(in.DataClass))
	if !validDataClass(class) {
		return PurgeRequest{}, fmt.Errorf("%w: unknown data class", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", true); err != nil {
		return PurgeRequest{}, err
	}
	if !in.ExportOffered {
		return PurgeRequest{}, rule("export_offer_required", "Schedule a purge only after offering an export of the data class.")
	}
	in.BranchID, in.OperationID, in.DataClass = branch, op, class
	hashInput := struct {
		DataClass     string `json:"dataClass"`
		Reason        string `json:"reason"`
		ExportOffered bool   `json:"exportOffered"`
	}{class, in.Reason, in.ExportOffered}
	hash := hashOf(hashInput)
	var result PurgeRequest
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "purge.schedule", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, p := range state.Purges {
				if p.ID == rec.ResultID {
					result = p
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var retention *RetentionRule
		for i := range state.Retention {
			if state.Retention[i].DataClass == class {
				retention = &state.Retention[i]
				break
			}
		}
		if retention == nil {
			return false, rule("retention_rule_missing", "Configure a retention rule for this data class first.")
		}
		id := newID()
		purge := PurgeRequest{
			ID: id, DataClass: class, Reason: in.Reason,
			Status: PurgeScheduled, RequestedBy: actor, RequestedAt: now,
			ScheduledFor: addDays(now, retention.RetentionDays).Format(time.RFC3339),
			Cutoff:       now.Format(time.RFC3339), ExportOffered: true,
			ExportRef: "export-offer-" + id,
		}
		state.Purges = append(state.Purges, purge)
		audit(state, now, actor, "lifecycle.purge.schedule",
			id+" "+class+" due="+purge.ScheduledFor+" export="+purge.ExportRef)
		remember(state, op, "purge.schedule", hash, id)
		result = purge
		return true, nil
	})
	if err != nil {
		return PurgeRequest{}, err
	}
	return result, nil
}

// ApprovePurge records the owner approval. The approver must not be the
// requester.
func (s *Service) ApprovePurge(ctx context.Context, tenantID, branchID, actorID, purgeID string, in PurgeApproveInput) (PurgeRequest, error) {
	if err := s.requireStore(); err != nil {
		return PurgeRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PurgeRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PurgeRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PurgeRequest{}, err
	}
	purgeID = strings.TrimSpace(purgeID)
	if !isUUID(purgeID) {
		return PurgeRequest{}, fmt.Errorf("%w: purgeId must be a UUID", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, MaxReasonLength, "reason", false); err != nil {
		return PurgeRequest{}, err
	}
	hashInput := struct {
		PurgeID string `json:"purgeId"`
		Reason  string `json:"reason"`
	}{purgeID, in.Reason}
	hash := hashOf(hashInput)
	var result PurgeRequest
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "purge.approve", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, p := range state.Purges {
				if p.ID == rec.ResultID {
					result = p
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		for i := range state.Purges {
			if state.Purges[i].ID != purgeID {
				continue
			}
			purge := &state.Purges[i]
			if purge.Status != PurgeScheduled {
				return false, rule("purge_not_scheduled", "Only a scheduled purge can be approved.")
			}
			if purge.RequestedBy == actor {
				return false, rule("self_approval", "The purge requester cannot approve the same purge.")
			}
			purge.Status = PurgeApproved
			purge.ApprovedBy = actor
			purge.ApprovedAt = now.Format(time.RFC3339)
			purge.ApprovalNote = in.Reason
			audit(state, now, actor, "lifecycle.purge.approve", purge.ID+" "+purge.DataClass)
			remember(state, op, "purge.approve", hash, purge.ID)
			result = *purge
			return true, nil
		}
		return false, ErrNotFound
	})
	if err != nil {
		return PurgeRequest{}, err
	}
	return result, nil
}

// ExecutePurge runs an approved purge once its scheduled date is due and
// records a proof hash.
func (s *Service) ExecutePurge(ctx context.Context, tenantID, branchID, actorID, purgeID string, in PurgeExecuteInput) (PurgeRequest, error) {
	if err := s.requireStore(); err != nil {
		return PurgeRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PurgeRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PurgeRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PurgeRequest{}, err
	}
	purgeID = strings.TrimSpace(purgeID)
	if !isUUID(purgeID) {
		return PurgeRequest{}, fmt.Errorf("%w: purgeId must be a UUID", ErrInvalid)
	}
	hash := hashOf(struct {
		PurgeID string `json:"purgeId"`
	}{purgeID})
	var result PurgeRequest
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "purge.execute", hash)
		if err != nil {
			return false, err
		}
		if !fresh {
			rec := state.Operations[op]
			for _, p := range state.Purges {
				if p.ID == rec.ResultID {
					result = p
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		for i := range state.Purges {
			if state.Purges[i].ID != purgeID {
				continue
			}
			purge := &state.Purges[i]
			if purge.Status != PurgeApproved {
				return false, rule("purge_not_approved", "The purge needs owner approval before it can run.")
			}
			if purge.ApprovedBy == "" || purge.ApprovedBy == purge.RequestedBy {
				return false, rule("self_approval", "The purge requester cannot approve the same purge.")
			}
			scheduledFor, parseErr := time.Parse(time.RFC3339, purge.ScheduledFor)
			if parseErr != nil || now.Before(scheduledFor) {
				return false, rule("purge_not_due", "The purge is not due until its scheduled date.")
			}
			cutoff, parseErr := time.Parse(time.RFC3339, purge.Cutoff)
			if parseErr != nil {
				return false, fmt.Errorf("%w: purge cutoff is invalid", ErrInvalid)
			}
			count := purgeExpired(state, purge.DataClass, cutoff)
			purge.Status = PurgeExecuted
			purge.ExecutedAt = now.Format(time.RFC3339)
			purge.PurgedCount = count
			purge.ProofHash = hashOf(struct {
				ID          string `json:"id"`
				DataClass   string `json:"dataClass"`
				Cutoff      string `json:"cutoff"`
				PurgedCount int    `json:"purgedCount"`
				ExecutedAt  string `json:"executedAt"`
			}{purge.ID, purge.DataClass, purge.Cutoff, count, purge.ExecutedAt})
			audit(state, now, actor, "lifecycle.purge.executed",
				purge.ID+" "+purge.DataClass+" count="+strconv.Itoa(count)+" proof="+purge.ProofHash)
			remember(state, op, "purge.execute", hash, purge.ID)
			result = *purge
			return true, nil
		}
		return false, ErrNotFound
	})
	if err != nil {
		return PurgeRequest{}, err
	}
	return result, nil
}

func purgeExpired(state *State, class string, cutoff time.Time) int {
	count := 0
	switch class {
	case ClassCertificates:
		kept := state.Certificates[:0]
		for _, c := range state.Certificates {
			if !c.IssuedAt.After(cutoff) {
				count++
				continue
			}
			kept = append(kept, c)
		}
		state.Certificates = kept
	case ClassGraduationPreviews:
		kept := state.DryRuns[:0]
		for _, d := range state.DryRuns {
			if !d.CreatedAt.After(cutoff) {
				count++
				continue
			}
			kept = append(kept, d)
		}
		state.DryRuns = kept
	case ClassAlumniRecords:
		kept := state.Alumni[:0]
		for _, a := range state.Alumni {
			if !a.CreatedAt.After(cutoff) {
				count++
				continue
			}
			kept = append(kept, a)
		}
		state.Alumni = kept
	}
	return count
}
