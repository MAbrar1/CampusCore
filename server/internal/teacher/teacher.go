// Package teacher serves the teacher app today view and append-only marks
// revisions (DAY-05, I-01, I-02 and E-02).
package teacher

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	dateLayout = "2006-01-02"
)

var (
	ErrScope             = errors.New("teacher: tenant and branch are required")
	ErrStore             = errors.New("teacher: store is not configured")
	ErrInvalid           = errors.New("teacher: invalid request")
	ErrNotFound          = errors.New("teacher: not found")
	ErrRevisionConflict  = errors.New("teacher: revision is not the next revision")
	ErrOperationConflict = errors.New("teacher: operation id was used for another revision")
)

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func isUUID(value string) bool { return uuidPattern.MatchString(strings.TrimSpace(value)) }

// Period is one class assessment the teacher can open for marks entry.
type Period struct {
	ID              string `json:"id"`
	ClassGroupID    string `json:"classGroupId"`
	ClassLabel      string `json:"classLabel"`
	Subject         string `json:"subject"`
	StartsAt        string `json:"startsAt"`
	AssessmentID    string `json:"assessmentId,omitempty"`
	AssessmentTitle string `json:"assessmentTitle,omitempty"`

	// TaskDone is set by the store when the assessment is published. It is not
	// part of the period wire shape; the service turns it into the task state.
	TaskDone bool `json:"-"`
}

// Task is one item on the teacher today list.
type Task struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Detail string `json:"detail"`
	Done   bool   `json:"done"`
}

// Day is the teacher today view. No attendance periods are invented when the
// branch has no assessments: the lists are simply empty.
type Day struct {
	TeacherName string   `json:"teacherName"`
	DateLabel   string   `json:"dateLabel"`
	Periods     []Period `json:"periods"`
	Tasks       []Task   `json:"tasks"`
}

// Student is one learner on a marks sheet.
type Student struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	RollNumber string `json:"rollNumber"`
}

// Revision is one immutable published marks revision. A null mark means absent.
type Revision struct {
	Revision    int             `json:"revision"`
	Marks       map[string]*int `json:"marks"`
	PublishedAt time.Time       `json:"publishedAt"`
	PublishedBy string          `json:"publishedBy"`
	Reason      string          `json:"reason"`
}

// MarksSheet is one class assessment and its revision history.
type MarksSheet struct {
	ClassGroupID string     `json:"classGroupId"`
	AssessmentID string     `json:"assessmentId"`
	ClassLabel   string     `json:"classLabel"`
	Subject      string     `json:"subject"`
	Title        string     `json:"title"`
	MaxMarks     int        `json:"maxMarks"`
	Students     []Student  `json:"students"`
	Revisions    []Revision `json:"revisions"`
}

// SubmitInput publishes one new revision. Revision 1 may have no reason; every
// later revision needs one.
type SubmitInput struct {
	BranchID     string
	ClassGroupID string
	AssessmentID string
	Revision     int
	Marks        map[string]*int
	Reason       string
	OperationID  string
	At           time.Time
}

// Store persists the teacher day view and append-only mark revisions.
type Store interface {
	ListPeriods(ctx context.Context, tenantID, branchID, date string) ([]Period, error)
	LoadMarks(ctx context.Context, tenantID, branchID, classGroupID, assessmentID string) (MarksSheet, error)
	SubmitMarks(ctx context.Context, tenantID, branchID, actorID string, in SubmitInput) (Revision, error)
}

// Service applies the teacher app rules over a Store.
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

// sameMarks compares two mark maps. A missing key and a nil value both mean
// absent; any different or extra non-nil mark is a different payload.
func sameMarks(a, b map[string]*int) bool {
	for id, av := range a {
		bv := b[id]
		if av == nil || bv == nil {
			if av != nil || bv != nil {
				return false
			}
			continue
		}
		if *av != *bv {
			return false
		}
	}
	for id, bv := range b {
		if _, ok := a[id]; !ok && bv != nil {
			return false
		}
	}
	return true
}

func validateScope(tenant, branch string) error {
	if !isUUID(tenant) || !isUUID(branch) {
		return fmt.Errorf("%w: tenant and branch must be UUIDs", ErrScope)
	}
	return nil
}

// Today returns the branch assessments the teacher can enter marks for and one
// task per assessment. The teacher name is the generic staff label because the
// token carries a subject id, not a display name.
func (s *Service) Today(ctx context.Context, tenantID, branchID, date string) (Day, error) {
	if s == nil || s.Store == nil {
		return Day{}, ErrStore
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return Day{}, err
	}
	day := strings.TrimSpace(date)
	if day == "" {
		day = s.now().Format(dateLayout)
	}
	if _, err := time.Parse(dateLayout, day); err != nil {
		return Day{}, fmt.Errorf("%w: date must be YYYY-MM-DD", ErrInvalid)
	}
	periods, err := s.Store.ListPeriods(ctx, tenant, branch, day)
	if err != nil {
		return Day{}, err
	}
	if periods == nil {
		periods = []Period{}
	}
	tasks := make([]Task, 0, len(periods))
	for _, period := range periods {
		if strings.TrimSpace(period.AssessmentID) == "" {
			continue
		}
		title := period.ClassLabel + " marks entry"
		detail := period.AssessmentTitle
		if detail == "" {
			detail = period.Subject
		}
		tasks = append(tasks, Task{
			ID:     "marks-" + period.AssessmentID,
			Title:  title,
			Detail: detail,
			Done:   period.TaskDone,
		})
	}
	return Day{
		TeacherName: "Teacher",
		DateLabel:   day,
		Periods:     periods,
		Tasks:       tasks,
	}, nil
}

// Marks returns the marks sheet for one assessment in one class.
func (s *Service) Marks(ctx context.Context, tenantID, branchID, classGroupID, assessmentID string) (MarksSheet, error) {
	if s == nil || s.Store == nil {
		return MarksSheet{}, ErrStore
	}
	tenant, branch := strings.TrimSpace(tenantID), strings.TrimSpace(branchID)
	if err := validateScope(tenant, branch); err != nil {
		return MarksSheet{}, err
	}
	classGroup, assessment := strings.TrimSpace(classGroupID), strings.TrimSpace(assessmentID)
	if !isUUID(classGroup) || !isUUID(assessment) {
		return MarksSheet{}, fmt.Errorf("%w: classGroupId and assessmentId must be UUIDs", ErrInvalid)
	}
	sheet, err := s.Store.LoadMarks(ctx, tenant, branch, classGroup, assessment)
	if err != nil {
		return MarksSheet{}, err
	}
	if sheet.Students == nil {
		sheet.Students = []Student{}
	}
	if sheet.Revisions == nil {
		sheet.Revisions = []Revision{}
	}
	return sheet, nil
}

// SubmitMarks validates and appends one revision. It never edits an earlier
// revision; the store makes the operation id idempotent.
func (s *Service) SubmitMarks(ctx context.Context, tenantID, branchID, actorID string, in SubmitInput) (Revision, error) {
	if s == nil || s.Store == nil {
		return Revision{}, ErrStore
	}
	tenant, branch, actor := strings.TrimSpace(tenantID), strings.TrimSpace(branchID), strings.TrimSpace(actorID)
	if err := validateScope(tenant, branch); err != nil {
		return Revision{}, err
	}
	classGroup, assessment := strings.TrimSpace(in.ClassGroupID), strings.TrimSpace(in.AssessmentID)
	operation := strings.TrimSpace(in.OperationID)
	if !isUUID(actor) || !isUUID(classGroup) || !isUUID(assessment) || !isUUID(operation) {
		return Revision{}, fmt.Errorf("%w: actor, classGroupId, assessmentId and operationId must be UUIDs", ErrInvalid)
	}
	if in.Revision <= 0 {
		return Revision{}, fmt.Errorf("%w: revision must be positive", ErrInvalid)
	}
	reason := strings.TrimSpace(in.Reason)
	if in.Revision > 1 && reason == "" {
		return Revision{}, fmt.Errorf("%w: a change after publish needs a reason", ErrInvalid)
	}
	if len(reason) > 500 {
		return Revision{}, fmt.Errorf("%w: reason must be 500 characters or fewer", ErrInvalid)
	}
	if in.Marks == nil {
		return Revision{}, fmt.Errorf("%w: marks must be a student map", ErrInvalid)
	}
	// Copy the map so a caller cannot mutate a queued request mid-flight.
	marks := make(map[string]*int, len(in.Marks))
	for studentID, value := range in.Marks {
		id := strings.TrimSpace(studentID)
		if !isUUID(id) {
			return Revision{}, fmt.Errorf("%w: student id must be a UUID", ErrInvalid)
		}
		if value != nil {
			v := *value
			marks[id] = &v
		} else {
			marks[id] = nil
		}
	}
	at := in.At.UTC()
	if at.IsZero() {
		at = s.now()
	}
	return s.Store.SubmitMarks(ctx, tenant, branch, actor, SubmitInput{
		BranchID: branch, ClassGroupID: classGroup, AssessmentID: assessment,
		Revision: in.Revision, Marks: marks, Reason: reason, OperationID: operation, At: at,
	})
}
