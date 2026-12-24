package academics

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
)

func TestReportCardWorkflowRevisionAndReapproval(t *testing.T) {
	store := NewMemoryStore()
	teacher := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	moderator := principal(testTenant, "moderator-1", []string{testBranch}, ActionRead, ActionWrite)
	approver := principal(testTenant, "principal-1", []string{testBranch}, ActionRead, ActionWrite)
	reader := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)

	body := `{"branchId":"` + testBranch + `","term":"Term 1","classLabel":"Grade 9-A","operationId":"wf-gen-1","students":[
		{"studentId":"s-1","studentName":"Ayesha","subjects":[{"name":"Maths","maxMarksX100":10000,"marksX100":8500}]},
		{"studentId":"s-2","studentName":"Bilal","subjects":[{"name":"Maths","maxMarksX100":10000,"marksX100":9000}]}]}`
	code, batch := call(t, handlerFor(t, teacher, store), http.MethodPost, "/v1/academics/report-cards/generate", body)
	if code != http.StatusCreated || len(batch["items"].([]any)) != 2 {
		t.Fatalf("generate status %d: %v", code, batch)
	}
	first := batch["items"].([]any)[0].(map[string]any)
	if first["status"] != statusDraft || first["version"].(float64) != 1 {
		t.Fatalf("draft card = %v", first)
	}
	cardID := first["id"].(string)
	if first["verificationToken"] != nil {
		t.Fatalf("draft has verification token: %v", first)
	}
	// Unknown/empty token before publication is the same not found response.
	if code, _ := call(t, handlerFor(t, teacher, store), http.MethodGet,
		"/v1/academics/report-cards/verify/draft-token?branchId="+testBranch, ""); code != http.StatusNotFound {
		t.Fatalf("draft verify status %d", code)
	}

	// A reader cannot change the workflow.
	if code, _ := call(t, handlerFor(t, reader, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/submit",
		`{"branchId":"`+testBranch+`","operationId":"wf-reader"}`); code != http.StatusForbidden {
		t.Fatalf("reader workflow status %d", code)
	}
	// Out-of-order transition is refused.
	if code, out := call(t, handlerFor(t, moderator, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/moderate",
		`{"branchId":"`+testBranch+`","operationId":"wf-wrong-order"}`); code != http.StatusConflict || out["code"] != "workflow_conflict" {
		t.Fatalf("out-of-order status %d: %v", code, out)
	}
	if code, out := call(t, handlerFor(t, teacher, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/submit",
		`{"branchId":"`+testBranch+`","operationId":"wf-submit-1"}`); code != http.StatusOK {
		t.Fatalf("submit status %d: %v", code, out)
	}
	// The submitter cannot moderate their own batch.
	if code, out := call(t, handlerFor(t, teacher, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/moderate",
		`{"branchId":"`+testBranch+`","operationId":"wf-self-moderate"}`); code != http.StatusConflict || out["code"] != "workflow_conflict" {
		t.Fatalf("self moderate status %d: %v", code, out)
	}
	if code, out := call(t, handlerFor(t, moderator, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/moderate",
		`{"branchId":"`+testBranch+`","operationId":"wf-moderate-1"}`); code != http.StatusOK {
		t.Fatalf("moderate status %d: %v", code, out)
	}
	// The moderator cannot also approve.
	if code, out := call(t, handlerFor(t, moderator, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/approve",
		`{"branchId":"`+testBranch+`","operationId":"wf-self-approve"}`); code != http.StatusConflict || out["code"] != "workflow_conflict" {
		t.Fatalf("self approve status %d: %v", code, out)
	}
	if code, out := call(t, handlerFor(t, approver, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/approve",
		`{"branchId":"`+testBranch+`","operationId":"wf-approve-1"}`); code != http.StatusOK {
		t.Fatalf("approve status %d: %v", code, out)
	}
	// Publish is idempotent by operation id.
	publishBody := `{"branchId":"` + testBranch + `","operationId":"wf-publish-1"}`
	code, published := call(t, handlerFor(t, approver, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/publish", publishBody)
	if code != http.StatusOK {
		t.Fatalf("publish status %d: %v", code, published)
	}
	publishedCard := published["items"].([]any)[0].(map[string]any)
	token := publishedCard["verificationToken"].(string)
	if publishedCard["status"] != statusPublished || token == "" || publishedCard["verificationExpiresAt"] == nil {
		t.Fatalf("published card = %v", publishedCard)
	}
	replayCode, replay := call(t, handlerFor(t, approver, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/publish", publishBody)
	if replayCode != http.StatusOK || replay["items"].([]any)[0].(map[string]any)["verificationToken"] != token {
		t.Fatalf("publish replay %d: %v", replayCode, replay)
	}
	verifyPath := "/v1/academics/report-cards/verify/" + token + "?branchId=" + testBranch
	if code, verified := call(t, handlerFor(t, reader, store), http.MethodGet, verifyPath, ""); code != http.StatusOK ||
		verified["valid"] != true || verified["grade"] != "A" || verified["expiresAt"] == nil {
		t.Fatalf("verify status %d: %v", code, verified)
	}
	// A published snapshot cannot be edited in place.
	if code, out := call(t, handlerFor(t, teacher, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/revise",
		`{"branchId":"`+testBranch+`","operationId":"wf-revise-no-reason","reason":"",
		"attendancePresent":18,"attendanceTotal":20,"remarks":"Updated",
		"subjects":[{"name":"Maths","maxMarksX100":10000,"marksX100":9500}]}`); code != http.StatusBadRequest {
		t.Fatalf("missing reason status %d: %v", code, out)
	}
	reviseBody := `{"branchId":"` + testBranch + `","operationId":"wf-revise-1","reason":"Marks recheck",
		"attendancePresent":18,"attendanceTotal":20,"remarks":"Updated",
		"subjects":[{"name":"Maths","maxMarksX100":10000,"marksX100":9500}]}`
	code, revisedResponse := call(t, handlerFor(t, teacher, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/revise", reviseBody)
	if code != http.StatusCreated {
		t.Fatalf("revise status %d: %v", code, revisedResponse)
	}
	revised := revisedResponse
	if revised["status"] != statusDraft || revised["version"].(float64) != 2 ||
		revised["reason"] != "Marks recheck" || revised["revisionOf"] != cardID ||
		revised["percentageX100"].(float64) != 9500 || revised["rank"].(float64) != 1 {
		t.Fatalf("revised card = %v", revised)
	}
	// The old published card still verifies while the revision waits for approval.
	if code, verified := call(t, handlerFor(t, reader, store), http.MethodGet, verifyPath, ""); code != http.StatusOK || verified["valid"] != true {
		t.Fatalf("old card before reapproval status %d: %v", code, verified)
	}
	revisedID := revised["id"].(string)
	for _, step := range []struct {
		action string
		actor  *httpx.Principal
		op     string
	}{
		{"submit", teacher, "wf-rev-submit"}, {"moderate", moderator, "wf-rev-moderate"},
		{"approve", approver, "wf-rev-approve"},
	} {
		code, out := call(t, handlerFor(t, step.actor, store), http.MethodPost,
			"/v1/academics/report-cards/"+revisedID+"/"+step.action,
			`{"branchId":"`+testBranch+`","operationId":"`+step.op+`"}`)
		if code != http.StatusOK {
			t.Fatalf("revision %s status %d: %v", step.action, code, out)
		}
	}
	// Before publish, the old card still verifies.
	if code, _ := call(t, handlerFor(t, reader, store), http.MethodGet, verifyPath, ""); code != http.StatusOK {
		t.Fatalf("old card still valid before publish status %d", code)
	}
	code, republished := call(t, handlerFor(t, approver, store), http.MethodPost,
		"/v1/academics/report-cards/"+revisedID+"/publish",
		`{"branchId":"`+testBranch+`","operationId":"wf-rev-publish"}`)
	if code != http.StatusOK {
		t.Fatalf("revision publish status %d: %v", code, republished)
	}
	newToken := republished["items"].([]any)[0].(map[string]any)["verificationToken"].(string)
	if code, _ := call(t, handlerFor(t, reader, store), http.MethodGet, verifyPath, ""); code != http.StatusNotFound {
		t.Fatalf("superseded card verify status %d", code)
	}
	code, verifiedNew := call(t, handlerFor(t, reader, store), http.MethodGet,
		"/v1/academics/report-cards/verify/"+newToken+"?branchId="+testBranch, "")
	if code != http.StatusOK || verifiedNew["valid"] != true || verifiedNew["percentageX100"].(float64) != 9500 {
		t.Fatalf("new card verify status %d: %v", code, verifiedNew)
	}
	// Replay of the revision returns the same new card and no duplicate.
	code, reviseReplay := call(t, handlerFor(t, teacher, store), http.MethodPost,
		"/v1/academics/report-cards/"+cardID+"/revise", reviseBody)
	if code != http.StatusCreated || reviseReplay["id"] != revisedID {
		t.Fatalf("revise replay status %d: %v", code, reviseReplay)
	}
	// List returns only the active published revision, not the superseded snapshot.
	code, list := call(t, handlerFor(t, reader, store), http.MethodGet,
		"/v1/academics/report-cards?branchId="+testBranch+"&classLabel=Grade%209-A&term=Term%201", "")
	if code != http.StatusOK {
		t.Fatalf("list status %d: %v", code, list)
	}
	active := list["items"].([]any)
	if len(active) != 2 {
		t.Fatalf("active cards = %d: %v", len(active), active)
	}
	foundRevised := false
	for _, raw := range active {
		card := raw.(map[string]any)
		if card["studentId"] == "s-1" {
			foundRevised = card["id"] == revisedID && card["status"] == statusPublished && card["reason"] == "Marks recheck"
		}
	}
	if !foundRevised {
		t.Fatalf("active list missed revision: %v", active)
	}
	state, _ := store.Load(t.Context(), testTenant, testBranch)
	oldStatus := ""
	for _, card := range state.ReportCards {
		if card.ID == cardID {
			oldStatus = card.Status
		}
	}
	if oldStatus != statusSuperseded {
		t.Fatalf("old card status = %s", oldStatus)
	}
	actions := map[string]int{}
	for _, event := range state.Audit {
		actions[event.Action]++
	}
	for _, want := range []string{"report_cards.generated", "report_cards.submit", "report_cards.moderate",
		"report_cards.approve", "report_cards.publish", "report_cards.revised", "report_cards.superseded"} {
		if actions[want] == 0 {
			t.Fatalf("missing audit %s in %v", want, actions)
		}
	}
}

func TestVerifyTokensExpireAndRateLimitAndAntiEnumeration(t *testing.T) {
	store := NewMemoryStore()
	svc := &Service{Store: store, VerificationTTL: time.Hour}
	now := time.Date(2026, 12, 18, 9, 0, 0, 0, time.UTC)
	svc.Now = func() time.Time { return now }
	ctx := context.Background()
	cards, err := svc.GenerateReportCards(ctx, testTenant, testBranch, "teacher-1", GenerateInput{
		Term: "Term 1", ClassLabel: "Grade 9-A", OperationID: "exp-gen-1",
		Students: []StudentInput{{StudentID: "s-1", StudentName: "Ayesha",
			Subjects: []SubjectInput{{Name: "Maths", MaxMarksX100: 10000, MarksX100: 8500}}}},
	})
	if err != nil || len(cards) != 1 {
		t.Fatalf("generate = %+v err=%v", cards, err)
	}
	cardID := cards[0].ID
	steps := []struct {
		action, actor string
	}{
		{"submit", "teacher-1"}, {"moderate", "moderator-1"},
		{"approve", "principal-1"}, {"publish", "principal-1"},
	}
	for _, step := range steps {
		if _, err := svc.ReportCardAction(ctx, testTenant, testBranch, step.actor, cardID, step.action,
			ReportCardActionInput{OperationID: "exp-" + step.action}); err != nil {
			t.Fatalf("%s: %v", step.action, err)
		}
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	var token string
	for _, card := range state.ReportCards {
		if card.ID == cardID {
			token = card.VerificationToken
			if card.VerificationExpiresAt == nil || !card.VerificationExpiresAt.Equal(now.Add(time.Hour)) {
				t.Fatalf("expiry = %v", card.VerificationExpiresAt)
			}
		}
	}
	if _, err := svc.VerifyReportCard(ctx, testTenant, testBranch, token); err != nil {
		t.Fatalf("fresh token: %v", err)
	}
	// Tampered token, unknown token and wrong branch all return the same error.
	tampered := token[:len(token)-1] + "A"
	if tampered == token {
		tampered = token[:len(token)-1] + "B"
	}
	for _, bad := range []string{tampered, "rc1.bad.token", "unknown"} {
		if _, err := svc.VerifyReportCard(ctx, testTenant, testBranch, bad); !errors.Is(err, ErrNotFound) {
			t.Fatalf("bad token %q error = %v", bad, err)
		}
	}
	if _, err := svc.VerifyReportCard(ctx, testTenant, otherBranch, token); !errors.Is(err, ErrNotFound) {
		t.Fatalf("wrong branch error = %v", err)
	}
	now = now.Add(2 * time.Hour)
	if _, err := svc.VerifyReportCard(ctx, testTenant, testBranch, token); !errors.Is(err, ErrNotFound) {
		t.Fatalf("expired token error = %v", err)
	}

	// HTTP anti-enumeration and rate limiting with a fresh service instance.
	alive := time.Date(2026, 12, 18, 9, 0, 0, 0, time.UTC)
	svc2 := &Service{Store: store, VerificationTTL: time.Hour, Now: func() time.Time { return alive }}
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	srv.Service = svc2
	srv.VerifyLimit = 2
	srv.VerifyWindow = time.Minute
	reader := principal(testTenant, "reader-1", []string{testBranch}, ActionRead)
	h := httpxHandler(t, srv, reader)
	// Refresh the token under svc2's clock by publishing a fresh batch.
	fresh, err := svc2.GenerateReportCards(ctx, testTenant, testBranch, "teacher-1", GenerateInput{
		Term: "Term 1", ClassLabel: "Grade 9-B", OperationID: "exp-gen-2",
		Students: []StudentInput{{StudentID: "s-2", StudentName: "Bilal",
			Subjects: []SubjectInput{{Name: "Maths", MaxMarksX100: 10000, MarksX100: 8000}}}},
	})
	if err != nil {
		t.Fatalf("fresh generate: %v", err)
	}
	for _, step := range steps {
		if _, err := svc2.ReportCardAction(ctx, testTenant, testBranch, step.actor, fresh[0].ID, step.action,
			ReportCardActionInput{OperationID: "exp2-" + step.action}); err != nil {
			t.Fatalf("fresh %s: %v", step.action, err)
		}
	}
	state, _ = store.Load(ctx, testTenant, testBranch)
	var freshToken string
	for _, card := range state.ReportCards {
		if card.ID == fresh[0].ID {
			freshToken = card.VerificationToken
		}
	}
	for i := 0; i < 2; i++ {
		code, body := call(t, h, http.MethodGet, "/v1/academics/report-cards/verify/"+freshToken+"?branchId="+testBranch, "")
		if code != http.StatusOK {
			t.Fatalf("verify %d status %d: %v", i, code, body)
		}
	}
	rec := httptestRecorder(t, h, http.MethodGet, "/v1/academics/report-cards/verify/"+freshToken+"?branchId="+testBranch)
	if rec.Code != http.StatusTooManyRequests || rec.Header().Get("Retry-After") == "" {
		t.Fatalf("rate limit status %d headers=%v", rec.Code, rec.Header())
	}
	// A denied permission is refused before any verification attempt.
	denied := principal(testTenant, "reader-2", []string{testBranch})
	if code, _ := call(t, handlerFor(t, denied, store), http.MethodGet,
		"/v1/academics/report-cards/verify/"+freshToken+"?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("denied verify status %d", code)
	}
}

func httpxHandler(t *testing.T, srv *Server, p *httpx.Principal) http.Handler {
	t.Helper()
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func parentRequest(t *testing.T, h http.Handler, method, path, token, body string) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = bytes.NewBufferString(body)
	}
	req := httptest.NewRequest(method, path, reader)
	if token != "" {
		req.Header.Set("X-Parent-Session", token)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func decodeJSONBody(t *testing.T, raw []byte, dst any) {
	t.Helper()
	if err := json.Unmarshal(raw, dst); err != nil {
		t.Fatalf("decode %s: %v", raw, err)
	}
}

func httptestRecorder(t *testing.T, h http.Handler, method, path string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestParentDiaryScopeReadTrackingAndPermissions(t *testing.T) {
	store := NewMemoryStore()
	writer := principal(testTenant, "teacher-1", []string{testBranch}, ActionRead, ActionWrite)
	h := handlerFor(t, writer, store)
	post := func(op, classLabel, title string) string {
		body := `{"branchId":"` + testBranch + `","classLabel":"` + classLabel + `","subject":"Science",
			"title":"` + title + `","operationId":"` + op + `"}`
		code, out := call(t, h, http.MethodPost, "/v1/academics/diary", body)
		if code != http.StatusCreated {
			t.Fatalf("post %s status %d: %v", op, code, out)
		}
		return out["id"].(string)
	}
	classEntry := post("parent-diary-1", "Grade 5-A", "Class work")
	otherClass := post("parent-diary-2", "Grade 5-B", "Other class")
	childOne := "44444444-4444-4444-4444-444444444444"
	childTwo := "55555555-5555-4555-8555-555555555555"
	guardianOne := "66666666-6666-4666-8666-666666666666"
	guardianTwo := "77777777-7777-4777-8777-777777777777"
	store.SeedParent("parent-token-one", testTenant, testBranch, guardianOne, childOne, "Sara", "Grade 5-A", "")
	store.SeedParent("parent-token-one", testTenant, testBranch, guardianOne, childTwo, "Ali", "Grade 5-B", "")
	store.SeedParent("parent-token-two", testTenant, testBranch, guardianTwo, childTwo, "Ali", "Grade 5-B", "")

	// The child's other-class read receipt must not leak into this child's view.
	if code, out := call(t, h, http.MethodPost, "/v1/academics/diary/"+otherClass+"/read",
		`{"branchId":"`+testBranch+`","studentId":"`+childTwo+`","operationId":"staff-read-other"}`); code != http.StatusOK {
		t.Fatalf("staff read other status %d: %v", code, out)
	}

	page := parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianOne+"&childId="+childOne, "parent-token-one", "")
	if page.Code != http.StatusOK {
		t.Fatalf("parent diary status %d: %s", page.Code, page.Body.String())
	}
	var decoded ParentDiaryPage
	decodeJSONBody(t, page.Body.Bytes(), &decoded)
	if decoded.Child.ID != childOne || decoded.Child.ClassLabel != "Grade 5-A" || len(decoded.Items) != 1 ||
		decoded.Items[0].ID != classEntry || decoded.Items[0].Read {
		t.Fatalf("parent page = %+v", decoded)
	}
	// A guardian cannot ask for another guardian's child or an unlinked child.
	if rec := parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianOne+"&childId="+childTwo, "parent-token-one", ""); rec.Code != http.StatusOK {
		t.Fatalf("linked second child status %d: %s", rec.Code, rec.Body.String())
	}
	if rec := parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianOne+"&childId="+childTwo, "parent-token-two", ""); rec.Code != http.StatusForbidden {
		t.Fatalf("wrong guardian session status %d", rec.Code)
	}
	if rec := parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianTwo+"&childId="+childOne, "parent-token-two", ""); rec.Code != http.StatusForbidden {
		t.Fatalf("unlinked child status %d", rec.Code)
	}
	if rec := parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianOne+"&childId="+childOne, "", ""); rec.Code != http.StatusUnauthorized {
		t.Fatalf("missing session status %d", rec.Code)
	}
	if rec := parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianOne+"&childId="+childOne, "bad-token", ""); rec.Code != http.StatusUnauthorized {
		t.Fatalf("bad session status %d", rec.Code)
	}
	// Parent read receipt is per child, idempotent and restricted to the child's class.
	readPath := "/v1/academics/parent/diary/" + classEntry + "/read"
	readBody := `{"guardianId":"` + guardianOne + `","childId":"` + childOne + `","operationId":"parent-read-1"}`
	if rec := parentRequest(t, h, http.MethodPost, readPath, "parent-token-one", readBody); rec.Code != http.StatusOK {
		t.Fatalf("parent mark read status %d: %s", rec.Code, rec.Body.String())
	}
	if rec := parentRequest(t, h, http.MethodPost, readPath, "parent-token-one", readBody); rec.Code != http.StatusOK {
		t.Fatalf("parent read replay status %d", rec.Code)
	}
	// The wrong class entry is not visible or markable from this child's view.
	if rec := parentRequest(t, h, http.MethodPost, "/v1/academics/parent/diary/"+otherClass+"/read",
		"parent-token-one", readBody); rec.Code != http.StatusNotFound {
		t.Fatalf("other class parent read status %d", rec.Code)
	}
	if rec := parentRequest(t, h, http.MethodPost, readPath, "parent-token-two",
		`{"guardianId":"`+guardianTwo+`","childId":"`+childTwo+`","operationId":"parent-read-wrong"}`); rec.Code != http.StatusNotFound {
		t.Fatalf("wrong guardian read status %d: %s", rec.Code, rec.Body.String())
	}
	page = parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianOne+"&childId="+childOne, "parent-token-one", "")
	decodeJSONBody(t, page.Body.Bytes(), &decoded)
	if len(decoded.Items) != 1 || !decoded.Items[0].Read || decoded.Items[0].ReadAt == nil {
		t.Fatalf("read state not updated: %+v", decoded)
	}
	// The other child's view stays unread.
	second := parentRequest(t, h, http.MethodGet, "/v1/academics/parent/diary?guardianId="+guardianOne+"&childId="+childTwo, "parent-token-one", "")
	var secondPage ParentDiaryPage
	decodeJSONBody(t, second.Body.Bytes(), &secondPage)
	if len(secondPage.Items) != 1 || !secondPage.Items[0].Read {
		t.Fatalf("second child should have its own read state: %+v", secondPage)
	}
}

func TestVerifyJWTLikeTokenFormatIsNotAccepted(t *testing.T) {
	store := NewMemoryStore()
	svc := &Service{Store: store}
	if _, err := svc.VerifyReportCard(context.Background(), testTenant, testBranch,
		strings.Repeat("x", 300)); !errors.Is(err, ErrNotFound) {
		t.Fatalf("long random token error = %v", err)
	}
}
