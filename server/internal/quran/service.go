package quran

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists the branch Quran document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies Quran and Hifz rules over a Store.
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

func workloadOf(state *State) []QariLoad {
	counts := map[string]int{}
	for _, item := range state.Assignments {
		if item.Active {
			counts[item.QariID]++
		}
	}
	ids := make([]string, 0, len(counts))
	for id := range counts {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	out := make([]QariLoad, 0, len(ids))
	for _, id := range ids {
		out = append(out, QariLoad{QariID: id, ActiveStudents: counts[id]})
	}
	return out
}

func activeAssignment(state *State, studentID string) *Assignment {
	for i := range state.Assignments {
		if state.Assignments[i].StudentID == studentID && state.Assignments[i].Active {
			return &state.Assignments[i]
		}
	}
	return nil
}

// RecordLog appends a daily sabaq, sabqi or manzil entry idempotently.
func (s *Service) RecordLog(ctx context.Context, tenantID, branchID, actorID string, in LogInput) (LogEntry, error) {
	if err := s.requireStore(); err != nil {
		return LogEntry{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return LogEntry{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return LogEntry{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return LogEntry{}, err
	}
	in.StudentID = strings.TrimSpace(in.StudentID)
	in.Track = strings.ToLower(strings.TrimSpace(in.Track))
	in.Kind = strings.ToLower(strings.TrimSpace(in.Kind))
	in.Portion = strings.TrimSpace(in.Portion)
	in.TajweedRemark = strings.TrimSpace(in.TajweedRemark)
	in.QariID = strings.TrimSpace(in.QariID)
	in.EntryDate = strings.TrimSpace(in.EntryDate)
	if in.StudentID == "" || len(in.StudentID) > 100 || in.Portion == "" || len(in.Portion) > 120 {
		return LogEntry{}, fmt.Errorf("%w: studentId and portion are required", ErrInvalid)
	}
	if in.Track != TrackNazra && in.Track != TrackHifz {
		return LogEntry{}, fmt.Errorf("%w: track must be nazra or hifz", ErrInvalid)
	}
	if in.Kind != KindSabaq && in.Kind != KindSabqi && in.Kind != KindManzil {
		return LogEntry{}, fmt.Errorf("%w: kind must be sabaq, sabqi or manzil", ErrInvalid)
	}
	if in.Para < 0 || in.Para > 30 || in.Ruku < 0 || in.Ruku > 600 {
		return LogEntry{}, fmt.Errorf("%w: para or ruku is out of range", ErrInvalid)
	}
	if len(in.ArabicText) > 8000 || len(in.TajweedRemark) > 500 {
		return LogEntry{}, fmt.Errorf("%w: arabicText or tajweedRemark is too long", ErrInvalid)
	}
	if in.EntryDate != "" && !validDate(in.EntryDate) {
		return LogEntry{}, fmt.Errorf("%w: entryDate must be YYYY-MM-DD", ErrInvalid)
	}
	// Leading and trailing space is trimmed, but diacritics inside the text are kept as sent.
	in.ArabicText = strings.Trim(in.ArabicText, " \t\r\n")
	hash := hashOf(struct {
		StudentID, Track, Kind, Portion, EntryDate, ArabicText, TajweedRemark, QariID string
		Para, Ruku                                                                    int
	}{in.StudentID, in.Track, in.Kind, in.Portion, in.EntryDate, in.ArabicText, in.TajweedRemark, in.QariID, in.Para, in.Ruku})
	var out LogEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "log_record", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Logs {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		entryDate := in.EntryDate
		if entryDate == "" {
			entryDate = dateOf(now)
		}
		// One portion per kind per day is recorded once; a retry with a new
		// operation id must not double count the same daily entry.
		for _, item := range state.Logs {
			if item.StudentID == in.StudentID && item.Kind == in.Kind && item.Portion == in.Portion && item.EntryDate == entryDate {
				return false, &RuleError{Code: "duplicate_log", Message: "This portion is already recorded for that day and kind."}
			}
		}
		qari := in.QariID
		if qari == "" {
			if active := activeAssignment(state, in.StudentID); active != nil {
				qari = active.QariID
			}
		}
		if qari == "" {
			return false, &RuleError{Code: "assignment_missing", Message: "Assign the student to a Qari or name the Qari on the entry."}
		}
		out = LogEntry{
			ID: newID(), OperationID: op, StudentID: in.StudentID, Track: in.Track, Kind: in.Kind,
			Portion: in.Portion, Para: in.Para, Ruku: in.Ruku, ArabicText: in.ArabicText,
			TajweedRemark: in.TajweedRemark, QariID: qari, EntryDate: entryDate,
			RecordedBy: actor, RecordedAt: now,
		}
		state.Logs = append(state.Logs, out)
		remember(state, op, "log_record", hash, out.ID)
		addAudit(state, actor, "quran.log_recorded", "", fmt.Sprintf("student=%s kind=%s portion=%s", in.StudentID, in.Kind, in.Portion), now)
		return true, nil
	})
	if err != nil {
		return LogEntry{}, err
	}
	return out, nil
}

// AssignQari moves a student to a Qari, keeping history and carrying revision plans.
func (s *Service) AssignQari(ctx context.Context, tenantID, branchID, actorID string, in AssignInput) (AssignmentResult, error) {
	if err := s.requireStore(); err != nil {
		return AssignmentResult{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return AssignmentResult{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return AssignmentResult{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return AssignmentResult{}, err
	}
	in.StudentID = strings.TrimSpace(in.StudentID)
	in.QariID = strings.TrimSpace(in.QariID)
	in.Track = strings.ToLower(strings.TrimSpace(in.Track))
	in.Reason = strings.TrimSpace(in.Reason)
	if in.StudentID == "" || len(in.StudentID) > 100 {
		return AssignmentResult{}, fmt.Errorf("%w: studentId is required", ErrInvalid)
	}
	if in.Track == "" {
		in.Track = TrackHifz
	}
	if in.Track != TrackNazra && in.Track != TrackHifz {
		return AssignmentResult{}, fmt.Errorf("%w: track must be nazra or hifz", ErrInvalid)
	}
	if len(in.Reason) > 500 {
		return AssignmentResult{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(struct{ StudentID, QariID, Track, Reason string }{in.StudentID, in.QariID, in.Track, in.Reason})
	var result AssignmentResult
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "qari_assign", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Assignments {
				if item.ID == record.ResultID {
					result = AssignmentResult{Assignment: item, Workloads: workloadOf(state)}
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		qari := in.QariID
		if qari == "" {
			// Balanced auto-assignment: pick the least loaded known Qari.
			loads := workloadOf(state)
			if len(loads) == 0 {
				return false, fmt.Errorf("%w: qariId is required for the first assignment", ErrInvalid)
			}
			qari = loads[0].QariID
			lowest := loads[0].ActiveStudents
			for _, load := range loads[1:] {
				if load.ActiveStudents < lowest {
					qari, lowest = load.QariID, load.ActiveStudents
				}
			}
		}
		if previous := activeAssignment(state, in.StudentID); previous != nil {
			if previous.QariID == qari {
				refused = &RuleError{Code: "same_qari", Message: "The student is already assigned to this Qari."}
				return false, nil
			}
			previous.Active = false
			previous.ToDate = dateOf(now)
		}
		assignment := Assignment{
			ID: newID(), StudentID: in.StudentID, QariID: qari, Track: in.Track,
			FromDate: dateOf(now), Active: true, Reason: in.Reason, AssignedBy: actor, AssignedAt: now,
		}
		state.Assignments = append(state.Assignments, assignment)
		// Substitution continuity: active revision plans move to the new Qari.
		for i := range state.Revisions {
			if state.Revisions[i].StudentID == in.StudentID {
				state.Revisions[i].QariID = qari
				state.Revisions[i].UpdatedAt = now
			}
		}
		remember(state, op, "qari_assign", hash, assignment.ID)
		addAudit(state, actor, "quran.qari_assigned", in.Reason, fmt.Sprintf("student=%s qari=%s", in.StudentID, qari), now)
		result = AssignmentResult{Assignment: assignment, Workloads: workloadOf(state)}
		return true, nil
	})
	if err != nil {
		return AssignmentResult{}, err
	}
	if refused != nil {
		return AssignmentResult{}, refused
	}
	return result, nil
}

// SaveRevision creates a Murajaat revision cycle for a memorised portion.
func (s *Service) SaveRevision(ctx context.Context, tenantID, branchID, actorID string, in RevisionInput) (RevisionItem, error) {
	if err := s.requireStore(); err != nil {
		return RevisionItem{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return RevisionItem{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return RevisionItem{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return RevisionItem{}, err
	}
	in.StudentID = strings.TrimSpace(in.StudentID)
	in.Portion = strings.TrimSpace(in.Portion)
	in.ArabicText = strings.Trim(in.ArabicText, " \t\r\n")
	in.StartDate = strings.TrimSpace(in.StartDate)
	if in.StudentID == "" || in.Portion == "" || len(in.Portion) > 120 {
		return RevisionItem{}, fmt.Errorf("%w: studentId and portion are required", ErrInvalid)
	}
	if in.CycleDays < 1 || in.CycleDays > 60 {
		return RevisionItem{}, fmt.Errorf("%w: cycleDays must be between 1 and 60", ErrInvalid)
	}
	if in.StartDate != "" && !validDate(in.StartDate) {
		return RevisionItem{}, fmt.Errorf("%w: startDate must be YYYY-MM-DD", ErrInvalid)
	}
	if len(in.ArabicText) > 8000 {
		return RevisionItem{}, fmt.Errorf("%w: arabicText is too long", ErrInvalid)
	}
	hash := hashOf(in)
	var out RevisionItem
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "revision_save", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Revisions {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		qari := ""
		if active := activeAssignment(state, in.StudentID); active != nil {
			qari = active.QariID
		}
		if qari == "" {
			refused = &RuleError{Code: "assignment_missing", Message: "Assign the student to a Qari before planning revision."}
			return false, nil
		}
		for _, item := range state.Revisions {
			if item.StudentID == in.StudentID && item.Portion == in.Portion && item.Status != StatusMastered {
				refused = &RuleError{Code: "revision_exists", Message: "This portion already has an active revision plan."}
				return false, nil
			}
		}
		start := in.StartDate
		if start == "" {
			start = dateOf(now)
		}
		out = RevisionItem{
			ID: newID(), StudentID: in.StudentID, QariID: qari, Portion: in.Portion,
			ArabicText: in.ArabicText, CycleDays: in.CycleDays, DueDate: start,
			Status: StatusScheduled, CreatedBy: actor, CreatedAt: now, UpdatedAt: now,
		}
		state.Revisions = append(state.Revisions, out)
		remember(state, op, "revision_save", hash, out.ID)
		addAudit(state, actor, "quran.revision_planned", "", fmt.Sprintf("student=%s portion=%s cycle=%d", in.StudentID, in.Portion, in.CycleDays), now)
		return true, nil
	})
	if err != nil {
		return RevisionItem{}, err
	}
	if refused != nil {
		return RevisionItem{}, refused
	}
	return out, nil
}

// ReviewRevision records a revision attempt. Weak passages shorten the cycle.
func (s *Service) ReviewRevision(ctx context.Context, tenantID, branchID, actorID, revisionID string, in ReviewInput) (RevisionItem, error) {
	if err := s.requireStore(); err != nil {
		return RevisionItem{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return RevisionItem{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return RevisionItem{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return RevisionItem{}, err
	}
	result := strings.ToLower(strings.TrimSpace(in.Result))
	if result != ResultStrong && result != ResultWeak {
		return RevisionItem{}, fmt.Errorf("%w: result must be strong or weak", ErrInvalid)
	}
	revisionID = strings.TrimSpace(revisionID)
	reason := strings.TrimSpace(in.Reason)
	if reason != "" && len(reason) > 500 {
		return RevisionItem{}, fmt.Errorf("%w: reason is too long", ErrInvalid)
	}
	hash := hashOf(struct{ RevisionID, Result, Reason string }{revisionID, result, reason})
	var out RevisionItem
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "revision_review", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Revisions {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var target *RevisionItem
		for i := range state.Revisions {
			if state.Revisions[i].ID == revisionID {
				target = &state.Revisions[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if target.Status == StatusMastered {
			refused = &RuleError{Code: "revision_mastered", Message: "This portion is already mastered."}
			return false, nil
		}
		today := dateOf(now)
		if result == ResultWeak {
			// Weak-passage reinforcement: shorter cycle and more frequent review.
			target.WeakCount++
			target.Strength = maxInt(0, target.Strength-1)
			target.CycleDays = maxInt(1, target.CycleDays/2)
			target.Status = StatusScheduled
			target.DueDate = addDays(today, target.CycleDays)
		} else {
			target.Strength++
			if target.Strength >= 5 {
				target.Status = StatusMastered
			} else {
				if target.Strength%2 == 0 {
					target.CycleDays = minInt(60, target.CycleDays*2)
				}
				target.DueDate = addDays(today, target.CycleDays)
			}
		}
		target.LastReviewedAt = &now
		target.UpdatedAt = now
		remember(state, op, "revision_review", hash, target.ID)
		addAudit(state, actor, "quran.revision_reviewed", reason, fmt.Sprintf("revision=%s result=%s due=%s", target.ID, result, target.DueDate), now)
		out = *target
		return true, nil
	})
	if err != nil {
		return RevisionItem{}, err
	}
	if refused != nil {
		return RevisionItem{}, refused
	}
	return out, nil
}

// SetParentPolicy stores the school-approved parent visibility level.
func (s *Service) SetParentPolicy(ctx context.Context, tenantID, branchID, actorID string, in ParentPolicyInput) (ParentPolicy, error) {
	if err := s.requireStore(); err != nil {
		return ParentPolicy{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ParentPolicy{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ParentPolicy{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ParentPolicy{}, err
	}
	visibility := strings.ToLower(strings.TrimSpace(in.Visibility))
	if visibility != VisibilityOff && visibility != VisibilitySummary && visibility != VisibilityDetailed {
		return ParentPolicy{}, fmt.Errorf("%w: visibility must be off, summary or detailed", ErrInvalid)
	}
	in.Visibility = visibility
	hash := hashOf(in)
	var out ParentPolicy
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		_, replayed, err := replay(state, op, "parent_policy", hash)
		if err != nil {
			return false, err
		}
		if replayed {
			out = state.ParentPolicy
			return false, nil
		}
		state.ParentPolicy = ParentPolicy{Visibility: visibility, ShowRemarks: in.ShowRemarks}
		remember(state, op, "parent_policy", hash, "parent_policy")
		addAudit(state, actor, "quran.parent_policy", "", "visibility="+visibility, now)
		out = state.ParentPolicy
		return true, nil
	})
	if err != nil {
		return ParentPolicy{}, err
	}
	return out, nil
}

func sortLogs(logs []LogEntry) []LogEntry {
	out := append([]LogEntry{}, logs...)
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].EntryDate != out[j].EntryDate {
			return out[i].EntryDate < out[j].EntryDate
		}
		return out[i].RecordedAt.Before(out[j].RecordedAt)
	})
	return out
}

func progressOf(state *State, studentID, today string) Progress {
	progress := Progress{
		StudentID: studentID, WeakPassages: []string{}, Portions: []PortionProgress{},
	}
	byPortion := map[string]*PortionProgress{}
	streakDays := map[string]bool{}
	for _, item := range state.Logs {
		if item.StudentID != studentID {
			continue
		}
		if progress.Track == "" {
			progress.Track = item.Track
		}
		switch item.Kind {
		case KindSabaq:
			progress.SabaqCount++
		case KindSabqi:
			progress.SabqiCount++
		case KindManzil:
			progress.ManzilCount++
		}
		entry, ok := byPortion[item.Portion]
		if !ok {
			entry = &PortionProgress{Portion: item.Portion}
			byPortion[item.Portion] = entry
		}
		entry.Para, entry.Ruku = item.Para, item.Ruku
		entry.LastKind, entry.LastDate = item.Kind, item.EntryDate
		entry.ArabicText, entry.TajweedRemark = item.ArabicText, item.TajweedRemark
		if item.Kind == KindSabaq {
			entry.HasSabaq = true
			entry.NeedsSabqi = true
			entry.NeedsManzil = true
		}
		if item.Kind == KindSabqi || item.Kind == KindManzil {
			entry.NeedsSabqi = false
		}
		if item.Kind == KindManzil {
			entry.NeedsManzil = false
		}
		streakDays[item.EntryDate] = true
		if item.TajweedRemark != "" && progress.LatestRemark == "" {
			progress.LatestRemark = item.TajweedRemark
		}
	}
	covered := 0
	for _, portion := range byPortion {
		progress.Portions = append(progress.Portions, *portion)
		// Revision debt: a memorised portion logged as sabaq that has no later
		// sabqi or manzil record. Counting distinct portions means retries are
		// never double counted.
		if portion.HasSabaq && portion.NeedsSabqi {
			progress.RevisionDebt++
		}
		if !portion.NeedsSabqi {
			covered++
		}
	}
	sort.Slice(progress.Portions, func(i, j int) bool { return progress.Portions[i].Portion < progress.Portions[j].Portion })
	for _, item := range state.Revisions {
		if item.StudentID != studentID || item.Status == StatusMastered {
			continue
		}
		if item.DueDate <= today {
			progress.RevisionDue++
		}
		if item.WeakCount > 0 && !contains(progress.WeakPassages, item.Portion) {
			progress.WeakPassages = append(progress.WeakPassages, item.Portion)
		}
	}
	sort.Strings(progress.WeakPassages)
	if len(progress.Portions) > 0 {
		progress.ProgressPct = covered * 100 / len(progress.Portions)
		// Streak: consecutive days with an entry, ending today or the latest day.
		latest := today
		if !streakDays[latest] {
			latest = ""
			for day := range streakDays {
				if day > latest {
					latest = day
				}
			}
		}
		if latest != "" && daysBetween(latest, today) <= 1 {
			streak := 0
			for day := latest; streakDays[day]; day = addDays(day, -1) {
				streak++
			}
			progress.StreakDays = streak
		}
	}
	return progress
}

func contains(items []string, want string) bool {
	for _, item := range items {
		if item == want {
			return true
		}
	}
	return false
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

// StudentProgress returns the full progress view for one student.
func (s *Service) StudentProgress(ctx context.Context, tenantID, branchID, studentID string) (Progress, error) {
	if err := s.requireStore(); err != nil {
		return Progress{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Progress{}, err
	}
	studentID = strings.TrimSpace(studentID)
	if studentID == "" {
		return Progress{}, fmt.Errorf("%w: studentId is required", ErrInvalid)
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Progress{}, err
	}
	ensureState(&state)
	return progressOf(&state, studentID, dateOf(s.now())), nil
}

// ParentView returns the parent summary trimmed to the school-approved level.
func (s *Service) ParentView(ctx context.Context, tenantID, branchID, studentID string) (ParentView, error) {
	if err := s.requireStore(); err != nil {
		return ParentView{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ParentView{}, err
	}
	studentID = strings.TrimSpace(studentID)
	if studentID == "" {
		return ParentView{}, fmt.Errorf("%w: studentId is required", ErrInvalid)
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return ParentView{}, err
	}
	ensureState(&state)
	progress := progressOf(&state, studentID, dateOf(s.now()))
	policy := state.ParentPolicy
	view := ParentView{StudentID: studentID, Visibility: policy.Visibility}
	switch policy.Visibility {
	case VisibilityOff:
		return view, nil
	case VisibilityDetailed:
		view.Visible = true
		view.Track, view.ProgressPercent = progress.Track, progress.ProgressPct
		view.StreakDays = progress.StreakDays
		view.SabaqCount, view.SabqiCount, view.ManzilCount = progress.SabaqCount, progress.SabqiCount, progress.ManzilCount
		view.RevisionDebt = progress.RevisionDebt
		if policy.ShowRemarks {
			view.Remark = progress.LatestRemark
		}
		for _, item := range sortLogs(state.Logs) {
			if item.StudentID == studentID {
				view.Logs = append(view.Logs, item)
			}
		}
		for _, item := range state.Revisions {
			if item.StudentID == studentID {
				view.Revisions = append(view.Revisions, item)
			}
		}
	default:
		view.Visible = true
		view.Track, view.ProgressPercent = progress.Track, progress.ProgressPct
		view.StreakDays = progress.StreakDays
		view.SabaqCount, view.SabqiCount, view.ManzilCount = progress.SabaqCount, progress.SabqiCount, progress.ManzilCount
		view.RevisionDebt = progress.RevisionDebt
		if policy.ShowRemarks {
			view.Remark = progress.LatestRemark
		}
	}
	return view, nil
}

// Overview returns the branch Quran view.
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
		Logs: sortLogs(state.Logs), Assignments: state.Assignments, Workloads: workloadOf(&state),
		Revisions: state.Revisions, ParentPolicy: state.ParentPolicy, AuditCount: len(state.Audit),
	}, nil
}
