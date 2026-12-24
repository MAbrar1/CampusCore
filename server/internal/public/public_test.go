package public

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

const (
	testTenant    = "11111111-1111-4111-8111-111111111111"
	testBranch    = "22222222-2222-4222-8222-222222222222"
	otherBranch   = "33333333-3333-4333-8333-333333333333"
	testActor     = "principal-1"
	validChecksum = "abcdef0123456789abcdef0123456789"
)

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func principal(tenant, actor string, branches []string, permissions ...string) *httpx.Principal {
	return &httpx.Principal{
		Subject: actor, TenantID: tenant, Branches: branches, Permissions: permissions,
	}
}

func managementHandler(t *testing.T, p *httpx.Principal, store Store) http.Handler {
	t.Helper()
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func managementWithService(t *testing.T, svc *Service, p *httpx.Principal) http.Handler {
	t.Helper()
	srv, err := NewServer(svc.Store, nil)
	if err != nil {
		t.Fatal(err)
	}
	srv.Service = svc
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func publicHandler(t *testing.T, store Store) http.Handler {
	t.Helper()
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.MountPublic(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, 1<<20)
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
			t.Fatalf("decode %s %s: %v body=%s", method, path, err, rec.Body.String())
		}
	}
	return rec.Code, out
}

func TestSiteLifecycleAndPublicVisibility(t *testing.T) {
	store := NewMemoryStore()
	writer := principal(testTenant, testActor, []string{testBranch}, ActionRead, ActionWrite)
	reader := principal(testTenant, "auditor-1", []string{testBranch}, ActionRead)
	mgmt := managementHandler(t, writer, store)
	audit := managementHandler(t, reader, store)
	web := publicHandler(t, store)
	ctx := context.Background()
	svc := &Service{Store: store, Now: func() time.Time { return time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC) }}

	// Before publish the public site hides everything, with the stated cache window.
	code, site := call(t, web, http.MethodGet, "/v1/website/"+testTenant+"/"+testBranch, "")
	if code != http.StatusOK || site["published"] != false || site["cacheTtlSeconds"].(float64) != DefaultCacheTTLSeconds {
		t.Fatalf("unpublished site %d: %v", code, site)
	}

	publishBody := `{"branchId":"` + testBranch + `","operationId":"site-1","nameEn":"Sample Public School","nameUr":"نمونہ پبلک اسکول","taglineEn":"Learn today"}`
	code, published := call(t, mgmt, http.MethodPost, "/v1/public/site/publish", publishBody)
	if code != http.StatusOK || published["published"] != true || published["nameEn"] != "Sample Public School" {
		t.Fatalf("publish site %d: %v", code, published)
	}
	// Replay returns the same state and writes one audit event only.
	if code, replay := call(t, mgmt, http.MethodPost, "/v1/public/site/publish", publishBody); code != http.StatusOK || replay["publishedAt"] != published["publishedAt"] {
		t.Fatalf("publish replay %d: %v", code, replay)
	}
	if code, _ := call(t, mgmt, http.MethodPost, "/v1/public/site/publish",
		`{"branchId":"`+testBranch+`","operationId":"site-1","nameEn":"Changed name"}`); code != http.StatusConflict {
		t.Fatalf("reused op with new payload status %d", code)
	}

	// A draft page is not public until published.
	code, page := call(t, mgmt, http.MethodPost, "/v1/public/pages",
		`{"branchId":"`+testBranch+`","operationId":"page-1","slug":"admissions","titleEn":"Admissions","titleUr":"داخلے","bodyEn":"How to apply","bodyUr":"درخواست کا طریقہ"}`)
	if code != http.StatusCreated || page["status"] != PageDraft || page["version"].(float64) != 1 {
		t.Fatalf("create page %d: %v", code, page)
	}
	pageID := page["id"].(string)
	code, site = call(t, web, http.MethodGet, "/v1/website/"+testTenant+"/"+testBranch, "")
	if code != http.StatusOK || site["published"] != true || len(site["pages"].([]any)) != 0 {
		t.Fatalf("draft page visible %d: %v", code, site)
	}
	code, page = call(t, mgmt, http.MethodPost, "/v1/public/pages/"+pageID+"/publish",
		`{"branchId":"`+testBranch+`","operationId":"page-pub-1"}`)
	if code != http.StatusOK || page["status"] != PagePublished || page["publishedBy"] != testActor {
		t.Fatalf("publish page %d: %v", code, page)
	}
	// A second version supersedes the first when published.
	code, second := call(t, mgmt, http.MethodPost, "/v1/public/pages",
		`{"branchId":"`+testBranch+`","operationId":"page-2","slug":"admissions","titleEn":"Admissions 2027","bodyEn":"Updated steps"}`)
	if code != http.StatusCreated || second["version"].(float64) != 2 {
		t.Fatalf("second page %d: %v", code, second)
	}
	code, _ = call(t, mgmt, http.MethodPost, "/v1/public/pages/"+second["id"].(string)+"/publish",
		`{"branchId":"`+testBranch+`","operationId":"page-pub-2"}`)
	if code != http.StatusOK {
		t.Fatalf("publish second page %d", code)
	}
	code, overview := call(t, audit, http.MethodGet, "/v1/public?branchId="+testBranch, "")
	if code != http.StatusOK {
		t.Fatalf("overview %d: %v", code, overview)
	}
	pages := overview["pages"].([]any)
	if len(pages) != 2 {
		t.Fatalf("page history = %v", pages)
	}
	statuses := map[string]string{}
	for _, raw := range pages {
		entry := raw.(map[string]any)
		statuses[entry["id"].(string)] = entry["status"].(string)
	}
	if statuses[pageID] != PageSuperseded || statuses[second["id"].(string)] != PagePublished {
		t.Fatalf("page statuses = %v", statuses)
	}

	// Fee disclosure needs an approval reference before publish.
	code, draft := call(t, mgmt, http.MethodPost, "/v1/public/fee-disclosures",
		`{"branchId":"`+testBranch+`","operationId":"fee-1","effectiveFrom":"2027-04-01","currency":"PKR","approvalRef":"","rows":[{"className":"Grade 5","items":[{"head":"Tuition","amountMinor":2500000},{"head":"Books","amountMinor":150000}]}]}`)
	if code != http.StatusCreated || draft["status"] != DisclosureDraft {
		t.Fatalf("fee draft %d: %v", code, draft)
	}
	if total := draft["rows"].([]any)[0].(map[string]any)["totalMinor"].(float64); total != 2650000 {
		t.Fatalf("fee total = %v", total)
	}
	feeID := draft["id"].(string)
	code, out := call(t, mgmt, http.MethodPost, "/v1/public/fee-disclosures/"+feeID+"/publish",
		`{"branchId":"`+testBranch+`","operationId":"fee-pub-1"}`)
	if code != http.StatusConflict || out["code"] != "approval_required" {
		t.Fatalf("fee publish without approval %d: %v", code, out)
	}
	code, approved := call(t, mgmt, http.MethodPost, "/v1/public/fee-disclosures",
		`{"branchId":"`+testBranch+`","operationId":"fee-2","effectiveFrom":"2027-04-01","currency":"PKR","approvalRef":"FEE-CHANGE-42","rows":[{"className":"Grade 5","items":[{"head":"Tuition","amountMinor":2500000},{"head":"Books","amountMinor":150000}]}]}`)
	if code != http.StatusCreated || approved["version"].(float64) != 2 {
		t.Fatalf("approved fee draft %d: %v", code, approved)
	}
	code, _ = call(t, mgmt, http.MethodPost, "/v1/public/fee-disclosures/"+approved["id"].(string)+"/publish",
		`{"branchId":"`+testBranch+`","operationId":"fee-pub-2"}`)
	if code != http.StatusOK {
		t.Fatalf("fee publish %d", code)
	}
	// The public site shows the published page and the current fee schedule only.
	rec := httptest.NewRecorder()
	web.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/website/"+testTenant+"/"+testBranch, nil))
	if rec.Code != http.StatusOK || !strings.Contains(rec.Header().Get("Cache-Control"), "max-age=300") {
		t.Fatalf("public site cache header %d: %v", rec.Code, rec.Header())
	}
	var public PublicSite
	if err := json.Unmarshal(rec.Body.Bytes(), &public); err != nil {
		t.Fatal(err)
	}
	if !public.Published || public.NameEn != "Sample Public School" || len(public.Pages) != 1 ||
		public.Pages[0].TitleEn != "Admissions 2027" || public.FeeDisclosure == nil ||
		public.FeeDisclosure.Version != 2 {
		t.Fatalf("public site = %+v", public)
	}

	// Unpublishing the site hides it at once; the cache window stays stated.
	code, out = call(t, mgmt, http.MethodPost, "/v1/public/site/unpublish",
		`{"branchId":"`+testBranch+`","operationId":"site-unpub-1","reason":"Term break"}`)
	if code != http.StatusOK || out["published"] != false {
		t.Fatalf("unpublish site %d: %v", code, out)
	}
	code, site = call(t, web, http.MethodGet, "/v1/website/"+testTenant+"/"+testBranch, "")
	if code != http.StatusOK || site["published"] != false || site["nameEn"] != nil || len(site["pages"].([]any)) != 0 || site["feeDisclosure"] != nil {
		t.Fatalf("site after unpublish %d: %v", code, site)
	}
	code, out = call(t, mgmt, http.MethodPost, "/v1/public/site/unpublish",
		`{"branchId":"`+testBranch+`","operationId":"site-unpub-2","reason":"Again"}`)
	if code != http.StatusConflict || out["code"] != "already_unpublished" {
		t.Fatalf("second unpublish %d: %v", code, out)
	}

	// Permissions and branch scope are enforced.
	denied := managementHandler(t, principal(testTenant, "reader-1", []string{testBranch}, ActionRead), store)
	if code, _ := call(t, denied, http.MethodPost, "/v1/public/site/publish", publishBody); code != http.StatusForbidden {
		t.Fatalf("read-only publish status %d", code)
	}
	nobody := managementHandler(t, principal(testTenant, "none-1", []string{testBranch}), store)
	if code, _ := call(t, nobody, http.MethodGet, "/v1/public?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("no permission overview status %d", code)
	}
	otherScope := managementHandler(t, principal(testTenant, testActor, []string{otherBranch}, ActionRead, ActionWrite), store)
	if code, _ := call(t, otherScope, http.MethodPost, "/v1/public/site/publish", publishBody); code != http.StatusForbidden {
		t.Fatalf("wrong branch publish status %d", code)
	}
	platform := managementHandler(t, &httpx.Principal{Subject: "op", Platform: true, Permissions: []string{"*"}}, store)
	if code, _ := call(t, platform, http.MethodGet, "/v1/public?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("platform overview status %d", code)
	}
	if _, err := svc.Overview(ctx, testTenant, testBranch, "auditor-1"); err != nil {
		t.Fatalf("service overview: %v", err)
	}

	// Audit trail exists and carries no names or contact data.
	state, _ := store.Load(ctx, testTenant, testBranch)
	rawAudit, _ := json.Marshal(state.Audit)
	for _, secret := range []string{"Sample Public School", "Learn today"} {
		if strings.Contains(string(rawAudit), secret) {
			t.Fatalf("audit leaked %q: %s", secret, rawAudit)
		}
	}
	if state.Site.CacheTtlSeconds != DefaultCacheTTLSeconds {
		t.Fatalf("cache ttl = %d", state.Site.CacheTtlSeconds)
	}
}

func TestAdmissionDraftAutosaveSpamGuardAndDocuments(t *testing.T) {
	store := NewMemoryStore()
	web := publicHandler(t, store)
	base := "/v1/website/" + testTenant + "/" + testBranch

	// Autosave returns a draft token and stores the draft privately.
	code, draft := call(t, web, http.MethodPost, base+"/admission-drafts",
		`{"studentName":"Sample Student","guardianName":"Sample Guardian","guardianPhone":"0300-1234567","classApplied":"Grade 5"}`)
	if code != http.StatusOK || draft["draftToken"] == "" {
		t.Fatalf("draft %d: %v", code, draft)
	}
	token := draft["draftToken"].(string)
	state, _ := store.Load(context.Background(), testTenant, testBranch)
	if len(state.Drafts) != 1 || state.Drafts[0].TokenHash == token {
		t.Fatalf("draft must be stored hashed: %+v", state.Drafts)
	}

	// A normal submit stores the lead with document metadata and clears the draft.
	submit := `{"studentName":"Sample Student","guardianName":"Sample Guardian","guardianPhone":"0300-1234567","guardianEmail":"sample@example.test","classApplied":"Grade 5","documents":[{"name":"birth.pdf","mimeType":"application/pdf","sizeBytes":120000,"checksum":"` + validChecksum + `"}],"elapsedMs":5000,"draftToken":"` + token + `"}`
	code, receipt := call(t, web, http.MethodPost, base+"/admissions", submit)
	if code != http.StatusCreated || receipt["reference"] == "" || receipt["status"] != "received" {
		t.Fatalf("submit %d: %v", code, receipt)
	}
	if len(receipt) != 2 {
		t.Fatalf("public receipt must not leak lead data: %v", receipt)
	}
	state, _ = store.Load(context.Background(), testTenant, testBranch)
	if len(state.Drafts) != 0 || len(state.Leads) != 1 {
		t.Fatalf("lead/draft state = %d/%d", len(state.Leads), len(state.Drafts))
	}
	lead := state.Leads[0]
	if lead.Flagged || lead.Stage != LeadStageEnquiry || lead.Source != "website" || len(lead.Documents) != 1 {
		t.Fatalf("lead = %+v", lead)
	}

	// A honeypot hit is stored flagged but the public receipt looks the same.
	code, receipt = call(t, web, http.MethodPost, base+"/admissions",
		`{"studentName":"Bot Student","guardianName":"Bot Guardian","guardianPhone":"03001234567","classApplied":"Grade 5","website":"spam-link","elapsedMs":9000}`)
	if code != http.StatusCreated || receipt["status"] != "received" {
		t.Fatalf("honeypot submit %d: %v", code, receipt)
	}
	// A too-fast submit is flagged too.
	code, _ = call(t, web, http.MethodPost, base+"/admissions",
		`{"studentName":"Fast Student","guardianName":"Fast Guardian","guardianPhone":"03001234567","classApplied":"Grade 5","elapsedMs":200}`)
	if code != http.StatusCreated {
		t.Fatalf("fast submit %d", code)
	}
	state, _ = store.Load(context.Background(), testTenant, testBranch)
	flags := []string{}
	for _, item := range state.Leads {
		if item.Flagged {
			flags = append(flags, item.FlagReason)
		}
	}
	if len(flags) != 2 || flags[0] != "honeypot" || flags[1] != "too_fast" {
		t.Fatalf("spam flags = %v", flags)
	}
	// Bad documents and phone numbers are refused.
	if code, _ := call(t, web, http.MethodPost, base+"/admissions",
		`{"studentName":"A","guardianName":"B","guardianPhone":"12","classApplied":"Grade 5","elapsedMs":5000}`); code != http.StatusBadRequest {
		t.Fatalf("bad phone status %d", code)
	}
	if code, _ := call(t, web, http.MethodPost, base+"/admissions",
		`{"studentName":"A","guardianName":"B","guardianPhone":"03001234567","classApplied":"Grade 5","elapsedMs":5000,"documents":[{"name":"x","mimeType":"text/plain","sizeBytes":10,"checksum":"xyz"}]}`); code != http.StatusBadRequest {
		t.Fatalf("bad checksum status %d", code)
	}
	// Management overview lists leads with the enquiry stage.
	reader := managementHandler(t, principal(testTenant, "admissions-1", []string{testBranch}, ActionRead), store)
	code, overview := call(t, reader, http.MethodGet, "/v1/public?branchId="+testBranch, "")
	if code != http.StatusOK || len(overview["leads"].([]any)) != 3 {
		t.Fatalf("overview leads %d: %v", code, overview)
	}
}

func TestResultLookupTokensExpiryRateLimitAndAntiEnumeration(t *testing.T) {
	store := NewMemoryStore()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	srv.Service = svc
	srv.LookupLimit = 2
	srv.LookupWindow = time.Minute
	srv.SubmitLimit = 2
	srv.SubmitWindow = time.Minute
	mux := http.NewServeMux()
	srv.MountPublic(mux)
	web := httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, 1<<20)
	ctx := context.Background()
	base := "/v1/website/" + testTenant + "/" + testBranch

	_, err = svc.PublishResult(ctx, testTenant, testBranch, testActor, ResultInput{
		OperationID: "res-1", RollNumber: "R-2041", DateOfBirth: "2014-05-12", StudentName: "Sample Student",
		Term: "Term 1", ClassLabel: "Grade 5",
		Subjects: []ResultSubject{{Name: "Maths", MaxMarksX100: 10000, MarksX100: 8500}, {Name: "Science", MaxMarksX100: 10000, MarksX100: 9000}},
	})
	if err != nil {
		t.Fatalf("publish result: %v", err)
	}
	state, _ := store.Load(ctx, testTenant, testBranch)
	if len(state.Results) != 1 || state.Results[0].PercentageX100 != 8750 || state.Results[0].Grade != "A" {
		t.Fatalf("result sheet = %+v", state.Results)
	}
	if state.Results[0].DateOfBirthHash == "" || strings.Contains(state.Results[0].DateOfBirthHash, "2014-05-12") {
		t.Fatalf("date of birth must be hashed: %q", state.Results[0].DateOfBirthHash)
	}
	// Overview never exposes the date-of-birth hash.
	mgmt := managementHandler(t, principal(testTenant, "principal-1", []string{testBranch}, ActionRead), store)
	code, overview := call(t, mgmt, http.MethodGet, "/v1/public?branchId="+testBranch, "")
	if code != http.StatusOK {
		t.Fatalf("overview %d", code)
	}
	rawOverview, _ := json.Marshal(overview)
	if strings.Contains(string(rawOverview), "2014-05-12") || strings.Contains(string(rawOverview), state.Results[0].DateOfBirthHash) {
		t.Fatalf("overview leaked date of birth hash: %s", rawOverview)
	}

	// Unknown roll number and wrong date of birth get the same answer.
	code, wrong := call(t, web, http.MethodPost, base+"/result-lookup",
		`{"rollNumber":"R-2041","dateOfBirth":"2014-05-13"}`)
	if code != http.StatusNotFound || wrong["code"] != "not_found" {
		t.Fatalf("wrong dob %d: %v", code, wrong)
	}
	code, unknown := call(t, web, http.MethodPost, base+"/result-lookup",
		`{"rollNumber":"R-9999","dateOfBirth":"2014-05-12"}`)
	if code != http.StatusNotFound || unknown["code"] != wrong["code"] || unknown["detail"] != wrong["detail"] {
		t.Fatalf("anti-enumeration mismatch %d: %v vs %v", code, unknown, wrong)
	}
	// The third attempt in the window is rate limited before any lookup.
	rec := httptest.NewRecorder()
	web.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, base+"/result-lookup",
		bytes.NewBufferString(`{"rollNumber":"R-2041","dateOfBirth":"2014-05-12"}`)))
	if rec.Code != http.StatusTooManyRequests || rec.Header().Get("Retry-After") == "" {
		t.Fatalf("rate limit %d headers=%v", rec.Code, rec.Header())
	}

	// A fresh server window issues an expiring opaque token.
	srv2, _ := NewServer(store, nil)
	srv2.Service = svc
	mux2 := http.NewServeMux()
	srv2.MountPublic(mux2)
	web2 := httpx.Chain(mux2, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, 1<<20)
	code, issued := call(t, web2, http.MethodPost, base+"/result-lookup",
		`{"rollNumber":"r-2041","dateOfBirth":"2014-05-12"}`)
	if code != http.StatusOK || issued["token"] == "" || issued["expiresAt"] == "" {
		t.Fatalf("token issue %d: %v", code, issued)
	}
	token := issued["token"].(string)
	state, _ = store.Load(ctx, testTenant, testBranch)
	if len(state.Tokens) != 1 || state.Tokens[0].TokenHash == token {
		t.Fatalf("lookup token must be stored hashed: %+v", state.Tokens)
	}
	code, result := call(t, web2, http.MethodGet, base+"/result-lookup/"+token, "")
	if code != http.StatusOK || result["studentName"] != "Sample Student" || result["grade"] != "A" ||
		result["percentageX100"].(float64) != 8750 {
		t.Fatalf("lookup %d: %v", code, result)
	}
	for _, secret := range []string{"2014-05-12", "guardian", "dateOfBirth"} {
		if raw, _ := json.Marshal(result); strings.Contains(strings.ToLower(string(raw)), strings.ToLower(secret)) {
			t.Fatalf("lookup leaked %q: %s", secret, raw)
		}
	}
	// Expired tokens and unknown tokens are the same not found answer.
	now = now.Add(defaultLookupTTL + time.Minute)
	if code, _ := call(t, web2, http.MethodGet, base+"/result-lookup/"+token, ""); code != http.StatusNotFound {
		t.Fatalf("expired token status %d", code)
	}
	if code, _ := call(t, web2, http.MethodGet, base+"/result-lookup/unknown", ""); code != http.StatusNotFound {
		t.Fatalf("unknown token status %d", code)
	}
	// A wrong branch gets nothing.
	if code, _ := call(t, web2, http.MethodGet, "/v1/website/"+testTenant+"/"+otherBranch+"/result-lookup/"+token, ""); code != http.StatusNotFound {
		t.Fatalf("wrong branch token status %d", code)
	}

	// A revised result supersedes the earlier sheet and invalidates old tokens.
	now = time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	code, issued = call(t, web2, http.MethodPost, base+"/result-lookup",
		`{"rollNumber":"R-2041","dateOfBirth":"2014-05-12"}`)
	if code != http.StatusOK {
		t.Fatalf("second token %d: %v", code, issued)
	}
	oldToken := issued["token"].(string)
	if _, err := svc.PublishResult(ctx, testTenant, testBranch, testActor, ResultInput{
		OperationID: "res-2", RollNumber: "R-2041", DateOfBirth: "2014-05-12", StudentName: "Sample Student",
		Term: "Term 1", ClassLabel: "Grade 5",
		Subjects: []ResultSubject{{Name: "Maths", MaxMarksX100: 10000, MarksX100: 9500}},
	}); err != nil {
		t.Fatalf("revise result: %v", err)
	}
	state, _ = store.Load(ctx, testTenant, testBranch)
	if state.Results[0].Status != ResultSuperseded || state.Results[1].Version != 2 {
		t.Fatalf("superseded result = %+v", state.Results)
	}
	if code, _ := call(t, web2, http.MethodGet, base+"/result-lookup/"+oldToken, ""); code != http.StatusNotFound {
		t.Fatalf("superseded token status %d", code)
	}
	if code, _ := call(t, web2, http.MethodGet, base+"/result-lookup/"+oldToken+"x", ""); code != http.StatusNotFound {
		t.Fatalf("tampered token status %d", code)
	}
	// Bad input fails validation on the public form.
	if code, _ := call(t, web2, http.MethodPost, base+"/admissions", `{"studentName":""}`); code != http.StatusBadRequest {
		t.Fatalf("invalid admission status %d", code)
	}
	if _, err := svc.LookupResult(ctx, testTenant, "not-a-uuid", ""); !errors.Is(err, ErrScope) {
		t.Fatalf("bad scope error = %v", err)
	}
}

func TestCredentialVerifyMinimalInvalidAfterRevoke(t *testing.T) {
	store := NewMemoryStore()
	now := time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC)
	svc := &Service{Store: store, Now: func() time.Time { return now }}
	srv, err := NewServer(store, nil)
	if err != nil {
		t.Fatal(err)
	}
	srv.Service = svc
	pubMux := http.NewServeMux()
	srv.MountPublic(pubMux)
	web := httpx.Chain(pubMux, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, 1<<20)
	mgmt := managementWithService(t, svc, principal(testTenant, testActor, []string{testBranch}, ActionRead, ActionWrite))
	ctx := context.Background()
	base := "/v1/website/" + testTenant + "/" + testBranch

	code, issued := call(t, mgmt, http.MethodPost, "/v1/public/credentials",
		`{"branchId":"`+testBranch+`","operationId":"cred-1","credRef":"STUDENT-2041","kind":"student_card","expiresInDays":30}`)
	if code != http.StatusCreated || issued["verifyToken"] == "" || issued["status"] != CredentialActive {
		t.Fatalf("issue credential %d: %v", code, issued)
	}
	token := issued["verifyToken"].(string)
	credID := issued["id"].(string)
	state, _ := store.Load(ctx, testTenant, testBranch)
	if len(state.Credentials) != 1 || state.Credentials[0].TokenHash == token {
		t.Fatalf("credential token must be stored hashed: %+v", state.Credentials)
	}
	code, status := call(t, web, http.MethodGet, base+"/verify/"+token, "")
	if code != http.StatusOK || status["valid"] != true || status["status"] != "valid" || status["kind"] != "student_card" {
		t.Fatalf("verify active %d: %v", code, status)
	}
	if _, leaked := status["credRef"]; leaked {
		t.Fatalf("verify leaked credential ref: %v", status)
	}

	// Revoke the credential: the public page shows only a minimal invalid status.
	code, revoked := call(t, mgmt, http.MethodPost, "/v1/public/credentials/"+credID+"/revoke",
		`{"branchId":"`+testBranch+`","operationId":"cred-rev-1","reason":"Lost card"}`)
	if code != http.StatusOK || revoked["status"] != CredentialRevoked {
		t.Fatalf("revoke %d: %v", code, revoked)
	}
	rec := httptest.NewRecorder()
	web.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, base+"/verify/"+token, nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("verify revoked status %d", rec.Code)
	}
	var invalid map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &invalid); err != nil {
		t.Fatal(err)
	}
	if len(invalid) != 2 || invalid["valid"] != false || invalid["status"] != "invalid" {
		t.Fatalf("revoked verify must be minimal: %s", rec.Body.String())
	}
	// Unknown tokens get the same minimal invalid status.
	if code, other := call(t, web, http.MethodGet, base+"/verify/unknown-token", ""); code != http.StatusOK || other["valid"] != false || other["status"] != "invalid" {
		t.Fatalf("unknown verify %d: %v", code, other)
	}
	// A second revoke is refused; wrong branch gets nothing.
	code, out := call(t, mgmt, http.MethodPost, "/v1/public/credentials/"+credID+"/revoke",
		`{"branchId":"`+testBranch+`","operationId":"cred-rev-2","reason":"Again"}`)
	if code != http.StatusConflict || out["code"] != "already_revoked" {
		t.Fatalf("second revoke %d: %v", code, out)
	}
	otherMgmt := managementWithService(t, svc, principal(testTenant, testActor, []string{otherBranch}, ActionRead, ActionWrite))
	if code, _ := call(t, otherMgmt, http.MethodPost, "/v1/public/credentials/"+credID+"/revoke",
		`{"branchId":"`+otherBranch+`","operationId":"cred-rev-3","reason":"Wrong branch"}`); code != http.StatusNotFound {
		t.Fatalf("wrong branch revoke status %d", code)
	}
	// An expired credential verifies as invalid.
	code, secondIssued := call(t, mgmt, http.MethodPost, "/v1/public/credentials",
		`{"branchId":"`+testBranch+`","operationId":"cred-2","credRef":"STUDENT-2042","kind":"certificate","expiresInDays":1}`)
	if code != http.StatusCreated {
		t.Fatalf("second issue %d: %v", code, secondIssued)
	}
	now = now.Add(48 * time.Hour)
	if code, status := call(t, web, http.MethodGet, base+"/verify/"+secondIssued["verifyToken"].(string), ""); code != http.StatusOK || status["valid"] != false {
		t.Fatalf("expired credential verify %d: %v", code, status)
	}
	// A reader cannot issue or revoke credentials.
	reader := managementWithService(t, svc, principal(testTenant, "reader-1", []string{testBranch}, ActionRead))
	if code, _ := call(t, reader, http.MethodPost, "/v1/public/credentials",
		`{"branchId":"`+testBranch+`","operationId":"cred-3","credRef":"X","kind":"other"}`); code != http.StatusForbidden {
		t.Fatalf("reader issue status %d", code)
	}
}
