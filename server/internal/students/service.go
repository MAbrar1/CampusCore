package students

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"strings"
	"time"
)

// Store persists students, guardians and identity review requests. The service
// owns every rule; a store only saves and returns rows.
type Store interface {
	CreateStudent(ctx context.Context, tenantID, branchID string, s Student) (Student, error)
	GetStudent(ctx context.Context, tenantID, branchID, studentID string) (Student, error)
	UpdateStudent(ctx context.Context, tenantID, branchID string, s Student, expectedRevision int64) (Student, error)
	RollTaken(ctx context.Context, tenantID, branchID, academicYear, classLabel, sectionLabel, roll, exceptStudentID string) (bool, error)
	AddGuardian(ctx context.Context, tenantID, branchID, studentID string, g Guardian) (Guardian, error)
	CreateReview(ctx context.Context, tenantID, branchID string, r IdentityChange) (IdentityChange, error)
	GetReview(ctx context.Context, tenantID, branchID, reviewID string) (IdentityChange, error)
	PendingReviewForStudent(ctx context.Context, tenantID, branchID, studentID string) (IdentityChange, bool, error)
	UpdateReview(ctx context.Context, tenantID, branchID string, r IdentityChange) error
	ApplyApprovedReview(ctx context.Context, tenantID, branchID string, s Student, expectedRevision int64, r IdentityChange) error
	ListReviews(ctx context.Context, tenantID, branchID, studentID string) ([]IdentityChange, error)
	ListStudents(ctx context.Context, tenantID, branchID, query string) ([]Student, error)
}

// DocumentNumberIssuer allocates the next saved setup number for a document
// kind such as "admission".
type DocumentNumberIssuer interface {
	NextDocumentNumber(ctx context.Context, tenantID, branchID, actorID, kind string) (string, error)
}

// Service applies the student identity rules.
type Service struct {
	Store            Store
	AdmissionNumbers DocumentNumberIssuer
	Now              func() time.Time
}

func (s *Service) now() time.Time {
	if s != nil && s.Now != nil {
		return s.Now().UTC()
	}
	return time.Now().UTC()
}

func newID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("id-%d", time.Now().UnixNano())
	}
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

func requireScope(tenantID, branchID, actorID string) error {
	if strings.TrimSpace(tenantID) == "" || strings.TrimSpace(branchID) == "" || strings.TrimSpace(actorID) == "" {
		return ErrScope
	}
	return nil
}

// CreateStudent validates and stores one learner with their guardians.
func (s *Service) CreateStudent(
	ctx context.Context, tenantID, branchID, actorID string, in StudentInput,
) (Student, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return Student{}, err
	}
	if s == nil || s.Store == nil {
		return Student{}, ErrStore
	}
	normalized, err := normalizeStudentInput(in)
	if err != nil {
		return Student{}, err
	}
	if normalized.RollNumber != "" {
		taken, err := s.Store.RollTaken(ctx, tenantID, branchID, normalized.AcademicYear,
			normalized.ClassLabel, normalized.SectionLabel, normalized.RollNumber, "")
		if err != nil {
			return Student{}, err
		}
		if taken {
			return Student{}, fmt.Errorf("%w: roll number %s is already used in %s %s",
				ErrPlacement, normalized.RollNumber, normalized.ClassLabel, normalized.SectionLabel)
		}
	}
	if normalized.AdmissionNumber == "" {
		if s.AdmissionNumbers == nil {
			return Student{}, fmt.Errorf("%w: admission number is required", ErrStudent)
		}
		generated, err := s.AdmissionNumbers.NextDocumentNumber(ctx, tenantID, branchID, actorID, "admission")
		if err != nil {
			return Student{}, err
		}
		normalized.AdmissionNumber = strings.TrimSpace(generated)
	}
	if normalized.AdmissionNumber == "" || len(normalized.AdmissionNumber) > 40 {
		return Student{}, fmt.Errorf("%w: admission number is required and must be 40 characters or fewer", ErrStudent)
	}
	student := Student{
		ID:              newID(),
		TenantID:        strings.TrimSpace(tenantID),
		BranchID:        strings.TrimSpace(branchID),
		AdmissionNumber: normalized.AdmissionNumber,
		LegalName:       normalized.LegalName,
		CallName:        normalized.CallName,
		UrduName:        normalized.UrduName,
		AcademicYear:    normalized.AcademicYear,
		ClassLabel:      normalized.ClassLabel,
		SectionLabel:    normalized.SectionLabel,
		RollNumber:      normalized.RollNumber,
		Status:          "active",
		ProfileRevision: 1,
		Guardians:       make([]Guardian, 0, len(normalized.Guardians)),
	}
	for _, g := range normalized.Guardians {
		student.Guardians = append(student.Guardians, Guardian{
			ID:           newID(),
			DisplayName:  g.DisplayName,
			PhoneE164:    g.PhoneE164,
			Relationship: g.Relationship,
			IsPrimary:    g.IsPrimary,
			Rights:       g.Rights,
		})
	}
	return s.Store.CreateStudent(ctx, student.TenantID, student.BranchID, student)
}

// GetStudent returns one learner with guardians.
func (s *Service) GetStudent(ctx context.Context, tenantID, branchID, studentID string) (Student, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return Student{}, err
	}
	if s == nil || s.Store == nil {
		return Student{}, ErrStore
	}
	if strings.TrimSpace(studentID) == "" {
		return Student{}, fmt.Errorf("%w: student id is required", ErrStudent)
	}
	return s.Store.GetStudent(ctx, tenantID, branchID, strings.TrimSpace(studentID))
}

// ListStudents returns up to 50 learners in one branch. An empty query lists
// the active roll; a query matches the legal, call or Urdu name, or admission
// number. Archived records stay out of the directory.
func (s *Service) ListStudents(ctx context.Context, tenantID, branchID, query string) ([]Student, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	return s.Store.ListStudents(ctx, tenantID, branchID, strings.TrimSpace(query))
}

// AddGuardian adds one guardian to an existing learner.
func (s *Service) AddGuardian(
	ctx context.Context, tenantID, branchID, actorID, studentID string, in GuardianInput,
) (Guardian, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return Guardian{}, err
	}
	if s == nil || s.Store == nil {
		return Guardian{}, ErrStore
	}
	student, err := s.Store.GetStudent(ctx, tenantID, branchID, strings.TrimSpace(studentID))
	if err != nil {
		return Guardian{}, err
	}
	normalized, err := normalizeGuardianInput(in)
	if err != nil {
		return Guardian{}, err
	}
	for _, existing := range student.Guardians {
		if existing.DisplayName == normalized.DisplayName &&
			existing.Relationship == normalized.Relationship &&
			existing.PhoneE164 == normalized.PhoneE164 {
			return Guardian{}, fmt.Errorf("%w: the same guardian is already linked", ErrGuardian)
		}
		if normalized.IsPrimary && existing.IsPrimary {
			return Guardian{}, fmt.Errorf("%w: only one guardian may be primary", ErrGuardian)
		}
	}
	guardian := Guardian{
		ID:           newID(),
		DisplayName:  normalized.DisplayName,
		PhoneE164:    normalized.PhoneE164,
		Relationship: normalized.Relationship,
		IsPrimary:    normalized.IsPrimary,
		Rights:       normalized.Rights,
	}
	return s.Store.AddGuardian(ctx, tenantID, branchID, student.ID, guardian)
}

// RequestIdentityChange records a name change for review. It never applies the
// change itself, and a stale or competing edit raises a ConflictError.
func (s *Service) RequestIdentityChange(
	ctx context.Context, tenantID, branchID, actorID, studentID string, in IdentityChangeInput,
) (IdentityChange, error) {
	if err := requireScope(tenantID, branchID, actorID); err != nil {
		return IdentityChange{}, err
	}
	if s == nil || s.Store == nil {
		return IdentityChange{}, ErrStore
	}
	if in.BaseRevision <= 0 {
		return IdentityChange{}, fmt.Errorf("%w: base revision is required", ErrIdentity)
	}
	if err := validateProposedNames(in.LegalName, in.CallName, in.UrduName); err != nil {
		return IdentityChange{}, err
	}
	if strings.TrimSpace(in.Reason) == "" {
		return IdentityChange{}, fmt.Errorf("%w: a reason is required", ErrIdentity)
	}
	student, err := s.Store.GetStudent(ctx, tenantID, branchID, strings.TrimSpace(studentID))
	if err != nil {
		return IdentityChange{}, err
	}
	if student.ProfileRevision != in.BaseRevision {
		return IdentityChange{}, &ConflictError{
			StudentID: student.ID, BaseRevision: in.BaseRevision,
			CurrentRevision: student.ProfileRevision, Reason: "stale_revision",
		}
	}
	changed := !sameOptional(in.LegalName, student.LegalName) ||
		!sameOptional(in.CallName, student.CallName) ||
		!sameOptional(in.UrduName, student.UrduName)
	if !changed {
		return IdentityChange{}, fmt.Errorf("%w: the request changes no name", ErrIdentity)
	}
	if pending, found, err := s.Store.PendingReviewForStudent(ctx, tenantID, branchID, student.ID); err != nil {
		return IdentityChange{}, err
	} else if found {
		return IdentityChange{}, &ConflictError{
			StudentID: student.ID, BaseRevision: in.BaseRevision,
			CurrentRevision: student.ProfileRevision, PendingRequest: pending.ID,
			Reason: "review_already_pending",
		}
	}
	review := IdentityChange{
		ID:           "identity/" + student.ID + "/" + newID(),
		TenantID:     strings.TrimSpace(tenantID),
		BranchID:     strings.TrimSpace(branchID),
		StudentID:    student.ID,
		BaseRevision: in.BaseRevision,
		LegalName:    trimOptional(in.LegalName),
		CallName:     trimOptional(in.CallName),
		UrduName:     trimOptional(in.UrduName),
		Reason:       strings.TrimSpace(in.Reason),
		RequestedBy:  strings.TrimSpace(actorID),
		RequestedAt:  s.now(),
		State:        StatePending,
	}
	return s.Store.CreateReview(ctx, tenantID, branchID, review)
}

// DecideIdentityChange approves or rejects a pending review. Approval applies
// the reviewed names and advances the revision; only the reviewed fields change.
// The review must belong to the student in the path, so a mismatched URL cannot
// decide another learner's review.
func (s *Service) DecideIdentityChange(
	ctx context.Context, tenantID, branchID, reviewerID, studentID, reviewID string, approve bool, reason string,
) (IdentityChange, error) {
	if err := requireScope(tenantID, branchID, reviewerID); err != nil {
		return IdentityChange{}, err
	}
	if s == nil || s.Store == nil {
		return IdentityChange{}, ErrStore
	}
	sid := strings.TrimSpace(studentID)
	if sid == "" {
		return IdentityChange{}, fmt.Errorf("%w: student id is required", ErrStudent)
	}
	review, err := s.Store.GetReview(ctx, tenantID, branchID, strings.TrimSpace(reviewID))
	if err != nil {
		return IdentityChange{}, err
	}
	if review.StudentID != sid {
		return IdentityChange{}, fmt.Errorf("%w: %s", ErrReviewNotFound, reviewID)
	}
	if review.State != StatePending {
		return IdentityChange{}, ErrAlreadyDecided
	}
	reviewer := strings.TrimSpace(reviewerID)
	if reviewer == strings.TrimSpace(review.RequestedBy) {
		return IdentityChange{}, ErrSelfReview
	}
	decisionReason := strings.TrimSpace(reason)
	if !approve && decisionReason == "" {
		return IdentityChange{}, fmt.Errorf("%w: a rejected change needs a reason", ErrIdentity)
	}
	now := s.now()
	review.DecidedBy = reviewer
	review.DecisionReason = decisionReason
	review.DecidedAt = &now
	if approve {
		student, err := s.Store.GetStudent(ctx, tenantID, branchID, review.StudentID)
		if err != nil {
			return IdentityChange{}, err
		}
		if student.ProfileRevision != review.BaseRevision {
			return IdentityChange{}, &ConflictError{
				StudentID: student.ID, BaseRevision: review.BaseRevision,
				CurrentRevision: student.ProfileRevision, Reason: "stale_revision",
			}
		}
		if review.LegalName != nil {
			student.LegalName = strings.TrimSpace(*review.LegalName)
		}
		if review.CallName != nil {
			student.CallName = strings.TrimSpace(*review.CallName)
		}
		if review.UrduName != nil {
			student.UrduName = strings.TrimSpace(*review.UrduName)
		}
		student.ProfileRevision++
		review.State = StateApproved
		// The student update and the review decision commit together, so a
		// crash cannot leave an approved name change with a pending review.
		if err := s.Store.ApplyApprovedReview(ctx, tenantID, branchID, student, review.BaseRevision, review); err != nil {
			return IdentityChange{}, err
		}
		return review, nil
	}
	review.State = StateRejected
	if err := s.Store.UpdateReview(ctx, tenantID, branchID, review); err != nil {
		return IdentityChange{}, err
	}
	return review, nil
}

// ListIdentityReviews returns the review history for one learner, newest first.
func (s *Service) ListIdentityReviews(
	ctx context.Context, tenantID, branchID, studentID string,
) ([]IdentityChange, error) {
	if err := requireScope(tenantID, branchID, "read"); err != nil {
		return nil, err
	}
	if s == nil || s.Store == nil {
		return nil, ErrStore
	}
	return s.Store.ListReviews(ctx, tenantID, branchID, strings.TrimSpace(studentID))
}

func trimOptional(value *string) *string {
	if value == nil {
		return nil
	}
	trimmed := strings.TrimSpace(*value)
	return &trimmed
}
