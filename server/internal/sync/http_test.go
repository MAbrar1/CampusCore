package syncapi

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"campuscore/server/internal/httpx"
)

const (
	tenantUUID = "11111111-1111-7111-8111-111111111111"
	deviceUUID = "22222222-2222-7222-8222-222222222222"
	branchUUID = "33333333-3333-7333-8333-333333333333"
	actorUUID  = "44444444-4444-7444-8444-444444444444"
	otherUUID  = "55555555-5555-7555-8555-555555555555"
)

func testLogger() *slog.Logger { return slog.New(slog.NewTextHandler(io.Discard, nil)) }

type fixedAuth struct{ principal *httpx.Principal }

func (a fixedAuth) Authenticate(*http.Request) (*httpx.Principal, error) {
	return a.principal, nil
}

func testPrincipal() *httpx.Principal {
	return &httpx.Principal{
		Subject:     actorUUID,
		TenantID:    tenantUUID,
		Permissions: []string{"*"},
		Admin:       true,
	}
}

func newTestServer(t *testing.T, store Store, signer ReceiptSigner) http.Handler {
	t.Helper()
	srv, err := NewServer(store, signer, testLogger())
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	return httpx.Chain(mux, testLogger(), fixedAuth{testPrincipal()}, 1<<20)
}

func testSigner(t *testing.T) *HMACSigner {
	t.Helper()
	signer, err := NewHMACSigner("test-key", []byte("test-receipt-signing-key"))
	if err != nil {
		t.Fatalf("signer: %v", err)
	}
	return signer
}

func operation(t *testing.T, id string, seq int64, entityType, entityID, action string, base int64, payload map[string]any) PushOperation {
	t.Helper()
	return PushOperation{
		OperationID:    id,
		BranchID:       branchUUID,
		ActorID:        actorUUID,
		EntityType:     entityType,
		EntityID:       entityID,
		OperationType:  action,
		BaseRevision:   base,
		SchemaVersion:  supportedSchema,
		DeviceSequence: seq,
		PayloadHash:    hashedHex(payloadHash(payload)),
		Payload:        payload,
	}
}

type batch struct {
	TenantID   string          `json:"tenantId"`
	DeviceID   string          `json:"deviceId"`
	Operations []PushOperation `json:"operations"`
}

type response struct {
	Results []Result `json:"results"`
}

func send(t *testing.T, handler http.Handler, body any) (*httptest.ResponseRecorder, response) {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/v1/sync/push", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	handler.ServeHTTP(rec, req)
	var parsed response
	if rec.Code == http.StatusOK {
		if err := json.Unmarshal(rec.Body.Bytes(), &parsed); err != nil {
			t.Fatalf("decode: %v (%s)", err, rec.Body.String())
		}
	}
	return rec, parsed
}

func oneOpBatch(t *testing.T, ops ...PushOperation) batch {
	t.Helper()
	return batch{TenantID: tenantUUID, DeviceID: deviceUUID, Operations: ops}
}

func TestReplaySameBatchIsDuplicateWithOneEffect(t *testing.T) {
	store := NewMemoryStore()
	handler := newTestServer(t, store, testSigner(t))
	op := operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1,
		"finance_ledger", "entry-1", "append", 0, map[string]any{"amount_minor": 125000})

	firstRec, first := send(t, handler, oneOpBatch(t, op))
	if firstRec.Code != http.StatusOK || len(first.Results) != 1 {
		t.Fatalf("first: %d %s", firstRec.Code, firstRec.Body.String())
	}
	if got := first.Results[0]; got.Disposition != DispositionAccepted || got.Revision != 1 || got.CommitIndex != 1 || got.Receipt == "" {
		t.Fatalf("first result: %+v", got)
	}

	secondRec, second := send(t, handler, oneOpBatch(t, op))
	if secondRec.Code != http.StatusOK || len(second.Results) != 1 {
		t.Fatalf("second: %d %s", secondRec.Code, secondRec.Body.String())
	}
	// The replay is acknowledged as DUPLICATE, but it carries the same stored
	// revision and commit index, and a receipt the client can verify.
	if got := second.Results[0]; got.Disposition != DispositionDuplicate || got.Revision != 1 ||
		got.CommitIndex != first.Results[0].CommitIndex || got.Receipt == "" {
		t.Fatalf("second result: %+v", got)
	}
	if rows := store.Records(); len(rows) != 1 {
		t.Fatalf("stored rows = %d, want 1", len(rows))
	}
}

func TestSequenceGapIsRetryAndIsNotStored(t *testing.T) {
	store := NewMemoryStore()
	handler := newTestServer(t, store, testSigner(t))
	batch := oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "attendance_event", "a-1", "append", 0, map[string]any{"status": "present"}),
		operation(t, "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb", 3, "attendance_event", "a-3", "append", 0, map[string]any{"status": "present"}),
	)
	_, got := send(t, handler, batch)
	if len(got.Results) != 2 {
		t.Fatalf("results: %+v", got.Results)
	}
	if got.Results[0].Disposition != DispositionAccepted {
		t.Fatalf("first: %+v", got.Results[0])
	}
	if got.Results[1].Disposition != DispositionRetry || got.Results[1].ErrorCode != "sequence_gap" {
		t.Fatalf("second: %+v", got.Results[1])
	}
	if rows := store.Records(); len(rows) != 1 {
		t.Fatalf("stored rows = %d, want 1 (a retry must not be stored)", len(rows))
	}

	// The retry after the client catches up is accepted, and the gap is closed.
	_, retried := send(t, handler, oneOpBatch(t,
		operation(t, "cccccccc-cccc-7ccc-8ccc-cccccccccccc", 2, "attendance_event", "a-2", "append", 0, map[string]any{"status": "absent"}),
	))
	if retried.Results[0].Disposition != DispositionAccepted {
		t.Fatalf("gap refill: %+v", retried.Results[0])
	}
}

func TestStoredSequenceResumesAfterRestart(t *testing.T) {
	store := NewMemoryStore()
	first := newTestServer(t, store, testSigner(t))
	send(t, first, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "consent", "c-1", "append", 0, map[string]any{"state": "granted"}),
	))

	// A new server on the same store behaves like a process restart.
	restarted := newTestServer(t, store, testSigner(t))
	_, got := send(t, restarted, oneOpBatch(t,
		operation(t, "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb", 2, "consent", "c-2", "append", 0, map[string]any{"state": "granted"}),
	))
	if got.Results[0].Disposition != DispositionAccepted {
		t.Fatalf("after restart: %+v", got.Results[0])
	}
	_, gap := send(t, restarted, oneOpBatch(t,
		operation(t, "cccccccc-cccc-7ccc-8ccc-cccccccccccc", 5, "consent", "c-3", "append", 0, map[string]any{"state": "granted"}),
	))
	if gap.Results[0].Disposition != DispositionRetry {
		t.Fatalf("expected a gap after restart, got %+v", gap.Results[0])
	}
}

func TestPayloadMismatchRejected(t *testing.T) {
	store := NewMemoryStore()
	handler := newTestServer(t, store, testSigner(t))
	op := operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "finance_ledger", "entry-1", "append", 0, map[string]any{"amount_minor": 1})
	op.PayloadHash = strings.Repeat("0", 64)
	_, got := send(t, handler, oneOpBatch(t, op))
	if got.Results[0].Disposition != DispositionRejected || got.Results[0].ErrorCode != "payload_mismatch" {
		t.Fatalf("got %+v", got.Results[0])
	}
	if len(store.Records()) != 1 {
		t.Fatalf("a permanent rejection must be durable")
	}
}

func TestUnknownEntityRejected(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	_, got := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "report_card", "r-1", "create", 0, map[string]any{"grade": "A"}),
	))
	if got.Results[0].Disposition != DispositionRejected || got.Results[0].ErrorCode != "unknown_entity_type" {
		t.Fatalf("got %+v", got.Results[0])
	}
}

func TestStaleIdentityUpdateConflicts(t *testing.T) {
	store := NewMemoryStore()
	handler := newTestServer(t, store, testSigner(t))
	send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "identity", "s-1", "create", 0, map[string]any{"name": "A"}),
	))
	_, got := send(t, handler, oneOpBatch(t,
		operation(t, "bbbbbbbb-bbbb-7bbb-8bbb-bbbbbbbbbbbb", 2, "identity", "s-1", "update", 0, map[string]any{"name": "B"}),
	))
	if got.Results[0].Disposition != DispositionConflict || got.Results[0].ErrorCode != "stale_base_version" {
		t.Fatalf("got %+v", got.Results[0])
	}
}

func TestAppendOnlyUpdateRejected(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	_, got := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "attendance_event", "e-1", "update", 1, map[string]any{"status": "late"}),
	))
	if got.Results[0].Disposition != DispositionRejected || got.Results[0].ErrorCode != "append_only_update" {
		t.Fatalf("got %+v", got.Results[0])
	}
}

func TestActorMismatchRejected(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	op := operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "identity", "s-1", "create", 0, map[string]any{"name": "A"})
	op.ActorID = otherUUID
	_, got := send(t, handler, oneOpBatch(t, op))
	if got.Results[0].Disposition != DispositionRejected || got.Results[0].ErrorCode != "actor_mismatch" {
		t.Fatalf("got %+v", got.Results[0])
	}
}

func TestBranchOutsideTokenScopeRejected(t *testing.T) {
	srv, err := NewServer(NewMemoryStore(), testSigner(t), testLogger())
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	principal := testPrincipal()
	principal.Admin = false
	principal.Branches = []string{otherUUID}
	handler := httpx.Chain(mux, testLogger(), fixedAuth{principal}, 1<<20)

	_, got := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "identity", "s-1", "create", 0, map[string]any{"name": "A"}),
	))
	if got.Results[0].Disposition != DispositionRejected || got.Results[0].ErrorCode != "branch_scope" {
		t.Fatalf("got %+v", got.Results[0])
	}
}

func TestTenantMismatchForbidden(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	body := oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "identity", "s-1", "create", 0, map[string]any{"name": "A"}),
	)
	body.TenantID = otherUUID
	rec, _ := send(t, handler, body)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status = %d, want 403: %s", rec.Code, rec.Body.String())
	}
}

func TestPlatformPrincipalForbidden(t *testing.T) {
	srv, err := NewServer(NewMemoryStore(), testSigner(t), testLogger())
	if err != nil {
		t.Fatalf("server: %v", err)
	}
	mux := http.NewServeMux()
	srv.Mount(mux)
	handler := httpx.Chain(mux, testLogger(), fixedAuth{&httpx.Principal{Subject: "platform-1", Platform: true}}, 1<<20)
	rec, _ := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "identity", "s-1", "create", 0, map[string]any{"name": "A"}),
	))
	if rec.Code != http.StatusForbidden {
		t.Fatalf("status = %d, want 403", rec.Code)
	}
}

func TestMissingSignerIsUnavailable(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), nil)
	rec, _ := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "identity", "s-1", "create", 0, map[string]any{"name": "A"}),
	))
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503: %s", rec.Code, rec.Body.String())
	}
}

func TestUnknownFieldIsBadRequest(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/v1/sync/push",
		strings.NewReader(`{"tenantId":"`+tenantUUID+`","deviceId":"`+deviceUUID+`","operations":[],"extra":1}`))
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", rec.Code)
	}
}

func TestEmptyBatchIsBadRequest(t *testing.T) {
	handler := newTestServer(t, NewMemoryStore(), testSigner(t))
	rec, _ := send(t, handler, oneOpBatch(t))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", rec.Code)
	}
}

func TestReceiptVerifiesAndCarriesTheStoredOutcome(t *testing.T) {
	store := NewMemoryStore()
	signer := testSigner(t)
	handler := newTestServer(t, store, signer)
	_, got := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "finance_ledger", "entry-1", "append", 0, map[string]any{"amount_minor": 50}),
	))
	parts := strings.Split(got.Results[0].Receipt, ".")
	if len(parts) != 4 || parts[0] != receiptPrefix || parts[1] != "test-key" {
		t.Fatalf("receipt shape: %q", got.Results[0].Receipt)
	}
	claims, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		t.Fatalf("claims: %v", err)
	}
	signature, err := base64.RawURLEncoding.DecodeString(parts[3])
	if err != nil {
		t.Fatalf("signature: %v", err)
	}
	mac := hmac.New(sha256.New, []byte("test-receipt-signing-key"))
	mac.Write(claims)
	if !hmac.Equal(signature, mac.Sum(nil)) {
		t.Fatalf("signature does not verify")
	}
	var decoded receiptClaims
	if err := json.Unmarshal(claims, &decoded); err != nil {
		t.Fatalf("decode claims: %v", err)
	}
	if decoded.TenantID != tenantUUID || decoded.Disposition != DispositionAccepted || decoded.Revision != 1 {
		t.Fatalf("claims: %+v", decoded)
	}
}

func TestRejectedBatchStoresNothingAccepted(t *testing.T) {
	store := NewMemoryStore()
	handler := newTestServer(t, store, testSigner(t))
	_, got := send(t, handler, oneOpBatch(t,
		operation(t, "aaaaaaaa-aaaa-7aaa-8aaa-aaaaaaaaaaaa", 1, "mystery", "x", "create", 0, map[string]any{}),
	))
	if got.Results[0].Disposition != DispositionRejected {
		t.Fatalf("got %+v", got.Results[0])
	}
	state, err := store.State(t.Context(), tenantUUID)
	if err != nil {
		t.Fatalf("state: %v", err)
	}
	if state.CommitIndex != 0 || len(state.LastSequence) != 0 {
		t.Fatalf("a rejected operation advanced state: %+v", state)
	}
}
