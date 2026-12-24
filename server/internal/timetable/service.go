package timetable

import (
	"context"
	"crypto/subtle"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Store persists the branch timetable document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies the timetable rules over a Store.
type Service struct {
	Store      Store
	Now        func() time.Time
	Dispatcher NoticeDispatcher
	Parents    ParentDirectory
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

func (s *Service) actor(actorID string) (string, error) {
	actor := strings.TrimSpace(actorID)
	if actor == "" || len(actor) > 200 {
		return "", fmt.Errorf("%w: actor is required", ErrInvalid)
	}
	return actor, nil
}

// Timetable returns the branch timetable view with conflicts and loads.
func (s *Service) Timetable(ctx context.Context, tenantID, branchID string) (TimetableView, error) {
	if err := s.requireStore(); err != nil {
		return TimetableView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return TimetableView{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return TimetableView{}, err
	}
	ensureState(&state)
	return viewForState(state), nil
}

// PublishTimetable validates conflicts and publishes a new timetable version.
func (s *Service) PublishTimetable(ctx context.Context, tenantID, branchID, actorID string, in PublishInput) (TimetableView, error) {
	if err := s.requireStore(); err != nil {
		return TimetableView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return TimetableView{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return TimetableView{}, err
	}
	normalized, _, _, _, err := normalizePublishInput(in)
	if err != nil {
		return TimetableView{}, err
	}
	operation := normalized.OperationID
	hash := publishHash(normalized)
	var view TimetableView
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if existing, ok := state.Operations[operation]; ok {
			if existing.Kind != "timetable_publish" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			view = viewForState(*state)
			return false, nil
		}
		next := Timetable{
			Days: append([]int(nil), normalized.Days...), Periods: append([]Period(nil), normalized.Periods...),
			Entries:            append([]TimetableEntry(nil), normalized.Entries...),
			TeacherConstraints: append([]TeacherConstraint(nil), normalized.TeacherConstraints...),
			Published:          true, PublishedVersion: state.Timetable.PublishedVersion + 1,
			PublishedAt: &now, PublishedBy: actor,
		}
		seenIDs := map[string]bool{}
		for i := range next.Entries {
			if next.Entries[i].ID == "" || seenIDs[next.Entries[i].ID] {
				next.Entries[i].ID = newID()
			}
			seenIDs[next.Entries[i].ID] = true
		}
		for i := range next.TeacherConstraints {
			if next.TeacherConstraints[i].Unavailable == nil {
				next.TeacherConstraints[i].Unavailable = []Slot{}
			}
		}
		if conflicts := TimetableConflicts(next); len(conflicts) > 0 {
			return false, &ClashError{Code: "timetable_conflict", Conflicts: conflicts}
		}
		state.Timetable = next
		state.Operations[operation] = OperationRecord{
			Kind: "timetable_publish", Hash: hash, ResultID: fmt.Sprintf("%d", next.PublishedVersion),
		}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "timetable.published", Actor: actor, At: now,
			Detail: fmt.Sprintf("version=%d entries=%d periods=%d", next.PublishedVersion, len(next.Entries), len(next.Periods)),
		})
		view = viewForState(*state)
		return true, nil
	})
	if err != nil {
		return TimetableView{}, err
	}
	return view, nil
}

// Calendar returns the branch academic calendar and subscription path.
func (s *Service) Calendar(ctx context.Context, tenantID, branchID string) (CalendarView, error) {
	if err := s.requireStore(); err != nil {
		return CalendarView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return CalendarView{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return CalendarView{}, err
	}
	ensureState(&state)
	return calendarViewForState(state), nil
}

// SaveCalendar validates conflicts and saves the calendar document.
func (s *Service) SaveCalendar(ctx context.Context, tenantID, branchID, actorID string, in CalendarInput) (CalendarView, error) {
	if err := s.requireStore(); err != nil {
		return CalendarView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return CalendarView{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return CalendarView{}, err
	}
	operation := strings.TrimSpace(in.OperationID)
	if operation == "" || len(operation) > 200 {
		return CalendarView{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	normalized, err := normalizeCalendar(in.Calendar)
	if err != nil {
		return CalendarView{}, err
	}
	hash := calendarHash(normalized)
	var view CalendarView
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if existing, ok := state.Operations[operation]; ok {
			if existing.Kind != "calendar_save" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			view = calendarViewForState(*state)
			return false, nil
		}
		seenTermIDs := map[string]bool{}
		for i := range normalized.Terms {
			if normalized.Terms[i].ID == "" || seenTermIDs[normalized.Terms[i].ID] {
				normalized.Terms[i].ID = newID()
			}
			seenTermIDs[normalized.Terms[i].ID] = true
		}
		seenEventIDs := map[string]bool{}
		for i := range normalized.Events {
			if normalized.Events[i].ID == "" || seenEventIDs[normalized.Events[i].ID] {
				normalized.Events[i].ID = newID()
			}
			seenEventIDs[normalized.Events[i].ID] = true
		}
		if conflicts := calendarConflicts(normalized); len(conflicts) > 0 {
			return false, &ClashError{Code: "calendar_conflict", Conflicts: conflicts}
		}
		normalized.UpdatedBy = actor
		normalized.UpdatedAt = now
		state.Calendar = normalized
		if strings.TrimSpace(state.CalendarToken) == "" {
			state.CalendarToken = calendarTokenFor(tenant, branch)
		}
		state.Operations[operation] = OperationRecord{Kind: "calendar_save", Hash: hash, ResultID: fmt.Sprintf("%d", len(normalized.Events))}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "calendar.saved", Actor: actor, At: now,
			Detail: fmt.Sprintf("terms=%d events=%d", len(normalized.Terms), len(normalized.Events)),
		})
		view = calendarViewForState(*state)
		return true, nil
	})
	if err != nil {
		return CalendarView{}, err
	}
	return view, nil
}

// TeachingDays counts working days minus holidays and closures.
func (s *Service) TeachingDays(ctx context.Context, tenantID, branchID, from, to string) (TeachingDays, error) {
	if err := s.requireStore(); err != nil {
		return TeachingDays{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return TeachingDays{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return TeachingDays{}, err
	}
	ensureState(&state)
	return TeachingDayCount(state.Calendar, from, to)
}

// EffectiveTiming returns the effective hours for one date.
func (s *Service) EffectiveTiming(ctx context.Context, tenantID, branchID, date string) (TimingWindow, error) {
	if err := s.requireStore(); err != nil {
		return TimingWindow{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return TimingWindow{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return TimingWindow{}, err
	}
	ensureState(&state)
	return EffectiveTiming(state.Calendar, date)
}

// AddClosure records a closure, drafts an English and Urdu parent notice and
// dispatches it through notify when a dispatcher is configured.
func (s *Service) AddClosure(ctx context.Context, tenantID, branchID, actorID string, in ClosureInput) (ClosureResult, error) {
	if err := s.requireStore(); err != nil {
		return ClosureResult{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return ClosureResult{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return ClosureResult{}, err
	}
	normalized, err := normalizeClosure(in)
	if err != nil {
		return ClosureResult{}, err
	}
	operation := normalized.OperationID
	hash := closureHash(normalized)
	var result ClosureResult
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if existing, ok := state.Operations[operation]; ok {
			if existing.Kind != "calendar_closure" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			for _, event := range state.Calendar.Events {
				if event.ID == existing.ResultID {
					for _, draft := range state.NoticeDrafts {
						if draft.EventID == event.ID && draft.Kind == noticeClosed {
							result = ClosureResult{Event: event, NoticeDraft: draft, Calendar: calendarViewForState(*state)}
							return false, nil
						}
					}
				}
			}
			return false, ErrNotFound
		}
		if conflicts := calendarClosureConflict(state.Calendar, normalized.Date); len(conflicts) > 0 {
			return false, &ClashError{Code: "calendar_conflict", Conflicts: conflicts}
		}
		event := CalendarEvent{
			ID: newID(), Title: "School closed", Kind: kindClosure,
			StartDate: normalized.Date, EndDate: normalized.Date, Details: normalized.Reason,
		}
		draft := NoticeDraft{
			ID: newID(), Kind: noticeClosed, EventID: event.ID, CreatedAt: now,
			Title:  fmt.Sprintf("School closure on %s", normalized.Date),
			BodyEn: fmt.Sprintf("The school will remain closed on %s due to %s.", normalized.Date, normalized.Reason),
			BodyUr: fmt.Sprintf("اسکول %s کو %s کی وجہ سے بند رہے گا۔", normalized.Date, normalized.Reason),
		}
		state.Calendar.Events = append(state.Calendar.Events, event)
		state.NoticeDrafts = append(state.NoticeDrafts, draft)
		state.Operations[operation] = OperationRecord{Kind: "calendar_closure", Hash: hash, ResultID: event.ID}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "calendar.closure_added", Actor: actor, At: now, Detail: "date=" + normalized.Date,
		})
		result = ClosureResult{Event: event, NoticeDraft: draft, Calendar: calendarViewForState(*state)}
		return true, nil
	})
	if err != nil {
		return ClosureResult{}, err
	}
	if s.Dispatcher != nil {
		dispatches, dispatchErr := s.dispatchDrafts(ctx, tenant, branch, []NoticeDraft{result.NoticeDraft})
		result.NoticeDispatches = dispatches
		if dispatchErr != nil {
			return result, dispatchErr
		}
	}
	return result, nil
}

// Assessments returns the assessment planner view.
func (s *Service) Assessments(ctx context.Context, tenantID, branchID string) (AssessmentView, error) {
	if err := s.requireStore(); err != nil {
		return AssessmentView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return AssessmentView{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return AssessmentView{}, err
	}
	ensureState(&state)
	return assessmentViewForState(state), nil
}

// SaveAssessments validates weights, datesheet clashes and saves the planner.
func (s *Service) SaveAssessments(ctx context.Context, tenantID, branchID, actorID string, in AssessmentsInput) (AssessmentView, error) {
	if err := s.requireStore(); err != nil {
		return AssessmentView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return AssessmentView{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return AssessmentView{}, err
	}
	operation := strings.TrimSpace(in.OperationID)
	if operation == "" || len(operation) > 200 {
		return AssessmentView{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	cycles, err := normalizeAssessments(in.Cycles)
	if err != nil {
		return AssessmentView{}, err
	}
	hash := assessmentHash(cycles)
	var view AssessmentView
	var saved []NoticeDraft
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if existing, ok := state.Operations[operation]; ok {
			if existing.Kind != "assessments_save" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			view = assessmentViewForState(*state)
			return false, nil
		}
		if conflicts := assessmentConflicts(cycles); len(conflicts) > 0 {
			return false, &ClashError{Code: "assessment_conflict", Conflicts: conflicts}
		}
		seenIDs := map[string]bool{}
		for i := range cycles {
			if cycles[i].ID == "" || seenIDs[cycles[i].ID] {
				cycles[i].ID = newID()
			}
			seenIDs[cycles[i].ID] = true
		}
		state.Assessments = cycles
		kept := make([]NoticeDraft, 0, len(state.NoticeDrafts))
		previous := map[string]NoticeDraft{}
		for _, draft := range state.NoticeDrafts {
			if draft.Kind != noticeAssess {
				kept = append(kept, draft)
				continue
			}
			previous[draft.CycleID+"|"+draft.ClassLabel] = draft
		}
		notices := assessmentNotices(cycles, now)
		for i := range notices {
			key := notices[i].CycleID + "|" + notices[i].ClassLabel
			if old, ok := previous[key]; ok && old.Title == notices[i].Title &&
				old.BodyEn == notices[i].BodyEn && old.BodyUr == notices[i].BodyUr {
				notices[i].ID = old.ID
				notices[i].CreatedAt = old.CreatedAt
			}
		}
		state.NoticeDrafts = append(kept, notices...)
		saved = notices
		state.Operations[operation] = OperationRecord{Kind: "assessments_save", Hash: hash, ResultID: fmt.Sprintf("%d", len(cycles))}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "assessments.saved", Actor: actor, At: now,
			Detail: fmt.Sprintf("cycles=%d papers=%d", len(cycles), countPapers(cycles)),
		})
		view = assessmentViewForState(*state)
		return true, nil
	})
	if err != nil {
		return AssessmentView{}, err
	}
	if s.Dispatcher != nil {
		drafts := saved
		if drafts == nil {
			drafts = view.NoticeDrafts
		}
		dispatches, dispatchErr := s.dispatchDrafts(ctx, tenant, branch, drafts)
		view.NoticeDispatches = dispatches
		if dispatchErr != nil {
			return view, dispatchErr
		}
	}
	return view, nil
}

func countPapers(cycles []AssessmentCycle) int {
	total := 0
	for _, cycle := range cycles {
		total += len(cycle.Papers)
	}
	return total
}

// CalendarICS resolves a subscription token inside its branch context and
// returns a valid ICS payload. A wrong token is indistinguishable from missing.
func (s *Service) CalendarICS(ctx context.Context, token string) (string, error) {
	if err := s.requireStore(); err != nil {
		return "", err
	}
	tenant, branch, ok := parseCalendarToken(token)
	if !ok {
		return "", ErrNotFound
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return "", err
	}
	if strings.TrimSpace(state.CalendarToken) == "" ||
		subtle.ConstantTimeCompare([]byte(state.CalendarToken), []byte(strings.TrimSpace(token))) != 1 {
		return "", ErrNotFound
	}
	ensureState(&state)
	return BuildICS(state.Calendar), nil
}
