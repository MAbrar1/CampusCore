package public

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
)

// WebsiteActor is recorded for anonymous public site submissions. It is not a
// staff user id and no personal data is stored in audit details.
const WebsiteActor = "public-website"

// Store persists the branch public website document with optimistic versioning.
type Store interface {
	Load(ctx context.Context, tenantID, branchID string) (State, error)
	Save(ctx context.Context, tenantID, branchID, actorID string, expectedVersion int64, state State) (State, error)
}

// Service applies public website, admission, fee disclosure, result lookup and
// verification rules.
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

func normalizeDocuments(raw []LeadDocument) ([]LeadDocument, error) {
	if len(raw) > maxLeadDocuments {
		return nil, fmt.Errorf("%w: at most %d documents are allowed", ErrInvalid, maxLeadDocuments)
	}
	docs := []LeadDocument{}
	seen := map[string]bool{}
	for _, doc := range raw {
		name, err := text(doc.Name, 200, "document name", true)
		if err != nil {
			return nil, err
		}
		mime, err := text(doc.MimeType, 100, "document mimeType", true)
		if err != nil {
			return nil, err
		}
		checksum := strings.TrimSpace(doc.Checksum)
		if !hexPattern.MatchString(checksum) {
			return nil, fmt.Errorf("%w: document checksum must be a hex digest", ErrInvalid)
		}
		if doc.SizeBytes <= 0 || doc.SizeBytes > maxLeadDocumentBytes {
			return nil, fmt.Errorf("%w: document size is out of range", ErrInvalid)
		}
		key := strings.ToLower(checksum)
		if seen[key] {
			continue
		}
		seen[key] = true
		docs = append(docs, LeadDocument{Name: name, MimeType: mime, SizeBytes: doc.SizeBytes, Checksum: checksum})
	}
	return docs, nil
}

func validPhone(value string) bool {
	digits := 0
	for _, r := range value {
		switch {
		case r >= '0' && r <= '9':
			digits++
		case r == '+' || r == ' ' || r == '-' || r == '(' || r == ')':
		default:
			return false
		}
	}
	return digits >= 7 && digits <= 15
}

func validateAdmission(studentName, guardianName, guardianPhone, guardianEmail, classApplied, message string) ([]string, error) {
	var err error
	fields := make([]string, 6)
	if fields[0], err = text(studentName, 120, "studentName", true); err != nil {
		return nil, err
	}
	if fields[1], err = text(guardianName, 120, "guardianName", true); err != nil {
		return nil, err
	}
	if fields[2], err = text(guardianPhone, 40, "guardianPhone", true); err != nil {
		return nil, err
	}
	if !validPhone(fields[2]) {
		return nil, fmt.Errorf("%w: guardianPhone must be a phone number", ErrInvalid)
	}
	if fields[3], err = text(guardianEmail, 200, "guardianEmail", false); err != nil {
		return nil, err
	}
	if fields[4], err = text(classApplied, 80, "classApplied", true); err != nil {
		return nil, err
	}
	if fields[5], err = text(message, 2000, "message", false); err != nil {
		return nil, err
	}
	return fields, nil
}

func normalizeFeeRows(raw []FeeClassRow) ([]FeeClassRow, error) {
	if len(raw) == 0 || len(raw) > 60 {
		return nil, fmt.Errorf("%w: rows must list between 1 and 60 classes", ErrInvalid)
	}
	rows := make([]FeeClassRow, 0, len(raw))
	seen := map[string]bool{}
	for _, row := range raw {
		className, err := text(row.ClassName, 120, "className", true)
		if err != nil {
			return nil, err
		}
		key := strings.ToLower(className)
		if seen[key] {
			return nil, fmt.Errorf("%w: duplicate class row", ErrInvalid)
		}
		seen[key] = true
		if len(row.Items) == 0 || len(row.Items) > 40 {
			return nil, fmt.Errorf("%w: each class row needs between 1 and 40 fee lines", ErrInvalid)
		}
		items := make([]FeeLine, 0, len(row.Items))
		total := int64(0)
		for _, item := range row.Items {
			head, err := text(item.Head, 120, "fee head", true)
			if err != nil {
				return nil, err
			}
			if item.AmountMinor < 0 || item.AmountMinor > 1_000_000_000_000 {
				return nil, fmt.Errorf("%w: amountMinor is out of range", ErrInvalid)
			}
			total += item.AmountMinor
			items = append(items, FeeLine{Head: head, AmountMinor: item.AmountMinor})
		}
		rows = append(rows, FeeClassRow{ClassName: className, Items: items, TotalMinor: total})
	}
	return rows, nil
}

func normalizeSubjects(raw []ResultSubject) ([]ResultSubject, int64, int64, error) {
	if len(raw) == 0 || len(raw) > 30 {
		return nil, 0, 0, fmt.Errorf("%w: subjects must list between 1 and 30 subjects", ErrInvalid)
	}
	subjects := make([]ResultSubject, 0, len(raw))
	var totalMax, totalMarks int64
	for _, item := range raw {
		name, err := text(item.Name, 120, "subject name", true)
		if err != nil {
			return nil, 0, 0, err
		}
		if item.MaxMarksX100 <= 0 || item.MaxMarksX100 > 100_000_000 {
			return nil, 0, 0, fmt.Errorf("%w: maxMarksX100 is out of range", ErrInvalid)
		}
		if item.MarksX100 < 0 || item.MarksX100 > item.MaxMarksX100 {
			return nil, 0, 0, fmt.Errorf("%w: marksX100 must be between 0 and maxMarksX100", ErrInvalid)
		}
		totalMax += item.MaxMarksX100
		totalMarks += item.MarksX100
		subjects = append(subjects, ResultSubject{Name: name, MaxMarksX100: item.MaxMarksX100, MarksX100: item.MarksX100})
	}
	return subjects, totalMarks, totalMax, nil
}

// gradeFor maps a percentage scaled by 100 to a letter grade.
func gradeFor(percentageX100 int64) string {
	switch {
	case percentageX100 >= 9000:
		return "A+"
	case percentageX100 >= 8000:
		return "A"
	case percentageX100 >= 7000:
		return "B"
	case percentageX100 >= 6000:
		return "C"
	case percentageX100 >= 5000:
		return "D"
	case percentageX100 >= 4000:
		return "E"
	}
	return "F"
}

// PublishSite publishes the branch public profile and its site window.
func (s *Service) PublishSite(ctx context.Context, tenantID, branchID, actorID string, in SiteInput) (SiteProfile, error) {
	if err := s.requireStore(); err != nil {
		return SiteProfile{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return SiteProfile{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return SiteProfile{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return SiteProfile{}, err
	}
	if in.NameEn, err = text(in.NameEn, 160, "nameEn", true); err != nil {
		return SiteProfile{}, err
	}
	if in.NameUr, err = text(in.NameUr, 160, "nameUr", false); err != nil {
		return SiteProfile{}, err
	}
	if in.TaglineEn, err = text(in.TaglineEn, 240, "taglineEn", false); err != nil {
		return SiteProfile{}, err
	}
	if in.TaglineUr, err = text(in.TaglineUr, 240, "taglineUr", false); err != nil {
		return SiteProfile{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "site.publish", hash)
		if err != nil || !fresh {
			return false, err
		}
		state.Site.NameEn, state.Site.NameUr = in.NameEn, in.NameUr
		state.Site.TaglineEn, state.Site.TaglineUr = in.TaglineEn, in.TaglineUr
		state.Site.Published = true
		state.Site.PublishedAt = now.Format(time.RFC3339)
		state.Site.UnpublishedAt = ""
		if state.Site.CacheTtlSeconds <= 0 {
			state.Site.CacheTtlSeconds = DefaultCacheTTLSeconds
		}
		audit(state, now, actor, "public.site.publish", branch)
		remember(state, op, "site.publish", hash, branch)
		return true, nil
	})
	if err != nil {
		return SiteProfile{}, err
	}
	return state.Site, nil
}

// UnpublishSite hides the branch public site. Public responses stop showing it
// at once and caches drop it within the stated cache window.
func (s *Service) UnpublishSite(ctx context.Context, tenantID, branchID, actorID string, in UnpublishInput) (SiteProfile, error) {
	if err := s.requireStore(); err != nil {
		return SiteProfile{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return SiteProfile{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return SiteProfile{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return SiteProfile{}, err
	}
	if in.Reason, err = text(in.Reason, 500, "reason", true); err != nil {
		return SiteProfile{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "site.unpublish", hash)
		if err != nil || !fresh {
			return false, err
		}
		if !state.Site.Published {
			return false, rule("already_unpublished", "The public site is already unpublished.")
		}
		state.Site.Published = false
		state.Site.UnpublishedAt = now.Format(time.RFC3339)
		audit(state, now, actor, "public.site.unpublish", in.Reason)
		remember(state, op, "site.unpublish", hash, branch)
		return true, nil
	})
	if err != nil {
		return SiteProfile{}, err
	}
	return state.Site, nil
}

// CreatePage appends a draft page version with English and Urdu fields.
func (s *Service) CreatePage(ctx context.Context, tenantID, branchID, actorID string, in PageInput) (PageVersion, error) {
	if err := s.requireStore(); err != nil {
		return PageVersion{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PageVersion{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PageVersion{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PageVersion{}, err
	}
	in.Slug = strings.ToLower(strings.TrimSpace(in.Slug))
	if !slugPattern.MatchString(in.Slug) {
		return PageVersion{}, fmt.Errorf("%w: slug must be lowercase letters, digits or hyphens", ErrInvalid)
	}
	if in.TitleEn, err = text(in.TitleEn, 200, "titleEn", true); err != nil {
		return PageVersion{}, err
	}
	if in.TitleUr, err = text(in.TitleUr, 200, "titleUr", false); err != nil {
		return PageVersion{}, err
	}
	if in.BodyEn, err = text(in.BodyEn, 20000, "bodyEn", true); err != nil {
		return PageVersion{}, err
	}
	if in.BodyUr, err = text(in.BodyUr, 20000, "bodyUr", false); err != nil {
		return PageVersion{}, err
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "page.create", hash)
		if err != nil || !fresh {
			return false, err
		}
		version := 1
		for _, page := range state.Pages {
			if page.Slug == in.Slug && page.Version >= version {
				version = page.Version + 1
			}
		}
		id := newID()
		state.Pages = append(state.Pages, PageVersion{
			ID: id, Slug: in.Slug, TitleEn: in.TitleEn, TitleUr: in.TitleUr, BodyEn: in.BodyEn,
			BodyUr: in.BodyUr, Version: version, Status: PageDraft,
			UpdatedAt: now.Format(time.RFC3339), UpdatedBy: actor,
		})
		audit(state, now, actor, "public.page.create", id+" "+in.Slug)
		remember(state, op, "page.create", hash, id)
		return true, nil
	})
	if err != nil {
		return PageVersion{}, err
	}
	for _, page := range state.Pages {
		if page.ID == state.Operations[op].ResultID {
			return page, nil
		}
	}
	return PageVersion{}, ErrNotFound
}

// PublishPage publishes one draft page version and supersedes the earlier
// published version of the same slug.
func (s *Service) PublishPage(ctx context.Context, tenantID, branchID, actorID, pageID string, in PageActionInput) (PageVersion, error) {
	if err := s.requireStore(); err != nil {
		return PageVersion{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PageVersion{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PageVersion{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PageVersion{}, err
	}
	pageID = strings.TrimSpace(pageID)
	if !isUUID(pageID) {
		return PageVersion{}, fmt.Errorf("%w: pageId must be a UUID", ErrInvalid)
	}
	hash := hashOf(map[string]any{"op": "page.publish", "pageId": pageID, "branchId": branch})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "page.publish", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.Pages {
			if state.Pages[i].ID == pageID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		page := &state.Pages[index]
		if page.Status != PageDraft {
			return false, rule("already_published", "Only a draft page version can be published.")
		}
		for i := range state.Pages {
			other := &state.Pages[i]
			if other.ID != pageID && other.Slug == page.Slug && other.Status == PagePublished {
				other.Status = PageSuperseded
			}
		}
		page.Status = PagePublished
		page.PublishedAt = now.Format(time.RFC3339)
		page.PublishedBy = actor
		audit(state, now, actor, "public.page.publish", pageID)
		remember(state, op, "page.publish", hash, pageID)
		return true, nil
	})
	if err != nil {
		return PageVersion{}, err
	}
	for _, page := range state.Pages {
		if page.ID == pageID {
			return page, nil
		}
	}
	return PageVersion{}, ErrNotFound
}

// UnpublishPage removes a published page from the public site.
func (s *Service) UnpublishPage(ctx context.Context, tenantID, branchID, actorID, pageID string, in UnpublishInput) (PageVersion, error) {
	if err := s.requireStore(); err != nil {
		return PageVersion{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return PageVersion{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PageVersion{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return PageVersion{}, err
	}
	pageID = strings.TrimSpace(pageID)
	if !isUUID(pageID) {
		return PageVersion{}, fmt.Errorf("%w: pageId must be a UUID", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, 500, "reason", true); err != nil {
		return PageVersion{}, err
	}
	hash := hashOf(map[string]any{"op": "page.unpublish", "pageId": pageID, "reason": in.Reason})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "page.unpublish", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.Pages {
			if state.Pages[i].ID == pageID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		page := &state.Pages[index]
		if page.Status != PagePublished {
			return false, rule("not_published", "Only a published page can be unpublished.")
		}
		page.Status = PageUnpublished
		audit(state, now, actor, "public.page.unpublish", pageID+" "+in.Reason)
		remember(state, op, "page.unpublish", hash, pageID)
		return true, nil
	})
	if err != nil {
		return PageVersion{}, err
	}
	for _, page := range state.Pages {
		if page.ID == pageID {
			return page, nil
		}
	}
	return PageVersion{}, ErrNotFound
}

// SaveAdmissionDraft autosaves an online admission form under an opaque draft
// token. No login is required and no personal data is returned.
func (s *Service) SaveAdmissionDraft(ctx context.Context, tenantID, branchID string, in AdmissionDraftInput) (AdmissionDraftView, error) {
	if err := s.requireStore(); err != nil {
		return AdmissionDraftView{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return AdmissionDraftView{}, err
	}
	fields, err := validateAdmission(in.StudentName, in.GuardianName, in.GuardianPhone, in.GuardianEmail, in.ClassApplied, in.Message)
	if err != nil {
		return AdmissionDraftView{}, err
	}
	token := newToken()
	digest := tokenHash(token)
	var savedAt string
	_, err = s.update(ctx, tenant, branch, WebsiteActor, func(state *State, now time.Time) (bool, error) {
		drafts := make([]AdmissionDraft, 0, len(state.Drafts)+1)
		for _, draft := range state.Drafts {
			if expires, parseErr := time.Parse(time.RFC3339, draft.ExpiresAt); parseErr == nil && now.After(expires) {
				continue
			}
			if draft.TokenHash == digest {
				continue
			}
			drafts = append(drafts, draft)
		}
		savedAt = now.Format(time.RFC3339)
		drafts = append(drafts, AdmissionDraft{
			TokenHash: digest, StudentName: fields[0], GuardianName: fields[1], GuardianPhone: fields[2],
			GuardianEmail: fields[3], ClassApplied: fields[4], Message: fields[5],
			UpdatedAt: savedAt, ExpiresAt: now.Add(defaultDraftTTL).Format(time.RFC3339),
		})
		state.Drafts = drafts
		return true, nil
	})
	if err != nil {
		return AdmissionDraftView{}, err
	}
	return AdmissionDraftView{DraftToken: token, SavedAt: savedAt}, nil
}

// SubmitAdmission records an online admission form as an enquiry-intake lead
// with spam protection. A honeypot hit or a too-fast submit is stored flagged;
// the public receipt is the same either way so bots learn nothing.
func (s *Service) SubmitAdmission(ctx context.Context, tenantID, branchID string, in AdmissionInput) (AdmissionReceipt, error) {
	if err := s.requireStore(); err != nil {
		return AdmissionReceipt{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return AdmissionReceipt{}, err
	}
	fields, err := validateAdmission(in.StudentName, in.GuardianName, in.GuardianPhone, in.GuardianEmail, in.ClassApplied, in.Message)
	if err != nil {
		return AdmissionReceipt{}, err
	}
	docs, err := normalizeDocuments(in.Documents)
	if err != nil {
		return AdmissionReceipt{}, err
	}
	flagReason := ""
	if strings.TrimSpace(in.Website) != "" {
		flagReason = "honeypot"
	} else if in.ElapsedMs < 1500 {
		flagReason = "too_fast"
	}
	draftDigest := ""
	if token := strings.TrimSpace(in.DraftToken); token != "" {
		draftDigest = tokenHash(token)
	}
	reference := "WEB-" + strings.ToUpper(newID()[:8])
	_, err = s.update(ctx, tenant, branch, WebsiteActor, func(state *State, now time.Time) (bool, error) {
		state.Leads = append(state.Leads, AdmissionLead{
			ID: newID(), Reference: reference, StudentName: fields[0], GuardianName: fields[1],
			GuardianPhone: fields[2], GuardianEmail: fields[3], ClassApplied: fields[4], Message: fields[5],
			Documents: docs, Source: "website", Stage: LeadStageEnquiry,
			Flagged: flagReason != "", FlagReason: flagReason, SubmittedAt: now.Format(time.RFC3339),
		})
		if draftDigest != "" {
			kept := make([]AdmissionDraft, 0, len(state.Drafts))
			for _, draft := range state.Drafts {
				if draft.TokenHash != draftDigest {
					kept = append(kept, draft)
				}
			}
			state.Drafts = kept
		}
		audit(state, now, WebsiteActor, "public.admission.received", reference)
		return true, nil
	})
	if err != nil {
		return AdmissionReceipt{}, err
	}
	return AdmissionReceipt{Reference: reference, Status: "received"}, nil
}

// CreateFeeDisclosure appends a draft fee schedule version tied to a fee
// change. Publishing requires an approval reference.
func (s *Service) CreateFeeDisclosure(ctx context.Context, tenantID, branchID, actorID string, in FeeDisclosureInput) (FeeDisclosure, error) {
	if err := s.requireStore(); err != nil {
		return FeeDisclosure{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return FeeDisclosure{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return FeeDisclosure{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return FeeDisclosure{}, err
	}
	in.EffectiveFrom = strings.TrimSpace(in.EffectiveFrom)
	if !validDate(in.EffectiveFrom) {
		return FeeDisclosure{}, fmt.Errorf("%w: effectiveFrom must be a date (YYYY-MM-DD)", ErrInvalid)
	}
	in.Currency = strings.TrimSpace(in.Currency)
	if !currencyPattern.MatchString(in.Currency) {
		return FeeDisclosure{}, fmt.Errorf("%w: currency must be a three-letter code", ErrInvalid)
	}
	if in.ApprovalRef, err = text(in.ApprovalRef, 200, "approvalRef", false); err != nil {
		return FeeDisclosure{}, err
	}
	rows, err := normalizeFeeRows(in.Rows)
	if err != nil {
		return FeeDisclosure{}, err
	}
	in.Rows = rows
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "fee.create", hash)
		if err != nil || !fresh {
			return false, err
		}
		version := 1
		for _, item := range state.Disclosures {
			if item.Version >= version {
				version = item.Version + 1
			}
		}
		id := newID()
		state.Disclosures = append(state.Disclosures, FeeDisclosure{
			ID: id, Version: version, EffectiveFrom: in.EffectiveFrom, Currency: in.Currency,
			Rows: rows, ApprovalRef: in.ApprovalRef, Status: DisclosureDraft,
			CreatedAt: now.Format(time.RFC3339), CreatedBy: actor,
		})
		audit(state, now, actor, "public.fee.create", id)
		remember(state, op, "fee.create", hash, id)
		return true, nil
	})
	if err != nil {
		return FeeDisclosure{}, err
	}
	for _, item := range state.Disclosures {
		if item.ID == state.Operations[op].ResultID {
			return item, nil
		}
	}
	return FeeDisclosure{}, ErrNotFound
}

// PublishFeeDisclosure publishes a draft fee schedule. The approval reference
// ties it to the fee-change workflow, and the earlier published version is
// kept as superseded history.
func (s *Service) PublishFeeDisclosure(ctx context.Context, tenantID, branchID, actorID, disclosureID string, in PageActionInput) (FeeDisclosure, error) {
	if err := s.requireStore(); err != nil {
		return FeeDisclosure{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return FeeDisclosure{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return FeeDisclosure{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return FeeDisclosure{}, err
	}
	disclosureID = strings.TrimSpace(disclosureID)
	if !isUUID(disclosureID) {
		return FeeDisclosure{}, fmt.Errorf("%w: disclosureId must be a UUID", ErrInvalid)
	}
	hash := hashOf(map[string]any{"op": "fee.publish", "disclosureId": disclosureID, "branchId": branch})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "fee.publish", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.Disclosures {
			if state.Disclosures[i].ID == disclosureID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		item := &state.Disclosures[index]
		if item.Status != DisclosureDraft {
			return false, rule("already_published", "Only a draft fee schedule can be published.")
		}
		if strings.TrimSpace(item.ApprovalRef) == "" {
			return false, rule("approval_required", "An approved fee-change reference is required before publishing.")
		}
		for i := range state.Disclosures {
			other := &state.Disclosures[i]
			if other.ID != disclosureID && other.Status == DisclosurePublished {
				other.Status = DisclosureSuperseded
			}
		}
		item.Status = DisclosurePublished
		item.PublishedAt = now.Format(time.RFC3339)
		item.PublishedBy = actor
		audit(state, now, actor, "public.fee.publish", disclosureID)
		remember(state, op, "fee.publish", hash, disclosureID)
		return true, nil
	})
	if err != nil {
		return FeeDisclosure{}, err
	}
	for _, item := range state.Disclosures {
		if item.ID == disclosureID {
			return item, nil
		}
	}
	return FeeDisclosure{}, ErrNotFound
}

// PublishResult publishes a result sheet for roll-number and date-of-birth
// lookup. The date of birth is stored only as a hash. A newer sheet for the
// same roll number and term supersedes the earlier one.
func (s *Service) PublishResult(ctx context.Context, tenantID, branchID, actorID string, in ResultInput) (ResultView, error) {
	if err := s.requireStore(); err != nil {
		return ResultView{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return ResultView{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ResultView{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return ResultView{}, err
	}
	in.RollNumber = strings.TrimSpace(in.RollNumber)
	if !rollPattern.MatchString(in.RollNumber) {
		return ResultView{}, fmt.Errorf("%w: rollNumber must be letters, digits or hyphens", ErrInvalid)
	}
	in.DateOfBirth = strings.TrimSpace(in.DateOfBirth)
	if !validDate(in.DateOfBirth) {
		return ResultView{}, fmt.Errorf("%w: dateOfBirth must be a date (YYYY-MM-DD)", ErrInvalid)
	}
	if in.StudentName, err = text(in.StudentName, 120, "studentName", true); err != nil {
		return ResultView{}, err
	}
	if in.Term, err = text(in.Term, 80, "term", true); err != nil {
		return ResultView{}, err
	}
	if in.ClassLabel, err = text(in.ClassLabel, 80, "classLabel", true); err != nil {
		return ResultView{}, err
	}
	subjects, totalMarks, totalMax, err := normalizeSubjects(in.Subjects)
	if err != nil {
		return ResultView{}, err
	}
	percentage := (totalMarks*10000 + totalMax/2) / totalMax
	in.Subjects = subjects
	birthHash := dobHash(tenant, branch, in.RollNumber, in.DateOfBirth)
	in.BranchID, in.OperationID = branch, op
	inputHash := hashOf(map[string]any{"input": in, "dob": birthHash})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "result.publish", inputHash)
		if err != nil || !fresh {
			return false, err
		}
		rollKey := strings.ToLower(in.RollNumber)
		version := 1
		for i := range state.Results {
			other := &state.Results[i]
			if strings.ToLower(other.RollNumber) == rollKey && strings.EqualFold(other.Term, in.Term) {
				if other.Version >= version {
					version = other.Version + 1
				}
				if other.Status == ResultPublished {
					other.Status = ResultSuperseded
				}
			}
		}
		id := newID()
		state.Results = append(state.Results, ResultSheet{
			ID: id, Version: version, RollNumber: in.RollNumber, StudentName: in.StudentName,
			DateOfBirthHash: birthHash, Term: in.Term, ClassLabel: in.ClassLabel, Subjects: subjects,
			PercentageX100: percentage, Grade: gradeFor(percentage), Status: ResultPublished,
			PublishedAt: now.Format(time.RFC3339), PublishedBy: actor,
		})
		audit(state, now, actor, "public.result.publish", id)
		remember(state, op, "result.publish", inputHash, id)
		return true, nil
	})
	if err != nil {
		return ResultView{}, err
	}
	for _, sheet := range state.Results {
		if sheet.ID == state.Operations[op].ResultID {
			return resultView(sheet), nil
		}
	}
	return ResultView{}, ErrNotFound
}

// RequestLookupToken checks a roll number and date of birth against the
// published results and returns a short-lived opaque token. Unknown roll
// numbers and wrong dates of birth get the same not-found answer.
func (s *Service) RequestLookupToken(ctx context.Context, tenantID, branchID, rollNumber, dateOfBirth string) (LookupTokenView, error) {
	if err := s.requireStore(); err != nil {
		return LookupTokenView{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return LookupTokenView{}, err
	}
	rollNumber = strings.TrimSpace(rollNumber)
	if !rollPattern.MatchString(rollNumber) {
		return LookupTokenView{}, ErrNotFound
	}
	dateOfBirth = strings.TrimSpace(dateOfBirth)
	if !validDate(dateOfBirth) {
		return LookupTokenView{}, ErrNotFound
	}
	want := dobHash(tenant, branch, rollNumber, dateOfBirth)
	token := newToken()
	digest := tokenHash(token)
	var expiresAt string
	_, err = s.update(ctx, tenant, branch, WebsiteActor, func(state *State, now time.Time) (bool, error) {
		match := ""
		for _, sheet := range state.Results {
			if sheet.Status != ResultPublished {
				continue
			}
			if strings.EqualFold(strings.TrimSpace(sheet.RollNumber), rollNumber) && sheet.DateOfBirthHash == want {
				match = sheet.ID
			}
		}
		if match == "" {
			return false, ErrNotFound
		}
		tokens := make([]LookupToken, 0, len(state.Tokens)+1)
		for _, item := range state.Tokens {
			if expires, parseErr := time.Parse(time.RFC3339, item.ExpiresAt); parseErr == nil && now.After(expires) {
				continue
			}
			tokens = append(tokens, item)
		}
		expiresAt = now.Add(defaultLookupTTL).Format(time.RFC3339)
		tokens = append(tokens, LookupToken{
			TokenHash: digest, ResultID: match, IssuedAt: now.Format(time.RFC3339), ExpiresAt: expiresAt,
		})
		state.Tokens = tokens
		audit(state, now, WebsiteActor, "public.result_lookup.token", match)
		return true, nil
	})
	if err != nil {
		return LookupTokenView{}, err
	}
	return LookupTokenView{Token: token, ExpiresAt: expiresAt}, nil
}

// LookupResult returns the published result for a fresh lookup token. It
// returns no guardian, contact or date-of-birth data.
func (s *Service) LookupResult(ctx context.Context, tenantID, branchID, token string) (ResultView, error) {
	if err := s.requireStore(); err != nil {
		return ResultView{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return ResultView{}, err
	}
	digest := tokenHash(token)
	if strings.TrimSpace(token) == "" {
		return ResultView{}, ErrNotFound
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return ResultView{}, err
	}
	ensureState(&state)
	now := s.now()
	resultID := ""
	for _, item := range state.Tokens {
		if item.TokenHash != digest {
			continue
		}
		expires, parseErr := time.Parse(time.RFC3339, item.ExpiresAt)
		if parseErr != nil || now.After(expires) {
			continue
		}
		resultID = item.ResultID
	}
	if resultID == "" {
		return ResultView{}, ErrNotFound
	}
	for _, sheet := range state.Results {
		if sheet.ID == resultID && sheet.Status == ResultPublished {
			return resultView(sheet), nil
		}
	}
	return ResultView{}, ErrNotFound
}

// IssueCredential issues an opaque, expiring QR verification token for one
// credential. Only the token hash is stored; the token is returned once.
func (s *Service) IssueCredential(ctx context.Context, tenantID, branchID, actorID string, in CredentialInput) (CredentialIssued, error) {
	if err := s.requireStore(); err != nil {
		return CredentialIssued{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return CredentialIssued{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return CredentialIssued{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return CredentialIssued{}, err
	}
	if in.CredRef, err = text(in.CredRef, 120, "credRef", true); err != nil {
		return CredentialIssued{}, err
	}
	in.Kind = strings.TrimSpace(in.Kind)
	if !validCredentialKind(in.Kind) {
		return CredentialIssued{}, fmt.Errorf("%w: kind must be student_card, staff_card, certificate or other", ErrInvalid)
	}
	if in.ExpiresInDays == 0 {
		in.ExpiresInDays = defaultCredentialDays
	}
	if in.ExpiresInDays < 1 || in.ExpiresInDays > 3650 {
		return CredentialIssued{}, fmt.Errorf("%w: expiresInDays must be between 1 and 3650", ErrInvalid)
	}
	in.BranchID, in.OperationID = branch, op
	hash := hashOf(in)
	token := newToken()

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "credential.issue", hash)
		if err != nil || !fresh {
			return false, err
		}
		id := newID()
		state.Credentials = append(state.Credentials, PublicCredential{
			ID: id, CredRef: in.CredRef, Kind: in.Kind, TokenHash: tokenHash(token),
			Status: CredentialActive, IssuedAt: now.Format(time.RFC3339), IssuedBy: actor,
			ExpiresAt: now.Add(time.Duration(in.ExpiresInDays) * 24 * time.Hour).Format(time.RFC3339),
		})
		audit(state, now, actor, "public.credential.issue", id)
		remember(state, op, "credential.issue", hash, id)
		return true, nil
	})
	if err != nil {
		return CredentialIssued{}, err
	}
	for _, cred := range state.Credentials {
		if cred.ID == state.Operations[op].ResultID {
			return CredentialIssued{CredentialView: credentialView(cred), VerifyToken: token}, nil
		}
	}
	return CredentialIssued{}, ErrNotFound
}

// RevokeCredential revokes one public verification credential. The public
// verify page then shows only a minimal invalid status.
func (s *Service) RevokeCredential(ctx context.Context, tenantID, branchID, actorID, credentialID string, in UnpublishInput) (CredentialView, error) {
	if err := s.requireStore(); err != nil {
		return CredentialView{}, err
	}
	actor, err := actorOf(actorID)
	if err != nil {
		return CredentialView{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return CredentialView{}, err
	}
	op, err := requireOp(in.OperationID)
	if err != nil {
		return CredentialView{}, err
	}
	credentialID = strings.TrimSpace(credentialID)
	if !isUUID(credentialID) {
		return CredentialView{}, fmt.Errorf("%w: credentialId must be a UUID", ErrInvalid)
	}
	if in.Reason, err = text(in.Reason, 500, "reason", true); err != nil {
		return CredentialView{}, err
	}
	hash := hashOf(map[string]any{"op": "credential.revoke", "credentialId": credentialID, "reason": in.Reason})

	state, err := s.update(ctx, tenant, branch, actor, func(state *State, now time.Time) (bool, error) {
		fresh, err := freshOperation(state, op, "credential.revoke", hash)
		if err != nil || !fresh {
			return false, err
		}
		index := -1
		for i := range state.Credentials {
			if state.Credentials[i].ID == credentialID {
				index = i
				break
			}
		}
		if index < 0 {
			return false, ErrNotFound
		}
		cred := &state.Credentials[index]
		if cred.Status == CredentialRevoked {
			return false, rule("already_revoked", "This credential is already revoked.")
		}
		cred.Status = CredentialRevoked
		cred.RevokedAt = now.Format(time.RFC3339)
		cred.RevokedBy = actor
		cred.RevokeReason = in.Reason
		audit(state, now, actor, "public.credential.revoke", credentialID)
		remember(state, op, "credential.revoke", hash, credentialID)
		return true, nil
	})
	if err != nil {
		return CredentialView{}, err
	}
	for _, cred := range state.Credentials {
		if cred.ID == credentialID {
			return credentialView(cred), nil
		}
	}
	return CredentialView{}, ErrNotFound
}

// VerifyCredentialToken returns only a minimal valid or invalid status. It
// never returns credential refs, names or any personal data.
func (s *Service) VerifyCredentialToken(ctx context.Context, tenantID, branchID, token string) (VerifyStatus, error) {
	if err := s.requireStore(); err != nil {
		return VerifyStatus{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return VerifyStatus{}, err
	}
	invalid := VerifyStatus{Valid: false, Status: "invalid"}
	if strings.TrimSpace(token) == "" {
		return invalid, nil
	}
	digest := tokenHash(token)
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return VerifyStatus{}, err
	}
	ensureState(&state)
	now := s.now()
	for _, cred := range state.Credentials {
		if cred.TokenHash != digest || cred.Status != CredentialActive {
			continue
		}
		expires, parseErr := time.Parse(time.RFC3339, cred.ExpiresAt)
		if parseErr != nil || now.After(expires) {
			continue
		}
		return VerifyStatus{Valid: true, Status: "valid", Kind: cred.Kind}, nil
	}
	return invalid, nil
}

// Overview returns the staff management view of the public website and growth
// data. Token and date-of-birth hashes are never included.
func (s *Service) Overview(ctx context.Context, tenantID, branchID, actorID string) (Overview, error) {
	if err := s.requireStore(); err != nil {
		return Overview{}, err
	}
	if _, err := actorOf(actorID); err != nil {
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
		Site: state.Site, Pages: append([]PageVersion(nil), state.Pages...),
		Leads: append([]AdmissionLead(nil), state.Leads...),
		Disclosures: append([]FeeDisclosure(nil), state.Disclosures...),
		Results: []ResultView{}, Credentials: []CredentialView{},
		GeneratedAt: s.now().Format(time.RFC3339), AuditCount: len(state.Audit),
	}
	sort.SliceStable(view.Pages, func(i, j int) bool {
		if view.Pages[i].Slug != view.Pages[j].Slug {
			return view.Pages[i].Slug < view.Pages[j].Slug
		}
		return view.Pages[i].Version > view.Pages[j].Version
	})
	sort.SliceStable(view.Leads, func(i, j int) bool { return view.Leads[i].SubmittedAt > view.Leads[j].SubmittedAt })
	sort.SliceStable(view.Disclosures, func(i, j int) bool { return view.Disclosures[i].Version > view.Disclosures[j].Version })
	for _, sheet := range state.Results {
		view.Results = append(view.Results, resultView(sheet))
	}
	sort.SliceStable(view.Results, func(i, j int) bool { return view.Results[i].PublishedAt > view.Results[j].PublishedAt })
	for _, cred := range state.Credentials {
		view.Credentials = append(view.Credentials, credentialView(cred))
	}
	sort.SliceStable(view.Credentials, func(i, j int) bool { return view.Credentials[i].IssuedAt > view.Credentials[j].IssuedAt })
	return view, nil
}

// PublicSite returns the approved public fields for the branch website. When
// the site is unpublished it returns only the unpublished state and cache
// window, so the site disappears from the page and from caches within that
// window.
func (s *Service) PublicSite(ctx context.Context, tenantID, branchID string) (PublicSite, error) {
	if err := s.requireStore(); err != nil {
		return PublicSite{}, err
	}
	tenant, branch, err := scopeOf(tenantID, branchID)
	if err != nil {
		return PublicSite{}, err
	}
	state, err := s.Store.Load(ctx, tenant, branch)
	if err != nil {
		return PublicSite{}, err
	}
	ensureState(&state)
	ttl := state.Site.CacheTtlSeconds
	if ttl <= 0 {
		ttl = DefaultCacheTTLSeconds
	}
	if !state.Site.Published {
		return PublicSite{Published: false, CacheTtlSeconds: ttl, Pages: []PublicPage{}, FeeDisclosure: nil}, nil
	}
	view := PublicSite{
		Published: true, CacheTtlSeconds: ttl,
		NameEn: state.Site.NameEn, NameUr: state.Site.NameUr,
		TaglineEn: state.Site.TaglineEn, TaglineUr: state.Site.TaglineUr,
		Pages: []PublicPage{}, FeeDisclosure: nil,
	}
	for _, page := range state.Pages {
		if page.Status != PagePublished {
			continue
		}
		view.Pages = append(view.Pages, PublicPage{
			Slug: page.Slug, TitleEn: page.TitleEn, TitleUr: page.TitleUr,
			BodyEn: page.BodyEn, BodyUr: page.BodyUr, Version: page.Version,
			PublishedAt: page.PublishedAt,
		})
	}
	sort.SliceStable(view.Pages, func(i, j int) bool { return view.Pages[i].Slug < view.Pages[j].Slug })
	latest := -1
	for i := range state.Disclosures {
		if state.Disclosures[i].Status != DisclosurePublished {
			continue
		}
		if latest < 0 || state.Disclosures[i].Version > state.Disclosures[latest].Version {
			latest = i
		}
	}
	if latest >= 0 {
		item := state.Disclosures[latest]
		view.FeeDisclosure = &PublicFeeDisclosure{
			Version: item.Version, EffectiveFrom: item.EffectiveFrom, Currency: item.Currency,
			Rows: item.Rows, PublishedAt: item.PublishedAt,
		}
	}
	return view, nil
}
