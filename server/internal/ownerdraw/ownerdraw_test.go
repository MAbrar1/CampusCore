package ownerdraw

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"campuscore/server/internal/httpx"
	"campuscore/server/internal/vault"
)

const (
	testTenant = "11111111-1111-4111-8111-111111111111"
	testBranch = "22222222-2222-4222-8222-222222222222"
	testOwner  = "33333333-3333-4333-8333-333333333333"
	testAcct   = "44444444-4444-4444-8444-444444444444"
	testOther  = "55555555-5555-4555-8555-555555555555"
	testVault  = "66666666-6666-4666-8666-666666666666"
	otherVault = "77777777-7777-4777-8777-777777777777"
)

func ownerCaller() Caller {
	return Caller{ID: testOwner, Admin: true, Permissions: map[string]bool{ActionRead: true, ActionPost: true}}
}

func acctCaller() Caller {
	return Caller{ID: testAcct, Permissions: map[string]bool{ActionRead: true, ActionPost: true}}
}

func viewerCaller() Caller {
	return Caller{ID: testOther, Permissions: map[string]bool{ActionRead: true}}
}

func testService() (*Service, *MemoryStore, *MemoryVault) {
	store := NewMemoryStore()
	v := NewMemoryVault()
	counter := 0
	svc := &Service{
		Store: store,
		Vault: v,
		Now:   func() time.Time { return time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC) },
		NewID: func() string {
			counter++
			return fmt.Sprintf("00000000-0000-4000-8000-%012d", counter)
		},
	}
	return svc, store, v
}

func createInput(operationID, direction string, amount int64, purpose, ref string) CreateInput {
	return CreateInput{
		BranchID: testBranch, OperationID: operationID, Direction: direction,
		AmountMinor: amount, Currency: "PKR", Purpose: purpose, VaultRef: ref,
		Ciphertext: []byte("sealed-private-payload"), Nonce: []byte("123456789012"), KeyVersion: 1,
	}
}

func seedHeader(t *testing.T, v *MemoryVault) {
	t.Helper()
	if err := v.UpsertHeader(context.Background(), testOwner, 1, []byte{1, 2, 3}); err != nil {
		t.Fatal(err)
	}
}

func TestOwnerDrawRequiresSecondApprovalAndPostsOneJournalAndOneVaultEntry(t *testing.T) {
	svc, store, v := testService()
	seedHeader(t, v)
	ctx := context.Background()

	req, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), createInput("create-1", DirectionDraw, 20000000, "Shop stock", testVault))
	if err != nil {
		t.Fatal(err)
	}
	if req.Status != StatusPending || req.OwnerUserID != testOwner || req.VaultRef != testVault {
		t.Fatalf("request: %+v", req)
	}
	records, _ := v.List(ctx, testOwner)
	if len(records) != 1 || records[0].RecordType != "income" || records[0].DeviceOperationID != testVault {
		t.Fatalf("vault records: %+v", records)
	}
	if len(store.Journals()) != 0 {
		t.Fatal("a pending request must not post a journal")
	}

	// The owner cannot approve their own draw.
	if _, err := svc.Approve(ctx, testTenant, testBranch, req.ID, ownerCaller(), DecisionInput{BranchID: testBranch, OperationID: "approve-owner"}); err == nil {
		t.Fatal("owner approval must be refused")
	} else {
		var ruleErr *RuleError
		if !errors.As(err, &ruleErr) || ruleErr.Code != "second_approver_required" {
			t.Fatalf("owner approval error: %v", err)
		}
	}
	if len(store.Journals()) != 0 {
		t.Fatal("refused approval must not post a journal")
	}

	// A second person with owner_draw.post approves.
	approved, err := svc.Approve(ctx, testTenant, testBranch, req.ID, acctCaller(), DecisionInput{BranchID: testBranch, OperationID: "approve-1"})
	if err != nil {
		t.Fatal(err)
	}
	if approved.Draw == nil || approved.Request.Status != StatusApproved {
		t.Fatalf("approve result: %+v", approved)
	}
	draw := *approved.Draw
	if draw.AmountMinor != 20000000 || draw.Currency != "PKR" || draw.ApprovedBy != testAcct || draw.VaultRef != testVault || draw.OwnerUserID != testOwner {
		t.Fatalf("draw: %+v", draw)
	}
	if approved.Request.ApprovedBy != testAcct {
		t.Fatalf("request approver: %+v", approved.Request)
	}
	journals := store.Journals()
	if len(journals) != 1 {
		t.Fatalf("want one school journal, got %d", len(journals))
	}
	j := journals[0]
	if len(j.Lines) != 2 || j.Lines[0].AccountCode != "OWNER_DRAW" || j.Lines[0].DebitMinor != 20000000 ||
		j.Lines[1].AccountCode != "CASH" || j.Lines[1].CreditMinor != 20000000 {
		t.Fatalf("journal lines: %+v", j.Lines)
	}
	if j.Lines[0].DebitMinor != j.Lines[1].CreditMinor {
		t.Fatal("journal must be balanced")
	}

	// School side exposes no vault detail.
	rawDraw, _ := json.Marshal(draw)
	rawReq, _ := json.Marshal(approved.Request)
	for _, raw := range []string{string(rawDraw), string(rawReq)} {
		for _, forbidden := range []string{"sealed-private", "ciphertext", "nonce", "123456789012"} {
			if strings.Contains(raw, forbidden) {
				t.Fatalf("school response leaked private detail %q: %s", forbidden, raw)
			}
		}
	}

	// The approver's own vault stays empty; only the owner reads the record.
	if got, _ := v.List(ctx, testAcct); len(got) != 0 {
		t.Fatalf("approver saw vault records: %+v", got)
	}
	drawn, err := svc.List(ctx, testTenant, testBranch, acctCaller())
	if err != nil || len(drawn) != 1 || drawn[0].ID != draw.ID {
		t.Fatalf("list draws: %+v %v", drawn, err)
	}

	// Replaying the same approval returns the same draw and posts no second journal.
	again, err := svc.Approve(ctx, testTenant, testBranch, req.ID, acctCaller(), DecisionInput{BranchID: testBranch, OperationID: "approve-1"})
	if err != nil || again.Draw == nil || again.Draw.ID != draw.ID {
		t.Fatalf("replay approve: %+v %v", again, err)
	}
	if len(store.Journals()) != 1 {
		t.Fatal("replay must not post a second journal")
	}
	// A fresh operation on a decided request is refused.
	if _, err := svc.Approve(ctx, testTenant, testBranch, req.ID, acctCaller(), DecisionInput{BranchID: testBranch, OperationID: "approve-2"}); err == nil {
		t.Fatal("second decision must be refused")
	}
}

func TestCreateReplayConflictAndVaultHeader(t *testing.T) {
	svc, _, v := testService()
	seedHeader(t, v)
	ctx := context.Background()

	first, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), createInput("create-1", DirectionDraw, 20000000, "Shop stock", testVault))
	if err != nil {
		t.Fatal(err)
	}
	again, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), createInput("create-1", DirectionDraw, 20000000, "Shop stock", testVault))
	if err != nil || again.ID != first.ID {
		t.Fatalf("replay create: %+v %v", again, err)
	}
	if records, _ := v.List(ctx, testOwner); len(records) != 1 {
		t.Fatalf("replay must keep one vault record, got %d", len(records))
	}
	changed := createInput("create-1", DirectionDraw, 30000000, "Shop stock", testVault)
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), changed); !errors.Is(err, ErrOpConflict) {
		t.Fatalf("changed payload must conflict, got %v", err)
	}
	// A user without a vault header cannot create a draw.
	noHeader := ownerCaller()
	noHeader.ID = testOther
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, noHeader, createInput("create-2", DirectionDraw, 100, "Rent", otherVault)); !errors.Is(err, ErrVaultHeaderMissing) {
		t.Fatalf("missing vault header error: %v", err)
	}
}

func TestRejectHasNoSchoolEntryAndOwnerCannotRejectOwn(t *testing.T) {
	svc, store, v := testService()
	seedHeader(t, v)
	ctx := context.Background()
	req, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), createInput("create-r", DirectionDraw, 5000, "Fuel", testVault))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Reject(ctx, testTenant, testBranch, req.ID, ownerCaller(), DecisionInput{BranchID: testBranch, OperationID: "reject-owner"}); err == nil {
		t.Fatal("owner reject must be refused")
	}
	rejected, err := svc.Reject(ctx, testTenant, testBranch, req.ID, acctCaller(), DecisionInput{BranchID: testBranch, OperationID: "reject-1"})
	if err != nil || rejected.Request.Status != StatusRejected || rejected.Draw != nil {
		t.Fatalf("reject: %+v %v", rejected, err)
	}
	if len(store.Journals()) != 0 {
		t.Fatal("reject must not post a journal")
	}
	if draws, _ := svc.List(ctx, testTenant, testBranch, acctCaller()); len(draws) != 0 {
		t.Fatalf("reject must not create a draw: %+v", draws)
	}
	if _, err := svc.Approve(ctx, testTenant, testBranch, req.ID, acctCaller(), DecisionInput{BranchID: testBranch, OperationID: "approve-after-reject"}); err == nil {
		t.Fatal("approve after reject must be refused")
	}
}

func TestDirectionsPostExpectedJournalLines(t *testing.T) {
	svc, store, v := testService()
	seedHeader(t, v)
	ctx := context.Background()
	cases := []struct {
		direction string
		op        string
		ref       string
		record    string
		ledger    string
		amount    int64
	}{
		{DirectionLoanToSchool, "loan-op", otherVault, "loan", "loan", 100000},
		{DirectionRepayment, "repay-op", testVault, "income", "repay", 40000},
	}
	for i, c := range cases {
		ref := fmt.Sprintf("88888888-8888-4888-8888-%012d", i+1)
		req, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), createInput(c.op, c.direction, c.amount, "Purpose", ref))
		if err != nil {
			t.Fatal(err)
		}
		if _, err := svc.Approve(ctx, testTenant, testBranch, req.ID, acctCaller(), DecisionInput{BranchID: testBranch, OperationID: c.op + "-a"}); err != nil {
			t.Fatal(err)
		}
		records, _ := v.List(ctx, testOwner)
		found := false
		for _, rec := range records {
			if rec.DeviceOperationID == ref && rec.RecordType == c.record {
				found = true
			}
		}
		if !found {
			t.Fatalf("%s vault record type %s not stored", c.direction, c.record)
		}
		j := store.Journals()[i]
		got := j.Lines[0].AccountCode + "/" + j.Lines[1].AccountCode
		want := map[string]string{DirectionLoanToSchool: "CASH/OWNER_LOAN", DirectionRepayment: "OWNER_LOAN/CASH"}[c.direction]
		if got != want {
			t.Fatalf("%s journal order %s want %s", c.direction, got, want)
		}
	}
}

func TestPermissionScopeAndInputMatrix(t *testing.T) {
	svc, _, v := testService()
	seedHeader(t, v)
	ctx := context.Background()
	in := createInput("create-p", DirectionDraw, 1000, "Fuel", testVault)

	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, viewerCaller(), in); err == nil {
		t.Fatal("read-only caller must not create")
	}
	wrongBranch := acctCaller()
	wrongBranch.Branches = map[string]bool{"99999999-9999-4999-8999-999999999999": true}
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, wrongBranch, in); err == nil {
		t.Fatal("wrong branch must be refused")
	}
	if _, err := svc.List(ctx, testTenant, testBranch, viewerCaller()); err != nil {
		t.Fatalf("read-only caller should list: %v", err)
	}
	if _, err := svc.List(ctx, testTenant, testBranch, Caller{ID: testOwner}); err == nil {
		t.Fatal("caller without owner_draw.read must not list")
	}
	badName := in
	badName.OperationID = ""
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), badName); err == nil {
		t.Fatal("empty operation id must be refused")
	}
	badDir := in
	badDir.OperationID = "bad-dir"
	badDir.Direction = "gift"
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), badDir); err == nil {
		t.Fatal("bad direction must be refused")
	}
	badAmt := in
	badAmt.OperationID = "bad-amt"
	badAmt.AmountMinor = 0
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), badAmt); err == nil {
		t.Fatal("zero amount must be refused")
	}
	noSeal := in
	noSeal.OperationID = "no-seal"
	noSeal.Ciphertext = nil
	if _, err := svc.CreateRequest(ctx, testTenant, testBranch, ownerCaller(), noSeal); err == nil {
		t.Fatal("missing sealed record must be refused")
	}
}

// ---------- HTTP tests ----------

type fixedAuth struct{ p *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) { return a.p, nil }

func httpHandler(t *testing.T, p *httpx.Principal, svc *Service, v vault.Store) http.Handler {
	t.Helper()
	srv, err := NewServer(svc, v, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, slog.New(slog.NewTextHandler(io.Discard, nil)), fixedAuth{p}, 1<<20)
}

func call(t *testing.T, h http.Handler, method, path, body string) (int, map[string]any, string) {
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
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
	}
	return rec.Code, out, rec.Body.String()
}

func TestHTTPVaultIsolationAndOwnerDrawFlow(t *testing.T) {
	svc, store, v := testService()
	ownerP := &httpx.Principal{Subject: testOwner, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"tenant_admin"}, Permissions: []string{ActionRead, ActionPost}, Admin: true}
	acctP := &httpx.Principal{Subject: testAcct, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"accountant"}, Permissions: []string{ActionRead, ActionPost}}
	ownerH := httpHandler(t, ownerP, svc, v)
	acctH := httpHandler(t, acctP, svc, v)

	ct := base64.StdEncoding.EncodeToString([]byte("sealed-private-payload"))
	nonce := base64.StdEncoding.EncodeToString([]byte("123456789012"))
	check := base64.StdEncoding.EncodeToString([]byte{1, 2, 3})
	if code, _, body := call(t, ownerH, "POST", "/v1/private-vault/header", fmt.Sprintf(`{"keyVersion":1,"wrappedKeyCheck":%q}`, check)); code != http.StatusCreated {
		t.Fatalf("vault header: %d %s", code, body)
	}
	if code, _, body := call(t, ownerH, "POST", "/v1/private-vault/records", fmt.Sprintf(`{"operationId":%q,"recordType":"income","ciphertext":%q,"nonce":%q,"keyVersion":1}`, testVault, ct, nonce)); code != http.StatusCreated {
		t.Fatalf("vault append: %d %s", code, body)
	}
	// Owner lists the ciphertext record; another user's token lists nothing even
	// with a tenant admin claim or a query parameter naming the owner.
	if code, out, _ := call(t, ownerH, "GET", "/v1/private-vault/records", ""); code != http.StatusOK || len(out["records"].([]any)) != 1 {
		t.Fatalf("owner vault list: %d %+v", code, out)
	}
	if code, out, body := call(t, acctH, "GET", "/v1/private-vault/records?ownerUserId="+testOwner, ""); code != http.StatusOK || len(out["records"].([]any)) != 0 || strings.Contains(body, ct) {
		t.Fatalf("other user must see no vault rows: %d %s", code, body)
	}
	// Another user with tenant-admin claims still sees no vault rows.
	adminP := &httpx.Principal{Subject: testOther, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"tenant_admin"}, Permissions: []string{"*"}, Admin: true}
	if code, out, body := call(t, httpHandler(t, adminP, svc, v), "GET", "/v1/private-vault/records", ""); code != http.StatusOK || len(out["records"].([]any)) != 0 || strings.Contains(body, ct) {
		t.Fatalf("tenant admin must see no other user's vault rows: %d %s", code, body)
	}
	platformP := &httpx.Principal{Subject: testOther, TenantID: "", Platform: true, Permissions: []string{"*"}}
	if code, _, _ := call(t, httpHandler(t, platformP, svc, v), "GET", "/v1/private-vault/records", ""); code != http.StatusForbidden {
		t.Fatalf("platform must not read vault: %d", code)
	}

	// Owner creates a draw request with the sealed vault record.
	createBody := fmt.Sprintf(`{"branchId":%q,"operationId":"http-create","direction":"draw","amountMinor":20000000,"currency":"PKR","purpose":"Owner draw","vaultRef":%q,"ciphertext":%q,"nonce":%q,"keyVersion":1}`, testBranch, testVault, ct, nonce)
	code, created, raw := call(t, ownerH, "POST", "/v1/owner-draws/requests", createBody)
	if code != http.StatusCreated {
		t.Fatalf("create request: %d %s", code, raw)
	}
	reqID := created["request"].(map[string]any)["id"].(string)
	if strings.Contains(raw, ct) || strings.Contains(raw, "ciphertext") {
		t.Fatalf("create response leaked vault data: %s", raw)
	}

	// The owner may not approve it.
	if code, _, _ := call(t, ownerH, "POST", "/v1/owner-draws/requests/"+reqID+"/approve", fmt.Sprintf(`{"branchId":%q,"operationId":"http-approve-owner"}`, testBranch)); code != http.StatusConflict {
		t.Fatalf("owner approve status: %d", code)
	}
	// The accountant approves; one school journal and one draw row exist.
	code, _, body := call(t, acctH, "POST", "/v1/owner-draws/requests/"+reqID+"/approve", fmt.Sprintf(`{"branchId":%q,"operationId":"http-approve"}`, testBranch))
	if code != http.StatusOK {
		t.Fatalf("approve: %d %s", code, body)
	}
	if strings.Contains(body, ct) || strings.Contains(body, "ciphertext") {
		t.Fatalf("approve response leaked vault data: %s", body)
	}
	if len(store.Journals()) != 1 {
		t.Fatalf("want one journal, got %d", len(store.Journals()))
	}
	if code, out, body := call(t, acctH, "GET", "/v1/owner-draws?branchId="+testBranch, ""); code != http.StatusOK || len(out["draws"].([]any)) != 1 || strings.Contains(body, ct) {
		t.Fatalf("list draws: %d %s", code, body)
	}
	if code, out, _ := call(t, acctH, "GET", "/v1/owner-draws/requests?branchId="+testBranch, ""); code != http.StatusOK || len(out["requests"].([]any)) != 1 {
		t.Fatalf("list requests: %d %+v", code, out)
	}

	// A user without owner_draw permissions is refused.
	noneP := &httpx.Principal{Subject: testOther, TenantID: testTenant, Branches: []string{testBranch}, Roles: []string{"teacher"}}
	if code, _, _ := call(t, httpHandler(t, noneP, svc, v), "GET", "/v1/owner-draws?branchId="+testBranch, ""); code != http.StatusForbidden {
		t.Fatalf("unpermitted read status: %d", code)
	}
}

func TestHTTPRejectReturnsNoDraw(t *testing.T) {
	svc, _, v := testService()
	seedHeader(t, v)
	ownerP := &httpx.Principal{Subject: testOwner, TenantID: testTenant, Branches: []string{testBranch}, Permissions: []string{ActionRead, ActionPost}, Admin: true}
	acctP := &httpx.Principal{Subject: testAcct, TenantID: testTenant, Branches: []string{testBranch}, Permissions: []string{ActionRead, ActionPost}}
	ownerH := httpHandler(t, ownerP, svc, v)
	acctH := httpHandler(t, acctP, svc, v)
	ct := base64.StdEncoding.EncodeToString([]byte("sealed"))
	nonce := base64.StdEncoding.EncodeToString([]byte("123456789012"))
	_, created, _ := call(t, ownerH, "POST", "/v1/owner-draws/requests", fmt.Sprintf(`{"branchId":%q,"operationId":"http-req","direction":"draw","amountMinor":500,"currency":"PKR","purpose":"Fuel","vaultRef":%q,"ciphertext":%q,"nonce":%q,"keyVersion":1}`, testBranch, testVault, ct, nonce))
	reqID := created["request"].(map[string]any)["id"].(string)
	code, out, _ := call(t, acctH, "POST", "/v1/owner-draws/requests/"+reqID+"/reject", fmt.Sprintf(`{"branchId":%q,"operationId":"http-reject"}`, testBranch))
	if code != http.StatusOK || out["draw"] != nil {
		t.Fatalf("reject response: %d %+v", code, out)
	}
	if code, out, _ := call(t, acctH, "GET", "/v1/owner-draws?branchId="+testBranch, ""); code != http.StatusOK || len(out["draws"].([]any)) != 0 {
		t.Fatalf("rejected request must leave no draws: %d %+v", code, out)
	}
}
