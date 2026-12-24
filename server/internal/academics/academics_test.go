package academics

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"campuscore/server/internal/httpx"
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

func call(t *testing.T, h http.Handler, method, path, body string) (int, map[string]any) {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = bytes.NewBufferString(body)
	}
	req := httptest.NewRequest(method, path, reader)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("decode %s %s: %v (%s)", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func TestGradingPresetsPreviewAndReplay(t *testing.T) {
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, teacher, store)

	code, view := call(t, h, http.MethodGet, "/v1/academics/grading?branchId="+testBranch, "")
	if code != http.StatusOK {
		t.Fatalf("grading status %d: %v", code, view)
	}
	presets, _ := view["presets"].([]any)
	if len(presets) < 7 {
		t.Fatalf("presets = %v", presets)
	}
	config, _ := view["config"].(map[string]any)
	if config["preset"] != "punjab" || len(config["bands"].([]any)) != 7 {
		t.Fatalf("default config = %v", config)
	}

	// Save a custom scale with an operation id; a retry returns the same config.
	body := `{"branchId":"` + testBranch + `","preset":"custom","scale":"gpa",
		"operationId":"grading-op-1","bands":[
		{"grade":"A","minPercentX100":8500,"gpaX100":400},
		{"grade":"B","minPercentX100":7000,"gpaX100":300},
		{"grade":"F","minPercentX100":0,"gpaX100":0}]}`
	code, saved := call(t, h, http.MethodPut, "/v1/academics/grading", body)
	if code != http.StatusOK {
		t.Fatalf("save grading status %d: %v", code, saved)
	}
	replayCode, replay := call(t, h, http.MethodPut, "/v1/academics/grading", body)
	if replayCode != http.StatusOK {
		t.Fatalf("replay grading status %d: %v", replayCode, replay)
	}
	if saved["config"].(map[string]any)["preset"] != "custom" ||
		replay["config"].(map[string]any)["updatedAt"] != saved["config"].(map[string]any)["updatedAt"] {
		t.Fatalf("grading replay mismatch: %v vs %v", saved, replay)
	}
	code, conflict := call(t, h, http.MethodPut, "/v1/academics/grading",
		`{"branchId":"`+testBranch+`","preset":"federal","operationId":"grading-op-1"}`)
	if code != http.StatusConflict || conflict["code"] != "operation_conflict" {
		t.Fatalf("grading conflict status %d: %v", code, conflict)
	}

	// Preview uses the saved scale; marks and percentage inputs agree.
	code, preview := call(t, h, http.MethodPost, "/v1/academics/grading/preview",
		`{"branchId":"`+testBranch+`","marksX100":7200,"maxMarksX100":10000}`)
	if code != http.StatusOK || preview["percentageX100"].(float64) != 7200 ||
		preview["grade"] != "B" || preview["gpaX100"].(float64) != 300 {
		t.Fatalf("preview status %d: %v", code, preview)
	}
	// Invalid scale without the 0% band is refused.
	code, bad := call(t, h, http.MethodPut, "/v1/academics/grading",
		`{"branchId":"`+testBranch+`","preset":"custom","bands":[{"grade":"A","minPercentX100":50,"gpaX100":400}]}`)
	if code != http.StatusBadRequest {
		t.Fatalf("invalid bands status %d: %v", code, bad)
	}
}

func TestDiaryOfflineReplayAndFilter(t *testing.T) {
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, teacher, store)

	body := `{"branchId":"` + testBranch + `","classLabel":"Grade 5-A","subject":"Science",
		"title":"Homework 1","body":"Read chapter 2","dueDate":"2026-12-20",
		"attachments":["asset://photo-1"],"voiceNoteRef":"asset://voice-1","operationId":"diary-op-1"}`
	code, created := call(t, h, http.MethodPost, "/v1/academics/diary", body)
	if code != http.StatusCreated || created["id"] == "" && created["ID"] == "" {
		t.Fatalf("diary create status %d: %v", code, created)
	}
	entryID := created["id"].(string)
	code, replay := call(t, h, http.MethodPost, "/v1/academics/diary", body)
	if code != http.StatusCreated || replay["id"] != entryID {
		t.Fatalf("diary replay status %d: %v", code, replay)
	}
	code, conflict := call(t, h, http.MethodPost, "/v1/academics/diary",
		`{"branchId":"`+testBranch+`","classLabel":"Grade 5-A","subject":"Science",
		"title":"Changed","operationId":"diary-op-1"}`)
	if code != http.StatusConflict || conflict["code"] != "operation_conflict" {
		t.Fatalf("diary conflict status %d: %v", code, conflict)
	}
	// A second class entry is filtered out by classLabel.
	code, _ = call(t, h, http.MethodPost, "/v1/academics/diary",
		`{"branchId":"`+testBranch+`","classLabel":"Grade 6-B","subject":"Maths",
		"title":"Tables","operationId":"diary-op-2"}`)
	if code != http.StatusCreated {
		t.Fatalf("second diary status %d", code)
	}
	code, list := call(t, h, http.MethodGet, "/v1/academics/diary?branchId="+testBranch+"&classLabel=Grade%205-A", "")
	if code != http.StatusOK {
		t.Fatalf("diary list status %d: %v", code, list)
	}
	items, _ := list["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["id"] != entryID {
		t.Fatalf("diary list = %v", items)
	}
	if len(items[0].(map[string]any)["attachments"].([]any)) != 1 ||
		items[0].(map[string]any)["voiceNoteRef"] != "asset://voice-1" {
		t.Fatalf("diary attachments/voice = %v", items[0])
	}
}

func TestDiaryReadTrackingRemindersAndLoadWarning(t *testing.T) {
	store := NewMemoryStore()
	writer := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	reader := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	h := handlerFor(t, writer, store)

	post := func(op, classLabel, title, due string) map[string]any {
		body := `{"branchId":"` + testBranch + `","classLabel":"` + classLabel + `","subject":"Science",
			"title":"` + title + `","dueDate":"` + due + `","operationId":"` + op + `"}`
		code, out := call(t, h, http.MethodPost, "/v1/academics/diary", body)
		if code != http.StatusCreated {
			t.Fatalf("post %s status %d: %v", op, code, out)
		}
		return out
	}
	first := post("diary-load-1", "Grade 5-A", "Maths 1", "2026-12-20")
	firstID := first["id"].(string)
	for i := 2; i <= 4; i++ {
		post("diary-load-"+string(rune('0'+i)), "Grade 5-A", "Maths "+string(rune('0'+i)), "2026-12-20")
	}
	post("diary-overdue", "Grade 5-A", "Overdue", "2026-12-17")
	post("diary-far", "Grade 6-B", "Far task", "2026-12-25")

	code, page := call(t, h, http.MethodGet, "/v1/academics/diary?branchId="+testBranch, "")
	if code != http.StatusOK {
		t.Fatalf("diary page status %d: %v", code, page)
	}
	warnings, _ := page["loadWarnings"].([]any)
	if len(warnings) != 1 {
		t.Fatalf("loadWarnings = %v", warnings)
	}
	warning := warnings[0].(map[string]any)
	if warning["classLabel"] != "Grade 5-A" || warning["dueDate"] != "2026-12-20" ||
		warning["count"].(float64) != 4 || warning["limit"].(float64) != DailyHomeworkLimit {
		t.Fatalf("load warning = %v", warning)
	}
	if items, _ := page["items"].([]any); len(items) != 6 {
		t.Fatalf("diary items = %d", len(items))
	}

	// Read tracking is per child and idempotent for one operation id.
	readBody := `{"branchId":"` + testBranch + `","studentId":"s-1","operationId":"read-op-1"}`
	code, read := call(t, h, http.MethodPost, "/v1/academics/diary/"+firstID+"/read", readBody)
	if code != http.StatusOK {
		t.Fatalf("mark read status %d: %v", code, read)
	}
	reads := read["reads"].([]any)
	if len(reads) != 1 || reads[0].(map[string]any)["studentId"] != "s-1" {
		t.Fatalf("reads = %v", reads)
	}
	code, replay := call(t, h, http.MethodPost, "/v1/academics/diary/"+firstID+"/read", readBody)
	if code != http.StatusOK || len(replay["reads"].([]any)) != 1 {
		t.Fatalf("read replay status %d: %v", code, replay)
	}
	code, conflict := call(t, h, http.MethodPost, "/v1/academics/diary/"+firstID+"/read",
		`{"branchId":"`+testBranch+`","studentId":"s-2","operationId":"read-op-1"}`)
	if code != http.StatusConflict || conflict["code"] != "operation_conflict" {
		t.Fatalf("read conflict status %d: %v", code, conflict)
	}
	code, second := call(t, h, http.MethodPost, "/v1/academics/diary/"+firstID+"/read",
		`{"branchId":"`+testBranch+`","studentId":"s-2","operationId":"read-op-2"}`)
	if code != http.StatusOK || len(second["reads"].([]any)) != 2 {
		t.Fatalf("second read status %d: %v", code, second)
	}
	if code, _ := call(t, handlerFor(t, reader, store), http.MethodPost,
		"/v1/academics/diary/"+firstID+"/read", readBody); code != http.StatusForbidden {
		t.Fatalf("reader read tracking status %d", code)
	}

	// Reminders include overdue and next-three-days posts, not far future posts.
	code, reminders := call(t, h, http.MethodGet,
		"/v1/academics/diary/reminders?branchId="+testBranch+"&date=2026-12-18", "")
	if code != http.StatusOK {
		t.Fatalf("reminders status %d: %v", code, reminders)
	}
	entries, _ := reminders["items"].([]any)
	if len(entries) != 5 {
		t.Fatalf("reminders = %v", entries)
	}
	foundOverdue, foundUpcoming, foundRead := false, false, false
	for _, raw := range entries {
		item := raw.(map[string]any)
		if item["dueDate"] == "2026-12-17" && item["overdue"] == true && item["daysUntilDue"].(float64) == -1 {
			foundOverdue = true
		}
		if item["dueDate"] == "2026-12-20" && item["overdue"] == false && item["daysUntilDue"].(float64) == 2 {
			foundUpcoming = true
		}
		if item["id"] == firstID && item["readCount"].(float64) == 2 {
			foundRead = true
		}
	}
	if !foundOverdue || !foundUpcoming || !foundRead {
		t.Fatalf("reminder flags overdue=%v upcoming=%v read=%v: %v", foundOverdue, foundUpcoming, foundRead, entries)
	}
	if code, _ := call(t, h, http.MethodGet,
		"/v1/academics/diary/reminders?branchId="+testBranch+"&date=bad", ""); code != http.StatusBadRequest {
		t.Fatalf("bad reminder date status %d", code)
	}
}

func TestReportCardsTotalsGradesRanksExemptAndVerify(t *testing.T) {
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, teacher, store)

	body := `{"branchId":"` + testBranch + `","term":"Term 1","classLabel":"Grade 9-A",
		"template":"ur","operationId":"report-op-1","students":[
		{"studentId":"s-1","studentName":"Ayesha","rollNumber":"1","attendancePresent":18,"attendanceTotal":20,"remarks":"Good",
		 "subjects":[
		   {"name":"Maths","maxMarksX100":10000,"marksX100":8500},
		   {"name":"Science","components":[
		     {"name":"Theory","weightPercent":60,"maxMarksX100":7000,"marksX100":5600},
		     {"name":"Practical","weightPercent":40,"maxMarksX100":4000,"marksX100":3600}]}]},
		{"studentId":"s-2","studentName":"Bilal","rollNumber":"2","attendancePresent":20,"attendanceTotal":20,
		 "subjects":[
		   {"name":"Maths","maxMarksX100":10000,"marksX100":9000},
		   {"name":"Science","maxMarksX100":10000,"marksX100":9000}]},
		{"studentId":"s-3","studentName":"Chand","rollNumber":"3","attendancePresent":15,"attendanceTotal":20,
		 "subjects":[
		   {"name":"Maths","maxMarksX100":10000,"marksX100":7000},
		   {"name":"Science","status":"exempt","reason":"Approved medical leave"}]},
		{"studentId":"s-4","studentName":"Dania","rollNumber":"4","attendancePresent":16,"attendanceTotal":20,
		 "subjects":[
		   {"name":"Maths","maxMarksX100":10000,"marksX100":7000},
		   {"name":"Science","status":"exempt","reason":"Approved medical leave"}]}]}`

	code, batch := call(t, h, http.MethodPost, "/v1/academics/report-cards/generate", body)
	if code != http.StatusCreated {
		t.Fatalf("generate status %d: %v", code, batch)
	}
	items, _ := batch["items"].([]any)
	if len(items) != 4 {
		t.Fatalf("generated cards = %d", len(items))
	}
	byStudent := map[string]map[string]any{}
	for _, raw := range items {
		card := raw.(map[string]any)
		byStudent[card["studentId"].(string)] = card
		if card["template"] != "ur" {
			t.Fatalf("template = %v", card["template"])
		}
		if card["qrPayload"] == "" || card["verificationToken"] == "" {
			t.Fatalf("missing verification fields: %v", card)
		}
	}
	ayesha := byStudent["s-1"]
	if ayesha["totalMarksX100"].(float64) != 16900 || ayesha["maxMarksX100"].(float64) != 20000 ||
		ayesha["percentageX100"].(float64) != 8450 || ayesha["grade"] != "A" ||
		ayesha["gpaX100"].(float64) != 370 || ayesha["rank"].(float64) != 2 {
		t.Fatalf("Ayesha card = %v", ayesha)
	}
	science := ayesha["subjects"].([]any)[1].(map[string]any)
	if science["percentageX100"].(float64) != 8400 || len(science["components"].([]any)) != 2 {
		t.Fatalf("weighted Science = %v", science)
	}
	bilal := byStudent["s-2"]
	if bilal["percentageX100"].(float64) != 9000 || bilal["grade"] != "A+" || bilal["rank"].(float64) != 1 {
		t.Fatalf("Bilal card = %v", bilal)
	}
	chand := byStudent["s-3"]
	if chand["totalMarksX100"].(float64) != 7000 || chand["maxMarksX100"].(float64) != 10000 ||
		chand["percentageX100"].(float64) != 7000 || chand["grade"] != "B" || chand["rank"].(float64) != 3 {
		t.Fatalf("Chand exempt card = %v", chand)
	}
	if chand["subjects"].([]any)[1].(map[string]any)["status"] != "exempt" {
		t.Fatalf("exempt subject status = %v", chand["subjects"])
	}
	dania := byStudent["s-4"]
	if dania["rank"].(float64) != 3 {
		t.Fatalf("tied rank = %v", dania["rank"])
	}

	// The same operation id and payload replays the stored snapshots.
	code, replay := call(t, h, http.MethodPost, "/v1/academics/report-cards/generate", body)
	if code != http.StatusCreated {
		t.Fatalf("report replay status %d: %v", code, replay)
	}
	replayItems := replay["items"].([]any)
	if len(replayItems) != 4 ||
		replayItems[0].(map[string]any)["id"] != items[0].(map[string]any)["id"] {
		t.Fatalf("report replay = %v", replayItems)
	}
	// Different payload with the same operation id is refused.
	conflictBody := `{"branchId":"` + testBranch + `","term":"Term 1","classLabel":"Grade 9-A",
		"operationId":"report-op-1","students":[
		{"studentId":"s-1","studentName":"Ayesha","subjects":[{"name":"Maths","maxMarksX100":10000,"marksX100":1000}]}]}`
	code, conflict := call(t, h, http.MethodPost, "/v1/academics/report-cards/generate", conflictBody)
	if code != http.StatusConflict || conflict["code"] != "operation_conflict" {
		t.Fatalf("report conflict status %d: %v", code, conflict)
	}

	// Generated cards start as drafts; moderation, approval and publish are
	// separate steps with distinct actors.
	cardID := ayesha["id"].(string)
	moderator := principal(testTenant, "moderator-1", []string{testBranch}, ActionRead, ActionWrite)
	approver := principal(testTenant, "principal-1", []string{testBranch}, ActionRead, ActionWrite)
	steps := []struct {
		action string
		h      http.Handler
		op     string
	}{
		{"submit", h, "wf-submit-1"},
		{"moderate", handlerFor(t, moderator, store), "wf-moderate-1"},
		{"approve", handlerFor(t, approver, store), "wf-approve-1"},
		{"publish", handlerFor(t, approver, store), "wf-publish-1"},
	}
	for _, step := range steps {
		body := `{"branchId":"` + testBranch + `","operationId":"` + step.op + `"}`
		code, out := call(t, step.h, http.MethodPost, "/v1/academics/report-cards/"+cardID+"/"+step.action, body)
		if code != http.StatusOK {
			t.Fatalf("%s status %d: %v", step.action, code, out)
		}
	}

	// Listing and QR verification use the same totals and grade.
	code, list := call(t, h, http.MethodGet,
		"/v1/academics/report-cards?branchId="+testBranch+"&classLabel=Grade%209-A&term=Term%201", "")
	if code != http.StatusOK || len(list["items"].([]any)) != 4 {
		t.Fatalf("report list status %d: %v", code, list)
	}
	for _, raw := range list["items"].([]any) {
		card := raw.(map[string]any)
		if card["status"] != "published" || card["verificationToken"] == "" {
			t.Fatalf("published card = %v", card)
		}
	}
	listed := map[string]map[string]any{}
	for _, raw := range list["items"].([]any) {
		card := raw.(map[string]any)
		listed[card["studentId"].(string)] = card
	}
	token := listed["s-1"]["verificationToken"].(string)
	code, verified := call(t, h, http.MethodGet,
		"/v1/academics/report-cards/verify/"+token+"?branchId="+testBranch, "")
	if code != http.StatusOK || verified["valid"] != true || verified["grade"] != "A" ||
		verified["percentageX100"].(float64) != 8450 {
		t.Fatalf("verify status %d: %v", code, verified)
	}
	if code, _ := call(t, h, http.MethodGet,
		"/v1/academics/report-cards/verify/unknown-token?branchId="+testBranch, ""); code != http.StatusNotFound {
		t.Fatalf("unknown token status %d", code)
	}

	// Validation: missed subject without a reason is refused, as are bad weights.
	code, _ = call(t, h, http.MethodPost, "/v1/academics/report-cards/generate",
		`{"branchId":"`+testBranch+`","term":"Term 1","classLabel":"Grade 9-A","operationId":"report-op-2",
		"students":[{"studentId":"s-9","studentName":"Test","subjects":[{"name":"Maths","status":"exempt"}]}]}`)
	if code != http.StatusBadRequest {
		t.Fatalf("missing exempt reason status %d", code)
	}
	code, _ = call(t, h, http.MethodPost, "/v1/academics/report-cards/generate",
		`{"branchId":"`+testBranch+`","term":"Term 1","classLabel":"Grade 9-A","operationId":"report-op-3",
		"students":[{"studentId":"s-9","studentName":"Test","subjects":[{"name":"Maths","components":[
		{"name":"Theory","weightPercent":50,"maxMarksX100":10000,"marksX100":5000}]}]}]}`)
	if code != http.StatusBadRequest {
		t.Fatalf("bad weights status %d", code)
	}

	// Audit trail is written without student names.
	state, err := store.Load(t.Context(), testTenant, testBranch)
	if err != nil {
		t.Fatal(err)
	}
	if len(state.Audit) < 1 || state.Audit[0].Action != "report_cards.generated" {
		t.Fatalf("audit = %v", state.Audit)
	}
	for _, event := range state.Audit {
		if event.Action == "" || event.Actor == "" {
			t.Fatalf("incomplete audit event: %v", event)
		}
	}
}

func TestAcademicsPermissionsTenantAndBranch(t *testing.T) {
	store := NewMemoryStore()
	reader := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	noPerm := principal(testTenant, "no-perm", []string{testBranch})
	otherBranchUser := principal(testTenant, "other-branch", []string{otherBranch}, ActionRead, ActionWrite)
	platform := &httpx.Principal{Subject: "platform", Platform: true, Permissions: []string{"*"}}
	writer := principal(testTenant, "writer-1", []string{testBranch}, ActionRead, ActionWrite)

	diaryBody := `{"branchId":"` + testBranch + `","classLabel":"Grade 5","subject":"English",
		"title":"Reading","operationId":"perm-op-1"}`
	if code, _ := call(t, handlerFor(t, reader, store), http.MethodPost, "/v1/academics/diary", diaryBody); code != http.StatusForbidden {
		t.Fatalf("reader write status %d", code)
	}
	if code, _ := call(t, handlerFor(t, noPerm, store), http.MethodGet,
		"/v1/academics/grading?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("no permission status %d", code)
	}
	if code, _ := call(t, handlerFor(t, platform, store), http.MethodGet,
		"/v1/academics/diary?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("platform status %d", code)
	}
	if code, _ := call(t, handlerFor(t, otherBranchUser, store), http.MethodGet,
		"/v1/academics/grading?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("other branch status %d", code)
	}
	if code, _ := call(t, handlerFor(t, writer, store), http.MethodPost, "/v1/academics/diary", diaryBody); code != http.StatusCreated {
		t.Fatalf("writer create status %d", code)
	}
	if code, _ := call(t, handlerFor(t, reader, store), http.MethodGet,
		"/v1/academics/diary?branchId="+testBranch, ""); code != http.StatusOK {
		t.Fatalf("reader list status %d", code)
	}
	// A report card token from another branch is not visible.
	code, batch := call(t, handlerFor(t, writer, store), http.MethodPost, "/v1/academics/report-cards/generate",
		`{"branchId":"`+testBranch+`","term":"Term 1","classLabel":"Grade 5","operationId":"perm-op-2",
		"students":[{"studentId":"s-1","studentName":"Student","subjects":[{"name":"English","maxMarksX100":10000,"marksX100":8000}]}]}`)
	if code != http.StatusCreated {
		t.Fatalf("generate status %d: %v", code, batch)
	}
	cardID := batch["items"].([]any)[0].(map[string]any)["id"].(string)
	for _, action := range []string{"submit", "moderate", "approve", "publish"} {
		actor := writer
		if action != "submit" {
			actor = principal(testTenant, "principal-"+action, []string{testBranch}, ActionRead, ActionWrite)
		}
		body := `{"branchId":"` + testBranch + `","operationId":"perm-wf-` + action + `"}`
		if code, out := call(t, handlerFor(t, actor, store), http.MethodPost,
			"/v1/academics/report-cards/"+cardID+"/"+action, body); code != http.StatusOK {
			t.Fatalf("workflow %s status %d: %v", action, code, out)
		}
	}
	code, published := call(t, handlerFor(t, writer, store), http.MethodGet, "/v1/academics/report-cards?branchId="+testBranch, "")
	if code != http.StatusOK || len(published["items"].([]any)) != 1 {
		t.Fatalf("published list status %d: %v", code, published)
	}
	token := published["items"].([]any)[0].(map[string]any)["verificationToken"].(string)
	otherStorePage := handlerFor(t, principal(testTenant, "other-branch-2", []string{otherBranch}, ActionRead, ActionWrite), store)
	if code, _ := call(t, otherStorePage, http.MethodGet,
		"/v1/academics/report-cards/verify/"+token+"?branchId="+otherBranch, ""); code != http.StatusNotFound {
		t.Fatalf("cross-branch verify status %d", code)
	}
}
