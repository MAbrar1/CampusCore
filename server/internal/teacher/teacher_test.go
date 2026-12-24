package teacher

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

const (
	testTenant     = "00000000-0000-0000-0000-0000000000a1"
	testBranch     = "00000000-0000-0000-0000-0000000000b1"
	testClass      = "00000000-0000-0000-0000-0000000000c1"
	testAssessment = "00000000-0000-0000-0000-0000000000c2"
	testStudentOne = "00000000-0000-0000-0000-0000000000e1"
	testStudentTwo = "00000000-0000-0000-0000-0000000000e2"
	testTeacher    = "00000000-0000-0000-0000-0000000000d1"
	testOpOne      = "00000000-0000-0000-0000-0000000000f1"
	testOpTwo      = "00000000-0000-0000-0000-0000000000f2"
	testOpThree    = "00000000-0000-0000-0000-0000000000f3"
	testDate       = "2026-12-16"
)

func intPtr(v int) *int { return &v }

func seededTeacher(t *testing.T) (*Service, *MemoryStore) {
	t.Helper()
	store := NewMemoryStore()
	store.SeedClass(testTenant, testBranch, testClass, testAssessment, "Grade 5-A", "Mathematics", "Quiz 3", 20,
		[]Student{
			{ID: testStudentOne, Name: "Hassan Raza", RollNumber: "1"},
			{ID: testStudentTwo, Name: "Ayesha Khan", RollNumber: "2"},
		})
	now := time.Date(2026, 12, 16, 9, 0, 0, 0, time.UTC)
	return &Service{Store: store, Now: func() time.Time { return now }}, store
}

func TestTodayAndMarksSheet(t *testing.T) {
	svc, _ := seededTeacher(t)
	ctx := context.Background()
	day, err := svc.Today(ctx, testTenant, testBranch, testDate)
	if err != nil {
		t.Fatalf("today: %v", err)
	}
	if len(day.Periods) != 1 || day.Periods[0].AssessmentID != testAssessment {
		t.Fatalf("periods = %+v", day.Periods)
	}
	if len(day.Tasks) != 1 || day.Tasks[0].Done {
		t.Fatalf("tasks = %+v", day.Tasks)
	}
	sheet, err := svc.Marks(ctx, testTenant, testBranch, testClass, testAssessment)
	if err != nil {
		t.Fatalf("marks: %v", err)
	}
	if len(sheet.Students) != 2 || sheet.MaxMarks != 20 || len(sheet.Revisions) != 0 {
		t.Fatalf("sheet = %+v", sheet)
	}
}

func TestPublishRevisionAndMandatoryReasonAfterPublish(t *testing.T) {
	svc, _ := seededTeacher(t)
	ctx := context.Background()

	// Revision 1 has no reason and stores absent as a null mark.
	first, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 1, Marks: map[string]*int{testStudentOne: intPtr(14), testStudentTwo: nil},
		Reason: "", OperationID: testOpOne,
	})
	if err != nil {
		t.Fatalf("publish first: %v", err)
	}
	if first.Revision != 1 || *first.Marks[testStudentOne] != 14 || first.Marks[testStudentTwo] != nil {
		t.Fatalf("first = %+v", first)
	}

	// Retry with the same operation id returns the same revision.
	retry, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 1, Marks: map[string]*int{testStudentOne: intPtr(14), testStudentTwo: nil},
		Reason: "", OperationID: testOpOne,
	})
	if err != nil || retry.Revision != 1 || *retry.Marks[testStudentOne] != 14 {
		t.Fatalf("retry = %+v err %v", retry, err)
	}

	// A change after publish needs a reason.
	if _, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 2, Marks: map[string]*int{testStudentOne: intPtr(18), testStudentTwo: nil},
		Reason: " ", OperationID: testOpTwo,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("missing reason = %v, want ErrInvalid", err)
	}

	// A stale revision is refused instead of overwriting.
	if _, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 1, Marks: map[string]*int{testStudentOne: intPtr(15), testStudentTwo: nil},
		Reason: "correction", OperationID: testOpTwo,
	}); !errors.Is(err, ErrRevisionConflict) {
		t.Fatalf("stale revision = %v, want ErrRevisionConflict", err)
	}

	second, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 2, Marks: map[string]*int{testStudentOne: intPtr(18), testStudentTwo: nil},
		Reason: "Recheck answer 4", OperationID: testOpTwo,
	})
	if err != nil || second.Revision != 2 || *second.Marks[testStudentOne] != 18 {
		t.Fatalf("second = %+v err %v", second, err)
	}

	// The old revision stays unchanged and both stay on the sheet.
	sheet, err := svc.Marks(ctx, testTenant, testBranch, testClass, testAssessment)
	if err != nil {
		t.Fatalf("marks: %v", err)
	}
	if len(sheet.Revisions) != 2 {
		t.Fatalf("revisions = %d, want 2", len(sheet.Revisions))
	}
	if *sheet.Revisions[0].Marks[testStudentOne] != 14 || *sheet.Revisions[1].Marks[testStudentOne] != 18 {
		t.Fatalf("revisions = %+v", sheet.Revisions)
	}
	if sheet.Revisions[0].Reason != "" || sheet.Revisions[1].Reason != "Recheck answer 4" {
		t.Fatalf("reasons = %q %q", sheet.Revisions[0].Reason, sheet.Revisions[1].Reason)
	}

	// Reusing an operation id for another revision or different marks is a conflict.
	if _, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 3, Marks: map[string]*int{testStudentOne: intPtr(19), testStudentTwo: nil},
		Reason: "third", OperationID: testOpTwo,
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("operation reuse = %v, want ErrOperationConflict", err)
	}
	if _, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 2, Marks: map[string]*int{testStudentOne: intPtr(19), testStudentTwo: nil},
		Reason: "Recheck answer 4", OperationID: testOpTwo,
	}); !errors.Is(err, ErrOperationConflict) {
		t.Fatalf("operation payload reuse = %v, want ErrOperationConflict", err)
	}

	// An out-of-range mark and an unknown student are refused.
	if _, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 3, Marks: map[string]*int{testStudentOne: intPtr(21), testStudentTwo: nil},
		Reason: "too high", OperationID: testOpThree,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("high mark = %v, want ErrInvalid", err)
	}
	if _, err := svc.SubmitMarks(ctx, testTenant, testBranch, testTeacher, SubmitInput{
		BranchID: testBranch, ClassGroupID: testClass, AssessmentID: testAssessment,
		Revision: 3, Marks: map[string]*int{testStudentOne: intPtr(10), "00000000-0000-0000-0000-0000000000e9": intPtr(1)},
		Reason: "other class", OperationID: testOpThree,
	}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown student = %v, want ErrInvalid", err)
	}
}

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func teacherHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(store, logger)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, logger, fixedAuth{p}, 1<<20)
}

func TestTeacherHTTPRoutesAndPermissions(t *testing.T) {
	_, store := seededTeacher(t)
	teacher := &httpx.Principal{
		Subject: testTeacher, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: []string{ActionRead, ActionWrite},
	}
	handler := teacherHandler(t, teacher, store)

	req := httptest.NewRequest(http.MethodGet,
		"/v1/teacher/today?branchId="+testBranch+"&date="+testDate, nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("today status %d: %s", rec.Code, rec.Body.String())
	}
	var day Day
	if err := json.Unmarshal(rec.Body.Bytes(), &day); err != nil {
		t.Fatal(err)
	}
	if len(day.Periods) != 1 || len(day.Tasks) != 1 {
		t.Fatalf("day = %+v", day)
	}

	req = httptest.NewRequest(http.MethodGet,
		"/v1/teacher/marks?branchId="+testBranch+"&classGroupId="+testClass+"&assessmentId="+testAssessment, nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("marks status %d: %s", rec.Code, rec.Body.String())
	}
	var sheet MarksSheet
	if err := json.Unmarshal(rec.Body.Bytes(), &sheet); err != nil {
		t.Fatal(err)
	}
	if len(sheet.Students) != 2 || sheet.MaxMarks != 20 {
		t.Fatalf("sheet = %+v", sheet)
	}

	raw, _ := json.Marshal(map[string]any{
		"branchId": testBranch, "classGroupId": testClass, "assessmentId": testAssessment,
		"revision": 1, "marks": map[string]any{testStudentOne: 14, testStudentTwo: nil},
		"reason": "", "operationId": testOpOne,
	})
	req = httptest.NewRequest(http.MethodPost, "/v1/teacher/marks", bytes.NewReader(raw))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("submit status %d: %s", rec.Code, rec.Body.String())
	}
	var rev Revision
	if err := json.Unmarshal(rec.Body.Bytes(), &rev); err != nil {
		t.Fatal(err)
	}
	if rev.Revision != 1 || rev.PublishedBy != testTeacher || *rev.Marks[testStudentOne] != 14 {
		t.Fatalf("revision = %+v", rev)
	}
	if v, ok := rev.Marks[testStudentTwo]; !ok || v != nil {
		t.Fatalf("absent mark = %v (present %v)", v, ok)
	}

	// A reader cannot publish.
	reader := &httpx.Principal{
		Subject: testTeacher, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: []string{ActionRead},
	}
	req = httptest.NewRequest(http.MethodPost, "/v1/teacher/marks", bytes.NewReader(raw))
	rec = httptest.NewRecorder()
	teacherHandler(t, reader, store).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("reader submit status %d: %s", rec.Code, rec.Body.String())
	}

	// A token for another branch cannot read this branch.
	otherBranch := &httpx.Principal{
		Subject: testTeacher, TenantID: testTenant, Branches: []string{"00000000-0000-0000-0000-0000000000b2"},
		Permissions: []string{ActionRead, ActionWrite},
	}
	req = httptest.NewRequest(http.MethodGet,
		"/v1/teacher/marks?branchId="+testBranch+"&classGroupId="+testClass+"&assessmentId="+testAssessment, nil)
	rec = httptest.NewRecorder()
	teacherHandler(t, otherBranch, store).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("other branch status %d: %s", rec.Code, rec.Body.String())
	}
}
