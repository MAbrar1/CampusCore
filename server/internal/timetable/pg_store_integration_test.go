//go:build integration

package timetable

import (
	"context"
	"database/sql"
	"errors"
	"testing"
	"time"

	"campuscore/server/internal/testsupport"
)

func seedTimetableBranch(t *testing.T, db *sql.DB, tenant string) string {
	t.Helper()
	ctx := context.Background()
	branch := testsupport.UUID()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	if err := setTenantContext(ctx, tx, tenant, branch); err != nil {
		t.Fatalf("context: %v", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO school.branches
		  (id, tenant_id, branch_code, branch_name, timezone_id, status)
		VALUES ($1::uuid, $2::uuid, $3, 'Timetable Campus', 'Asia/Karachi', 'active')`,
		branch, tenant, "b-"+branch[:8]); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("commit: %v", err)
	}
	return branch
}

func TestPostgresTimetablePersistenceReplayAndRLS(t *testing.T) {
	rawURL := testsupport.URL(t)
	owner := testsupport.Open(t, rawURL)
	defer owner.Close()
	tenant := testsupport.UUID()
	otherTenant := testsupport.UUID()
	branch := seedTimetableBranch(t, owner, tenant)
	otherBranch := seedTimetableBranch(t, owner, tenant)

	store, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("store: %v", err)
	}
	defer store.Close()
	now := time.Date(2026, 12, 19, 9, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { now = now.Add(time.Second); return now }}
	ctx := context.Background()

	periods := []Period{
		{Number: 1, Label: "P1", Start: "08:00", End: "08:40"},
		{Number: 2, Label: "P2", Start: "08:45", End: "09:25"},
	}
	publish := PublishInput{
		OperationID: "pg-publish-1", Days: []int{1, 2, 3, 4, 5}, Periods: periods,
		Entries: []TimetableEntry{
			{ClassLabel: "Grade 5-A", Subject: "Maths", TeacherID: "t-1", Room: "R1", Day: 1, Period: 1, DoublePeriod: true},
			{ClassLabel: "Grade 6-B", Subject: "Science", TeacherID: "t-2", Room: "R2", Day: 1, Period: 1},
		},
		TeacherConstraints: []TeacherConstraint{{TeacherID: "t-1", MaxPeriodsPerWeek: 4, Unavailable: []Slot{}}},
	}
	published, err := svc.PublishTimetable(ctx, tenant, branch, "teacher-1", publish)
	if err != nil || !published.Published || published.PublishedVersion != 1 || len(published.Entries) != 2 {
		t.Fatalf("publish = %+v err=%v", published, err)
	}
	replay, err := svc.PublishTimetable(ctx, tenant, branch, "teacher-1", publish)
	if err != nil || replay.Entries[0].ID != published.Entries[0].ID || replay.PublishedVersion != 1 {
		t.Fatalf("publish replay = %+v err=%v", replay, err)
	}
	clash := publish
	clash.OperationID = "pg-publish-clash"
	clash.Entries = []TimetableEntry{
		{ClassLabel: "Grade 5-A", Subject: "Maths", TeacherID: "t-1", Room: "R1", Day: 1, Period: 1},
		{ClassLabel: "Grade 6-B", Subject: "Science", TeacherID: "t-1", Room: "R2", Day: 1, Period: 1},
	}
	if _, err := svc.PublishTimetable(ctx, tenant, branch, "teacher-1", clash); err == nil {
		t.Fatal("teacher clash was accepted")
	}

	calendar := CalendarInput{
		OperationID: "pg-calendar-1",
		Calendar: Calendar{
			Terms: []Term{{Name: "Term 1", StartDate: "2027-01-01", EndDate: "2027-03-31"}},
			Events: []CalendarEvent{
				{Title: "Founder Day", Kind: "holiday", StartDate: "2027-02-05", EndDate: "2027-02-05"},
				{Title: "Annual Day", Kind: "event", StartDate: "2027-03-15", EndDate: "2027-03-15"},
			},
			Timings:     defaultTimings(),
			Ramadan:     RamadanWindow{StartDate: "2027-02-18", EndDate: "2027-03-19"},
			WorkingDays: []int{1, 2, 3, 4, 5, 6},
		},
	}
	savedCal, err := svc.SaveCalendar(ctx, tenant, branch, "teacher-1", calendar)
	if err != nil || savedCal.SubscribeToken == "" || len(savedCal.Calendar.Events) != 2 {
		t.Fatalf("save calendar = %+v err=%v", savedCal, err)
	}
	calReplay, err := svc.SaveCalendar(ctx, tenant, branch, "teacher-1", calendar)
	if err != nil || calReplay.SubscribeToken != savedCal.SubscribeToken {
		t.Fatalf("calendar replay = %+v err=%v", calReplay, err)
	}
	closure, err := svc.AddClosure(ctx, tenant, branch, "teacher-1", ClosureInput{OperationID: "pg-closure-1", Date: "2027-02-10", Reason: "Heavy rain"})
	if err != nil || closure.Event.Kind != "closure" || closure.NoticeDraft.BodyUr == "" {
		t.Fatalf("closure = %+v err=%v", closure, err)
	}
	closureReplay, err := svc.AddClosure(ctx, tenant, branch, "teacher-1", ClosureInput{OperationID: "pg-closure-1", Date: "2027-02-10", Reason: "Heavy rain"})
	if err != nil || closureReplay.Event.ID != closure.Event.ID {
		t.Fatalf("closure replay = %+v err=%v", closureReplay, err)
	}
	ics, err := svc.CalendarICS(ctx, savedCal.SubscribeToken)
	if err != nil || len(ics) == 0 {
		t.Fatalf("ics err=%v", err)
	}

	assessments := AssessmentsInput{
		OperationID: "pg-assessments-1",
		Cycles: []AssessmentCycle{{
			Title: "Weekly Quiz", Kind: "weekly", Term: "Term 1",
			StartDate: "2027-02-08", EndDate: "2027-02-12", WeightPercent: 40,
			Syllabus: []SyllabusRange{{ClassLabel: "Grade 5-A", Subject: "Maths", Range: "Chapters 1-3"}},
			Papers: []ExamPaper{{
				Date: "2027-02-08", StartTime: "09:00", EndTime: "10:00",
				ClassLabel: "Grade 5-A", Subject: "Maths", TeacherID: "t-1", Room: "R1",
			}},
		}},
	}
	savedAssessments, err := svc.SaveAssessments(ctx, tenant, branch, "teacher-1", assessments)
	if err != nil || len(savedAssessments.Items) != 1 || len(savedAssessments.NoticeDrafts) != 1 {
		t.Fatalf("assessments = %+v err=%v", savedAssessments, err)
	}
	assReplay, err := svc.SaveAssessments(ctx, tenant, branch, "teacher-1", assessments)
	if err != nil || assReplay.Items[0].ID != savedAssessments.Items[0].ID {
		t.Fatalf("assessments replay = %+v err=%v", assReplay, err)
	}

	restarted, err := NewPostgres(testsupport.RuntimeURL(t, rawURL))
	if err != nil {
		t.Fatalf("restart store: %v", err)
	}
	defer restarted.Close()
	state, err := restarted.Load(ctx, tenant, branch)
	if err != nil {
		t.Fatalf("load state: %v", err)
	}
	if !state.Timetable.Published || len(state.Timetable.Entries) != 2 ||
		len(state.Calendar.Events) != 3 || len(state.Assessments) != 1 || state.CalendarToken == "" {
		t.Fatalf("persisted state = %+v", state)
	}
	counts := map[string]int{}
	for _, event := range state.Audit {
		counts[event.Action]++
	}
	for action, want := range map[string]int{
		"timetable.published": 1, "calendar.saved": 1, "calendar.closure_added": 1, "assessments.saved": 1,
	} {
		if counts[action] != want {
			t.Fatalf("audit action %s count = %d, want %d", action, counts[action], want)
		}
	}
	if len(state.Audit) != 4 {
		t.Fatalf("audit = %+v", state.Audit)
	}
	if _, err := restarted.Save(ctx, tenant, branch, "teacher-1", state.Version-1, state); !errors.Is(err, ErrConflict) {
		t.Fatalf("stale save = %v", err)
	}
	otherState, err := restarted.Load(ctx, tenant, otherBranch)
	if err != nil || len(otherState.Timetable.Entries) != 0 || len(otherState.Calendar.Events) != 0 || len(otherState.Assessments) != 0 {
		t.Fatalf("other branch state = %+v err=%v", otherState, err)
	}

	runtime := testsupport.RuntimeOpen(t, rawURL)
	defer runtime.Close()
	tx, err := runtime.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("rls tx: %v", err)
	}
	defer func() { _ = tx.Rollback() }()
	var visible int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.timetable_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("no-context visible = %d err=%v", visible, err)
	}
	if _, err := tx.ExecContext(ctx, `SELECT set_config('app.tenant_id', $1, true), set_config('app.branch_ids', $2, true)`, otherTenant, branch); err != nil {
		t.Fatalf("other context: %v", err)
	}
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM school.timetable_state`).Scan(&visible); err != nil || visible != 0 {
		t.Fatalf("other-tenant visible = %d err=%v", visible, err)
	}
}
