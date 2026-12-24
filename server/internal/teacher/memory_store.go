package teacher

import (
	"context"
	"fmt"
	"strings"
	"sync"
)

type memoryClass struct {
	classGroupID string
	assessmentID string
	classLabel   string
	subject      string
	title        string
	maxMarks     int
	students     []Student
	revisions    []Revision
}

type memoryOperation struct {
	assessmentID string
	revision     Revision
}

// MemoryStore is the reference in-memory store for teacher app tests.
type MemoryStore struct {
	mu      sync.Mutex
	periods map[string][]Period
	classes map[string]*memoryClass
	ops     map[string]memoryOperation
}

// NewMemoryStore creates an empty store.
func NewMemoryStore() *MemoryStore {
	return &MemoryStore{
		periods: make(map[string][]Period),
		classes: make(map[string]*memoryClass),
		ops:     make(map[string]memoryOperation),
	}
}

func branchKey(tenant, branch string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(branch)
}

func classKey(tenant, branch, classGroup, assessment string) string {
	return branchKey(tenant, branch) + "|" + strings.TrimSpace(classGroup) + "|" + strings.TrimSpace(assessment)
}

func operationKey(tenant, operation string) string {
	return strings.TrimSpace(tenant) + "|" + strings.TrimSpace(operation)
}

func cloneRevision(r Revision) Revision {
	out := Revision{
		Revision: r.Revision, Marks: make(map[string]*int, len(r.Marks)),
		PublishedAt: r.PublishedAt, PublishedBy: r.PublishedBy, Reason: r.Reason,
	}
	for id, value := range r.Marks {
		if value == nil {
			out.Marks[id] = nil
			continue
		}
		v := *value
		out.Marks[id] = &v
	}
	return out
}

// SeedClass adds one active class assessment for tests and previews.
func (m *MemoryStore) SeedClass(tenant, branch, classGroup, assessment, classLabel, subject, title string, maxMarks int, students []Student) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := classKey(tenant, branch, classGroup, assessment)
	m.classes[key] = &memoryClass{
		classGroupID: classGroup, assessmentID: assessment, classLabel: classLabel,
		subject: subject, title: title, maxMarks: maxMarks,
		students: append([]Student(nil), students...),
	}
	bkey := branchKey(tenant, branch)
	for _, existing := range m.periods[bkey] {
		if existing.AssessmentID == assessment {
			return
		}
	}
	m.periods[bkey] = append(m.periods[bkey], Period{
		ID: assessment, ClassGroupID: classGroup, ClassLabel: classLabel,
		Subject: subject, StartsAt: "", AssessmentID: assessment, AssessmentTitle: title,
	})
}

func (m *MemoryStore) ListPeriods(_ context.Context, tenantID, branchID, _ string) ([]Period, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	source := m.periods[branchKey(tenantID, branchID)]
	return append([]Period(nil), source...), nil
}

func (m *MemoryStore) LoadMarks(_ context.Context, tenantID, branchID, classGroupID, assessmentID string) (MarksSheet, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	class, ok := m.classes[classKey(tenantID, branchID, classGroupID, assessmentID)]
	if !ok {
		return MarksSheet{}, fmt.Errorf("%w: assessment %s", ErrNotFound, assessmentID)
	}
	revisions := make([]Revision, 0, len(class.revisions))
	for _, revision := range class.revisions {
		revisions = append(revisions, cloneRevision(revision))
	}
	return MarksSheet{
		ClassGroupID: class.classGroupID, AssessmentID: class.assessmentID,
		ClassLabel: class.classLabel, Subject: class.subject, Title: class.title,
		MaxMarks: class.maxMarks, Students: append([]Student(nil), class.students...),
		Revisions: revisions,
	}, nil
}

func (m *MemoryStore) SubmitMarks(_ context.Context, tenantID, branchID, actorID string, in SubmitInput) (Revision, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	class, ok := m.classes[classKey(tenantID, branchID, in.ClassGroupID, in.AssessmentID)]
	if !ok {
		return Revision{}, fmt.Errorf("%w: assessment %s", ErrNotFound, in.AssessmentID)
	}
	if existing, found := m.ops[operationKey(tenantID, in.OperationID)]; found {
		if existing.assessmentID != in.AssessmentID || existing.revision.Revision != in.Revision ||
			existing.revision.PublishedBy != actorID || existing.revision.Reason != strings.TrimSpace(in.Reason) ||
			!sameMarks(existing.revision.Marks, in.Marks) {
			return Revision{}, ErrOperationConflict
		}
		return cloneRevision(existing.revision), nil
	}
	roster := make(map[string]bool, len(class.students))
	for _, student := range class.students {
		roster[student.ID] = true
	}
	for id, value := range in.Marks {
		if !roster[id] {
			return Revision{}, fmt.Errorf("%w: student %s is not in this class", ErrInvalid, id)
		}
		if value != nil && (*value < 0 || *value > class.maxMarks) {
			return Revision{}, fmt.Errorf("%w: mark %d is outside 0..%d", ErrInvalid, *value, class.maxMarks)
		}
	}
	if in.Revision != len(class.revisions)+1 {
		return Revision{}, ErrRevisionConflict
	}
	marks := make(map[string]*int, len(class.students))
	for _, student := range class.students {
		if value := in.Marks[student.ID]; value != nil {
			v := *value
			marks[student.ID] = &v
		} else {
			marks[student.ID] = nil
		}
	}
	revision := Revision{
		Revision: in.Revision, Marks: marks, PublishedAt: in.At.UTC(),
		PublishedBy: actorID, Reason: strings.TrimSpace(in.Reason),
	}
	class.revisions = append(class.revisions, revision)
	m.ops[operationKey(tenantID, in.OperationID)] = memoryOperation{assessmentID: in.AssessmentID, revision: revision}
	return cloneRevision(revision), nil
}
