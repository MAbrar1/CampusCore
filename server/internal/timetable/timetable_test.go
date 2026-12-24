package timetable

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/notify"
)

const (
	testTenant  = "11111111-1111-1111-1111-111111111111"
	testBranch  = "22222222-2222-2222-2222-222222222222"
	otherBranch = "33333333-3333-3333-3333-333333333333"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, subject string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{Subject: subject, TenantID: tenant, Branches: branches, Permissions: permissions}
}

func handlerFor(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(store, log)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, fixedAuth{p}, 1<<20)
}

func anonHandlerFor(t *testing.T, store Store) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(store, log)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.MountPublic(mux)
	return httpx.Chain(mux, log, nil, 1<<20)
}

func unauthenticatedHandlerFor(t *testing.T, store Store) http.Handler {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := NewServer(store, log)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, log, nil, 1<<20)
}

func call(t *testing.T, h http.Handler, method, path string, payload any) (int, map[string]any) {
	t.Helper()
	var reader io.Reader
	if payload != nil {
		raw, err := json.Marshal(payload)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	if rec.Body.Len() > 0 && strings.Contains(rec.Header().Get("Content-Type"), "json") {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func rawCall(t *testing.T, h http.Handler, method, path string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func testPeriods() []map[string]any {
	return []map[string]any{
		{"number": 1, "label": "P1", "start": "08:00", "end": "08:40"},
		{"number": 2, "label": "P2", "start": "08:45", "end": "09:25"},
	}
}

func testPublishBody(op string, entries []map[string]any) map[string]any {
	return map[string]any{
		"branchId": testBranch, "operationId": op, "days": []int{1, 2, 3, 4, 5},
		"periods": testPeriods(), "entries": entries, "teacherConstraints": []map[string]any{},
	}
}

func TestTimetablePublishConflictsReplayAndLoads(t *testing.T) {
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, teacher, store)

	code, view := call(t, h, http.MethodGet, "/v1/timetable?branchId="+testBranch, nil)
	if code != http.StatusOK {
		t.Fatalf("GET timetable status %d: %v", code, view)
	}
	if len(view["days"].([]any)) != 6 || len(view["periods"].([]any)) != 6 || view["published"] != false {
		t.Fatalf("default timetable = %v", view)
	}

	cases := []struct {
		name        string
		entries     []map[string]any
		constraints []map[string]any
		want        string
	}{
		{
			name: "teacher clash",
			entries: []map[string]any{
				{"classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-1", "room": "R1", "day": 1, "period": 1},
				{"classLabel": "Grade 6-B", "subject": "Science", "teacherId": "t-1", "room": "R2", "day": 1, "period": 1},
			},
			want: "Teacher t-1 is double-booked",
		},
		{
			name: "room clash",
			entries: []map[string]any{
				{"classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-1", "room": "R1", "day": 1, "period": 1},
				{"classLabel": "Grade 6-B", "subject": "Science", "teacherId": "t-2", "room": "R1", "day": 1, "period": 1},
			},
			want: "Room R1 is double-booked",
		},
		{
			name: "class clash",
			entries: []map[string]any{
				{"classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-1", "room": "R1", "day": 1, "period": 1},
				{"classLabel": "Grade 5-A", "subject": "Science", "teacherId": "t-2", "room": "R2", "day": 1, "period": 1},
			},
			want: "Class Grade 5-A is double-booked",
		},
		{
			name: "teacher unavailable",
			entries: []map[string]any{
				{"classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-1", "room": "R1", "day": 1, "period": 1},
			},
			constraints: []map[string]any{
				{"teacherId": "t-1", "unavailable": []map[string]any{{"day": 1, "period": 1}}},
			},
			want: "Teacher t-1 is unavailable",
		},
		{
			name: "weekly load limit",
			entries: []map[string]any{
				{"classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-2", "room": "R1", "day": 1, "period": 1},
				{"classLabel": "Grade 6-B", "subject": "Science", "teacherId": "t-2", "room": "R2", "day": 1, "period": 2},
			},
			constraints: []map[string]any{
				{"teacherId": "t-2", "maxPeriodsPerWeek": 1, "unavailable": []map[string]any{}},
			},
			want: "above the limit of 1",
		},
	}
	for i, tc := range cases {
		body := testPublishBody("clash-op-"+string(rune('a'+i)), tc.entries)
		body["teacherConstraints"] = tc.constraints
		if body["teacherConstraints"] == nil {
			body["teacherConstraints"] = []map[string]any{}
		}
		code, out := call(t, h, http.MethodPost, "/v1/timetable/publish", body)
		if code != http.StatusConflict || out["code"] != "timetable_conflict" {
			t.Fatalf("%s status %d: %v", tc.name, code, out)
		}
		if detail, _ := out["detail"].(string); !strings.Contains(detail, tc.want) {
			t.Fatalf("%s detail = %q, want %q", tc.name, detail, tc.want)
		}
	}

	valid := testPublishBody("publish-op-1", []map[string]any{
		{"classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-1", "room": "R1", "day": 1, "period": 1, "doublePeriod": true},
		{"classLabel": "Grade 6-B", "subject": "Science", "teacherId": "t-2", "room": "R2", "day": 1, "period": 1},
	})
	valid["teacherConstraints"] = []map[string]any{
		{"teacherId": "t-1", "maxPeriodsPerWeek": 4, "unavailable": []map[string]any{}},
	}
	code, published := call(t, h, http.MethodPost, "/v1/timetable/publish", valid)
	if code != http.StatusOK {
		t.Fatalf("publish status %d: %v", code, published)
	}
	if published["published"] != true || published["publishedVersion"].(float64) != 1 ||
		len(published["entries"].([]any)) != 2 || len(published["conflicts"].([]any)) != 0 {
		t.Fatalf("published view = %v", published)
	}
	entries := published["entries"].([]any)
	firstID := entries[0].(map[string]any)["id"].(string)
	if firstID == "" {
		t.Fatalf("entry id missing: %v", entries[0])
	}
	loads := published["loads"].([]any)
	if len(loads) != 2 {
		t.Fatalf("loads = %v", loads)
	}
	for _, raw := range loads {
		load := raw.(map[string]any)
		if load["teacherId"] == "t-1" && load["weeklyPeriods"].(float64) != 2 {
			t.Fatalf("t-1 load = %v", load)
		}
	}

	code, replay := call(t, h, http.MethodPost, "/v1/timetable/publish", valid)
	if code != http.StatusOK || replay["publishedVersion"].(float64) != 1 {
		t.Fatalf("replay status %d: %v", code, replay)
	}
	if got := replay["entries"].([]any)[0].(map[string]any)["id"]; got != firstID {
		t.Fatalf("replay entry id = %v, want %s", got, firstID)
	}
	changed := testPublishBody("publish-op-1", []map[string]any{
		{"classLabel": "Grade 5-A", "subject": "English", "teacherId": "t-1", "room": "R1", "day": 2, "period": 1},
	})
	if code, out := call(t, h, http.MethodPost, "/v1/timetable/publish", changed); code != http.StatusConflict || out["code"] != "operation_conflict" {
		t.Fatalf("operation conflict status %d: %v", code, out)
	}
	state, err := store.Load(t.Context(), testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	if len(state.Audit) != 1 || state.Audit[0].Action != "timetable.published" || state.Timetable.PublishedVersion != 1 {
		t.Fatalf("state audit/version = %+v", state)
	}
}

func testCalendarBody(op string, events []map[string]any) map[string]any {
	return map[string]any{
		"branchId": testBranch, "operationId": op,
		"terms": []map[string]any{
			{"name": "Term 1", "startDate": "2027-01-01", "endDate": "2027-03-31"},
		},
		"events": events,
		"timings": map[string]any{
			"regularStart": "08:00", "regularEnd": "14:00",
			"fridayStart": "08:00", "fridayEnd": "12:00",
			"ramadanStart": "08:30", "ramadanEnd": "13:00",
		},
		"ramadan":     map[string]any{"startDate": "2027-02-18", "endDate": "2027-03-19"},
		"workingDays": []int{1, 2, 3, 4, 5, 6},
	}
}

func TestCalendarPublishICSConflictTeachingDaysAndClosure(t *testing.T) {
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, teacher, store)

	code, initial := call(t, h, http.MethodGet, "/v1/timetable/calendar?branchId="+testBranch, nil)
	if code != http.StatusOK || len(initial["calendar"].(map[string]any)["workingDays"].([]any)) != 6 ||
		initial["subscribePath"] != nil && initial["subscribePath"] != "" {
		t.Fatalf("initial calendar status %d: %v", code, initial)
	}

	clash := testCalendarBody("cal-clash", []map[string]any{
		{"title": "Founder Day", "kind": "holiday", "startDate": "2027-02-05", "endDate": "2027-02-05"},
		{"title": "Mid-term Maths", "kind": "exam", "startDate": "2027-02-05", "endDate": "2027-02-05", "startTime": "09:00", "endTime": "11:00"},
	})
	code, out := call(t, h, http.MethodPut, "/v1/timetable/calendar", clash)
	if code != http.StatusConflict || out["code"] != "calendar_conflict" ||
		!strings.Contains(out["detail"].(string), "Exam \"Mid-term Maths\" overlaps") {
		t.Fatalf("calendar clash status %d: %v", code, out)
	}

	valid := testCalendarBody("cal-save-1", []map[string]any{
		{"title": "Founder Day", "kind": "holiday", "startDate": "2027-02-05", "endDate": "2027-02-05"},
		{"title": "Annual Day", "kind": "event", "startDate": "2027-03-15", "endDate": "2027-03-15", "startTime": "10:00", "endTime": "13:00"},
	})
	code, saved := call(t, h, http.MethodPut, "/v1/timetable/calendar", valid)
	if code != http.StatusOK {
		t.Fatalf("save calendar status %d: %v", code, saved)
	}
	token, _ := saved["subscribeToken"].(string)
	path, _ := saved["subscribePath"].(string)
	if token == "" || path != "/v1/timetable/calendar/ics?token="+token {
		t.Fatalf("subscription fields = %v", saved)
	}
	if len(saved["calendar"].(map[string]any)["events"].([]any)) != 2 {
		t.Fatalf("saved calendar = %v", saved["calendar"])
	}
	code, replay := call(t, h, http.MethodPut, "/v1/timetable/calendar", valid)
	if code != http.StatusOK || replay["subscribeToken"] != token {
		t.Fatalf("calendar replay status %d: %v", code, replay)
	}
	changed := testCalendarBody("cal-save-1", []map[string]any{})
	if code, out := call(t, h, http.MethodPut, "/v1/timetable/calendar", changed); code != http.StatusConflict || out["code"] != "operation_conflict" {
		t.Fatalf("calendar op conflict status %d: %v", code, out)
	}

	code, days := call(t, h, http.MethodGet, "/v1/timetable/calendar/teaching-days?branchId="+testBranch+"&from=2027-02-01&to=2027-02-07", nil)
	if code != http.StatusOK || days["teachingDays"].(float64) != 5 || days["totalDays"].(float64) != 7 || days["holidays"].(float64) != 1 {
		t.Fatalf("teaching days status %d: %v", code, days)
	}
	if code, _ := call(t, h, http.MethodGet, "/v1/timetable/calendar/teaching-days?branchId="+testBranch+"&from=bad&to=2027-02-07", nil); code != http.StatusBadRequest {
		t.Fatalf("bad teaching days status %d", code)
	}

	for date, wantKind := range map[string]string{
		"2027-02-19": "ramadan_friday",
		"2027-02-18": "ramadan",
		"2027-01-08": "friday",
		"2027-01-04": "regular",
	} {
		code, window := call(t, h, http.MethodGet, "/v1/timetable/calendar/timings?branchId="+testBranch+"&date="+date, nil)
		if code != http.StatusOK || window["kind"] != wantKind {
			t.Fatalf("timings %s status %d: %v", date, code, window)
		}
	}
	code, holidayWindow := call(t, h, http.MethodGet, "/v1/timetable/calendar/timings?branchId="+testBranch+"&date=2027-02-05", nil)
	if code != http.StatusOK || holidayWindow["teachingDay"] != false {
		t.Fatalf("holiday timing status %d: %v", code, holidayWindow)
	}

	anon := anonHandlerFor(t, store)
	rec := rawCall(t, anon, http.MethodGet, path)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Header().Get("Content-Type"), "text/calendar") {
		t.Fatalf("ics status %d headers=%v", rec.Code, rec.Header())
	}
	ics := rec.Body.String()
	for _, want := range []string{"BEGIN:VCALENDAR", "VEVENT", "DTSTART;VALUE=DATE:", "SUMMARY:Term: Term 1", "Annual Day", "Founder Day"} {
		if !strings.Contains(ics, want) {
			t.Fatalf("ics missing %q:\n%s", want, ics)
		}
	}
	if strings.Contains(ics, `DTSTART\;`) || rec.Header().Get("Cache-Control") != "private, no-store" {
		t.Fatalf("ics escaping/cache headers = %q headers=%v", ics, rec.Header())
	}
	if rec := rawCall(t, anon, http.MethodGet, "/v1/timetable/calendar/ics?token=not-a-token"); rec.Code != http.StatusNotFound {
		t.Fatalf("unknown ics token status %d", rec.Code)
	}

	closureBody := map[string]any{
		"branchId": testBranch, "operationId": "closure-1", "date": "2027-02-10", "reason": "Heavy rain",
	}
	code, closed := call(t, h, http.MethodPost, "/v1/timetable/calendar/closures", closureBody)
	if code != http.StatusCreated {
		t.Fatalf("closure status %d: %v", code, closed)
	}
	event := closed["event"].(map[string]any)
	notice := closed["noticeDraft"].(map[string]any)
	if event["kind"] != "closure" || !strings.Contains(notice["bodyEn"].(string), "Heavy rain") ||
		strings.TrimSpace(notice["bodyUr"].(string)) == "" {
		t.Fatalf("closure result = %v", closed)
	}
	eventID := event["id"].(string)
	code, replayClosure := call(t, h, http.MethodPost, "/v1/timetable/calendar/closures", closureBody)
	if code != http.StatusCreated || replayClosure["event"].(map[string]any)["id"] != eventID {
		t.Fatalf("closure replay status %d: %v", code, replayClosure)
	}
	duplicate := map[string]any{
		"branchId": testBranch, "operationId": "closure-2", "date": "2027-02-10", "reason": "Flood",
	}
	if code, out := call(t, h, http.MethodPost, "/v1/timetable/calendar/closures", duplicate); code != http.StatusConflict || out["code"] != "calendar_conflict" {
		t.Fatalf("duplicate closure status %d: %v", code, out)
	}
	code, calendarView := call(t, h, http.MethodGet, "/v1/timetable/calendar?branchId="+testBranch, nil)
	if code != http.StatusOK || len(calendarView["noticeDrafts"].([]any)) != 1 {
		t.Fatalf("calendar view after closure status %d: %v", code, calendarView)
	}
	state, err := store.Load(t.Context(), testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	if len(state.CalendarToken) == 0 || len(state.Calendar.Events) != 3 {
		t.Fatalf("persisted calendar = %+v", state.Calendar)
	}
}

func cycle(title, kind, start, end string, weight int, paperDate string) map[string]any {
	return map[string]any{
		"title": title, "kind": kind, "term": "Term 1",
		"startDate": start, "endDate": end, "weightPercent": weight,
		"syllabus": []map[string]any{
			{"classLabel": "Grade 5-A", "subject": "Maths", "range": "Chapters 1-3"},
		},
		"papers": []map[string]any{
			{"date": paperDate, "startTime": "09:00", "endTime": "10:00", "classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-1", "room": "R1"},
		},
	}
}

func TestAssessmentsDatesheetClashWeightsLoadsAndNotices(t *testing.T) {
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, teacher, store)

	code, empty := call(t, h, http.MethodGet, "/v1/timetable/assessments?branchId="+testBranch, nil)
	if code != http.StatusOK || len(empty["items"].([]any)) != 0 {
		t.Fatalf("initial assessments status %d: %v", code, empty)
	}

	clashing := map[string]any{
		"branchId": testBranch, "operationId": "ass-clash",
		"cycles": []map[string]any{
			cycle("Weekly Quiz", "weekly", "2027-02-08", "2027-02-12", 40, "2027-02-10"),
			cycle("Mid Term", "mid_term", "2027-02-08", "2027-02-12", 60, "2027-02-10"),
		},
	}
	code, out := call(t, h, http.MethodPut, "/v1/timetable/assessments", clashing)
	if code != http.StatusConflict || out["code"] != "assessment_conflict" {
		t.Fatalf("assessment clash status %d: %v", code, out)
	}
	detail := out["detail"].(string)
	for _, want := range []string{"Teacher t-1 is double-booked", "Room R1 is double-booked", "Class Grade 5-A is double-booked"} {
		if !strings.Contains(detail, want) {
			t.Fatalf("assessment detail missing %q: %s", want, detail)
		}
	}

	valid := map[string]any{
		"branchId": testBranch, "operationId": "ass-1",
		"cycles": []map[string]any{
			cycle("Weekly Quiz", "weekly", "2027-02-08", "2027-02-12", 40, "2027-02-08"),
			cycle("Mid Term", "mid_term", "2027-02-15", "2027-02-19", 60, "2027-02-16"),
		},
	}
	code, saved := call(t, h, http.MethodPut, "/v1/timetable/assessments", valid)
	if code != http.StatusOK {
		t.Fatalf("save assessments status %d: %v", code, saved)
	}
	items := saved["items"].([]any)
	if len(items) != 2 || items[0].(map[string]any)["id"] == "" {
		t.Fatalf("saved assessments = %v", items)
	}
	weights := saved["termWeights"].([]any)
	if len(weights) != 1 || weights[0].(map[string]any)["term"] != "Term 1" || weights[0].(map[string]any)["weightPercent"].(float64) != 100 {
		t.Fatalf("term weights = %v", weights)
	}
	loads := saved["teacherLoads"].([]any)
	load := loads[0].(map[string]any)
	if len(loads) != 1 || load["teacherId"] != "t-1" || load["papers"].(float64) != 2 ||
		load["totalMinutes"].(float64) != 120 || len(load["dates"].([]any)) != 2 {
		t.Fatalf("teacher loads = %v", loads)
	}
	notices := saved["noticeDrafts"].([]any)
	if len(notices) != 2 {
		t.Fatalf("assessment notices = %v", notices)
	}
	for _, raw := range notices {
		notice := raw.(map[string]any)
		if strings.TrimSpace(notice["bodyUr"].(string)) == "" || strings.TrimSpace(notice["bodyEn"].(string)) == "" {
			t.Fatalf("notice missing bilingual body: %v", notice)
		}
	}
	firstCycleID := items[0].(map[string]any)["id"]
	firstNoticeID := notices[0].(map[string]any)["id"]
	code, replay := call(t, h, http.MethodPut, "/v1/timetable/assessments", valid)
	if code != http.StatusOK || replay["items"].([]any)[0].(map[string]any)["id"] != firstCycleID ||
		replay["noticeDrafts"].([]any)[0].(map[string]any)["id"] != firstNoticeID {
		t.Fatalf("assessment replay status %d: %v", code, replay)
	}
	changed := map[string]any{
		"branchId": testBranch, "operationId": "ass-1",
		"cycles": []map[string]any{cycle("Weekly Quiz", "weekly", "2027-02-08", "2027-02-12", 40, "2027-02-08")},
	}
	if code, out := call(t, h, http.MethodPut, "/v1/timetable/assessments", changed); code != http.StatusConflict || out["code"] != "operation_conflict" {
		t.Fatalf("assessment op conflict status %d: %v", code, out)
	}

	tooHeavy := map[string]any{
		"branchId": testBranch, "operationId": "ass-heavy",
		"cycles": []map[string]any{
			cycle("Weekly Quiz", "weekly", "2027-02-08", "2027-02-12", 60, "2027-02-08"),
			cycle("Mid Term", "mid_term", "2027-02-15", "2027-02-19", 50, "2027-02-16"),
		},
	}
	if code, out := call(t, h, http.MethodPut, "/v1/timetable/assessments", tooHeavy); code != http.StatusBadRequest ||
		!strings.Contains(out["detail"].(string), "exceed 100") {
		t.Fatalf("overweight status %d: %v", code, out)
	}
	outside := map[string]any{
		"branchId": testBranch, "operationId": "ass-outside",
		"cycles": []map[string]any{cycle("Weekly Quiz", "weekly", "2027-02-08", "2027-02-12", 40, "2027-03-01")},
	}
	if code, _ := call(t, h, http.MethodPut, "/v1/timetable/assessments", outside); code != http.StatusBadRequest {
		t.Fatalf("paper outside window status %d", code)
	}
	badKind := map[string]any{
		"branchId": testBranch, "operationId": "ass-kind",
		"cycles": []map[string]any{cycle("Weekly Quiz", "daily", "2027-02-08", "2027-02-12", 40, "2027-02-08")},
	}
	if code, _ := call(t, h, http.MethodPut, "/v1/timetable/assessments", badKind); code != http.StatusBadRequest {
		t.Fatalf("bad assessment kind status %d", code)
	}

	state, err := store.Load(t.Context(), testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	if len(state.Audit) != 1 || state.Audit[0].Action != "assessments.saved" || len(state.Assessments) != 2 {
		t.Fatalf("assessment state = %+v", state)
	}
}

func TestTimetablePermissionsTenantAndBranch(t *testing.T) {
	store := NewMemoryStore()
	reader := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	noPerm := principal(testTenant, "no-perm", []string{testBranch})
	otherBranchUser := principal(testTenant, "other-branch", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}
	writer := principal(testTenant, "writer-1", []string{testBranch}, ActionRead, ActionWrite)
	valid := testPublishBody("perm-publish", []map[string]any{
		{"classLabel": "Grade 5-A", "subject": "Maths", "teacherId": "t-1", "room": "R1", "day": 1, "period": 1},
	})

	if code, _ := call(t, handlerFor(t, reader, store), http.MethodPost, "/v1/timetable/publish", valid); code != http.StatusForbidden {
		t.Fatalf("reader write status %d", code)
	}
	if code, _ := call(t, handlerFor(t, noPerm, store), http.MethodGet, "/v1/timetable?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("no permission status %d", code)
	}
	if code, _ := call(t, handlerFor(t, platform, store), http.MethodGet, "/v1/timetable?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}
	if code, _ := call(t, handlerFor(t, otherBranchUser, store), http.MethodGet, "/v1/timetable?branchId="+testBranch, nil); code != http.StatusForbidden {
		t.Fatalf("other branch status %d", code)
	}
	if code, _ := call(t, handlerFor(t, writer, store), http.MethodPost, "/v1/timetable/publish", valid); code != http.StatusOK {
		t.Fatalf("writer publish status %d", code)
	}
	if code, view := call(t, handlerFor(t, reader, store), http.MethodGet, "/v1/timetable?branchId="+testBranch, nil); code != http.StatusOK || len(view["entries"].([]any)) != 1 {
		t.Fatalf("reader list status %d: %v", code, view)
	}
	if code, view := call(t, handlerFor(t, otherBranchUser, store), http.MethodGet, "/v1/timetable?branchId="+otherBranch, nil); code != http.StatusOK || len(view["entries"].([]any)) != 0 {
		t.Fatalf("other branch state status %d: %v", code, view)
	}
	if code, _ := call(t, unauthenticatedHandlerFor(t, store), http.MethodGet, "/v1/timetable?branchId="+testBranch, nil); code != http.StatusUnauthorized {
		t.Fatalf("anonymous timetable status %d", code)
	}
	if code, _ := call(t, anonHandlerFor(t, store), http.MethodGet, "/v1/timetable/calendar/ics?token=unknown", nil); code != http.StatusNotFound {
		t.Fatalf("anonymous unknown ics status %d", code)
	}
}

type fakeParentDirectory struct {
	byClass map[string][]notify.Recipient
	calls   int
}

func (f *fakeParentDirectory) ParentRecipients(_ context.Context, _, _, classLabel string) ([]notify.Recipient, error) {
	f.calls++
	if recipients, ok := f.byClass[classLabel]; ok {
		return append([]notify.Recipient{}, recipients...), nil
	}
	return nil, nil
}

func TestParentNoticesDispatchOncePerRecipient(t *testing.T) {
	store := NewMemoryStore()
	parents := &fakeParentDirectory{byClass: map[string][]notify.Recipient{
		"Grade 5-A": {
			{ID: "guardian-1", Phone: "+920000000001"},
			{ID: "guardian-2", Phone: "+920000000002"},
		},
		"": {
			{ID: "guardian-1", Phone: "+920000000001"},
			{ID: "guardian-2", Phone: "+920000000002"},
		},
	}}
	inbox := notify.NewInAppProvider()
	notifyService, err := notify.NewService(notify.NewMemoryStore(), map[notify.Channel]notify.Provider{
		notify.ChannelInApp: inbox,
	}, notify.Config{})
	if err != nil {
		t.Fatal(err)
	}
	svc := &Service{Store: store, Dispatcher: notifyService, Parents: parents}
	ctx := context.Background()

	closure, err := svc.AddClosure(ctx, testTenant, testBranch, "teacher-1", ClosureInput{
		OperationID: "notice-closure", Date: "2027-02-10", Reason: "Heavy rain",
	})
	if err != nil {
		t.Fatalf("closure: %v", err)
	}
	if len(closure.NoticeDispatches) != 1 || closure.NoticeDispatches[0].Recipients != 2 ||
		closure.NoticeDispatches[0].Sent != 2 || closure.NoticeDispatches[0].Failed != 0 {
		t.Fatalf("closure dispatch = %+v", closure.NoticeDispatches)
	}
	replay, err := svc.AddClosure(ctx, testTenant, testBranch, "teacher-1", ClosureInput{
		OperationID: "notice-closure", Date: "2027-02-10", Reason: "Heavy rain",
	})
	if err != nil {
		t.Fatalf("closure replay: %v", err)
	}
	if len(replay.NoticeDispatches) != 1 || replay.NoticeDispatches[0].Sent != 2 {
		t.Fatalf("closure replay dispatch = %+v", replay.NoticeDispatches)
	}
	if got := len(inbox.Messages()); got != 2 {
		t.Fatalf("inbox after closure replay = %d, want 2", got)
	}

	assessments := AssessmentsInput{
		OperationID: "notice-assessments",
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
	saved, err := svc.SaveAssessments(ctx, testTenant, testBranch, "teacher-1", assessments)
	if err != nil {
		t.Fatalf("assessments: %v", err)
	}
	if len(saved.NoticeDispatches) != 1 || saved.NoticeDispatches[0].Recipients != 2 || saved.NoticeDispatches[0].Sent != 2 {
		t.Fatalf("assessment dispatch = %+v", saved.NoticeDispatches)
	}
	if _, err := svc.SaveAssessments(ctx, testTenant, testBranch, "teacher-1", assessments); err != nil {
		t.Fatalf("assessment replay: %v", err)
	}
	assessments.OperationID = "notice-assessments-2"
	assessments.Cycles[0].ID = saved.Items[0].ID
	republished, err := svc.SaveAssessments(ctx, testTenant, testBranch, "teacher-1", assessments)
	if err != nil {
		t.Fatalf("assessment republish: %v", err)
	}
	if len(republished.NoticeDispatches) != 1 || republished.NoticeDispatches[0].Sent != 2 {
		t.Fatalf("assessment republish dispatch = %+v", republished.NoticeDispatches)
	}
	if got := len(inbox.Messages()); got != 4 {
		t.Fatalf("inbox after assessment replays = %d, want 4 (2 closure + 2 assessment)", got)
	}
	if parents.calls < 4 {
		t.Fatalf("parent lookup calls = %d", parents.calls)
	}
}
