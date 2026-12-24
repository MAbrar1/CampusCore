package attendance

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
	testTenant  = "00000000-0000-0000-0000-0000000000a1"
	testBranch  = "00000000-0000-0000-0000-0000000000b1"
	testClass   = "00000000-0000-0000-0000-0000000000c1"
	teacherOne  = "00000000-0000-0000-0000-0000000000d1"
	teacherTwo  = "00000000-0000-0000-0000-0000000000d2"
	studentOne  = "00000000-0000-0000-0000-0000000000e1"
	studentTwo  = "00000000-0000-0000-0000-0000000000e2"
	opOne       = "00000000-0000-0000-0000-0000000000f1"
	opTwo       = "00000000-0000-0000-0000-0000000000f2"
	opThree     = "00000000-0000-0000-0000-0000000000f3"
	opFour      = "00000000-0000-0000-0000-0000000000f4"
	sessionDate = "2026-12-15"
)

func markInput(student, status, actor, operation string, at time.Time) MarkInput {
	return MarkInput{
		BranchID: testBranch, ClassGroupID: testClass, SessionDate: sessionDate,
		SessionCode: "morning", StudentID: student, Status: status,
		ActorUserID: actor, Source: SourceManual, EventAt: at, OperationID: operation,
	}
}

func TestTwoDeviceMarksKeepBothEventsAndShowLatestInRegister(t *testing.T) {
	store := NewMemoryStore()
	svc := &Service{Store: store}
	ctx := context.Background()
	now := time.Date(2026, 12, 15, 8, 0, 0, 0, time.UTC)

	first, err := svc.Mark(ctx, testTenant, markInput(studentOne, StatusAbsent, teacherOne, opOne, now))
	if err != nil {
		t.Fatalf("first mark: %v", err)
	}
	if !first.Created || first.Event.ID == "" || first.Session.ID == "" {
		t.Fatalf("first result = %+v", first)
	}
	// The same retry returns the stored event and sends no second alert.
	retry, err := svc.Mark(ctx, testTenant, markInput(studentOne, StatusAbsent, teacherOne, opOne, now))
	if err != nil {
		t.Fatalf("retry: %v", err)
	}
	if retry.Created || retry.AlertSent || retry.Event.ID != first.Event.ID {
		t.Fatalf("retry result = %+v", retry)
	}
	if !first.AlertSent {
		t.Fatal("first absence did not send an alert")
	}

	// A second teacher on another device marks the same period later.
	second, err := svc.Mark(ctx, testTenant, markInput(studentOne, StatusPresent, teacherTwo, opTwo, now.Add(30*time.Second)))
	if err != nil {
		t.Fatalf("second mark: %v", err)
	}
	if !second.Created || second.Event.SessionID != first.Session.ID {
		t.Fatalf("second result = %+v", second)
	}
	if second.AlertSent {
		t.Fatal("present mark sent an absence alert")
	}

	// A later absence for another student on the same day alerts once.
	third, err := svc.Mark(ctx, testTenant, markInput(studentTwo, StatusAbsent, teacherOne, opThree, now.Add(time.Minute)))
	if err != nil {
		t.Fatalf("third mark: %v", err)
	}
	if !third.AlertSent {
		t.Fatal("new absent student did not send an alert")
	}
	// The same student marked absent again on the same day with a new operation
	// sends no second alert.
	fourth, err := svc.Mark(ctx, testTenant, markInput(studentTwo, StatusAbsent, teacherTwo, opFour, now.Add(2*time.Minute)))
	if err != nil {
		t.Fatalf("fourth mark: %v", err)
	}
	if fourth.AlertSent {
		t.Fatal("second absent mark on the same day sent another alert")
	}

	register, err := svc.Register(ctx, testTenant, testBranch, first.Session.ID)
	if err != nil {
		t.Fatalf("register: %v", err)
	}
	if len(register.Rows) != 2 {
		t.Fatalf("rows = %d, want 2", len(register.Rows))
	}
	one := register.Rows[0]
	if one.StudentID != studentOne || one.Status != StatusPresent || one.ActorUserID != teacherTwo {
		t.Fatalf("student one row = %+v", one)
	}
	if len(one.History) != 2 || one.History[0].Status != StatusPresent || one.History[1].Status != StatusAbsent {
		t.Fatalf("student one history = %+v", one.History)
	}
	if register.Rows[1].StudentID != studentTwo || register.Rows[1].Status != StatusAbsent {
		t.Fatalf("student two row = %+v", register.Rows[1])
	}
	if store.EventCount(testTenant, first.Session.ID) != 4 {
		t.Fatalf("stored events = %d, want 4", store.EventCount(testTenant, first.Session.ID))
	}
}

func TestOperationReuseWithDifferentDataConflicts(t *testing.T) {
	svc := &Service{Store: NewMemoryStore()}
	ctx := context.Background()
	now := time.Date(2026, 12, 15, 8, 0, 0, 0, time.UTC)
	if _, err := svc.Mark(ctx, testTenant, markInput(studentOne, StatusPresent, teacherOne, opOne, now)); err != nil {
		t.Fatalf("first mark: %v", err)
	}
	_, err := svc.Mark(ctx, testTenant, markInput(studentOne, StatusAbsent, teacherOne, opOne, now))
	if !errors.Is(err, ErrConflict) {
		t.Fatalf("conflict error = %v, want ErrConflict", err)
	}
}

func TestMarkValidation(t *testing.T) {
	svc := &Service{Store: NewMemoryStore()}
	ctx := context.Background()
	now := time.Date(2026, 12, 15, 8, 0, 0, 0, time.UTC)
	cases := map[string]func(*MarkInput){
		"status":    func(in *MarkInput) { in.Status = "sleeping" },
		"source":    func(in *MarkInput) { in.Source = "guess" },
		"date":      func(in *MarkInput) { in.SessionDate = "15-12-2026" },
		"student":   func(in *MarkInput) { in.StudentID = "student-1" },
		"operation": func(in *MarkInput) { in.OperationID = "" },
		"code":      func(in *MarkInput) { in.SessionCode = "" },
	}
	for name, change := range cases {
		in := markInput(studentOne, StatusPresent, teacherOne, opOne, now)
		change(&in)
		if _, err := svc.Mark(ctx, testTenant, in); !errors.Is(err, ErrInvalid) {
			t.Fatalf("%s error = %v, want ErrInvalid", name, err)
		}
	}
	if _, err := svc.Mark(ctx, "tenant-1", markInput(studentOne, StatusPresent, teacherOne, opOne, now)); !errors.Is(err, ErrScope) {
		t.Fatalf("scope error = %v, want ErrScope", err)
	}
}

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func attendanceHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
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

func TestRosterReturnsClassStudentsAndValidatesScope(t *testing.T) {
	store := NewMemoryStore()
	store.SetRoster(testTenant, testBranch, testClass, sessionDate, []RosterStudent{{
		StudentID: studentOne, AdmissionNumber: "A-1", LegalName: "Legal One", CallName: "Call One", RollNumber: "1",
	}})
	svc := &Service{Store: store}
	ctx := context.Background()
	roster, err := svc.Roster(ctx, testTenant, testBranch, testClass, sessionDate)
	if err != nil {
		t.Fatalf("roster: %v", err)
	}
	if len(roster.Items) != 1 || roster.Items[0].StudentID != studentOne || roster.Items[0].RollNumber != "1" {
		t.Fatalf("roster = %+v", roster)
	}
	empty, err := svc.Roster(ctx, testTenant, testBranch, testClass, "2026-12-16")
	if err != nil || len(empty.Items) != 0 {
		t.Fatalf("other day roster = %+v err %v", empty, err)
	}
	if _, err := svc.Roster(ctx, testTenant, testBranch, "not-a-uuid", sessionDate); !errors.Is(err, ErrInvalid) {
		t.Fatalf("class group validation = %v, want ErrInvalid", err)
	}
	if _, err := svc.Roster(ctx, testTenant, testBranch, testClass, "15-12-2026"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("date validation = %v, want ErrInvalid", err)
	}
	if _, err := svc.Roster(ctx, "tenant-1", testBranch, testClass, sessionDate); !errors.Is(err, ErrScope) {
		t.Fatalf("scope validation = %v, want ErrScope", err)
	}
}

func TestAttendanceHTTPRoutesAndPermissions(t *testing.T) {
	store := NewMemoryStore()
	store.SetRoster(testTenant, testBranch, testClass, sessionDate, []RosterStudent{{
		StudentID: studentOne, AdmissionNumber: "A-1", LegalName: "Legal One", CallName: "Call One", RollNumber: "1",
	}})
	principal := &httpx.Principal{
		Subject: teacherOne, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: []string{ActionMark, ActionRead},
	}
	handler := attendanceHandler(t, principal, store)
	body := map[string]any{
		"branchId": testBranch, "classGroupId": testClass, "sessionDate": sessionDate,
		"sessionCode": "morning", "studentId": studentOne, "status": StatusAbsent,
		"source": SourceManual, "eventAt": "2026-12-15T08:00:00Z", "operationId": opOne,
	}
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(http.MethodPost, "/v1/attendance/events", bytes.NewReader(raw))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("mark status %d: %s", rec.Code, rec.Body.String())
	}
	var marked MarkResult
	if err := json.Unmarshal(rec.Body.Bytes(), &marked); err != nil {
		t.Fatal(err)
	}
	if !marked.Created || !marked.AlertSent || marked.Event.ActorUserID != teacherOne {
		t.Fatalf("mark result = %+v", marked)
	}

	// Same operation retry is accepted and does not send another alert.
	req = httptest.NewRequest(http.MethodPost, "/v1/attendance/events", bytes.NewReader(raw))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("retry status %d: %s", rec.Code, rec.Body.String())
	}
	marked = MarkResult{}
	if err := json.Unmarshal(rec.Body.Bytes(), &marked); err != nil {
		t.Fatal(err)
	}
	if marked.Created || marked.AlertSent {
		t.Fatalf("retry result = %+v", marked)
	}

	req = httptest.NewRequest(http.MethodGet,
		"/v1/attendance/register?branchId="+testBranch+"&sessionId="+marked.Session.ID, nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("register status %d: %s", rec.Code, rec.Body.String())
	}
	var register Register
	if err := json.Unmarshal(rec.Body.Bytes(), &register); err != nil {
		t.Fatal(err)
	}
	if len(register.Rows) != 1 || register.Rows[0].Status != StatusAbsent || len(register.Rows[0].History) != 1 {
		t.Fatalf("register = %+v", register)
	}

	req = httptest.NewRequest(http.MethodGet,
		"/v1/attendance/roster?branchId="+testBranch+"&classGroupId="+testClass+"&date="+sessionDate, nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("roster status %d: %s", rec.Code, rec.Body.String())
	}
	var roster Roster
	if err := json.Unmarshal(rec.Body.Bytes(), &roster); err != nil {
		t.Fatal(err)
	}
	if len(roster.Items) != 1 || roster.Items[0].StudentID != studentOne {
		t.Fatalf("roster = %+v", roster)
	}

	reader := &httpx.Principal{
		Subject: teacherTwo, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: []string{ActionRead},
	}
	req = httptest.NewRequest(http.MethodPost, "/v1/attendance/events", bytes.NewReader(raw))
	rec = httptest.NewRecorder()
	attendanceHandler(t, reader, store).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("no mark permission status %d: %s", rec.Code, rec.Body.String())
	}
	otherBranch := &httpx.Principal{
		Subject: teacherOne, TenantID: testTenant, Branches: []string{"00000000-0000-0000-0000-0000000000b2"},
		Permissions: []string{ActionMark, ActionRead},
	}
	req = httptest.NewRequest(http.MethodGet,
		"/v1/attendance/register?branchId="+testBranch+"&sessionId="+marked.Session.ID, nil)
	rec = httptest.NewRecorder()
	attendanceHandler(t, otherBranch, store).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("other branch status %d: %s", rec.Code, rec.Body.String())
	}
	noReader := &httpx.Principal{
		Subject: teacherTwo, TenantID: testTenant, Branches: []string{testBranch},
		Permissions: []string{ActionMark},
	}
	req = httptest.NewRequest(http.MethodGet,
		"/v1/attendance/roster?branchId="+testBranch+"&classGroupId="+testClass+"&date="+sessionDate, nil)
	rec = httptest.NewRecorder()
	attendanceHandler(t, noReader, store).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("no read permission status %d: %s", rec.Code, rec.Body.String())
	}
}
