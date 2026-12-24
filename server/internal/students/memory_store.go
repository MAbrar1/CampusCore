package students

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"sync"
)

// MemoryStore keeps students, guardians and identity reviews in memory. It is
// the reference store for the service rules and tests; PostgresStore persists
// the same data through migration 016.
type MemoryStore struct {
	mu       sync.Mutex
	students map[string]Student
	reviews  map[string]IdentityChange
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		students: map[string]Student{},
		reviews:  map[string]IdentityChange{},
	}
}

func studentKey(tenant, branch, id string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch) + "|" + strings.TrimSpace(id)
}

func reviewKey(tenant, branch, id string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch) + "|" + strings.TrimSpace(id)
}

func cloneStudent(s Student) Student {
	copy := s
	copy.Guardians = append([]Guardian(nil), s.Guardians...)
	return copy
}

func cloneReview(r IdentityChange) IdentityChange {
	copy := r
	if r.LegalName != nil {
		v := *r.LegalName
		copy.LegalName = &v
	}
	if r.CallName != nil {
		v := *r.CallName
		copy.CallName = &v
	}
	if r.UrduName != nil {
		v := *r.UrduName
		copy.UrduName = &v
	}
	if r.DecidedAt != nil {
		v := *r.DecidedAt
		copy.DecidedAt = &v
	}
	return copy
}

func (m *MemoryStore) CreateStudent(
	_ context.Context, tenantID, branchID string, s Student,
) (Student, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := studentKey(tenantID, branchID, s.ID)
	if _, exists := m.students[key]; exists {
		return Student{}, fmt.Errorf("%w: student id already exists", ErrStudent)
	}
	for _, existing := range m.students {
		if existing.TenantID == strings.TrimSpace(tenantID) &&
			existing.BranchID == strings.TrimSpace(branchID) &&
			existing.AdmissionNumber == strings.TrimSpace(s.AdmissionNumber) {
			return Student{}, fmt.Errorf("%w: admission number is already used", ErrStudent)
		}
	}
	stored := cloneStudent(s)
	stored.TenantID = strings.TrimSpace(tenantID)
	stored.BranchID = strings.TrimSpace(branchID)
	m.students[key] = stored
	return cloneStudent(stored), nil
}

func (m *MemoryStore) GetStudent(
	_ context.Context, tenantID, branchID, studentID string,
) (Student, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	s, ok := m.students[studentKey(tenantID, branchID, studentID)]
	if !ok {
		return Student{}, fmt.Errorf("%w: %s", ErrNotFound, studentID)
	}
	return cloneStudent(s), nil
}

func (m *MemoryStore) UpdateStudent(
	_ context.Context, tenantID, branchID string, s Student, expectedRevision int64,
) (Student, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := studentKey(tenantID, branchID, s.ID)
	existing, ok := m.students[key]
	if !ok {
		return Student{}, fmt.Errorf("%w: %s", ErrNotFound, s.ID)
	}
	if existing.ProfileRevision != expectedRevision {
		return Student{}, &ConflictError{
			StudentID: existing.ID, BaseRevision: expectedRevision,
			CurrentRevision: existing.ProfileRevision, Reason: "stale_revision",
		}
	}
	stored := cloneStudent(s)
	m.students[key] = stored
	return cloneStudent(stored), nil
}

func (m *MemoryStore) RollTaken(
	_ context.Context, tenantID, branchID, academicYear, classLabel, sectionLabel, roll, exceptStudentID string,
) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, s := range m.students {
		if s.TenantID != strings.TrimSpace(tenantID) || s.BranchID != strings.TrimSpace(branchID) {
			continue
		}
		if s.ID == strings.TrimSpace(exceptStudentID) {
			continue
		}
		if s.AcademicYear == strings.TrimSpace(academicYear) &&
			s.ClassLabel == strings.TrimSpace(classLabel) &&
			s.SectionLabel == strings.TrimSpace(sectionLabel) &&
			s.RollNumber == strings.TrimSpace(roll) {
			return true, nil
		}
	}
	return false, nil
}

func (m *MemoryStore) AddGuardian(
	_ context.Context, tenantID, branchID, studentID string, g Guardian,
) (Guardian, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := studentKey(tenantID, branchID, studentID)
	s, ok := m.students[key]
	if !ok {
		return Guardian{}, fmt.Errorf("%w: %s", ErrNotFound, studentID)
	}
	s.Guardians = append(s.Guardians, g)
	m.students[key] = s
	return g, nil
}

func (m *MemoryStore) CreateReview(
	_ context.Context, tenantID, branchID string, r IdentityChange,
) (IdentityChange, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := reviewKey(tenantID, branchID, r.ID)
	if _, exists := m.reviews[key]; exists {
		return IdentityChange{}, fmt.Errorf("%w: review already exists", ErrConflict)
	}
	for _, existing := range m.reviews {
		if existing.TenantID == strings.TrimSpace(tenantID) &&
			existing.BranchID == strings.TrimSpace(branchID) &&
			existing.StudentID == strings.TrimSpace(r.StudentID) &&
			existing.State == StatePending {
			return IdentityChange{}, &ConflictError{
				StudentID: r.StudentID, BaseRevision: r.BaseRevision,
				CurrentRevision: r.BaseRevision, PendingRequest: existing.ID,
				Reason: "review_already_pending",
			}
		}
	}
	m.reviews[key] = cloneReview(r)
	return cloneReview(r), nil
}

func (m *MemoryStore) GetReview(
	_ context.Context, tenantID, branchID, reviewID string,
) (IdentityChange, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	r, ok := m.reviews[reviewKey(tenantID, branchID, reviewID)]
	if !ok {
		return IdentityChange{}, fmt.Errorf("%w: %s", ErrReviewNotFound, reviewID)
	}
	return cloneReview(r), nil
}

func (m *MemoryStore) PendingReviewForStudent(
	_ context.Context, tenantID, branchID, studentID string,
) (IdentityChange, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, r := range m.reviews {
		if r.TenantID == strings.TrimSpace(tenantID) && r.BranchID == strings.TrimSpace(branchID) &&
			r.StudentID == strings.TrimSpace(studentID) && r.State == StatePending {
			return cloneReview(r), true, nil
		}
	}
	return IdentityChange{}, false, nil
}

func (m *MemoryStore) UpdateReview(
	_ context.Context, tenantID, branchID string, r IdentityChange,
) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := reviewKey(tenantID, branchID, r.ID)
	existing, ok := m.reviews[key]
	if !ok {
		return fmt.Errorf("%w: %s", ErrReviewNotFound, r.ID)
	}
	if existing.State != StatePending {
		return ErrAlreadyDecided
	}
	m.reviews[key] = cloneReview(r)
	return nil
}

// ApplyApprovedReview changes the student and marks the review approved under
// one lock, so a reader never sees only half of the decision.
func (m *MemoryStore) ApplyApprovedReview(
	_ context.Context, tenantID, branchID string, s Student, expectedRevision int64, r IdentityChange,
) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	studentKey := studentKey(tenantID, branchID, s.ID)
	existingStudent, ok := m.students[studentKey]
	if !ok {
		return fmt.Errorf("%w: %s", ErrNotFound, s.ID)
	}
	if existingStudent.ProfileRevision != expectedRevision {
		return &ConflictError{
			StudentID: existingStudent.ID, BaseRevision: expectedRevision,
			CurrentRevision: existingStudent.ProfileRevision, Reason: "stale_revision",
		}
	}
	reviewKey := reviewKey(tenantID, branchID, r.ID)
	existingReview, ok := m.reviews[reviewKey]
	if !ok {
		return fmt.Errorf("%w: %s", ErrReviewNotFound, r.ID)
	}
	if existingReview.State != StatePending {
		return ErrAlreadyDecided
	}
	m.students[studentKey] = cloneStudent(s)
	m.reviews[reviewKey] = cloneReview(r)
	return nil
}

func (m *MemoryStore) ListStudents(
	_ context.Context, tenantID, branchID, query string,
) ([]Student, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	needle := strings.ToLower(strings.TrimSpace(query))
	out := make([]Student, 0)
	for _, s := range m.students {
		if s.TenantID != strings.TrimSpace(tenantID) || s.BranchID != strings.TrimSpace(branchID) {
			continue
		}
		if s.Status == "archived" {
			continue
		}
		if needle != "" &&
			!strings.Contains(strings.ToLower(s.LegalName), needle) &&
			!strings.Contains(strings.ToLower(s.CallName), needle) &&
			!strings.Contains(strings.ToLower(s.UrduName), needle) &&
			!strings.Contains(strings.ToLower(s.AdmissionNumber), needle) {
			continue
		}
		out = append(out, cloneStudent(s))
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].LegalName != out[j].LegalName {
			return out[i].LegalName < out[j].LegalName
		}
		return out[i].ID < out[j].ID
	})
	if len(out) > 50 {
		out = out[:50]
	}
	return out, nil
}

func (m *MemoryStore) ListReviews(
	_ context.Context, tenantID, branchID, studentID string,
) ([]IdentityChange, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]IdentityChange, 0)
	for _, r := range m.reviews {
		if r.TenantID == strings.TrimSpace(tenantID) && r.BranchID == strings.TrimSpace(branchID) &&
			r.StudentID == strings.TrimSpace(studentID) {
			out = append(out, cloneReview(r))
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].RequestedAt.Equal(out[j].RequestedAt) {
			return out[i].RequestedAt.After(out[j].RequestedAt)
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}
