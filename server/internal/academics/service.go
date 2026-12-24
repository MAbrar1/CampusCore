package academics

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

const (
	// DailyHomeworkLimit is the most homework posts one class may have due on
	// one day before the load warning appears.
	DailyHomeworkLimit = 3
	// ReminderWindowDays includes posts due in the next three days plus overdue
	// posts.
	ReminderWindowDays = 3
)

// Store persists the branch academics document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies the academics rules over a Store.
type Service struct {
	Store           Store
	Now             func() time.Time
	VerificationTTL time.Duration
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

// update loads, applies and saves the branch document. A conflict reloads and
// reapplies up to three times so a concurrent idempotent retry can replay
// instead of failing. A no-op apply does not bump the version.
func (s *Service) update(ctx context.Context, tenant, branch, actor string, apply func(*State, time.Time) (bool, error)) (State, error) {
	for attempt := 0; attempt < 3; attempt++ {
		state, err := s.Store.Load(ctx, tenant, branch)
		if err != nil {
			return State{}, err
		}
		ensureGrading(&state)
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

// Grading returns the active scheme and every preset.
func (s *Service) Grading(ctx context.Context, tenantID, branchID string) (GradingView, error) {
	if err := s.requireStore(); err != nil {
		return GradingView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return GradingView{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return GradingView{}, err
	}
	ensureGrading(&state)
	return GradingView{Config: state.Grading, Presets: Presets()}, nil
}

// SaveGrading saves a preset or edited bands. When operationId matches an
// earlier save with the same payload, the saved scheme is returned unchanged.
func (s *Service) SaveGrading(ctx context.Context, tenantID, branchID, actorID string, in GradingInput) (GradingView, error) {
	if err := s.requireStore(); err != nil {
		return GradingView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return GradingView{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return GradingView{}, err
	}
	config, err := validateGrading(in.Preset, in.Scale, in.Bands)
	if err != nil {
		return GradingView{}, err
	}
	config.UpdatedBy = actor
	operation := strings.TrimSpace(in.OperationID)
	hash := gradingHash(config)
	var view GradingView
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if operation != "" {
			if existing, ok := state.Operations[operation]; ok {
				if existing.Kind != "grading" || existing.Hash != hash {
					return false, ErrOperationConflict
				}
				view = GradingView{Config: state.Grading, Presets: Presets()}
				return false, nil
			}
		}
		config.UpdatedAt = now
		state.Grading = config
		if operation != "" {
			state.Operations[operation] = OperationRecord{Kind: "grading", Hash: hash, ResultID: config.Preset}
		}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "grading.saved", Actor: actor, At: now, Detail: "preset=" + config.Preset,
		})
		view = GradingView{Config: state.Grading, Presets: Presets()}
		return true, nil
	})
	if err != nil {
		return GradingView{}, err
	}
	return view, nil
}

// PreviewGrade computes a grade from a percentage or marks with the branch's
// saved scheme. It does not mutate state.
func (s *Service) PreviewGrade(ctx context.Context, tenantID, branchID string, in PreviewInput) (GradePreview, error) {
	if err := s.requireStore(); err != nil {
		return GradePreview{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return GradePreview{}, err
	}
	pct := in.PercentageX100
	if in.MarksX100 != nil || in.MaxMarksX100 != nil {
		if in.MarksX100 == nil || in.MaxMarksX100 == nil || *in.MaxMarksX100 <= 0 || *in.MarksX100 < 0 {
			return GradePreview{}, fmt.Errorf("%w: marksX100 and maxMarksX100 must be a valid pair", ErrInvalid)
		}
		if *in.MarksX100 > *in.MaxMarksX100 {
			return GradePreview{}, fmt.Errorf("%w: marksX100 cannot exceed maxMarksX100", ErrInvalid)
		}
		pct = percentageX100(*in.MarksX100, *in.MaxMarksX100)
	}
	if pct < 0 || pct > 10000 {
		return GradePreview{}, fmt.Errorf("%w: percentageX100 must be between 0 and 10000", ErrInvalid)
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return GradePreview{}, err
	}
	ensureGrading(&state)
	band := gradeFor(state.Grading, pct)
	return GradePreview{
		PercentageX100: pct, Grade: band.Grade, GpaX100: band.GpaX100,
		Preset: state.Grading.Preset, Scale: state.Grading.Scale,
	}, nil
}

// PostDiary stores one diary or homework post. An offline retry with the same
// operationId and payload returns the stored entry without a duplicate.
func (s *Service) PostDiary(ctx context.Context, tenantID, branchID, actorID string, in DiaryInput) (DiaryEntry, error) {
	if err := s.requireStore(); err != nil {
		return DiaryEntry{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return DiaryEntry{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return DiaryEntry{}, err
	}
	normalized, err := normalizeDiaryInput(in)
	if err != nil {
		return DiaryEntry{}, err
	}
	hash := diaryHash(normalized)
	var entry DiaryEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if existing, ok := state.Operations[normalized.OperationID]; ok {
			if existing.Kind != "diary" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			for _, stored := range state.Diary {
				if stored.ID == existing.ResultID {
					entry = cloneDiaryEntry(stored)
					return false, nil
				}
			}
			return false, fmt.Errorf("%w: diary replay target is missing", ErrConflict)
		}
		entry = DiaryEntry{
			ID: newID(), ClassLabel: normalized.ClassLabel, Subject: normalized.Subject,
			Title: normalized.Title, Body: normalized.Body, DueDate: normalized.DueDate,
			Attachments:  append([]string(nil), normalized.Attachments...),
			VoiceNoteRef: normalized.VoiceNoteRef, PostedBy: actor, PostedAt: now,
			OperationID: normalized.OperationID, Reads: []DiaryRead{},
		}
		state.Diary = append(state.Diary, entry)
		state.Operations[normalized.OperationID] = OperationRecord{
			Kind: "diary", Hash: hash, ResultID: entry.ID,
		}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "diary.posted", Actor: actor, At: now, Detail: "class=" + normalized.ClassLabel,
		})
		entry.Attachments = append([]string(nil), entry.Attachments...)
		entry.Reads = []DiaryRead{}
		return true, nil
	})
	if err != nil {
		return DiaryEntry{}, err
	}
	return entry, nil
}

func cloneDiaryEntry(entry DiaryEntry) DiaryEntry {
	entry.Attachments = append([]string{}, entry.Attachments...)
	entry.Reads = append([]DiaryRead{}, entry.Reads...)
	return entry
}

// ListDiary returns diary entries newest first, optionally for one class.
func (s *Service) ListDiary(ctx context.Context, tenantID, branchID, classLabel string) ([]DiaryEntry, error) {
	page, err := s.ListDiaryPage(ctx, tenantID, branchID, classLabel)
	if err != nil {
		return nil, err
	}
	return page.Items, nil
}

// ListDiaryPage returns diary entries plus daily homework-load warnings.
func (s *Service) ListDiaryPage(ctx context.Context, tenantID, branchID, classLabel string) (DiaryPage, error) {
	if err := s.requireStore(); err != nil {
		return DiaryPage{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return DiaryPage{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return DiaryPage{}, err
	}
	filter := strings.TrimSpace(classLabel)
	items := make([]DiaryEntry, 0, len(state.Diary))
	for _, entry := range state.Diary {
		if filter != "" && !strings.EqualFold(entry.ClassLabel, filter) {
			continue
		}
		items = append(items, cloneDiaryEntry(entry))
	}
	sort.SliceStable(items, func(i, j int) bool {
		if !items[i].PostedAt.Equal(items[j].PostedAt) {
			return items[i].PostedAt.After(items[j].PostedAt)
		}
		return items[i].ID < items[j].ID
	})
	return DiaryPage{Items: items, LoadWarnings: diaryLoadWarnings(items, DailyHomeworkLimit)}, nil
}

func diaryLoadWarnings(entries []DiaryEntry, limit int) []HomeworkLoadWarning {
	if limit <= 0 {
		return []HomeworkLoadWarning{}
	}
	type group struct {
		classLabel string
		dueDate    string
	}
	counts := map[group]int{}
	for _, entry := range entries {
		dueDate := strings.TrimSpace(entry.DueDate)
		if dueDate == "" {
			continue
		}
		counts[group{classLabel: entry.ClassLabel, dueDate: dueDate}]++
	}
	warnings := make([]HomeworkLoadWarning, 0)
	for key, count := range counts {
		if count <= limit {
			continue
		}
		warnings = append(warnings, HomeworkLoadWarning{
			ClassLabel: key.classLabel, DueDate: key.dueDate, Count: count, Limit: limit,
			Message: fmt.Sprintf("%s has %d homework posts due on %s (limit %d).", key.classLabel, count, key.dueDate, limit),
		})
	}
	sort.SliceStable(warnings, func(i, j int) bool {
		if warnings[i].DueDate != warnings[j].DueDate {
			return warnings[i].DueDate < warnings[j].DueDate
		}
		return warnings[i].ClassLabel < warnings[j].ClassLabel
	})
	return warnings
}

// MarkDiaryRead records one child's read receipt idempotently. A replay with
// the same operation id and payload returns the stored entry; the same child
// cannot create a second read row.
func (s *Service) MarkDiaryRead(ctx context.Context, tenantID, branchID, actorID, entryID string, in DiaryReadInput) (DiaryEntry, error) {
	if err := s.requireStore(); err != nil {
		return DiaryEntry{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return DiaryEntry{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return DiaryEntry{}, err
	}
	entryID = strings.TrimSpace(entryID)
	studentID := strings.TrimSpace(in.StudentID)
	operation := strings.TrimSpace(in.OperationID)
	if entryID == "" || len(entryID) > 200 {
		return DiaryEntry{}, fmt.Errorf("%w: diary entry id is required", ErrInvalid)
	}
	if studentID == "" || len(studentID) > 100 {
		return DiaryEntry{}, fmt.Errorf("%w: studentId is required", ErrInvalid)
	}
	if operation == "" || len(operation) > 200 {
		return DiaryEntry{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	hash := hashOf(struct {
		EntryID   string `json:"entryId"`
		StudentID string `json:"studentId"`
	}{entryID, studentID})
	var result DiaryEntry
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		index := -1
		for i, entry := range state.Diary {
			if entry.ID == entryID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, fmt.Errorf("%w: diary entry %s", ErrNotFound, entryID)
		}
		if existing, ok := state.Operations[operation]; ok {
			if existing.Kind != "diary_read" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			result = cloneDiaryEntry(state.Diary[index])
			return false, nil
		}
		entry := &state.Diary[index]
		for _, read := range entry.Reads {
			if read.StudentID == studentID {
				state.Operations[operation] = OperationRecord{Kind: "diary_read", Hash: hash, ResultID: entryID}
				result = cloneDiaryEntry(*entry)
				return true, nil
			}
		}
		entry.Reads = append(entry.Reads, DiaryRead{StudentID: studentID, ReadAt: now, ReadBy: actor})
		state.Operations[operation] = OperationRecord{Kind: "diary_read", Hash: hash, ResultID: entryID}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "diary.read", Actor: actor, At: now, Detail: "class=" + entry.ClassLabel,
		})
		result = cloneDiaryEntry(*entry)
		return true, nil
	})
	if err != nil {
		return DiaryEntry{}, err
	}
	return result, nil
}

// DiaryReminders lists overdue posts and posts due within the reminder window.
// The date defaults to today in UTC when empty.
func (s *Service) DiaryReminders(ctx context.Context, tenantID, branchID, date string) ([]DiaryReminder, error) {
	if err := s.requireStore(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return nil, err
	}
	day := strings.TrimSpace(date)
	if day == "" {
		day = s.now().Format(dateLayout)
	}
	today, err := time.Parse(dateLayout, day)
	if err != nil {
		return nil, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return nil, err
	}
	out := make([]DiaryReminder, 0)
	for _, entry := range state.Diary {
		dueRaw := strings.TrimSpace(entry.DueDate)
		if dueRaw == "" {
			continue
		}
		due, err := time.Parse(dateLayout, dueRaw)
		if err != nil {
			continue
		}
		days := int(due.Sub(today).Hours() / 24)
		if days > ReminderWindowDays {
			continue
		}
		out = append(out, DiaryReminder{
			ID: entry.ID, ClassLabel: entry.ClassLabel, Subject: entry.Subject,
			Title: entry.Title, DueDate: entry.DueDate, DaysUntilDue: days,
			Overdue: days < 0, ReadCount: len(entry.Reads),
		})
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].DueDate != out[j].DueDate {
			return out[i].DueDate < out[j].DueDate
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

func normalizeTemplate(raw string) (string, error) {
	template := strings.ToLower(strings.TrimSpace(raw))
	if template == "" || template == "default" {
		return "en", nil
	}
	if template != "en" && template != "ur" {
		return "", fmt.Errorf("%w: template must be en or ur", ErrInvalid)
	}
	return template, nil
}

type computedStudent struct {
	input      StudentInput
	subjects   []SubjectResult
	totalMarks int
	maxMarks   int
	percentage int
	grade      GradeBand
	rank       int
}

func computeSubjects(config GradingConfig, subjects []SubjectInput) ([]SubjectResult, int, int, error) {
	if len(subjects) == 0 {
		return nil, 0, 0, fmt.Errorf("%w: every student needs at least one subject", ErrInvalid)
	}
	seen := map[string]bool{}
	results := make([]SubjectResult, 0, len(subjects))
	totalMarks, maxMarks := 0, 0
	for _, subject := range subjects {
		name := strings.TrimSpace(subject.Name)
		if name == "" || len(name) > 100 {
			return nil, 0, 0, fmt.Errorf("%w: every subject needs a name", ErrInvalid)
		}
		key := strings.ToLower(name)
		if seen[key] {
			return nil, 0, 0, fmt.Errorf("%w: subject names must be unique per student", ErrInvalid)
		}
		seen[key] = true
		status, err := normalizeStatus(subject.Status)
		if err != nil {
			return nil, 0, 0, err
		}
		reason := strings.TrimSpace(subject.Reason)
		if len(reason) > 500 {
			return nil, 0, 0, fmt.Errorf("%w: subject reason is too long", ErrInvalid)
		}
		if status != statusPresent {
			if reason == "" {
				return nil, 0, 0, fmt.Errorf("%w: an exempt or absent subject needs a reason", ErrInvalid)
			}
			results = append(results, SubjectResult{
				Name: name, Status: status, Reason: reason,
			})
			continue
		}
		if len(subject.Components) > 0 {
			components := make([]ComponentResult, 0, len(subject.Components))
			weightTotal := 0
			weightPresent := 0
			weightedPct := int64(0)
			firstReason := ""
			anyExempt := false
			for _, component := range subject.Components {
				compName := strings.TrimSpace(component.Name)
				if compName == "" || len(compName) > 100 {
					return nil, 0, 0, fmt.Errorf("%w: every component needs a name", ErrInvalid)
				}
				if component.WeightPercent <= 0 || component.WeightPercent > 100 {
					return nil, 0, 0, fmt.Errorf("%w: component weight must be 1..100", ErrInvalid)
				}
				weightTotal += component.WeightPercent
				compStatus, err := normalizeStatus(component.Status)
				if err != nil {
					return nil, 0, 0, err
				}
				compReason := strings.TrimSpace(component.Reason)
				line := ComponentResult{
					Name: compName, WeightPercent: component.WeightPercent,
					Status: compStatus, Reason: compReason,
				}
				if compStatus == statusPresent {
					if component.MaxMarksX100 <= 0 || component.MarksX100 < 0 || component.MarksX100 > component.MaxMarksX100 {
						return nil, 0, 0, fmt.Errorf("%w: component marks must be between 0 and max marks", ErrInvalid)
					}
					line.MarksX100 = component.MarksX100
					line.MaxMarksX100 = component.MaxMarksX100
					line.PercentageX100 = percentageX100(component.MarksX100, component.MaxMarksX100)
					weightedPct += int64(line.PercentageX100) * int64(component.WeightPercent)
					weightPresent += component.WeightPercent
				} else {
					if compReason == "" {
						return nil, 0, 0, fmt.Errorf("%w: an exempt or absent component needs a reason", ErrInvalid)
					}
					if firstReason == "" {
						firstReason = compReason
					}
					if compStatus == statusExempt {
						anyExempt = true
					}
				}
				components = append(components, line)
			}
			if weightTotal != 100 {
				return nil, 0, 0, fmt.Errorf("%w: component weights must add up to 100", ErrInvalid)
			}
			if weightPresent == 0 {
				status := statusAbsent
				if anyExempt {
					status = statusExempt
				}
				results = append(results, SubjectResult{
					Name: name, Status: status, Reason: firstReason, Components: components,
				})
				continue
			}
			pct := int(roundHalfUp(weightedPct, int64(weightPresent)))
			band := gradeFor(config, pct)
			results = append(results, SubjectResult{
				Name: name, MarksX100: pct, MaxMarksX100: 10000, PercentageX100: pct,
				Grade: band.Grade, GpaX100: band.GpaX100, Status: statusPresent,
				Components: components,
			})
			totalMarks += pct
			maxMarks += 10000
			continue
		}
		if subject.MaxMarksX100 <= 0 || subject.MarksX100 < 0 || subject.MarksX100 > subject.MaxMarksX100 {
			return nil, 0, 0, fmt.Errorf("%w: subject marks must be between 0 and max marks", ErrInvalid)
		}
		pct := percentageX100(subject.MarksX100, subject.MaxMarksX100)
		band := gradeFor(config, pct)
		results = append(results, SubjectResult{
			Name: name, MarksX100: subject.MarksX100, MaxMarksX100: subject.MaxMarksX100,
			PercentageX100: pct, Grade: band.Grade, GpaX100: band.GpaX100, Status: statusPresent,
		})
		totalMarks += subject.MarksX100
		maxMarks += subject.MaxMarksX100
	}
	return results, totalMarks, maxMarks, nil
}

// GenerateReportCards validates the class marks, calculates totals, grades and
// ranks, and stores immutable snapshots with QR verification tokens. Sending
// the same operationId and payload returns the stored cards without duplicates.
func (s *Service) GenerateReportCards(ctx context.Context, tenantID, branchID, actorID string, in GenerateInput) ([]ReportCard, error) {
	if err := s.requireStore(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return nil, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return nil, err
	}
	in.Term = strings.TrimSpace(in.Term)
	in.ClassLabel = strings.TrimSpace(in.ClassLabel)
	in.OperationID = strings.TrimSpace(in.OperationID)
	if in.Term == "" || len(in.Term) > 100 {
		return nil, fmt.Errorf("%w: term is required", ErrInvalid)
	}
	if in.ClassLabel == "" || len(in.ClassLabel) > 100 {
		return nil, fmt.Errorf("%w: classLabel is required", ErrInvalid)
	}
	if in.OperationID == "" || len(in.OperationID) > 200 {
		return nil, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	template, err := normalizeTemplate(in.Template)
	if err != nil {
		return nil, err
	}
	in.Template = template
	if len(in.Students) == 0 || len(in.Students) > 500 {
		return nil, fmt.Errorf("%w: a report card batch needs 1..500 students", ErrInvalid)
	}
	seenStudents := map[string]bool{}
	for i := range in.Students {
		student := &in.Students[i]
		student.StudentID = strings.TrimSpace(student.StudentID)
		student.StudentName = strings.TrimSpace(student.StudentName)
		student.RollNumber = strings.TrimSpace(student.RollNumber)
		student.Remarks = strings.TrimSpace(student.Remarks)
		if student.StudentID == "" || len(student.StudentID) > 100 {
			return nil, fmt.Errorf("%w: every student needs a studentId", ErrInvalid)
		}
		if seenStudents[student.StudentID] {
			return nil, fmt.Errorf("%w: student ids must be unique in a batch", ErrInvalid)
		}
		seenStudents[student.StudentID] = true
		if student.StudentName == "" || len(student.StudentName) > 200 {
			return nil, fmt.Errorf("%w: every student needs a name", ErrInvalid)
		}
		if len(student.RollNumber) > 50 {
			return nil, fmt.Errorf("%w: rollNumber is too long", ErrInvalid)
		}
		if student.AttendancePresent < 0 || student.AttendanceTotal < 0 || student.AttendancePresent > student.AttendanceTotal {
			return nil, fmt.Errorf("%w: attendance values are invalid", ErrInvalid)
		}
		if len(student.Remarks) > 1000 {
			return nil, fmt.Errorf("%w: remarks are too long", ErrInvalid)
		}
	}
	hash := reportHash(in)
	operationID := in.OperationID
	var cards []ReportCard
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		if existing, ok := state.Operations[operationID]; ok {
			if existing.Kind != "report_cards" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			cards = batchCards(state, operationID)
			return false, nil
		}
		computed := make([]computedStudent, 0, len(in.Students))
		for _, student := range in.Students {
			subjects, total, max, err := computeSubjects(state.Grading, student.Subjects)
			if err != nil {
				return false, err
			}
			pct := percentageX100(total, max)
			computed = append(computed, computedStudent{
				input: student, subjects: subjects, totalMarks: total, maxMarks: max,
				percentage: pct, grade: gradeFor(state.Grading, pct),
			})
		}
		// Competition ranking: equal percentages share a rank, and the next
		// distinct percentage takes its list position plus one. Ties break by
		// name then student id so every device shows the same order and rank.
		order := make([]int, len(computed))
		for i := range order {
			order[i] = i
		}
		sort.SliceStable(order, func(i, j int) bool {
			a, b := computed[order[i]], computed[order[j]]
			if a.percentage != b.percentage {
				return a.percentage > b.percentage
			}
			an, bn := strings.ToLower(a.input.StudentName), strings.ToLower(b.input.StudentName)
			if an != bn {
				return an < bn
			}
			return a.input.StudentID < b.input.StudentID
		})
		for pos, index := range order {
			rank := pos + 1
			if pos > 0 && computed[order[pos-1]].percentage == computed[index].percentage {
				rank = computed[order[pos-1]].rank
			}
			computed[index].rank = rank
		}
		version := 1
		for _, existing := range state.ReportCards {
			if strings.EqualFold(existing.ClassLabel, in.ClassLabel) && strings.EqualFold(existing.Term, in.Term) && existing.Version >= version {
				version = existing.Version + 1
			}
		}
		batchCards := make([]ReportCard, 0, len(computed))
		for _, item := range computed {
			card := ReportCard{
				ID: newID(), OperationID: operationID, Term: in.Term, ClassLabel: in.ClassLabel,
				Template: in.Template, StudentID: item.input.StudentID, StudentName: item.input.StudentName,
				RollNumber: item.input.RollNumber, Subjects: item.subjects,
				TotalMarksX100: item.totalMarks, MaxMarksX100: item.maxMarks,
				PercentageX100: item.percentage, Grade: item.grade.Grade, GpaX100: item.grade.GpaX100,
				Rank: item.rank, AttendancePresent: item.input.AttendancePresent,
				AttendanceTotal: item.input.AttendanceTotal, Remarks: item.input.Remarks,
				Status: statusDraft, Version: version,
			}
			batchCards = append(batchCards, card)
		}
		state.ReportCards = append(state.ReportCards, batchCards...)
		state.Operations[operationID] = OperationRecord{
			Kind: "report_cards", Hash: hash, ResultID: batchCards[0].ID,
		}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "report_cards.generated", Actor: actor, At: now,
			Detail: fmt.Sprintf("class=%s term=%s students=%d status=draft", in.ClassLabel, in.Term, len(batchCards)),
		})
		cards = cloneReportCards(batchCards)
		return true, nil
	})
	if err != nil {
		return nil, err
	}
	return cards, nil
}

// ListReportCards returns published report card snapshots for a branch.
func (s *Service) ListReportCards(ctx context.Context, tenantID, branchID, classLabel, term string) ([]ReportCard, error) {
	if err := s.requireStore(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return nil, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return nil, err
	}
	classFilter, termFilter := strings.TrimSpace(classLabel), strings.TrimSpace(term)
	out := make([]ReportCard, 0, len(state.ReportCards))
	for _, card := range state.ReportCards {
		if card.Status == statusSuperseded {
			continue
		}
		if classFilter != "" && !strings.EqualFold(card.ClassLabel, classFilter) {
			continue
		}
		if termFilter != "" && !strings.EqualFold(card.Term, termFilter) {
			continue
		}
		out = append(out, card)
	}
	out = cloneReportCards(out)
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].ClassLabel != out[j].ClassLabel {
			return out[i].ClassLabel < out[j].ClassLabel
		}
		if out[i].Term != out[j].Term {
			return out[i].Term < out[j].Term
		}
		if out[i].Rank != out[j].Rank {
			return out[i].Rank < out[j].Rank
		}
		return out[i].StudentName < out[j].StudentName
	})
	return out, nil
}

// VerifyReportCard checks a signed, expiring QR token inside the branch. Every
// failure returns the same not-found error so a caller cannot tell a tampered
// token from a missing or expired one.
func (s *Service) VerifyReportCard(ctx context.Context, tenantID, branchID, token string) (Verification, error) {
	if err := s.requireStore(); err != nil {
		return Verification{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return Verification{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return Verification{}, err
	}
	key, err := base64Key(state.VerificationKey)
	if err != nil {
		return Verification{}, fmt.Errorf("%w: report card not found", ErrNotFound)
	}
	claims, err := verifyReportToken(key, strings.TrimSpace(token), s.now())
	if err != nil || claims.Tenant != tenant || claims.Branch != branch {
		return Verification{}, fmt.Errorf("%w: report card not found", ErrNotFound)
	}
	for _, card := range state.ReportCards {
		if card.ID == claims.ID && card.Status == statusPublished && card.VerificationToken == token {
			return Verification{
				Valid: true, ReportCardID: card.ID, StudentName: card.StudentName,
				ClassLabel: card.ClassLabel, Term: card.Term, Grade: card.Grade,
				PercentageX100: card.PercentageX100, IssuedAt: card.IssuedAt,
				ExpiresAt: card.VerificationExpiresAt,
			}, nil
		}
	}
	return Verification{}, fmt.Errorf("%w: report card not found", ErrNotFound)
}
