package academics

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"time"
)

const (
	statusDraft      = "draft"
	statusSubmitted  = "submitted"
	statusModerated  = "moderated"
	statusApproved   = "approved"
	statusPublished  = "published"
	statusSuperseded = "superseded"
)

// ReportCardActionInput is the idempotent command body for draft workflow
// actions (submit, moderate, approve, publish).
type ReportCardActionInput struct {
	BranchID    string
	OperationID string
}

// ReviseInput creates a new draft version of a published report card. Reason
// is mandatory and the new version must pass moderation, approval and publish
// again before a parent sees it or its QR becomes valid.
type ReviseInput struct {
	OperationID       string
	Reason            string
	Template          string
	AttendancePresent int
	AttendanceTotal   int
	Remarks           string
	Subjects          []SubjectInput
}

// ReportCardAction moves every card in one batch through moderation, approval
// or publication. Each step is idempotent by operationId and keeps an audit
// event without student names.
func (s *Service) ReportCardAction(ctx context.Context, tenantID, branchID, actorID, cardID, action string, in ReportCardActionInput) ([]ReportCard, error) {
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
	action = strings.ToLower(strings.TrimSpace(action))
	switch action {
	case "submit", "moderate", "approve", "publish":
	default:
		return nil, fmt.Errorf("%w: unknown report card action", ErrInvalid)
	}
	cardID = strings.TrimSpace(cardID)
	if cardID == "" || len(cardID) > 200 {
		return nil, fmt.Errorf("%w: report card id is required", ErrInvalid)
	}
	operation := strings.TrimSpace(in.OperationID)
	if operation == "" || len(operation) > 200 {
		return nil, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	kind := "report_card_" + action
	hash := hashOf(struct {
		Action string `json:"action"`
		CardID string `json:"cardId"`
	}{action, cardID})
	var result []ReportCard
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		index := -1
		for i := range state.ReportCards {
			if state.ReportCards[i].ID == cardID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, fmt.Errorf("%w: report card %s", ErrNotFound, cardID)
		}
		if existing, ok := state.Operations[operation]; ok {
			if existing.Kind != kind || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			result = batchCards(state, state.ReportCards[index].OperationID)
			return false, nil
		}
		batchID := state.ReportCards[index].OperationID
		batchIdx := make([]int, 0, 4)
		for i := range state.ReportCards {
			if state.ReportCards[i].OperationID == batchID {
				batchIdx = append(batchIdx, i)
			}
		}
		expected := ""
		switch action {
		case "submit":
			expected = statusDraft
		case "moderate":
			expected = statusSubmitted
		case "approve":
			expected = statusModerated
		case "publish":
			expected = statusApproved
		}
		for _, i := range batchIdx {
			if state.ReportCards[i].Status != expected {
				return false, fmt.Errorf("%w: card status is %s, expected %s", ErrWorkflow, state.ReportCards[i].Status, expected)
			}
		}
		first := &state.ReportCards[batchIdx[0]]
		switch action {
		case "moderate":
			if first.SubmittedBy != "" && first.SubmittedBy == actor {
				return false, fmt.Errorf("%w: the submitter cannot moderate this batch", ErrWorkflow)
			}
		case "approve":
			if first.SubmittedBy != "" && first.SubmittedBy == actor {
				return false, fmt.Errorf("%w: the submitter cannot approve this batch", ErrWorkflow)
			}
			if first.ModeratedBy != "" && first.ModeratedBy == actor {
				return false, fmt.Errorf("%w: the moderator cannot approve this batch", ErrWorkflow)
			}
		case "publish":
			if first.SubmittedBy != "" && first.SubmittedBy == actor {
				return false, fmt.Errorf("%w: the submitter cannot publish this batch", ErrWorkflow)
			}
		}
		var key []byte
		var expiresAt time.Time
		if action == "publish" {
			key, err = ensureVerificationKey(state)
			if err != nil {
				return false, err
			}
			ttl := s.VerificationTTL
			if ttl <= 0 {
				ttl = DefaultVerificationTTL
			}
			expiresAt = now.Add(ttl)
		}
		nextStatus := map[string]string{
			"submit": statusSubmitted, "moderate": statusModerated,
			"approve": statusApproved, "publish": statusPublished,
		}[action]
		for _, i := range batchIdx {
			card := &state.ReportCards[i]
			card.Status = nextStatus
			switch action {
			case "submit":
				card.SubmittedBy, card.SubmittedAt = actor, &now
			case "moderate":
				card.ModeratedBy, card.ModeratedAt = actor, &now
			case "approve":
				card.ApprovedBy, card.ApprovedAt = actor, &now
			case "publish":
				token, err := signReportToken(key, tenant, branch, card.ID, card.Version, now, expiresAt)
				if err != nil {
					return false, err
				}
				card.PublishedBy, card.PublishedAt = actor, &now
				card.IssuedAt, card.IssuedBy = now, actor
				card.VerificationToken = token
				card.QrPayload = "campuscore://academics/report-cards/verify/" + token
				expires := expiresAt
				card.VerificationExpiresAt = &expires
			}
		}
		if action == "publish" {
			// A newer published revision replaces the earlier snapshot so the
			// old printed QR stops verifying only after the new version is approved.
			for _, i := range batchIdx {
				oldID := state.ReportCards[i].RevisionOf
				if oldID == "" {
					continue
				}
				for j := range state.ReportCards {
					if state.ReportCards[j].ID != oldID {
						continue
					}
					if state.ReportCards[j].Status == statusPublished {
						state.ReportCards[j].Status = statusSuperseded
						state.ReportCards[j].VerificationToken = ""
						state.ReportCards[j].QrPayload = ""
						state.ReportCards[j].VerificationExpiresAt = nil
						state.Audit = append(state.Audit, AuditEvent{
							Action: "report_cards.superseded", Actor: actor, At: now,
							Detail: fmt.Sprintf("class=%s term=%s", state.ReportCards[j].ClassLabel, state.ReportCards[j].Term),
						})
					}
				}
			}
		}
		state.Operations[operation] = OperationRecord{Kind: kind, Hash: hash, ResultID: cardID}
		firstCard := state.ReportCards[batchIdx[0]]
		state.Audit = append(state.Audit, AuditEvent{
			Action: "report_cards." + action, Actor: actor, At: now,
			Detail: fmt.Sprintf("class=%s term=%s students=%d", firstCard.ClassLabel, firstCard.Term, len(batchIdx)),
		})
		result = make([]ReportCard, 0, len(batchIdx))
		for _, i := range batchIdx {
			result = append(result, state.ReportCards[i])
		}
		result = cloneReportCards(result)
		return true, nil
	})
	if err != nil {
		return nil, err
	}
	return result, nil
}

func batchCards(state *State, batchID string) []ReportCard {
	out := make([]ReportCard, 0, 4)
	for _, card := range state.ReportCards {
		if card.OperationID == batchID && card.Status != statusSuperseded {
			out = append(out, card)
		}
	}
	return cloneReportCards(out)
}

// ReviseReportCard creates a new draft version of one published report card.
// The old published snapshot stays live until the revision is approved and
// published, then it becomes superseded and its QR stops verifying.
func (s *Service) ReviseReportCard(ctx context.Context, tenantID, branchID, actorID, cardID string, in ReviseInput) (ReportCard, error) {
	if err := s.requireStore(); err != nil {
		return ReportCard{}, err
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return ReportCard{}, err
	}
	actor, err := s.actor(actorID)
	if err != nil {
		return ReportCard{}, err
	}
	cardID = strings.TrimSpace(cardID)
	in.OperationID = strings.TrimSpace(in.OperationID)
	in.Reason = strings.TrimSpace(in.Reason)
	in.Remarks = strings.TrimSpace(in.Remarks)
	if cardID == "" || len(cardID) > 200 {
		return ReportCard{}, fmt.Errorf("%w: report card id is required", ErrInvalid)
	}
	if in.OperationID == "" || len(in.OperationID) > 200 {
		return ReportCard{}, fmt.Errorf("%w: operationId is required", ErrInvalid)
	}
	if in.Reason == "" || len(in.Reason) > 500 {
		return ReportCard{}, fmt.Errorf("%w: a revision reason is required", ErrInvalid)
	}
	if in.AttendancePresent < 0 || in.AttendanceTotal < 0 || in.AttendancePresent > in.AttendanceTotal {
		return ReportCard{}, fmt.Errorf("%w: attendance values are invalid", ErrInvalid)
	}
	if len(in.Remarks) > 1000 {
		return ReportCard{}, fmt.Errorf("%w: remarks are too long", ErrInvalid)
	}
	if len(in.Subjects) == 0 {
		return ReportCard{}, fmt.Errorf("%w: every revision needs at least one subject", ErrInvalid)
	}
	hash := hashOf(struct {
		CardID            string         `json:"cardId"`
		Reason            string         `json:"reason"`
		Template          string         `json:"template"`
		AttendancePresent int            `json:"attendancePresent"`
		AttendanceTotal   int            `json:"attendanceTotal"`
		Remarks           string         `json:"remarks"`
		Subjects          []SubjectInput `json:"subjects"`
	}{cardID, in.Reason, strings.ToLower(strings.TrimSpace(in.Template)), in.AttendancePresent, in.AttendanceTotal, in.Remarks, in.Subjects})
	var result ReportCard
	_, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		index := -1
		for i := range state.ReportCards {
			if state.ReportCards[i].ID == cardID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, fmt.Errorf("%w: report card %s", ErrNotFound, cardID)
		}
		if existing, ok := state.Operations[in.OperationID]; ok {
			if existing.Kind != "report_card_revision" || existing.Hash != hash {
				return false, ErrOperationConflict
			}
			for _, card := range state.ReportCards {
				if card.ID == existing.ResultID {
					result = card
					return false, nil
				}
			}
			return false, fmt.Errorf("%w: revision replay target is missing", ErrConflict)
		}
		old := state.ReportCards[index]
		if old.Status != statusPublished {
			return false, fmt.Errorf("%w: only a published report card can be revised", ErrWorkflow)
		}
		template := old.Template
		if strings.TrimSpace(in.Template) != "" {
			template, err = normalizeTemplate(in.Template)
			if err != nil {
				return false, err
			}
		}
		subjects, total, max, err := computeSubjects(state.Grading, in.Subjects)
		if err != nil {
			return false, err
		}
		pct := percentageX100(total, max)
		band := gradeFor(state.Grading, pct)
		rank := revisedRank(state, old, pct)
		next := ReportCard{
			ID: newID(), OperationID: in.OperationID, Term: old.Term, ClassLabel: old.ClassLabel,
			Template: template, StudentID: old.StudentID, StudentName: old.StudentName,
			RollNumber: old.RollNumber, Subjects: subjects, TotalMarksX100: total, MaxMarksX100: max,
			PercentageX100: pct, Grade: band.Grade, GpaX100: band.GpaX100, Rank: rank,
			AttendancePresent: in.AttendancePresent, AttendanceTotal: in.AttendanceTotal, Remarks: in.Remarks,
			Status: statusDraft, Version: old.Version + 1, Reason: in.Reason, RevisionOf: old.ID,
		}
		state.ReportCards = append(state.ReportCards, next)
		state.Operations[in.OperationID] = OperationRecord{Kind: "report_card_revision", Hash: hash, ResultID: next.ID}
		state.Audit = append(state.Audit, AuditEvent{
			Action: "report_cards.revised", Actor: actor, At: now,
			Detail: fmt.Sprintf("class=%s term=%s version=%d", old.ClassLabel, old.Term, next.Version),
		})
		result = next
		return true, nil
	})
	if err != nil {
		return ReportCard{}, err
	}
	return result, nil
}

// revisedRank places the revised student against the other published cards in
// the same batch with the same deterministic competition rule.
func revisedRank(state *State, old ReportCard, percentage int) int {
	type item struct {
		pct       int
		name, id  string
		isRevised bool
	}
	items := []item{{pct: percentage, name: strings.ToLower(old.StudentName), id: old.StudentID, isRevised: true}}
	for _, card := range state.ReportCards {
		if card.OperationID != old.OperationID || card.ID == old.ID || card.Status == statusSuperseded {
			continue
		}
		items = append(items, item{pct: card.PercentageX100, name: strings.ToLower(card.StudentName), id: card.StudentID})
	}
	sort.SliceStable(items, func(i, j int) bool {
		if items[i].pct != items[j].pct {
			return items[i].pct > items[j].pct
		}
		if items[i].name != items[j].name {
			return items[i].name < items[j].name
		}
		return items[i].id < items[j].id
	})
	rank := 1
	lastPct, lastRank := -1, 1
	for pos, entry := range items {
		if entry.pct == lastPct {
			rank = lastRank
		} else {
			rank = pos + 1
		}
		lastPct, lastRank = entry.pct, rank
		if entry.isRevised {
			return rank
		}
	}
	return 1
}
