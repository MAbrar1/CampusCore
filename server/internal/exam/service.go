package exam

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Store persists the branch exam document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies exam rules over a Store.
type Service struct {
	Store    Store
	Now      func() time.Time
	VaultKey []byte
	Students StudentDirectory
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

func branchAllowed(branch string) bool {
	return isUUID(strings.TrimSpace(branch))
}

func requireOp(value string) (string, error) {
	op := strings.TrimSpace(value)
	if op == "" || len(op) > 200 {
		return "", fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	return op, nil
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

func findPaper(state *State, id string) *Paper {
	for i := range state.Papers {
		if state.Papers[i].ID == id {
			return &state.Papers[i]
		}
	}
	return nil
}

func findSeating(state *State, paperID string) *SeatingPlan {
	for i := len(state.Seating) - 1; i >= 0; i-- {
		if state.Seating[i].PaperID == paperID {
			return &state.Seating[i]
		}
	}
	return nil
}

func findSession(state *State, id string) *Session {
	for i := range state.Sessions {
		if state.Sessions[i].ID == id {
			return &state.Sessions[i]
		}
	}
	return nil
}

func sessionReleasedForPaper(state *State, paperID string) bool {
	for _, session := range state.Sessions {
		if session.Status == sessionReleased && containsString(session.PaperIDs, paperID) {
			return true
		}
	}
	return false
}

func paperLocked(state *State, paper *Paper) bool {
	return paper == nil || paper.Status == paperFrozen || sessionReleasedForPaper(state, paper.ID)
}

func sanitizeCase(c ModerationCase, hide bool) ModerationCase {
	if hide {
		c.StudentID = ""
	}
	if c.CandidateCode == "" {
		c.CandidateCode = "C-" + hashOf(c.PaperID + "|" + c.StudentID)[:8]
	}
	return c
}

func clampInt(value, low, high int) int {
	if value < low {
		return low
	}
	if value > high {
		return high
	}
	return value
}

func normalizePaper(in PaperInput) (PaperInput, error) {
	in.ID = strings.TrimSpace(in.ID)
	in.Title = strings.TrimSpace(in.Title)
	in.ClassLabel = strings.TrimSpace(in.ClassLabel)
	in.Subject = strings.TrimSpace(in.Subject)
	in.ExamDate = strings.TrimSpace(in.ExamDate)
	in.StartTime = strings.TrimSpace(in.StartTime)
	in.EndTime = strings.TrimSpace(in.EndTime)
	in.UnlockFrom = strings.TrimSpace(in.UnlockFrom)
	in.UnlockUntil = strings.TrimSpace(in.UnlockUntil)
	if in.Title == "" || len(in.Title) > 200 {
		return PaperInput{}, fmt.Errorf("%w: title is required", ErrInvalid)
	}
	if in.ClassLabel == "" || len(in.ClassLabel) > 100 || in.Subject == "" || len(in.Subject) > 100 {
		return PaperInput{}, fmt.Errorf("%w: classLabel and subject are required", ErrInvalid)
	}
	if !validDate(in.ExamDate) {
		return PaperInput{}, fmt.Errorf("%w: examDate must be YYYY-MM-DD", ErrInvalid)
	}
	if !validTime(in.StartTime) || !validTime(in.EndTime) || in.StartTime >= in.EndTime {
		return PaperInput{}, fmt.Errorf("%w: startTime and endTime must be valid with start before end", ErrInvalid)
	}
	if in.MaxMarks < 1 || in.MaxMarks > 10000 {
		return PaperInput{}, fmt.Errorf("%w: maxMarks must be between 1 and 10000", ErrInvalid)
	}
	if (in.UnlockFrom == "") != (in.UnlockUntil == "") {
		return PaperInput{}, fmt.Errorf("%w: unlockFrom and unlockUntil must be set together", ErrInvalid)
	}
	if in.UnlockFrom != "" {
		if !validStamp(in.UnlockFrom) || !validStamp(in.UnlockUntil) {
			return PaperInput{}, fmt.Errorf("%w: unlock window must use RFC3339 timestamps", ErrInvalid)
		}
		from, _ := parseStamp(in.UnlockFrom)
		until, _ := parseStamp(in.UnlockUntil)
		if !from.Before(until) {
			return PaperInput{}, fmt.Errorf("%w: unlockFrom must be before unlockUntil", ErrInvalid)
		}
	}
	if len(in.Content) > 512*1024 {
		return PaperInput{}, fmt.Errorf("%w: paper content is too large", ErrInvalid)
	}
	return in, nil
}

func paperHash(in PaperInput) string {
	return hashOf(struct {
		ID, Title, ClassLabel, Subject, ExamDate, StartTime, EndTime, Content, UnlockFrom, UnlockUntil string
		MaxMarks                                                                                       int
	}{in.ID, in.Title, in.ClassLabel, in.Subject, in.ExamDate, in.StartTime, in.EndTime, in.Content, in.UnlockFrom, in.UnlockUntil, in.MaxMarks})
}

// SavePaper creates or updates a paper draft and stores its content encrypted.
func (s *Service) SavePaper(ctx context.Context, tenantID, branchID, actorID string, in PaperInput) (PaperView, error) {
	if err := s.requireStore(); err != nil {
		return PaperView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return PaperView{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PaperView{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PaperView{}, err
	}
	normalized, err := normalizePaper(in)
	if err != nil {
		return PaperView{}, err
	}
	hash := paperHash(normalized)
	var view PaperView
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "paper_save", hash)
		if err != nil {
			return false, err
		}
		if ok {
			paper := findPaper(state, record.ResultID)
			if paper == nil {
				return false, ErrNotFound
			}
			view = paperView(*paper)
			return false, nil
		}
		var paper Paper
		if normalized.ID != "" {
			existing := findPaper(state, normalized.ID)
			if existing == nil {
				return false, ErrNotFound
			}
			if paperLocked(state, existing) {
				return false, &RuleError{Code: "paper_locked", Message: "A released or frozen paper cannot be changed."}
			}
			paper = *existing
			if normalized.Content != "" || paper.Ciphertext == "" {
				if normalized.Content == "" {
					return false, fmt.Errorf("%w: content is required", ErrInvalid)
				}
				cipherText, nonce, encErr := encryptContent(s.VaultKey, normalized.Content)
				if encErr != nil {
					return false, encErr
				}
				paper.Ciphertext, paper.Nonce = cipherText, nonce
			}
			paper.Version++
			paper.Status = paperDraft
			paper.ApprovedBy, paper.ApprovedAt = "", nil
		} else {
			if normalized.Content == "" {
				return false, fmt.Errorf("%w: content is required for a new paper", ErrInvalid)
			}
			cipherText, nonce, encErr := encryptContent(s.VaultKey, normalized.Content)
			if encErr != nil {
				return false, encErr
			}
			paper = Paper{ID: newID(), Version: 1, Ciphertext: cipherText, Nonce: nonce}
		}
		paper.Title, paper.ClassLabel, paper.Subject = normalized.Title, normalized.ClassLabel, normalized.Subject
		paper.ExamDate, paper.StartTime, paper.EndTime, paper.MaxMarks = normalized.ExamDate, normalized.StartTime, normalized.EndTime, normalized.MaxMarks
		paper.UnlockFrom, paper.UnlockUntil = normalized.UnlockFrom, normalized.UnlockUntil
		if paper.Status == "" {
			paper.Status = paperDraft
		}
		paper.UpdatedBy, paper.UpdatedAt = actor, now
		if normalized.ID == "" {
			state.Papers = append(state.Papers, paper)
		} else {
			for i := range state.Papers {
				if state.Papers[i].ID == paper.ID {
					state.Papers[i] = paper
					break
				}
			}
		}
		remember(state, op, "paper_save", hash, paper.ID)
		addAudit(state, actor, "paper.saved", "", fmt.Sprintf("paper=%s version=%d", paper.ID, paper.Version), now)
		view = paperView(paper)
		return true, nil
	})
	if err != nil {
		return PaperView{}, err
	}
	return view, nil
}

// ApprovePaper marks a paper approved for a session.
func (s *Service) ApprovePaper(ctx context.Context, tenantID, branchID, actorID, paperID string, in PaperActionInput) (PaperView, error) {
	if err := s.requireStore(); err != nil {
		return PaperView{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return PaperView{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PaperView{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PaperView{}, err
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return PaperView{}, fmt.Errorf("%w: reason is required", ErrInvalid)
	}
	hash := hashOf(struct{ PaperID, Reason string }{strings.TrimSpace(paperID), reason})
	var view PaperView
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "paper_approve", hash)
		if err != nil {
			return false, err
		}
		if ok {
			paper := findPaper(state, record.ResultID)
			if paper == nil {
				return false, ErrNotFound
			}
			view = paperView(*paper)
			return false, nil
		}
		paper := findPaper(state, strings.TrimSpace(paperID))
		if paper == nil {
			return false, ErrNotFound
		}
		if paper.Status == paperFrozen || sessionReleasedForPaper(state, paper.ID) {
			return false, &RuleError{Code: "paper_locked", Message: "A released or frozen paper cannot be changed."}
		}
		if paper.Ciphertext == "" {
			return false, fmt.Errorf("%w: paper has no approved content", ErrInvalid)
		}
		paper.Status = paperApproved
		paper.ApprovedBy, paper.ApprovedAt = actor, &now
		paper.UpdatedBy, paper.UpdatedAt = actor, now
		appendEvidence(state, Evidence{
			Action: "paper.approved", TargetType: "paper", TargetID: paper.ID,
			Actor: actor, Reason: reason, OperationID: op,
			SnapshotHash: hashOf(struct {
				Version int
				Status  string
			}{paper.Version, paper.Status}), At: now,
		})
		remember(state, op, "paper_approve", hash, paper.ID)
		addAudit(state, actor, "paper.approved", reason, fmt.Sprintf("paper=%s version=%d", paper.ID, paper.Version), now)
		view = paperView(*paper)
		return true, nil
	})
	if err != nil {
		return PaperView{}, err
	}
	return view, nil
}

func normalizeEntries(entries []MarkEntry) ([]MarkEntry, error) {
	if len(entries) == 0 || len(entries) > 500 {
		return nil, fmt.Errorf("%w: 1 to 500 mark entries are required", ErrInvalid)
	}
	out := make([]MarkEntry, 0, len(entries))
	for _, entry := range entries {
		entry.StudentID = strings.TrimSpace(entry.StudentID)
		entry.Subject = strings.TrimSpace(entry.Subject)
		if entry.StudentID == "" || entry.Subject == "" {
			return nil, fmt.Errorf("%w: every entry needs studentId and subject", ErrInvalid)
		}
		if entry.MaxMarksX100 < 1 || entry.MaxMarksX100 > 1000000 {
			return nil, fmt.Errorf("%w: maxMarksX100 is invalid", ErrInvalid)
		}
		if entry.MarksX100 < 0 || entry.MarksX100 > entry.MaxMarksX100 {
			return nil, fmt.Errorf("%w: marksX100 must be between 0 and maxMarksX100", ErrInvalid)
		}
		out = append(out, entry)
	}
	return out, nil
}

func applyPolicy(policy GracePolicy, entries []MarkEntry) PolicyPreview {
	preview := PolicyPreview{Entries: make([]MarkAdjustment, 0, len(entries))}
	for _, entry := range entries {
		grace, ok := policy.SubjectCapsX100[entry.Subject]
		if !ok {
			grace = policy.GlobalCapX100
		}
		moderation, ok := policy.SubjectDeltasX100[entry.Subject]
		if !ok {
			moderation = policy.ModerationDeltaX100
		}
		after := clampInt(entry.MarksX100+grace+moderation, 0, entry.MaxMarksX100)
		preview.Entries = append(preview.Entries, MarkAdjustment{
			StudentID: entry.StudentID, Subject: entry.Subject,
			BeforeX100: entry.MarksX100, GraceX100: grace, ModerationX100: moderation,
			AfterX100: after, MaxMarksX100: entry.MaxMarksX100,
			Rule: fmt.Sprintf("grace=%d;moderation=%d", grace, moderation),
		})
		preview.TotalBeforeX100 += entry.MarksX100
		preview.TotalAfterX100 += after
		if after != entry.MarksX100 {
			preview.AppliedCount++
		}
	}
	return preview
}

func normalizePolicy(in GracePolicy) (GracePolicy, error) {
	out := GracePolicy{
		GlobalCapX100: in.GlobalCapX100, ModerationDeltaX100: in.ModerationDeltaX100,
		SubjectCapsX100: map[string]int{}, SubjectDeltasX100: map[string]int{},
		DifferenceThresholdX100: in.DifferenceThresholdX100, HideStudentNames: in.HideStudentNames,
	}
	if out.GlobalCapX100 < 0 || out.GlobalCapX100 > 100000 {
		return GracePolicy{}, fmt.Errorf("%w: globalCapX100 is out of range", ErrInvalid)
	}
	if out.DifferenceThresholdX100 < 0 || out.DifferenceThresholdX100 > 100000 {
		return GracePolicy{}, fmt.Errorf("%w: differenceThresholdX100 is out of range", ErrInvalid)
	}
	if out.ModerationDeltaX100 < -100000 || out.ModerationDeltaX100 > 100000 {
		return GracePolicy{}, fmt.Errorf("%w: moderationDeltaX100 is out of range", ErrInvalid)
	}
	for subject, value := range in.SubjectCapsX100 {
		subject = strings.TrimSpace(subject)
		if subject == "" || value < 0 || value > 100000 {
			return GracePolicy{}, fmt.Errorf("%w: subject grace cap is invalid", ErrInvalid)
		}
		out.SubjectCapsX100[subject] = value
	}
	for subject, value := range in.SubjectDeltasX100 {
		subject = strings.TrimSpace(subject)
		if subject == "" || value < -100000 || value > 100000 {
			return GracePolicy{}, fmt.Errorf("%w: subject moderation delta is invalid", ErrInvalid)
		}
		out.SubjectDeltasX100[subject] = value
	}
	if out.DifferenceThresholdX100 == 0 {
		out.DifferenceThresholdX100 = 500
	}
	return out, nil
}

// SavePolicy stores the grace and moderation policy.
func (s *Service) SavePolicy(ctx context.Context, tenantID, branchID, actorID string, in PolicyInput) (GracePolicy, error) {
	if err := s.requireStore(); err != nil {
		return GracePolicy{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return GracePolicy{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return GracePolicy{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return GracePolicy{}, err
	}
	policy, err := normalizePolicy(in.Policy)
	if err != nil {
		return GracePolicy{}, err
	}
	hash := hashOf(policy)
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		_, ok, err := replay(state, op, "policy_save", hash)
		if err != nil {
			return false, err
		}
		if ok {
			return false, nil
		}
		state.Policy = policy
		remember(state, op, "policy_save", hash, "policy")
		addAudit(state, actor, "policy.saved", "", fmt.Sprintf("globalCap=%d threshold=%d", policy.GlobalCapX100, policy.DifferenceThresholdX100), now)
		return true, nil
	})
	if err != nil {
		return GracePolicy{}, err
	}
	return policy, nil
}

// PreviewPolicy returns the before/after impact without changing marks.
func (s *Service) PreviewPolicy(ctx context.Context, tenantID, branchID string, in PolicyPreviewInput) (PolicyPreview, error) {
	if err := s.requireStore(); err != nil {
		return PolicyPreview{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return PolicyPreview{}, err
	}
	entries, err := normalizeEntries(in.Entries)
	if err != nil {
		return PolicyPreview{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return PolicyPreview{}, err
	}
	ensureState(&state)
	return applyPolicy(state.Policy, entries), nil
}

// ApplyPolicy previews and records an approved policy application.
func (s *Service) ApplyPolicy(ctx context.Context, tenantID, branchID, actorID string, in PolicyApplyInput) (PolicyApplication, error) {
	if err := s.requireStore(); err != nil {
		return PolicyApplication{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return PolicyApplication{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PolicyApplication{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PolicyApplication{}, err
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return PolicyApplication{}, fmt.Errorf("%w: reason is required", ErrInvalid)
	}
	entries, err := normalizeEntries(in.Entries)
	if err != nil {
		return PolicyApplication{}, err
	}
	hash := hashOf(struct {
		Reason  string
		Entries []MarkEntry
	}{reason, entries})
	var application PolicyApplication
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "policy_apply", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.PolicyApplications {
				if item.ID == record.ResultID {
					application = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		preview := applyPolicy(state.Policy, entries)
		application = PolicyApplication{
			ID: newID(), OperationID: op, Reason: reason, Actor: actor, At: now, Preview: preview,
		}
		state.PolicyApplications = append(state.PolicyApplications, application)
		for _, entry := range preview.Entries {
			if entry.AfterX100 == entry.BeforeX100 {
				continue
			}
			state.MarkChanges = append(state.MarkChanges, MarkChange{
				ID: newID(), StudentID: entry.StudentID, BeforeX100: entry.BeforeX100, AfterX100: entry.AfterX100,
				Reason: reason, Actor: actor, At: now, ReferenceKind: "policy_application", ReferenceID: application.ID,
			})
		}
		remember(state, op, "policy_apply", hash, application.ID)
		addAudit(state, actor, "policy.applied", reason, fmt.Sprintf("entries=%d changed=%d", len(preview.Entries), preview.AppliedCount), now)
		return true, nil
	})
	if err != nil {
		return PolicyApplication{}, err
	}
	return application, nil
}

// CurrentAccommodations returns the latest version for each student.
func (s *Service) CurrentAccommodations(ctx context.Context, tenantID, branchID string) ([]Accommodation, error) {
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
	ensureState(&state)
	latest := map[string]Accommodation{}
	for _, item := range state.Accommodations {
		latest[item.StudentID] = item
	}
	out := make([]Accommodation, 0, len(latest))
	for _, item := range latest {
		out = append(out, item)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].StudentID < out[j].StudentID })
	return out, nil
}

// SaveAccommodation appends a new version of a restricted accommodation record.
func (s *Service) SaveAccommodation(ctx context.Context, tenantID, branchID, actorID string, in AccommodationInput) (Accommodation, error) {
	if err := s.requireStore(); err != nil {
		return Accommodation{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return Accommodation{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Accommodation{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Accommodation{}, err
	}
	in.StudentID = strings.TrimSpace(in.StudentID)
	in.RoomNeeds = strings.TrimSpace(in.RoomNeeds)
	in.Reason = strings.TrimSpace(in.Reason)
	if in.StudentID == "" || len(in.StudentID) > 100 {
		return Accommodation{}, fmt.Errorf("%w: studentId is required", ErrInvalid)
	}
	if in.ExtraTimeMinutes < 0 || in.ExtraTimeMinutes > 180 {
		return Accommodation{}, fmt.Errorf("%w: extraTimeMinutes must be between 0 and 180", ErrInvalid)
	}
	if in.RoomNeeds != "" && len(in.RoomNeeds) > 100 {
		return Accommodation{}, fmt.Errorf("%w: roomNeeds is too long", ErrInvalid)
	}
	if in.Reason == "" || len(in.Reason) > 500 {
		return Accommodation{}, fmt.Errorf("%w: a reason is required", ErrInvalid)
	}
	hash := hashOf(struct {
		StudentID         string
		Extra             int
		Scribe, Reader    bool
		RoomNeeds, Reason string
	}{in.StudentID, in.ExtraTimeMinutes, in.Scribe, in.Reader, in.RoomNeeds, in.Reason})
	var record Accommodation
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		replayed, ok, err := replay(state, op, "accommodation_save", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Accommodations {
				if item.ID == replayed.ResultID {
					record = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		version := 1
		for _, item := range state.Accommodations {
			if item.StudentID == in.StudentID && item.Version >= version {
				version = item.Version + 1
			}
		}
		record = Accommodation{
			ID: newID(), StudentID: in.StudentID, ExtraTimeMinutes: in.ExtraTimeMinutes,
			Scribe: in.Scribe, Reader: in.Reader, RoomNeeds: in.RoomNeeds, Reason: in.Reason,
			Version: version, UpdatedBy: actor, UpdatedAt: now,
		}
		state.Accommodations = append(state.Accommodations, record)
		remember(state, op, "accommodation_save", hash, record.ID)
		addAudit(state, actor, "accommodation.saved", "sensitive_accommodation", fmt.Sprintf("version=%d extraTime=%d", version, in.ExtraTimeMinutes), now)
		return true, nil
	})
	if err != nil {
		return Accommodation{}, err
	}
	return record, nil
}

func buildSeatingPlan(planID, paperID string, rooms []string, seatsPerRoom int, invigilators []string, candidates []StudentCandidate, accommodations map[string]Accommodation, existingDuties []Duty, actor string, now time.Time) (SeatingPlan, error) {
	capacity := len(rooms) * seatsPerRoom
	if capacity < len(candidates) {
		return SeatingPlan{}, fmt.Errorf("%w: not enough seats (%d) for %d students", ErrInvalid, capacity, len(candidates))
	}
	sorted := append([]StudentCandidate{}, candidates...)
	sort.Slice(sorted, func(i, j int) bool {
		if sorted[i].ClassLabel != sorted[j].ClassLabel {
			return sorted[i].ClassLabel < sorted[j].ClassLabel
		}
		if sorted[i].SectionLabel != sorted[j].SectionLabel {
			return sorted[i].SectionLabel < sorted[j].SectionLabel
		}
		if sorted[i].DisplayName != sorted[j].DisplayName {
			return sorted[i].DisplayName < sorted[j].DisplayName
		}
		return sorted[i].ID < sorted[j].ID
	})
	roomByName := map[string]string{}
	for _, room := range rooms {
		roomByName[strings.ToLower(strings.TrimSpace(room))] = room
	}
	assigned := map[string][]StudentCandidate{}
	counts := map[string]int{}
	used := map[string]bool{}
	for _, candidate := range sorted {
		acc := accommodations[candidate.ID]
		if acc.RoomNeeds == "" {
			continue
		}
		room, ok := roomByName[strings.ToLower(strings.TrimSpace(acc.RoomNeeds))]
		if !ok || counts[room] >= seatsPerRoom {
			continue
		}
		assigned[room] = append(assigned[room], candidate)
		counts[room]++
		used[candidate.ID] = true
	}
	for _, candidate := range sorted {
		if used[candidate.ID] {
			continue
		}
		room := ""
		for _, candidateRoom := range rooms {
			if counts[candidateRoom] >= seatsPerRoom {
				continue
			}
			if room == "" || counts[candidateRoom] < counts[room] {
				room = candidateRoom
			}
		}
		if room == "" {
			return SeatingPlan{}, fmt.Errorf("%w: seating capacity is exhausted", ErrInvalid)
		}
		assigned[room] = append(assigned[room], candidate)
		counts[room]++
		used[candidate.ID] = true
	}
	seats := make([]Seat, 0, len(sorted))
	for _, room := range rooms {
		list := append([]StudentCandidate{}, assigned[room]...)
		if len(list) == 0 {
			continue
		}
		columns := 1
		for columns*columns < len(list) {
			columns++
		}
		placed := make([]*StudentCandidate, 0, len(list))
		remaining := append([]StudentCandidate{}, list...)
		for len(remaining) > 0 {
			index := 0
			for i, candidate := range remaining {
				leftConflict := len(placed) > 0 && placed[len(placed)-1] != nil &&
					placed[len(placed)-1].ClassLabel == candidate.ClassLabel
				aboveConflict := len(placed) >= columns && placed[len(placed)-columns] != nil &&
					placed[len(placed)-columns].ClassLabel == candidate.ClassLabel
				if !leftConflict && !aboveConflict {
					index = i
					break
				}
			}
			chosen := remaining[index]
			remaining = append(remaining[:index], remaining[index+1:]...)
			placed = append(placed, &chosen)
		}
		for i, candidate := range placed {
			acc := accommodations[candidate.ID]
			seats = append(seats, Seat{
				Room: room, SeatNumber: i + 1, StudentID: candidate.ID,
				DisplayName: candidate.DisplayName, ClassLabel: candidate.ClassLabel,
				SectionLabel: candidate.SectionLabel,
				Accommodations: SeatAccommodations{
					ExtraTimeMinutes: acc.ExtraTimeMinutes, Scribe: acc.Scribe,
					Reader: acc.Reader, RoomNeeds: acc.RoomNeeds,
				},
			})
		}
	}
	loads := map[string]int{}
	for _, duty := range existingDuties {
		loads[duty.InvigilatorID]++
	}
	roster := make([]Duty, 0, len(rooms))
	for _, room := range rooms {
		if len(assigned[room]) == 0 {
			continue
		}
		chosen := invigilators[0]
		best := loads[chosen]
		for _, invigilator := range invigilators[1:] {
			if loads[invigilator] < best {
				chosen, best = invigilator, loads[invigilator]
			}
		}
		roster = append(roster, Duty{PaperID: paperID, Room: room, InvigilatorID: chosen})
		loads[chosen]++
	}
	// Recompute loads from existing and the new roster so the returned view balances.
	total := map[string]int{}
	for _, duty := range existingDuties {
		total[duty.InvigilatorID]++
	}
	for _, duty := range roster {
		total[duty.InvigilatorID]++
	}
	ids := make([]string, 0, len(total))
	for id := range total {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	loadViews := make([]InvigilatorLoad, 0, len(ids))
	for _, id := range ids {
		loadViews = append(loadViews, InvigilatorLoad{InvigilatorID: id, Duties: total[id]})
	}
	return SeatingPlan{
		ID: planID, PaperID: paperID, Rooms: append([]string{}, rooms...), SeatsPerRoom: seatsPerRoom,
		Seats: seats, Roster: roster, Loads: loadViews, GeneratedBy: actor, GeneratedAt: now,
	}, nil
}

// GenerateSeating auto-seats students, applies accommodations and balances the roster.
func (s *Service) GenerateSeating(ctx context.Context, tenantID, branchID, actorID, paperID string, in SeatingInput) (SeatingPlan, error) {
	if err := s.requireStore(); err != nil {
		return SeatingPlan{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return SeatingPlan{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return SeatingPlan{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return SeatingPlan{}, err
	}
	paperID = strings.TrimSpace(paperID)
	rooms, err := uniqueStrings(in.Rooms)
	if err != nil || len(rooms) == 0 || len(rooms) > 100 {
		return SeatingPlan{}, fmt.Errorf("%w: 1 to 100 rooms are required", ErrInvalid)
	}
	invigilators, err := uniqueStrings(in.Invigilators)
	if err != nil || len(invigilators) == 0 || len(invigilators) > 100 {
		return SeatingPlan{}, fmt.Errorf("%w: at least one invigilator is required", ErrInvalid)
	}
	if in.SeatsPerRoom < 1 || in.SeatsPerRoom > 500 {
		return SeatingPlan{}, fmt.Errorf("%w: seatsPerRoom must be between 1 and 500", ErrInvalid)
	}
	if s.Students == nil {
		return SeatingPlan{}, fmt.Errorf("%w: student directory is not configured", ErrStore)
	}
	hash := hashOf(struct {
		PaperID             string
		Rooms, Invigilators []string
		SeatsPerRoom        int
	}{paperID, rooms, invigilators, in.SeatsPerRoom})
	var plan SeatingPlan
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "seating_generate", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Seating {
				if item.ID == record.ResultID {
					plan = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		paper := findPaper(state, paperID)
		if paper == nil {
			return false, ErrNotFound
		}
		if paperLocked(state, paper) {
			return false, &RuleError{Code: "paper_locked", Message: "A released or frozen paper cannot change seating."}
		}
		candidates, err := s.Students.Students(ctx, tenant, branch)
		if err != nil {
			return false, err
		}
		if len(candidates) == 0 {
			return false, fmt.Errorf("%w: no active students are available for seating", ErrInvalid)
		}
		accommodations := map[string]Accommodation{}
		for _, item := range state.Accommodations {
			accommodations[item.StudentID] = item
		}
		existingDuties := []Duty{}
		kept := make([]SeatingPlan, 0, len(state.Seating)+1)
		for _, existing := range state.Seating {
			if existing.PaperID == paperID {
				continue
			}
			kept = append(kept, existing)
			existingDuties = append(existingDuties, existing.Roster...)
		}
		plan, err = buildSeatingPlan(newID(), paperID, rooms, in.SeatsPerRoom, invigilators, candidates, accommodations, existingDuties, actor, now)
		if err != nil {
			return false, err
		}
		state.Seating = append(kept, plan)
		remember(state, op, "seating_generate", hash, plan.ID)
		addAudit(state, actor, "seating.generated", "", fmt.Sprintf("paper=%s seats=%d rooms=%d", paperID, len(plan.Seats), len(rooms)), now)
		return true, nil
	})
	if err != nil {
		return SeatingPlan{}, err
	}
	return plan, nil
}

// RecordAttendance appends exam attendance for seated students.
func (s *Service) RecordAttendance(ctx context.Context, tenantID, branchID, actorID, paperID string, in AttendanceInput) ([]AttendanceRecord, error) {
	if err := s.requireStore(); err != nil {
		return nil, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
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
	paperID = strings.TrimSpace(paperID)
	if len(in.Records) == 0 || len(in.Records) > 1000 {
		return nil, fmt.Errorf("%w: 1 to 1000 attendance records are required", ErrInvalid)
	}
	type mark struct{ studentID, status string }
	marks := make([]mark, 0, len(in.Records))
	for _, rec := range in.Records {
		student := strings.TrimSpace(rec.StudentID)
		status := strings.ToLower(strings.TrimSpace(rec.Status))
		if student == "" || (status != "present" && status != "absent" && status != "late") {
			return nil, fmt.Errorf("%w: every record needs studentId and status present, absent or late", ErrInvalid)
		}
		marks = append(marks, mark{student, status})
	}
	hash := hashOf(struct {
		PaperID string
		Marks   []mark
	}{paperID, marks})
	var out []AttendanceRecord
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		_, ok, err := replay(state, op, "attendance_record", hash)
		if err != nil {
			return false, err
		}
		out = []AttendanceRecord{}
		if ok {
			for _, item := range state.Attendance {
				if item.PaperID == paperID {
					out = append(out, item)
				}
			}
			return false, nil
		}
		plan := findSeating(state, paperID)
		if plan == nil {
			return false, &RuleError{Code: "seating_missing", Message: "Generate the seating plan before recording attendance."}
		}
		seated := map[string]bool{}
		for _, seat := range plan.Seats {
			seated[seat.StudentID] = true
		}
		for _, item := range marks {
			if !seated[item.studentID] {
				return false, fmt.Errorf("%w: student is not seated on this paper", ErrInvalid)
			}
		}
		for _, item := range marks {
			out = append(out, AttendanceRecord{
				ID: newID(), PaperID: paperID, StudentID: item.studentID, Status: item.status,
				RecordedBy: actor, RecordedAt: now,
			})
		}
		state.Attendance = append(state.Attendance, out...)
		remember(state, op, "attendance_record", hash, paperID)
		addAudit(state, actor, "attendance.recorded", "", fmt.Sprintf("paper=%s records=%d", paperID, len(marks)), now)
		return true, nil
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

// SaveModerationMark records a first or second blind marker result.
func (s *Service) SaveModerationMark(ctx context.Context, tenantID, branchID, actorID string, in ModerationMarkInput) (ModerationCase, error) {
	if err := s.requireStore(); err != nil {
		return ModerationCase{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return ModerationCase{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ModerationCase{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ModerationCase{}, err
	}
	in.PaperID = strings.TrimSpace(in.PaperID)
	in.StudentID = strings.TrimSpace(in.StudentID)
	in.MarkerID = strings.TrimSpace(in.MarkerID)
	if in.PaperID == "" || in.StudentID == "" || in.MarkerID == "" {
		return ModerationCase{}, fmt.Errorf("%w: paperId, studentId and markerId are required", ErrInvalid)
	}
	if in.MaxMarksX100 < 1 || in.MaxMarksX100 > 1000000 || in.MarksX100 < 0 || in.MarksX100 > in.MaxMarksX100 {
		return ModerationCase{}, fmt.Errorf("%w: marksX100 must be between 0 and maxMarksX100", ErrInvalid)
	}
	hash := hashOf(in)
	var view ModerationCase
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "moderation_mark", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.ModerationCases {
				if item.ID == record.ResultID {
					view = sanitizeCase(item, item.HideNames)
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		if findPaper(state, in.PaperID) == nil {
			return false, ErrNotFound
		}
		threshold := state.Policy.DifferenceThresholdX100
		if threshold <= 0 {
			threshold = 500
		}
		hide := in.HideNames || state.Policy.HideStudentNames
		for i := range state.ModerationCases {
			item := &state.ModerationCases[i]
			if item.PaperID != in.PaperID || item.StudentID != in.StudentID {
				continue
			}
			if item.Status == "resolved" {
				return false, &RuleError{Code: "case_resolved", Message: "This moderation case is already resolved."}
			}
			if item.FirstMarkerID == in.MarkerID || item.SecondMarkerID == in.MarkerID {
				return false, &RuleError{Code: "same_marker", Message: "A second marker must be a different person."}
			}
			item.SecondMarkerID = in.MarkerID
			item.SecondMarksX100 = in.MarksX100
			item.MaxMarksX100 = in.MaxMarksX100
			item.DifferenceX100 = item.FirstMarksX100 - item.SecondMarksX100
			if item.DifferenceX100 < 0 {
				item.DifferenceX100 = -item.DifferenceX100
			}
			item.ThresholdX100 = threshold
			item.Flagged = item.DifferenceX100 > threshold
			if item.Flagged {
				item.Status = "flagged"
			} else {
				item.Status = "agreed"
			}
			item.HideNames = item.HideNames || hide
			item.UpdatedAt = now
			remember(state, op, "moderation_mark", hash, item.ID)
			addAudit(state, actor, "moderation.marked", "", fmt.Sprintf("case=%s flagged=%t", item.ID, item.Flagged), now)
			view = sanitizeCase(*item, item.HideNames)
			return true, nil
		}
		item := ModerationCase{
			ID: newID(), PaperID: in.PaperID, StudentID: in.StudentID,
			CandidateCode: "C-" + hashOf(in.PaperID + "|" + in.StudentID)[:8],
			FirstMarkerID: in.MarkerID, FirstMarksX100: in.MarksX100, MaxMarksX100: in.MaxMarksX100,
			ThresholdX100: threshold, Status: "first_marked", HideNames: hide, CreatedAt: now, UpdatedAt: now,
		}
		state.ModerationCases = append(state.ModerationCases, item)
		remember(state, op, "moderation_mark", hash, item.ID)
		addAudit(state, actor, "moderation.started", "", "case="+item.ID, now)
		view = sanitizeCase(item, item.HideNames)
		return true, nil
	})
	if err != nil {
		return ModerationCase{}, err
	}
	return view, nil
}

// ResolveModerationCase records the final moderated mark and audit trail.
func (s *Service) ResolveModerationCase(ctx context.Context, tenantID, branchID, actorID, caseID string, in ResolveCaseInput) (ModerationCase, error) {
	if err := s.requireStore(); err != nil {
		return ModerationCase{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return ModerationCase{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ModerationCase{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ModerationCase{}, err
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return ModerationCase{}, fmt.Errorf("%w: reason is required", ErrInvalid)
	}
	hash := hashOf(struct {
		CaseID string
		Final  int
		Reason string
	}{strings.TrimSpace(caseID), in.FinalMarksX100, reason})
	var view ModerationCase
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "moderation_resolve", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.ModerationCases {
				if item.ID == record.ResultID {
					view = sanitizeCase(item, item.HideNames)
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var target *ModerationCase
		for i := range state.ModerationCases {
			if state.ModerationCases[i].ID == strings.TrimSpace(caseID) {
				target = &state.ModerationCases[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if target.Status == "resolved" {
			return false, &RuleError{Code: "case_resolved", Message: "This moderation case is already resolved."}
		}
		if in.FinalMarksX100 < 0 || in.FinalMarksX100 > target.MaxMarksX100 {
			return false, fmt.Errorf("%w: finalMarksX100 is out of range", ErrInvalid)
		}
		before := target.FirstMarksX100
		target.FinalMarksX100 = in.FinalMarksX100
		target.Status = "resolved"
		target.ResolutionReason = reason
		target.ResolvedBy = actor
		target.UpdatedAt = now
		if before != in.FinalMarksX100 {
			state.MarkChanges = append(state.MarkChanges, MarkChange{
				ID: newID(), StudentID: target.StudentID, PaperID: target.PaperID,
				BeforeX100: before, AfterX100: in.FinalMarksX100, Reason: reason, Actor: actor, At: now,
				ReferenceKind: "moderation_case", ReferenceID: target.ID,
			})
		}
		remember(state, op, "moderation_resolve", hash, target.ID)
		addAudit(state, actor, "moderation.resolved", reason, "case="+target.ID, now)
		view = sanitizeCase(*target, target.HideNames)
		return true, nil
	})
	if err != nil {
		return ModerationCase{}, err
	}
	return view, nil
}

// RequestRecheck records a parent recheck request with its fee in minor units.
func (s *Service) RequestRecheck(ctx context.Context, tenantID, branchID, actorID string, in RecheckInput) (Recheck, error) {
	if err := s.requireStore(); err != nil {
		return Recheck{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return Recheck{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Recheck{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Recheck{}, err
	}
	in.StudentID = strings.TrimSpace(in.StudentID)
	in.PaperID = strings.TrimSpace(in.PaperID)
	in.Reason = strings.TrimSpace(in.Reason)
	if in.StudentID == "" || in.PaperID == "" || in.Reason == "" || len(in.Reason) > 500 {
		return Recheck{}, fmt.Errorf("%w: studentId, paperId and reason are required", ErrInvalid)
	}
	if in.FeeMinor < 0 || in.FeeMinor > 100000000 {
		return Recheck{}, fmt.Errorf("%w: feeMinor must not be negative", ErrInvalid)
	}
	hash := hashOf(struct {
		StudentID, PaperID, Reason string
		FeeMinor                   int64
	}{in.StudentID, in.PaperID, in.Reason, in.FeeMinor})
	var recheck Recheck
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "recheck_request", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Rechecks {
				if item.ID == record.ResultID {
					recheck = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		if findPaper(state, in.PaperID) == nil {
			return false, ErrNotFound
		}
		original := 0
		for i := len(state.ModerationCases) - 1; i >= 0; i-- {
			item := state.ModerationCases[i]
			if item.PaperID == in.PaperID && item.StudentID == in.StudentID {
				if item.Status == "resolved" {
					original = item.FinalMarksX100
				} else {
					original = item.FirstMarksX100
				}
				break
			}
		}
		recheck = Recheck{
			ID: newID(), StudentID: in.StudentID, PaperID: in.PaperID, Reason: in.Reason,
			FeeMinor: in.FeeMinor, Status: "requested", OriginalMarksX100: original,
			CreatedBy: actor, CreatedAt: now,
		}
		state.Rechecks = append(state.Rechecks, recheck)
		remember(state, op, "recheck_request", hash, recheck.ID)
		addAudit(state, actor, "recheck.requested", "parent_recheck", fmt.Sprintf("recheck=%s feeMinor=%d", recheck.ID, in.FeeMinor), now)
		return true, nil
	})
	if err != nil {
		return Recheck{}, err
	}
	return recheck, nil
}

// DecideRecheck approves or rejects a recheck and logs any mark change.
func (s *Service) DecideRecheck(ctx context.Context, tenantID, branchID, actorID, recheckID string, in RecheckDecisionInput) (Recheck, error) {
	if err := s.requireStore(); err != nil {
		return Recheck{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return Recheck{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Recheck{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Recheck{}, err
	}
	decision := strings.ToLower(strings.TrimSpace(in.Decision))
	reason := strings.TrimSpace(in.Reason)
	if (decision != "approve" && decision != "reject") || reason == "" {
		return Recheck{}, fmt.Errorf("%w: decision approve or reject and a reason are required", ErrInvalid)
	}
	recheckID = strings.TrimSpace(recheckID)
	hash := hashOf(struct {
		RecheckID, Decision, Reason string
		Revised                     int
	}{recheckID, decision, reason, in.RevisedMarksX100})
	var out Recheck
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "recheck_decide", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, item := range state.Rechecks {
				if item.ID == record.ResultID {
					out = item
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var target *Recheck
		for i := range state.Rechecks {
			if state.Rechecks[i].ID == recheckID {
				target = &state.Rechecks[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if target.Status != "requested" {
			return false, &RuleError{Code: "recheck_decided", Message: "This recheck request is already decided."}
		}
		maxMarks := 10000
		for _, item := range state.ModerationCases {
			if item.PaperID == target.PaperID && item.StudentID == target.StudentID && item.MaxMarksX100 > 0 {
				maxMarks = item.MaxMarksX100
				break
			}
		}
		if decision == "approve" {
			if in.RevisedMarksX100 < 0 || in.RevisedMarksX100 > maxMarks {
				return false, fmt.Errorf("%w: revisedMarksX100 is out of range", ErrInvalid)
			}
			target.RevisedMarksX100 = in.RevisedMarksX100
			target.Status = "completed"
			if target.OriginalMarksX100 != in.RevisedMarksX100 {
				state.MarkChanges = append(state.MarkChanges, MarkChange{
					ID: newID(), StudentID: target.StudentID, PaperID: target.PaperID,
					BeforeX100: target.OriginalMarksX100, AfterX100: in.RevisedMarksX100,
					Reason: reason, Actor: actor, At: now, ReferenceKind: "recheck", ReferenceID: target.ID,
				})
			}
		} else {
			target.Status = "rejected"
		}
		target.DecisionReason = reason
		target.DecidedBy = actor
		target.DecidedAt = &now
		remember(state, op, "recheck_decide", hash, target.ID)
		addAudit(state, actor, "recheck.decided", reason, fmt.Sprintf("recheck=%s decision=%s", target.ID, decision), now)
		out = *target
		return true, nil
	})
	if err != nil {
		return Recheck{}, err
	}
	return out, nil
}

func normalizeSession(in SessionInput) (SessionInput, error) {
	in.ID = strings.TrimSpace(in.ID)
	in.Title = strings.TrimSpace(in.Title)
	in.DevicePolicy = strings.TrimSpace(in.DevicePolicy)
	in.ReleaseFrom = strings.TrimSpace(in.ReleaseFrom)
	in.ReleaseUntil = strings.TrimSpace(in.ReleaseUntil)
	if in.Title == "" || len(in.Title) > 200 {
		return SessionInput{}, fmt.Errorf("%w: title is required", ErrInvalid)
	}
	if in.DevicePolicy == "" || len(in.DevicePolicy) > 500 {
		return SessionInput{}, fmt.Errorf("%w: devicePolicy is required", ErrInvalid)
	}
	paperIDs, err := uniqueStrings(in.PaperIDs)
	if err != nil || len(paperIDs) == 0 || len(paperIDs) > 100 {
		return SessionInput{}, fmt.Errorf("%w: paperIds are required", ErrInvalid)
	}
	in.PaperIDs = paperIDs
	invigilators := []string{}
	if len(in.Invigilators) > 0 {
		invigilators, err = uniqueStrings(in.Invigilators)
		if err != nil || len(invigilators) > 100 {
			return SessionInput{}, fmt.Errorf("%w: invigilators are invalid", ErrInvalid)
		}
	}
	in.Invigilators = invigilators
	from, errFrom := parseStamp(in.ReleaseFrom)
	until, errUntil := parseStamp(in.ReleaseUntil)
	if !validStamp(in.ReleaseFrom) || !validStamp(in.ReleaseUntil) || errFrom != nil || errUntil != nil || !from.Before(until) {
		return SessionInput{}, fmt.Errorf("%w: releaseFrom and releaseUntil must be RFC3339 with releaseFrom before releaseUntil", ErrInvalid)
	}
	return in, nil
}

// SaveSession creates or updates a draft exam session.
func (s *Service) SaveSession(ctx context.Context, tenantID, branchID, actorID string, in SessionInput) (Session, error) {
	if err := s.requireStore(); err != nil {
		return Session{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return Session{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Session{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Session{}, err
	}
	normalized, err := normalizeSession(in)
	if err != nil {
		return Session{}, err
	}
	from, _ := parseStamp(normalized.ReleaseFrom)
	until, _ := parseStamp(normalized.ReleaseUntil)
	hash := hashOf(struct {
		ID, Title, DevicePolicy, ReleaseFrom, ReleaseUntil string
		PaperIDs, Invigilators                             []string
	}{normalized.ID, normalized.Title, normalized.DevicePolicy, normalized.ReleaseFrom, normalized.ReleaseUntil, normalized.PaperIDs, normalized.Invigilators})
	var out Session
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "session_save", hash)
		if err != nil {
			return false, err
		}
		if ok {
			session := findSession(state, record.ResultID)
			if session == nil {
				return false, ErrNotFound
			}
			out = *session
			return false, nil
		}
		for _, paperID := range normalized.PaperIDs {
			if findPaper(state, paperID) == nil {
				return false, ErrNotFound
			}
		}
		var session Session
		if normalized.ID != "" {
			existing := findSession(state, normalized.ID)
			if existing == nil {
				return false, ErrNotFound
			}
			if existing.Status != sessionDraft {
				return false, &RuleError{Code: "session_locked", Message: "A released session cannot be changed."}
			}
			session = *existing
		} else {
			session = Session{ID: newID(), CreatedBy: actor, CreatedAt: now}
		}
		session.Title, session.PaperIDs, session.DevicePolicy = normalized.Title, normalized.PaperIDs, normalized.DevicePolicy
		session.ReleaseFrom, session.ReleaseUntil, session.Invigilators = from, until, normalized.Invigilators
		session.Status = sessionDraft
		if normalized.ID == "" {
			state.Sessions = append(state.Sessions, session)
		} else {
			for i := range state.Sessions {
				if state.Sessions[i].ID == session.ID {
					state.Sessions[i] = session
					break
				}
			}
		}
		remember(state, op, "session_save", hash, session.ID)
		addAudit(state, actor, "session.saved", "", fmt.Sprintf("session=%s papers=%d", session.ID, len(session.PaperIDs)), now)
		out = session
		return true, nil
	})
	if err != nil {
		return Session{}, err
	}
	return out, nil
}

func unionStrings(lists ...[]string) []string {
	seen := map[string]bool{}
	out := []string{}
	for _, list := range lists {
		for _, raw := range list {
			value := strings.TrimSpace(raw)
			if value != "" && !seen[value] {
				seen[value] = true
				out = append(out, value)
			}
		}
	}
	sort.Strings(out)
	return out
}

// ReleaseSession freezes approved papers, seating, roster and device policy.
func (s *Service) ReleaseSession(ctx context.Context, tenantID, branchID, actorID, sessionID string, in SessionActionInput) (Session, error) {
	if err := s.requireStore(); err != nil {
		return Session{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return Session{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Session{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Session{}, err
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return Session{}, fmt.Errorf("%w: reason is required", ErrInvalid)
	}
	sessionID = strings.TrimSpace(sessionID)
	hash := hashOf(struct{ SessionID, Reason string }{sessionID, reason})
	var out Session
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "session_release", hash)
		if err != nil {
			return false, err
		}
		if ok {
			session := findSession(state, record.ResultID)
			if session == nil {
				return false, ErrNotFound
			}
			out = *session
			return false, nil
		}
		session := findSession(state, sessionID)
		if session == nil {
			return false, ErrNotFound
		}
		if session.Status != sessionDraft {
			return false, &RuleError{Code: "session_locked", Message: "This session has already been released."}
		}
		planIDs := []string{}
		duties := []Duty{}
		invigilators := append([]string{}, session.Invigilators...)
		for _, paperID := range session.PaperIDs {
			paper := findPaper(state, paperID)
			if paper == nil {
				return false, ErrNotFound
			}
			if paper.Status != paperApproved {
				return false, &RuleError{Code: "session_not_ready", Message: "Every paper must be approved before release."}
			}
			plan := findSeating(state, paperID)
			if plan == nil || len(plan.Roster) == 0 {
				return false, &RuleError{Code: "session_not_ready", Message: "Every paper needs a seating plan and invigilation roster before release."}
			}
			planIDs = append(planIDs, plan.ID)
			duties = append(duties, plan.Roster...)
			for _, duty := range plan.Roster {
				invigilators = append(invigilators, duty.InvigilatorID)
			}
		}
		invigilators = unionStrings(invigilators)
		if len(invigilators) == 0 {
			return false, &RuleError{Code: "session_not_ready", Message: "At least one invigilator is required before release."}
		}
		for _, paperID := range session.PaperIDs {
			paper := findPaper(state, paperID)
			paper.Status = paperFrozen
			paper.UpdatedBy, paper.UpdatedAt = actor, now
		}
		snapshot := hashOf(struct {
			PaperIDs     []string
			Versions     []int
			PlanIDs      []string
			Roster       []Duty
			DevicePolicy string
			ReleaseFrom  time.Time
			ReleaseUntil time.Time
		}{sortedCopy(session.PaperIDs), func() []int {
			versions := []int{}
			for _, id := range sortedCopy(session.PaperIDs) {
				versions = append(versions, findPaper(state, id).Version)
			}
			return versions
		}(), sortedCopy(planIDs), duties, session.DevicePolicy, session.ReleaseFrom, session.ReleaseUntil})
		session.Roster, session.SeatingPlanIDs = duties, planIDs
		session.Invigilators = invigilators
		session.Status = sessionReleased
		session.ReleasedBy, session.ReleasedAt = actor, &now
		session.SnapshotHash = snapshot
		ev := appendEvidence(state, Evidence{
			Action: "session.released", TargetType: "exam_session", TargetID: session.ID,
			Actor: actor, Reason: reason, OperationID: op, SnapshotHash: snapshot, At: now,
		})
		session.SnapshotHash = ev.Hash
		remember(state, op, "session_release", hash, session.ID)
		addAudit(state, actor, "session.released", reason, fmt.Sprintf("session=%s papers=%d", session.ID, len(session.PaperIDs)), now)
		out = *session
		return true, nil
	})
	if err != nil {
		return Session{}, err
	}
	return out, nil
}

// OpenSession checks invigilator authorisation and the release window, logging every attempt.
func (s *Service) OpenSession(ctx context.Context, tenantID, branchID, actorID, sessionID string, in SessionActionInput) (SessionOpenResult, error) {
	if err := s.requireStore(); err != nil {
		return SessionOpenResult{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return SessionOpenResult{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return SessionOpenResult{}, err
	}
	op := strings.TrimSpace(in.OperationID)
	if op == "" || len(op) > 200 {
		return SessionOpenResult{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	sessionID = strings.TrimSpace(sessionID)
	reason := strings.TrimSpace(in.Reason)
	var result SessionOpenResult
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		hash := hashOf(struct{ SessionID, Op, Reason string }{sessionID, op, reason})
		if record, ok, replayErr := replay(state, op, "session_open", hash); replayErr != nil {
			return false, replayErr
		} else if ok {
			session := findSession(state, record.ResultID)
			if session == nil {
				return false, ErrNotFound
			}
			for _, log := range state.AccessLogs {
				if log.Kind == "session" && log.TargetID == session.ID && log.OperationID == op && log.Outcome == "allowed" {
					result = buildSessionOpenResult(state, *session, actor, log.At)
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		session := findSession(state, sessionID)
		if session == nil {
			return false, ErrNotFound
		}
		deny := func(outcome, code, message string) (bool, error) {
			logAccessWithOp(state, "session", session.ID, actor, outcome, reason, op, now)
			refused = &RuleError{Code: code, Message: message}
			return true, nil
		}
		if !containsString(session.Invigilators, actor) && !rosterContains(session.Roster, actor) {
			return deny("denied_unauthorized", "not_invigilator", "Only an authorised invigilator can open this session.")
		}
		if session.Status != sessionReleased {
			return deny("denied_not_released", "session_not_released", "This session has not been released.")
		}
		if now.Before(session.ReleaseFrom) {
			return deny("denied_early", "release_window", "The session release window has not opened yet.")
		}
		if now.After(session.ReleaseUntil) {
			return deny("denied_late", "release_window", "The session release window has closed.")
		}
		logAccessWithOp(state, "session", session.ID, actor, "allowed", reason, op, now)
		remember(state, op, "session_open", hash, session.ID)
		result = buildSessionOpenResult(state, *session, actor, now)
		return true, nil
	})
	if err != nil {
		return SessionOpenResult{}, err
	}
	if refused != nil {
		return SessionOpenResult{}, refused
	}
	return result, nil
}

func rosterContains(roster []Duty, actor string) bool {
	for _, duty := range roster {
		if duty.InvigilatorID == actor {
			return true
		}
	}
	return false
}

func logAccessWithOp(state *State, kind, target, actor, outcome, reason, op string, now time.Time) {
	state.AccessLogs = append(state.AccessLogs, AccessLog{
		ID: newID(), Kind: kind, TargetID: target, Actor: actor, Outcome: outcome,
		Reason: reason, At: now, OperationID: op,
	})
}

func buildSessionOpenResult(state *State, session Session, actor string, at time.Time) SessionOpenResult {
	papers := []PaperView{}
	for _, paperID := range session.PaperIDs {
		if paper := findPaper(state, paperID); paper != nil {
			papers = append(papers, paperView(*paper))
		}
	}
	seating := []SeatingPlan{}
	for _, planID := range session.SeatingPlanIDs {
		for _, plan := range state.Seating {
			if plan.ID == planID {
				seating = append(seating, plan)
			}
		}
	}
	loads := map[string]int{}
	for _, duty := range session.Roster {
		loads[duty.InvigilatorID]++
	}
	ids := make([]string, 0, len(loads))
	for id := range loads {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	loadViews := make([]InvigilatorLoad, 0, len(ids))
	for _, id := range ids {
		loadViews = append(loadViews, InvigilatorLoad{InvigilatorID: id, Duties: loads[id]})
	}
	return SessionOpenResult{
		Session: session, Papers: papers, Seating: seating, Roster: append([]Duty{}, session.Roster...),
		Loads: loadViews, DevicePolicy: session.DevicePolicy, OpenedAt: at, ExpiresAt: session.ReleaseUntil,
	}
}

// OpenPaper returns one decrypted, watermarked copy inside the session release window.
func (s *Service) OpenPaper(ctx context.Context, tenantID, branchID, actorID, paperID string, in VaultOpenInput) (VaultOpenResult, error) {
	if err := s.requireStore(); err != nil {
		return VaultOpenResult{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return VaultOpenResult{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return VaultOpenResult{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return VaultOpenResult{}, err
	}
	paperID = strings.TrimSpace(paperID)
	in.SessionID = strings.TrimSpace(in.SessionID)
	if in.SessionID == "" {
		return VaultOpenResult{}, fmt.Errorf("%w: sessionId is required", ErrInvalid)
	}
	hash := hashOf(struct{ PaperID, SessionID, Reason string }{paperID, in.SessionID, strings.TrimSpace(in.Reason)})
	var result VaultOpenResult
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "vault_open", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, log := range state.AccessLogs {
				if log.Kind == "vault" && log.TargetID == paperID && log.OperationID == op && log.Outcome == "allowed" {
					// Rebuild result from stored log without re-decrypting? Content is not stored.
					_ = record
					refused = &RuleError{Code: "vault_replay", Message: "Open the paper again with a new operation id to get a new watermarked copy."}
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		paper := findPaper(state, paperID)
		if paper == nil {
			return false, ErrNotFound
		}
		session := findSession(state, in.SessionID)
		if session == nil || !containsString(session.PaperIDs, paperID) {
			return false, ErrNotFound
		}
		deny := func(outcome, code, message string) (bool, error) {
			logAccessWithOp(state, "vault", paperID, actor, outcome, strings.TrimSpace(in.Reason), op, now)
			refused = &RuleError{Code: code, Message: message}
			return true, nil
		}
		if !containsString(session.Invigilators, actor) && !rosterContains(session.Roster, actor) {
			return deny("denied_unauthorized", "not_invigilator", "Only an authorised invigilator can open a paper.")
		}
		if session.Status != sessionReleased {
			return deny("denied_not_released", "session_not_released", "This session has not been released.")
		}
		if now.Before(session.ReleaseFrom) {
			return deny("denied_early", "release_window", "The paper release window has not opened yet.")
		}
		if now.After(session.ReleaseUntil) {
			return deny("denied_late", "release_window", "The paper release window has closed.")
		}
		expires := session.ReleaseUntil
		if paper.UnlockFrom != "" && paper.UnlockUntil != "" {
			from, _ := parseStamp(paper.UnlockFrom)
			until, _ := parseStamp(paper.UnlockUntil)
			if now.Before(from) {
				return deny("denied_early", "release_window", "The paper time-lock has not opened yet.")
			}
			if now.After(until) {
				return deny("denied_late", "release_window", "The paper time-lock has closed.")
			}
			if until.Before(expires) {
				expires = until
			}
		}
		if paper.Status == paperDraft {
			return deny("denied_not_approved", "paper_not_approved", "The paper has not been approved.")
		}
		content, decErr := decryptContent(s.VaultKey, paper.Ciphertext, paper.Nonce)
		if decErr != nil {
			return deny("denied_decrypt", "vault_error", "The paper content could not be opened.")
		}
		copyID := newID()
		watermark := fmt.Sprintf("CampusCore exam copy %s | paper=%s v%d | session=%s | staff=%s | %s",
			copyID, paper.ID, paper.Version, session.ID, actor, now.Format(time.RFC3339))
		logAccessWithOp(state, "vault", paper.ID, actor, "allowed", strings.TrimSpace(in.Reason), op, now)
		state.AccessLogs[len(state.AccessLogs)-1].CopyID = copyID
		appendEvidence(state, Evidence{
			Action: "vault.opened", TargetType: "paper", TargetID: paper.ID,
			Actor: actor, Reason: strings.TrimSpace(in.Reason), OperationID: op,
			SnapshotHash: hashOf(struct {
				CopyID    string
				Version   int
				SessionID string
			}{copyID, paper.Version, session.ID}), At: now,
		})
		remember(state, op, "vault_open", hash, paper.ID)
		addAudit(state, actor, "vault.opened", strings.TrimSpace(in.Reason), fmt.Sprintf("paper=%s copy=%s", paper.ID, copyID), now)
		result = VaultOpenResult{
			PaperID: paper.ID, PaperVersion: paper.Version, SessionID: session.ID,
			Content: content, CopyID: copyID, Watermark: watermark, OpenedAt: now, ExpiresAt: expires,
		}
		return true, nil
	})
	if err != nil {
		return VaultOpenResult{}, err
	}
	if refused != nil {
		return VaultOpenResult{}, refused
	}
	return result, nil
}

// CreateBundle registers an encrypted paper bundle with unique physical seals.
func (s *Service) CreateBundle(ctx context.Context, tenantID, branchID, actorID string, in CustodyBundleInput) (CustodyBundle, error) {
	if err := s.requireStore(); err != nil {
		return CustodyBundle{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return CustodyBundle{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return CustodyBundle{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return CustodyBundle{}, err
	}
	in.Custodian = strings.TrimSpace(in.Custodian)
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Custodian == "" {
		return CustodyBundle{}, fmt.Errorf("%w: custodian is required", ErrInvalid)
	}
	paperIDs, err := uniqueStrings(in.PaperIDs)
	if err != nil || len(paperIDs) == 0 || len(paperIDs) > 100 {
		return CustodyBundle{}, fmt.Errorf("%w: paperIds are required", ErrInvalid)
	}
	seals := []string{}
	seenSeal := map[string]bool{}
	duplicateSeal := ""
	for _, raw := range in.SealIDs {
		seal := strings.TrimSpace(raw)
		if seal == "" {
			return CustodyBundle{}, fmt.Errorf("%w: sealIds must not be blank", ErrInvalid)
		}
		if seenSeal[seal] {
			duplicateSeal = seal
			continue
		}
		seenSeal[seal] = true
		seals = append(seals, seal)
	}
	if len(seals) == 0 && duplicateSeal == "" {
		return CustodyBundle{}, fmt.Errorf("%w: at least one sealId is required", ErrInvalid)
	}
	hash := hashOf(struct {
		PaperIDs, SealIDs []string
		Custodian, Reason string
	}{paperIDs, in.SealIDs, in.Custodian, in.Reason})
	var out CustodyBundle
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "bundle_create", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, bundle := range state.Bundles {
				if bundle.ID == record.ResultID {
					out = bundle
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		for _, paperID := range paperIDs {
			if findPaper(state, paperID) == nil {
				return false, ErrNotFound
			}
		}
		if duplicateSeal != "" {
			state.Holds = append(state.Holds, CustodyHold{ID: newID(), SealID: duplicateSeal, Reason: "duplicate_seal", CreatedAt: now})
			appendEvidence(state, Evidence{Action: "custody.hold", TargetType: "custody_bundle", TargetID: "", Actor: actor, Reason: "duplicate_seal", OperationID: op, SealHash: hashOf(duplicateSeal), At: now})
			refused = &RuleError{Code: "seal_hold", Message: "A duplicate seal raises a custody hold."}
			return true, nil
		}
		for _, seal := range seals {
			for _, bundle := range state.Bundles {
				if containsString(bundle.SealIDs, seal) {
					state.Holds = append(state.Holds, CustodyHold{ID: newID(), BundleID: bundle.ID, SealID: seal, Reason: "duplicate_seal", CreatedAt: now})
					appendEvidence(state, Evidence{Action: "custody.hold", TargetType: "custody_bundle", TargetID: bundle.ID, Actor: actor, Reason: "duplicate_seal", OperationID: op, SealHash: hashOf(seal), At: now})
					refused = &RuleError{Code: "seal_hold", Message: "A duplicate seal raises a custody hold."}
					return true, nil
				}
			}
		}
		bundle := CustodyBundle{
			ID: newID(), PaperIDs: paperIDs, SealIDs: seals, Custodian: in.Custodian,
			Status: bundleSealed, CreatedBy: actor, CreatedAt: now, UpdatedAt: now,
		}
		ev := appendEvidence(state, Evidence{
			Action: "custody.sealed", TargetType: "custody_bundle", TargetID: bundle.ID,
			Actor: actor, Reason: in.Reason, OperationID: op, SealHash: hashOf(sortedCopy(seals)),
			Custodian: in.Custodian, At: now,
		})
		bundle.EvidenceHash = ev.Hash
		state.Bundles = append(state.Bundles, bundle)
		remember(state, op, "bundle_create", hash, bundle.ID)
		addAudit(state, actor, "custody.bundle_created", in.Reason, fmt.Sprintf("bundle=%s seals=%d", bundle.ID, len(seals)), now)
		out = bundle
		return true, nil
	})
	if err != nil {
		return CustodyBundle{}, err
	}
	if refused != nil {
		return CustodyBundle{}, refused
	}
	return out, nil
}

// TransitionBundle records issue, return, open or verify with seal checks and evidence.
func (s *Service) TransitionBundle(ctx context.Context, tenantID, branchID, actorID, bundleID string, in CustodyTransitionInput) (CustodyBundle, error) {
	if err := s.requireStore(); err != nil {
		return CustodyBundle{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return CustodyBundle{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return CustodyBundle{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return CustodyBundle{}, err
	}
	transition := strings.ToLower(strings.TrimSpace(in.Transition))
	if transition != "issue" && transition != "return" && transition != "open" && transition != "verify" {
		return CustodyBundle{}, fmt.Errorf("%w: transition must be issue, return, open or verify", ErrInvalid)
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return CustodyBundle{}, fmt.Errorf("%w: reason is required", ErrInvalid)
	}
	bundleID = strings.TrimSpace(bundleID)
	seals := append([]string{}, in.SealIDs...)
	custodian := strings.TrimSpace(in.Custodian)
	hash := hashOf(struct {
		BundleID, Transition, Custodian, Reason string
		SealIDs                                 []string
	}{bundleID, transition, custodian, reason, seals})
	var out CustodyBundle
	var refused error
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		record, ok, err := replay(state, op, "bundle_transition", hash)
		if err != nil {
			return false, err
		}
		if ok {
			for _, bundle := range state.Bundles {
				if bundle.ID == record.ResultID {
					out = bundle
					return false, nil
				}
			}
			return false, ErrNotFound
		}
		var bundle *CustodyBundle
		for i := range state.Bundles {
			if state.Bundles[i].ID == bundleID {
				bundle = &state.Bundles[i]
				break
			}
		}
		if bundle == nil {
			return false, ErrNotFound
		}
		hold := func(sealID, holdReason string) (bool, error) {
			bundle.Held = true
			bundle.UpdatedAt = now
			state.Holds = append(state.Holds, CustodyHold{ID: newID(), BundleID: bundle.ID, SealID: sealID, Reason: holdReason, CreatedAt: now})
			appendEvidence(state, Evidence{
				Action: "custody.hold", TargetType: "custody_bundle", TargetID: bundle.ID,
				Actor: actor, Reason: holdReason, OperationID: op, SealHash: hashOf(seals), Custodian: bundle.Custodian, At: now,
			})
			refused = &RuleError{Code: "seal_hold", Message: "A missing, duplicate or mismatched seal raises a custody hold."}
			return true, nil
		}
		if bundle.Held {
			refused = &RuleError{Code: "seal_hold", Message: "This bundle has an open custody hold."}
			return false, nil
		}
		seen := map[string]bool{}
		for _, raw := range seals {
			seal := strings.TrimSpace(raw)
			if seal == "" || seen[seal] {
				return hold(seal, "duplicate_or_blank_seal")
			}
			seen[seal] = true
			if !containsString(bundle.SealIDs, seal) {
				return hold(seal, "seal_mismatch")
			}
		}
		for _, expected := range bundle.SealIDs {
			if !seen[expected] {
				return hold(expected, "missing_seal")
			}
		}
		switch transition {
		case "issue":
			if bundle.Status != bundleSealed && bundle.Status != bundleReturned {
				refused = &RuleError{Code: "invalid_transition", Message: "Only a sealed or returned bundle can be issued."}
				return false, nil
			}
			if custodian == "" || custodian == bundle.Custodian {
				refused = &RuleError{Code: "custodian_required", Message: "Issue needs a new custodian."}
				return false, nil
			}
			bundle.Custodian, bundle.Status = custodian, bundleIssued
		case "return":
			if bundle.Status != bundleIssued && bundle.Status != bundleOpened {
				refused = &RuleError{Code: "invalid_transition", Message: "Only an issued or opened bundle can be returned."}
				return false, nil
			}
			if custodian == "" || custodian == bundle.Custodian {
				refused = &RuleError{Code: "custodian_required", Message: "Return needs a new custodian."}
				return false, nil
			}
			bundle.Custodian, bundle.Status = custodian, bundleReturned
		case "open":
			if bundle.Status != bundleIssued {
				refused = &RuleError{Code: "invalid_transition", Message: "Only an issued bundle can be opened."}
				return false, nil
			}
			if actor != bundle.Custodian {
				refused = &RuleError{Code: "forbidden_custodian", Message: "Only the current custodian can open the bundle."}
				return false, nil
			}
			bundle.Status = bundleOpened
			bundle.OpenedAt = &now
		case "verify":
			// Verification records integrity without changing custody state.
		}
		bundle.UpdatedAt = now
		bundle.Held = false
		ev := appendEvidence(state, Evidence{
			Action: "custody." + transition, TargetType: "custody_bundle", TargetID: bundle.ID,
			Actor: actor, Reason: reason, OperationID: op, SealHash: hashOf(sortedCopy(seals)),
			Custodian: bundle.Custodian, SnapshotHash: hashOf(bundle.Status), At: now,
		})
		bundle.EvidenceHash = ev.Hash
		remember(state, op, "bundle_transition", hash, bundle.ID)
		addAudit(state, actor, "custody."+transition, reason, fmt.Sprintf("bundle=%s status=%s", bundle.ID, bundle.Status), now)
		out = *bundle
		return true, nil
	})
	if err != nil {
		return CustodyBundle{}, err
	}
	if refused != nil {
		return CustodyBundle{}, refused
	}
	return out, nil
}

// Overview returns the branch exam overview with hidden moderation identities applied.
func (s *Service) Overview(ctx context.Context, tenantID, branchID string) (ExamOverview, error) {
	if err := s.requireStore(); err != nil {
		return ExamOverview{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return ExamOverview{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return ExamOverview{}, err
	}
	ensureState(&state)
	papers := make([]PaperView, 0, len(state.Papers))
	for _, paper := range state.Papers {
		papers = append(papers, paperView(paper))
	}
	cases := make([]ModerationCase, 0, len(state.ModerationCases))
	for _, item := range state.ModerationCases {
		cases = append(cases, sanitizeCase(item, item.HideNames))
	}
	valid, _ := VerifyEvidence(state.Evidence)
	return ExamOverview{
		Papers: papers, Seating: state.Seating, Policy: state.Policy,
		ModerationCases: cases, Rechecks: state.Rechecks, MarkChanges: state.MarkChanges,
		Sessions: state.Sessions, Bundles: state.Bundles, Holds: state.Holds,
		EvidenceCount: len(state.Evidence), EvidenceValid: valid,
	}, nil
}

// AccessLogs returns every vault and session open attempt (restricted).
func (s *Service) AccessLogs(ctx context.Context, tenantID, branchID string) ([]AccessLog, error) {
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
	ensureState(&state)
	return append([]AccessLog{}, state.AccessLogs...), nil
}

// EvidenceLog returns the hash-chained evidence log and its verification result (restricted).
func (s *Service) EvidenceLog(ctx context.Context, tenantID, branchID string) (EvidenceLog, error) {
	if err := s.requireStore(); err != nil {
		return EvidenceLog{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return EvidenceLog{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return EvidenceLog{}, err
	}
	ensureState(&state)
	valid, broken := VerifyEvidence(state.Evidence)
	return EvidenceLog{Items: append([]Evidence{}, state.Evidence...), Valid: valid, BrokenAt: broken}, nil
}

// NewVaultKey parses a 64-character hex key or returns a random key for development.
func NewVaultKey(hexKey string) ([]byte, error) {
	trimmed := strings.TrimSpace(hexKey)
	if trimmed == "" {
		key := make([]byte, 32)
		if _, err := rand.Read(key); err != nil {
			return nil, err
		}
		return key, nil
	}
	key, err := hex.DecodeString(trimmed)
	if err != nil || len(key) != 32 {
		return nil, fmt.Errorf("%w: vault key must be 64 hex characters", ErrVault)
	}
	return key, nil
}
