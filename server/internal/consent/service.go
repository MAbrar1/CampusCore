package consent

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Store persists the branch consent and governance document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies consent, request desk, policy library and legal pack rules.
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

// replay reports whether the operation already ran. An empty replayID means it is new.
func replay(state *State, op, kind, hash string) (bool, string, error) {
	if record, ok := state.Operations[op]; ok {
		if record.Kind != kind || record.Hash != hash {
			return false, "", ErrOpConflict
		}
		return false, record.ResultID, nil
	}
	return true, "", nil
}

func audit(state *State, now time.Time, actor, action, detail string) {
	state.Audit = append(state.Audit, AuditEvent{ID: newID(), Actor: actor, Action: action, Detail: detail, At: now})
}

func consentContainsMedia(in ConsentInput) bool {
	return in.MediaIncluded || strings.Contains(strings.ToLower(in.Scope), "media")
}

// RecordConsent appends one consent decision. It never edits earlier records;
// a withdrawal is a new record. Withdrawing media consent queues a media
// deletion request.
func (s *Service) RecordConsent(ctx context.Context, tenantID, branchID, actorID string, in ConsentInput) (ConsentRecord, error) {
	if err := s.requireStore(); err != nil {
		return ConsentRecord{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ConsentRecord{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ConsentRecord{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ConsentRecord{}, err
	}
	in.BranchID, in.OperationID = branch, op
	in.SubjectType = strings.TrimSpace(in.SubjectType)
	in.SubjectID = strings.TrimSpace(in.SubjectID)
	in.Decision = strings.TrimSpace(in.Decision)
	in.ExpiresAt = strings.TrimSpace(in.ExpiresAt)
	if !validSubjectType(in.SubjectType) {
		return ConsentRecord{}, fmt.Errorf("%w: subjectType must be guardian, student or staff", ErrInvalid)
	}
	if !isUUID(in.SubjectID) {
		return ConsentRecord{}, fmt.Errorf("%w: subjectId must be a UUID", ErrInvalid)
	}
	if in.Purpose, err = text(in.Purpose, 200, "purpose", true); err != nil {
		return ConsentRecord{}, err
	}
	if in.Scope, err = text(in.Scope, 300, "scope", false); err != nil {
		return ConsentRecord{}, err
	}
	if in.PolicyVersion, err = text(in.PolicyVersion, 100, "policyVersion", true); err != nil {
		return ConsentRecord{}, err
	}
	if in.Decision != ConsentGranted && in.Decision != ConsentWithdrawn {
		return ConsentRecord{}, fmt.Errorf("%w: decision must be granted or withdrawn", ErrInvalid)
	}
	if in.Proof, err = text(in.Proof, 300, "proof", false); err != nil {
		return ConsentRecord{}, err
	}
	if !validDate(in.ExpiresAt) {
		return ConsentRecord{}, fmt.Errorf("%w: expiresAt must be a date (YYYY-MM-DD)", ErrInvalid)
	}
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "consent.record", hash)
		if err != nil || !fresh {
			return false, err
		}
		id := newID()
		record := ConsentRecord{
			ID: id, SubjectType: in.SubjectType, SubjectID: in.SubjectID, Purpose: in.Purpose,
			Scope: in.Scope, PolicyVersion: in.PolicyVersion, Decision: in.Decision, Proof: in.Proof,
			ExpiresAt: in.ExpiresAt, MediaIncluded: in.MediaIncluded, RecordedBy: actor, RecordedAt: now.Format(time.RFC3339),
		}
		state.Consents = append(state.Consents, record)
		if in.Decision == ConsentWithdrawn && consentContainsMedia(in) {
			state.MediaDeletionEvents = append(state.MediaDeletionEvents, MediaDeletionEvent{
				ID: newID(), SubjectType: in.SubjectType, SubjectID: in.SubjectID, Purpose: in.Purpose,
				Status: "queued", At: now.Format(time.RFC3339), By: actor,
			})
		}
		audit(state, now, actor, "consent.record", record.ID+" "+in.Decision+" "+in.Purpose)
		remember(state, op, "consent.record", hash, id)
		return true, nil
	})
	if err != nil {
		return ConsentRecord{}, err
	}
	for i := range state.Consents {
		if state.Consents[i].ID == state.Operations[op].ResultID {
			return state.Consents[i], nil
		}
	}
	return ConsentRecord{}, ErrNotFound
}

// CompleteMediaDeletion appends a completed status for a queued media deletion.
func (s *Service) CompleteMediaDeletion(ctx context.Context, tenantID, branchID, actorID, deletionID string, in MediaCompleteInput) (MediaDeletion, error) {
	if err := s.requireStore(); err != nil {
		return MediaDeletion{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return MediaDeletion{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return MediaDeletion{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return MediaDeletion{}, err
	}
	deletionID = strings.TrimSpace(deletionID)
	if !isUUID(deletionID) {
		return MediaDeletion{}, fmt.Errorf("%w: deletionId must be a UUID", ErrInvalid)
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(map[string]any{"op": "media.complete", "deletionId": deletionID})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "media.complete", hash)
		if err != nil || !fresh {
			return false, err
		}
		current, ok := latestDeletion(state, deletionID)
		if !ok {
			return false, ErrNotFound
		}
		if current.Status == "completed" {
			return false, rule("deletion_completed", "This media deletion is already complete.")
		}
		state.MediaDeletionEvents = append(state.MediaDeletionEvents, MediaDeletionEvent{
			ID: deletionID, SubjectType: current.SubjectType, SubjectID: current.SubjectID, Purpose: current.Purpose,
			Status: "completed", At: now.Format(time.RFC3339), By: actor,
		})
		audit(state, now, actor, "media.deletion.complete", deletionID)
		remember(state, op, "media.complete", hash, deletionID)
		return true, nil
	})
	if err != nil {
		return MediaDeletion{}, err
	}
	derived := deriveMediaDeletions(state.MediaDeletionEvents)
	for _, item := range derived {
		if item.ID == deletionID {
			return item, nil
		}
	}
	return MediaDeletion{}, ErrNotFound
}

func latestDeletion(state *State, deletionID string) (MediaDeletion, bool) {
	for _, item := range deriveMediaDeletions(state.MediaDeletionEvents) {
		if item.ID == deletionID {
			return item, true
		}
	}
	return MediaDeletion{}, false
}

func deriveMediaDeletions(events []MediaDeletionEvent) []MediaDeletion {
	out := []MediaDeletion{}
	index := map[string]int{}
	for _, event := range events {
		at, ok := index[event.ID]
		if !ok {
			index[event.ID] = len(out)
			out = append(out, MediaDeletion{
				ID: event.ID, SubjectType: event.SubjectType, SubjectID: event.SubjectID,
				Purpose: event.Purpose, Status: event.Status, RequestedAt: event.At,
			})
			at = len(out) - 1
		}
		if event.Status == "completed" {
			out[at].Status = "completed"
			out[at].CompletedAt = event.At
			out[at].CompletedBy = event.By
		}
	}
	return out
}

// CreateRequest logs a data-subject request with a due date and required exports.
func (s *Service) CreateRequest(ctx context.Context, tenantID, branchID, actorID string, in DSRInput) (DataRequest, error) {
	if err := s.requireStore(); err != nil {
		return DataRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return DataRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return DataRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return DataRequest{}, err
	}
	if in.Requester, err = text(in.Requester, 200, "requester", true); err != nil {
		return DataRequest{}, err
	}
	if in.RequesterContact, err = text(in.RequesterContact, 200, "requesterContact", false); err != nil {
		return DataRequest{}, err
	}
	in.SubjectType = strings.TrimSpace(in.SubjectType)
	in.SubjectID = strings.TrimSpace(in.SubjectID)
	in.Kind = strings.TrimSpace(in.Kind)
	in.DueAt = strings.TrimSpace(in.DueAt)
	if !validSubjectType(in.SubjectType) {
		return DataRequest{}, fmt.Errorf("%w: subjectType must be guardian, student or staff", ErrInvalid)
	}
	if !isUUID(in.SubjectID) {
		return DataRequest{}, fmt.Errorf("%w: subjectId must be a UUID", ErrInvalid)
	}
	if in.Kind != "access" && in.Kind != "correction" && in.Kind != "deletion" {
		return DataRequest{}, fmt.Errorf("%w: kind must be access, correction or deletion", ErrInvalid)
	}
	if in.Details, err = text(in.Details, 2000, "details", true); err != nil {
		return DataRequest{}, err
	}
	if !validDate(in.DueAt) || (in.DueAt != "" && len(in.DueAt) != 10) {
		return DataRequest{}, fmt.Errorf("%w: dueAt must be a date (YYYY-MM-DD)", ErrInvalid)
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "dsr.create", hash)
		if err != nil || !fresh {
			return false, err
		}
		due := in.DueAt
		if due == "" {
			due = now.AddDate(0, 0, 30).Format("2006-01-02")
		}
		id := newID()
		state.Requests = append(state.Requests, DataRequest{
			ID: id, Requester: in.Requester, RequesterContact: in.RequesterContact, SubjectType: in.SubjectType,
			SubjectID: in.SubjectID, Kind: in.Kind, Details: in.Details, Status: RequestOpen, DueAt: due,
			RequiredExports: requiredExports(in.Kind), Exports: []DSRExport{}, Events: []DSREvent{},
			CreatedBy: actor, CreatedAt: now.Format(time.RFC3339),
		})
		audit(state, now, actor, "dsr.create", id+" "+in.Kind)
		remember(state, op, "dsr.create", hash, id)
		return true, nil
	})
	if err != nil {
		return DataRequest{}, err
	}
	return findRequest(state, state.Operations[op].ResultID)
}

func findRequest(state State, requestID string) (DataRequest, error) {
	for i := range state.Requests {
		if state.Requests[i].ID == requestID {
			return state.Requests[i], nil
		}
	}
	return DataRequest{}, ErrNotFound
}

// AppendRequestEvent adds a note, export or closure decision to a request.
func (s *Service) AppendRequestEvent(ctx context.Context, tenantID, branchID, actorID, requestID string, in DSREventInput) (DataRequest, error) {
	if err := s.requireStore(); err != nil {
		return DataRequest{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return DataRequest{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return DataRequest{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return DataRequest{}, err
	}
	requestID = strings.TrimSpace(requestID)
	if !isUUID(requestID) {
		return DataRequest{}, fmt.Errorf("%w: requestId must be a UUID", ErrInvalid)
	}
	in.Action = strings.TrimSpace(in.Action)
	if in.Action != "note" && in.Action != "export" && in.Action != "close" && in.Action != "reject" {
		return DataRequest{}, fmt.Errorf("%w: action must be note, export, close or reject", ErrInvalid)
	}
	requiredNote := in.Action == "close" || in.Action == "reject"
	if in.Note, err = text(in.Note, 2000, "note", requiredNote); err != nil {
		return DataRequest{}, err
	}
	if in.Action == "export" {
		if in.ExportName, err = text(in.ExportName, 200, "exportName", true); err != nil {
			return DataRequest{}, err
		}
	} else {
		in.ExportName = ""
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(map[string]any{"op": "dsr.event", "requestId": requestID, "action": in.Action, "note": in.Note, "exportName": in.ExportName})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "dsr.event", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.Requests {
			if state.Requests[i].ID == requestID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		req := &state.Requests[index]
		if req.Status == RequestClosed || req.Status == RequestRejected {
			return false, rule("request_closed", "This request is already closed.")
		}
		at := now.Format(time.RFC3339)
		event := DSREvent{ID: newID(), Action: in.Action, Note: in.Note, At: at, By: actor}
		switch in.Action {
		case "note":
			if req.Status == RequestOpen {
				req.Status = RequestInProgress
			}
		case "export":
			if req.Status == RequestOpen {
				req.Status = RequestInProgress
			}
			req.Exports = append(req.Exports, DSRExport{ID: newID(), Name: in.ExportName, Note: in.Note, At: at, By: actor})
		case "close":
			if len(req.Exports) == 0 {
				return false, rule("required_export_missing", "Add at least one required export before closing the request.")
			}
			req.Status = RequestClosed
		case "reject":
			req.Status = RequestRejected
		}
		req.Events = append(req.Events, event)
		audit(state, now, actor, "dsr."+in.Action, requestID)
		remember(state, op, "dsr.event", hash, requestID)
		return true, nil
	})
	if err != nil {
		return DataRequest{}, err
	}
	return findRequest(state, requestID)
}

// PublishPolicy appends a new immutable version for a policy key.
func (s *Service) PublishPolicy(ctx context.Context, tenantID, branchID, actorID string, in PolicyInput) (PolicyVersion, error) {
	if err := s.requireStore(); err != nil {
		return PolicyVersion{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PolicyVersion{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PolicyVersion{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PolicyVersion{}, err
	}
	if in.PolicyKey, err = text(in.PolicyKey, 100, "policyKey", true); err != nil {
		return PolicyVersion{}, err
	}
	if in.Title, err = text(in.Title, 200, "title", true); err != nil {
		return PolicyVersion{}, err
	}
	if in.Body, err = text(in.Body, 20000, "body", true); err != nil {
		return PolicyVersion{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "policy.publish", hash)
		if err != nil || !fresh {
			return false, err
		}
		version := 1
		for _, policy := range state.Policies {
			if policy.PolicyKey == in.PolicyKey && policy.Version >= version {
				version = policy.Version + 1
			}
		}
		id := newID()
		state.Policies = append(state.Policies, PolicyVersion{
			ID: id, PolicyKey: in.PolicyKey, Title: in.Title, Body: in.Body, Version: version,
			RequiresAck: in.RequiresAck, PublishedBy: actor, PublishedAt: now.Format(time.RFC3339),
		})
		audit(state, now, actor, "policy.publish", id+" "+in.PolicyKey+" v"+fmt.Sprint(version))
		remember(state, op, "policy.publish", hash, id)
		return true, nil
	})
	if err != nil {
		return PolicyVersion{}, err
	}
	for _, policy := range state.Policies {
		if policy.ID == state.Operations[op].ResultID {
			return policy, nil
		}
	}
	return PolicyVersion{}, ErrNotFound
}

// AcknowledgePolicy records the caller's acknowledgement of one policy version.
// Each acknowledgement carries a digest chained to the previous one, so any
// edit to an earlier entry breaks the chain.
func (s *Service) AcknowledgePolicy(ctx context.Context, tenantID, branchID, actorID, versionID string, in AcknowledgeInput) (Acknowledgement, error) {
	if err := s.requireStore(); err != nil {
		return Acknowledgement{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Acknowledgement{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Acknowledgement{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return Acknowledgement{}, err
	}
	versionID = strings.TrimSpace(versionID)
	if !isUUID(versionID) {
		return Acknowledgement{}, fmt.Errorf("%w: policyVersionId must be a UUID", ErrInvalid)
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(map[string]any{"op": "policy.ack", "versionId": versionID})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "policy.ack", hash)
		if err != nil || !fresh {
			return false, err
		}
		var target *PolicyVersion
		for i := range state.Policies {
			if state.Policies[i].ID == versionID {
				target = &state.Policies[i]
				break
			}
		}
		if target == nil {
			return false, ErrNotFound
		}
		if !target.RequiresAck {
			return false, rule("acknowledgement_not_required", "This policy does not require acknowledgement.")
		}
		for _, ack := range state.Acknowledgements {
			if ack.PolicyVersionID == versionID && ack.Actor == actor {
				return false, rule("already_acknowledged", "You have already acknowledged this policy version.")
			}
		}
		previous := ""
		if n := len(state.Acknowledgements); n > 0 {
			previous = state.Acknowledgements[n-1].Digest
		}
		at := now.Format(time.RFC3339)
		id := newID()
		ack := Acknowledgement{
			ID: id, PolicyVersionID: versionID, Actor: actor, At: at,
			Digest: digestChain(previous, versionID, actor, at),
		}
		state.Acknowledgements = append(state.Acknowledgements, ack)
		audit(state, now, actor, "policy.acknowledge", versionID)
		remember(state, op, "policy.ack", hash, id)
		return true, nil
	})
	if err != nil {
		return Acknowledgement{}, err
	}
	for _, ack := range state.Acknowledgements {
		if ack.ID == state.Operations[op].ResultID {
			return ack, nil
		}
	}
	return Acknowledgement{}, ErrNotFound
}

// CreateLegalTemplate appends a new draft template version for counsel review.
func (s *Service) CreateLegalTemplate(ctx context.Context, tenantID, branchID, actorID string, in LegalInput) (LegalTemplate, error) {
	if err := s.requireStore(); err != nil {
		return LegalTemplate{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return LegalTemplate{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return LegalTemplate{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return LegalTemplate{}, err
	}
	in.Kind = strings.TrimSpace(in.Kind)
	if !validLegalKind(in.Kind) {
		return LegalTemplate{}, fmt.Errorf("%w: kind is not a supported legal template", ErrInvalid)
	}
	if in.Title, err = text(in.Title, 200, "title", true); err != nil {
		return LegalTemplate{}, err
	}
	if in.Body, err = text(in.Body, 20000, "body", true); err != nil {
		return LegalTemplate{}, err
	}
	seen := map[string]bool{}
	fields := []string{}
	for _, raw := range in.MergeFields {
		field := strings.TrimSpace(raw)
		if field == "" || seen[field] {
			continue
		}
		if len(field) > 80 || len(fields) >= 30 {
			return LegalTemplate{}, fmt.Errorf("%w: mergeFields are invalid or too many", ErrInvalid)
		}
		seen[field] = true
		fields = append(fields, field)
	}
	in.MergeFields = fields
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "legal.create", hash)
		if err != nil || !fresh {
			return false, err
		}
		version := 1
		for _, template := range state.LegalTemplates {
			if template.Kind == in.Kind && template.Version >= version {
				version = template.Version + 1
			}
		}
		id := newID()
		state.LegalTemplates = append(state.LegalTemplates, LegalTemplate{
			ID: id, Kind: in.Kind, Title: in.Title, Body: in.Body, Version: version,
			MergeFields: fields, Status: "draft", Reviews: []LegalReview{}, CreatedBy: actor, CreatedAt: now.Format(time.RFC3339),
		})
		audit(state, now, actor, "legal.create", id+" "+in.Kind)
		remember(state, op, "legal.create", hash, id)
		return true, nil
	})
	if err != nil {
		return LegalTemplate{}, err
	}
	for _, template := range state.LegalTemplates {
		if template.ID == state.Operations[op].ResultID {
			return template, nil
		}
	}
	return LegalTemplate{}, ErrNotFound
}

// ReviewLegalTemplate appends counsel review feedback to a template.
func (s *Service) ReviewLegalTemplate(ctx context.Context, tenantID, branchID, actorID, templateID string, in LegalReviewInput) (LegalTemplate, error) {
	if err := s.requireStore(); err != nil {
		return LegalTemplate{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return LegalTemplate{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return LegalTemplate{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return LegalTemplate{}, err
	}
	templateID = strings.TrimSpace(templateID)
	if !isUUID(templateID) {
		return LegalTemplate{}, fmt.Errorf("%w: templateId must be a UUID", ErrInvalid)
	}
	in.Decision = strings.TrimSpace(in.Decision)
	if in.Decision != "approved" && in.Decision != "changes_requested" {
		return LegalTemplate{}, fmt.Errorf("%w: decision must be approved or changes_requested", ErrInvalid)
	}
	if in.Note, err = text(in.Note, 2000, "note", true); err != nil {
		return LegalTemplate{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(map[string]any{"op": "legal.review", "templateId": templateID, "decision": in.Decision, "note": in.Note})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, _, err := replay(state, op, "legal.review", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.LegalTemplates {
			if state.LegalTemplates[i].ID == templateID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		template := &state.LegalTemplates[index]
		at := now.Format(time.RFC3339)
		template.Reviews = append(template.Reviews, LegalReview{ID: newID(), Decision: in.Decision, Note: in.Note, At: at, By: actor})
		template.Status = in.Decision
		audit(state, now, actor, "legal.review", templateID+" "+in.Decision)
		remember(state, op, "legal.review", hash, templateID)
		return true, nil
	})
	if err != nil {
		return LegalTemplate{}, err
	}
	for _, template := range state.LegalTemplates {
		if template.ID == templateID {
			return template, nil
		}
	}
	return LegalTemplate{}, ErrNotFound
}

// Overview returns the permitted sections. Reading the request desk appends an
// access log entry.
func (s *Service) Overview(ctx context.Context, tenantID, branchID, actorID string, allowed Sections) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return Overview{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return Overview{}, err
	}
	var state State
	if allowed.DSR {
		state, err = s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
			state.AccessLog = append(state.AccessLog, AccessEvent{ID: newID(), Actor: actor, Section: "dsr", At: now})
			return true, nil
		})
	} else {
		state, err = s.Store.Load(ctx, tenant, branch)
		ensureState(&state)
	}
	if err != nil {
		return Overview{}, err
	}
	view := Overview{
		Consents: []ConsentRecord{}, EffectiveConsents: []ConsentEffective{}, MediaDeletions: []MediaDeletion{},
		DSRequests: []DataRequest{}, Policies: []PolicyVersion{}, Acknowledgements: []Acknowledgement{},
		Unacknowledged: []PolicyVersion{}, LegalTemplates: []LegalTemplate{},
		AccessCount: len(state.AccessLog), AuditCount: len(state.Audit),
	}
	if allowed.Consent {
		view.Consents = state.Consents
		view.EffectiveConsents = effectiveConsents(state.Consents, s.now())
		view.MediaDeletions = deriveMediaDeletions(state.MediaDeletionEvents)
	}
	if allowed.DSR {
		view.DSRequests = state.Requests
	}
	if allowed.Policy {
		view.Policies = state.Policies
		view.Acknowledgements = state.Acknowledgements
		view.Unacknowledged = unacknowledgedFor(state, actor)
	}
	if allowed.Legal {
		view.LegalTemplates = state.LegalTemplates
	}
	return view, nil
}

func effectiveConsents(records []ConsentRecord, now time.Time) []ConsentEffective {
	out := []ConsentEffective{}
	index := map[string]int{}
	today := now.Format("2006-01-02")
	for _, record := range records {
		key := record.SubjectType + "|" + record.SubjectID + "|" + record.Purpose
		expired := record.ExpiresAt != "" && record.ExpiresAt < today
		item := ConsentEffective{
			SubjectType: record.SubjectType, SubjectID: record.SubjectID, Purpose: record.Purpose,
			Decision: record.Decision, ExpiresAt: record.ExpiresAt,
			Effective: record.Decision == ConsentGranted && !expired, RecordedAt: record.RecordedAt,
		}
		if at, ok := index[key]; ok {
			out[at] = item
		} else {
			index[key] = len(out)
			out = append(out, item)
		}
	}
	return out
}

func unacknowledgedFor(state State, actor string) []PolicyVersion {
	latest := map[string]int{}
	for i, policy := range state.Policies {
		if at, ok := latest[policy.PolicyKey]; !ok || policy.Version > state.Policies[at].Version {
			latest[policy.PolicyKey] = i
		}
	}
	acked := map[string]bool{}
	for _, ack := range state.Acknowledgements {
		if ack.Actor == actor {
			acked[ack.PolicyVersionID] = true
		}
	}
	out := []PolicyVersion{}
	for i, policy := range state.Policies {
		if latest[policy.PolicyKey] != i || !policy.RequiresAck || acked[policy.ID] {
			continue
		}
		out = append(out, policy)
	}
	return out
}
